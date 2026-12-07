//
//  RecordingController.swift
//  dictation helper
//

import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation
import QuartzCore
import Speech

enum RecordingError: LocalizedError {
    case recognizerUnavailable(String)
    case onDeviceRecognitionUnavailable(String)
    case speechAssetsMissing(String)
    case dictationDisabled
    case recognitionFailed(String, NSError)
    case noSpeechDetected
    case audioInputUnavailable
    case audioConversionFailed
    case inputDeviceSelectionFailed(String)
    case noActiveRecording

    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable(let locale):
            return "Speech recognition is unavailable for \(locale). Check System Settings > Keyboard > Dictation and try again."
        case .onDeviceRecognitionUnavailable(let locale):
            return "On-device speech recognition is unavailable for \(locale). Turn on Dictation in System Settings > Keyboard and add this language. If it remains unavailable, try another language."
        case .speechAssetsMissing(let locale):
            return "macOS is missing speech recognition files for \(locale). In System Settings > Keyboard > Dictation, add this language and let the download finish."
        case .dictationDisabled:
            return "macOS Dictation is disabled. Turn it on in System Settings > Keyboard > Dictation."
        case .recognitionFailed(let locale, let error):
            return "Speech recognition failed for \(locale): \(error.localizedDescription) (\(error.domain) \(error.code))."
        case .noSpeechDetected:
            return "No speech was recognized. Check the selected microphone and recognition language, then try again."
        case .audioInputUnavailable:
            return "No audio input is available."
        case .audioConversionFailed:
            return "Could not convert microphone audio to 16 kHz mono for MLX."
        case .inputDeviceSelectionFailed(let name):
            return "Could not use selected microphone: \(name)."
        case .noActiveRecording:
            return "There is no active recording."
        }
    }
}

@MainActor
final class RecordingController {
    private struct Segment {
        let id: Int
        let request: SFSpeechAudioBufferRecognitionRequest
        let task: SFSpeechRecognitionTask
        var latestTranscript = ""
        var result: Result<String, Error>?
        var continuation: CheckedContinuation<Result<String, Error>, Never>?
        var timeoutTask: Task<Void, Never>?
    }

    /// Routes microphone audio to the active recognition request. While a
    /// finished segment is being finalized the sink buffers incoming buffers,
    /// then replays them into the next request, so rotating segments never
    /// drops the words spoken in between.
    nonisolated final class AudioSink: @unchecked Sendable {
        private let lock = NSLock()
        private var receiver: ((AVAudioPCMBuffer) -> Void)?
        private var pending: [AVAudioPCMBuffer] = []
        private var isBuffering = false

        func attach(_ receive: @escaping (AVAudioPCMBuffer) -> Void) {
            lock.lock()
            receiver = receive
            isBuffering = false
            pending.removeAll()
            lock.unlock()
        }

        func beginBuffering() {
            lock.lock()
            receiver = nil
            isBuffering = true
            lock.unlock()
        }

        func append(_ buffer: AVAudioPCMBuffer) {
            lock.lock()
            if isBuffering {
                if let copy = Self.copy(buffer) {
                    pending.append(copy)
                }
            } else {
                receiver?(buffer)
            }
            lock.unlock()
        }

        func switchTo(_ receive: @escaping (AVAudioPCMBuffer) -> Void) {
            lock.lock()
            isBuffering = false
            receiver = receive
            for buffer in pending {
                receive(buffer)
            }
            pending.removeAll()
            lock.unlock()
        }

        func detach() {
            lock.lock()
            receiver = nil
            isBuffering = false
            pending.removeAll()
            lock.unlock()
        }

        static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
            guard buffer.frameLength > 0,
                  let copy = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else {
                return nil
            }
            copy.frameLength = buffer.frameLength

            let sourceBuffers = UnsafeMutableAudioBufferListPointer(
                UnsafeMutablePointer(mutating: buffer.audioBufferList)
            )
            let destinationBuffers = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
            guard sourceBuffers.count == destinationBuffers.count else {
                return nil
            }

            for index in 0..<sourceBuffers.count {
                guard let sourceData = sourceBuffers[index].mData,
                      let destinationData = destinationBuffers[index].mData else {
                    return nil
                }
                memcpy(destinationData, sourceData, Int(sourceBuffers[index].mDataByteSize))
                destinationBuffers[index].mDataByteSize = sourceBuffers[index].mDataByteSize
            }

            return copy
        }
    }

    /// Tracks whether the microphone is currently picking up speech. Segment
    /// rotation uses it to cut between phrases instead of in the middle of a
    /// word, which would otherwise split a word across two transcripts.
    private final class SpeechActivityDetector: @unchecked Sendable {
        private let lock = NSLock()
        private var lastSpeechTime = 0.0
        private var peak: Float = 0.01

        func reset() {
            lock.lock()
            // Start counting from now so an initial silence also counts as a
            // pause (otherwise a segment could only rotate at the hard cap).
            lastSpeechTime = CACurrentMediaTime()
            peak = 0.01
            lock.unlock()
        }

        func ingest(_ buffer: AVAudioPCMBuffer) {
            guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else {
                return
            }

            let channelCount = Int(buffer.format.channelCount)
            let frameCount = Int(buffer.frameLength)
            var sum: Float = 0

            for channel in 0..<max(channelCount, 1) {
                let samples = channels[channel]
                for frame in 0..<frameCount {
                    let sample = samples[frame]
                    sum += sample * sample
                }
            }

            let rms = (sum / Float(frameCount * max(channelCount, 1))).squareRoot()
            let now = CACurrentMediaTime()

            lock.lock()
            // Speech is identified relative to a slowly decaying peak, so the
            // detection adapts to microphone gain and room noise.
            peak = max(rms, peak * 0.999)
            let threshold = max(0.0005, peak * 0.04)
            if rms > threshold {
                lastSpeechTime = now
            }
            lock.unlock()
        }

        /// Seconds since the last speech-like buffer (or since the detector
        /// was reset if no speech has been heard yet).
        var silenceDuration: TimeInterval {
            lock.lock()
            defer { lock.unlock() }
            return CACurrentMediaTime() - lastSpeechTime
        }
    }

    private let audioEngine = AVAudioEngine()
    private let sink = AudioSink()
    private let activity = SpeechActivityDetector()
    private var recognizer: SFSpeechRecognizer?
    private var mlxSource: (model: any MLXSpeechModel, format: AVAudioFormat)?
    private var mlxSegment: (id: Int, session: MLXRecordingSession)?
    private var segments: [Int: Segment] = [:]
    private var activeSegmentID: Int?
    private var nextSegmentID = 0
    private var hasInputTap = false
    private var sessionGeneration = 0
    private var localeIdentifier = ""
    private var partialHandler: ((String) -> Void)?
    private var failureHandler: ((Error) -> Void)?

    func prewarm(localeIdentifier: String, audioInputDevice: AudioInputDevice?) {
        guard !audioEngine.isRunning, segments.isEmpty else {
            return
        }

        let locale = Locale(identifier: localeIdentifier)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            return
        }

        guard recognizer.supportsOnDeviceRecognition else {
            return
        }

        try? applyInputDevice(audioInputDevice)

        let inputNode = audioEngine.inputNode
        let recordingFormat = inputNode.inputFormat(forBus: 0)
        guard recordingFormat.channelCount > 0, recordingFormat.sampleRate > 0 else {
            return
        }

        audioEngine.prepare()
    }

    func start(
        localeIdentifier: String,
        audioInputDevice: AudioInputDevice?,
        mlxModel: (any MLXSpeechModel)?,
        onPartialTranscript: @escaping (String) -> Void,
        onRecognitionFailure: @escaping (Error) -> Void
    ) throws {
        cancel()

        self.localeIdentifier = localeIdentifier
        partialHandler = onPartialTranscript
        failureHandler = onRecognitionFailure

        do {
            if mlxModel == nil {
                let locale = Locale(identifier: localeIdentifier)
                guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
                    throw RecordingError.recognizerUnavailable(localeIdentifier)
                }
                guard recognizer.supportsOnDeviceRecognition else {
                    throw RecordingError.onDeviceRecognitionUnavailable(localeIdentifier)
                }
                self.recognizer = recognizer
            }

            try applyInputDevice(audioInputDevice)
            let format = audioEngine.inputNode.inputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                throw RecordingError.audioInputUnavailable
            }
            if let mlxModel {
                mlxSource = (mlxModel, format)
                let session = try beginMLXSegment()
                sink.attach(session.append)
            } else {
                let segmentID = try beginSegment()
                guard let request = segments[segmentID]?.request else {
                    throw RecordingError.noActiveRecording
                }
                sink.attach(request.append)
            }

            try startAudioInput(format: format)
        } catch {
            cancel()
            throw error
        }
    }

    private func startAudioInput(format: AVAudioFormat) throws {
        activity.reset()

        audioEngine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [sink, activity] buffer, _ in
            sink.append(buffer)
            activity.ingest(buffer)
        }
        hasInputTap = true

        audioEngine.prepare()
        try audioEngine.start()
    }

    /// Seconds of continuous silence at the end of the captured audio. Rotation
    /// waits for a pause so a chunk boundary never splits a word.
    var silenceDuration: TimeInterval {
        activity.silenceDuration
    }

    /// Ends the current segment and starts the next one. The engine and the
    /// input tap keep running: audio that arrives while the finished segment is
    /// being finalized is buffered and replayed into the new request, so the
    /// seam never drops speech.
    func rotate() async throws -> String {
        if let finished = mlxSegment?.session {
            let generation = sessionGeneration
            sink.beginBuffering()
            let text = try await finished.finish()
            guard sessionGeneration == generation else { throw CancellationError() }
            let next = try beginMLXSegment()
            sink.switchTo(next.append)
            return text
        }

        guard let finishedID = activeSegmentID, let finished = segments[finishedID] else {
            throw RecordingError.noActiveRecording
        }

        let generation = sessionGeneration
        sink.beginBuffering()
        finished.request.endAudio()

        // Let the finished request finalize before starting the next one.
        // Creating the next recognition task immediately would cancel the
        // previous one (kAFAssistantErrorDomain 1110) and make it fall back to
        // a stale partial transcript, losing the last words before the seam.
        let result = await finalText(for: finishedID)
        guard sessionGeneration == generation else {
            throw CancellationError()
        }
        segments.removeValue(forKey: finishedID)

        let nextID = try beginSegment()
        guard let nextRequest = segments[nextID]?.request else {
            throw RecordingError.noActiveRecording
        }
        sink.switchTo(nextRequest.append)

        return try result.get()
    }

    func stop() async throws -> String {
        if let finished = mlxSegment?.session {
            let generation = sessionGeneration
            sink.detach()
            stopAudioInput()
            let text = try await finished.finish()
            guard sessionGeneration == generation else { throw CancellationError() }
            cleanup()
            return text
        }

        guard let finishedID = activeSegmentID, let finished = segments[finishedID] else {
            throw RecordingError.noActiveRecording
        }

        let generation = sessionGeneration
        sink.detach()
        finished.request.endAudio()
        stopAudioInput()

        let result = await finalText(for: finishedID)
        guard sessionGeneration == generation else {
            throw CancellationError()
        }
        cleanup()
        return try result.get()
    }

    func cancel() {
        sessionGeneration += 1
        sink.detach()
        activity.reset()
        stopAudioInput()

        for (_, segment) in segments {
            segment.request.endAudio()
            segment.task.cancel()
            segment.timeoutTask?.cancel()
            segment.continuation?.resume(returning: .failure(CancellationError()))
        }

        segments.removeAll()
        activeSegmentID = nil
        recognizer = nil
        localeIdentifier = ""
        partialHandler = nil
        failureHandler = nil
        mlxSegment?.session.cancel()
        mlxSegment = nil
        mlxSource = nil
        audioEngine.reset()
    }

    private func beginMLXSegment() throws -> MLXRecordingSession {
        guard let mlxSource else { throw RecordingError.noActiveRecording }
        let id = nextSegmentID
        nextSegmentID += 1
        let session = try MLXRecordingSession(
            model: mlxSource.model,
            inputFormat: mlxSource.format,
            onPartial: { [weak self] text in
                Task { @MainActor [weak self] in
                    guard let self, self.mlxSegment?.id == id else { return }
                    self.partialHandler?(text)
                }
            },
            onFailure: { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self, self.mlxSegment?.id == id else { return }
                    self.failureHandler?(error)
                }
            }
        )
        mlxSegment = (id, session)
        return session
    }

    private func beginSegment() throws -> Int {
        guard let recognizer else {
            throw RecordingError.recognizerUnavailable(localeIdentifier)
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation

        let segmentID = nextSegmentID
        nextSegmentID += 1
        let generation = sessionGeneration

        let task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                self?.handle(result: result, error: error, segmentID: segmentID, generation: generation)
            }
        }

        segments[segmentID] = Segment(id: segmentID, request: request, task: task)
        activeSegmentID = segmentID
        return segmentID
    }

    private func handle(
        result: SFSpeechRecognitionResult?,
        error: Error?,
        segmentID: Int,
        generation: Int
    ) {
        guard sessionGeneration == generation,
              var segment = segments[segmentID],
              segment.result == nil else {
            return
        }

        if let result {
            segment.latestTranscript = result.bestTranscription.formattedString
            segments[segmentID] = segment

            if segmentID == activeSegmentID {
                partialHandler?(segment.latestTranscript)
            }

            if result.isFinal {
                complete(segmentID, with: .success(segment.latestTranscript))
                return
            }
        }

        guard let error = error as NSError? else {
            return
        }

        if error.domain == "kAFAssistantErrorDomain", error.code == 1110 {
            complete(segmentID, with: .success(segment.latestTranscript))
            return
        }

        let failure = recognitionError(error, localeIdentifier: localeIdentifier)
        complete(segmentID, with: .failure(failure))

        if segmentID == activeSegmentID {
            failureHandler?(failure)
        }
    }

    private func complete(_ segmentID: Int, with result: Result<String, Error>) {
        guard var segment = segments[segmentID], segment.result == nil else {
            return
        }

        segment.result = result
        segment.timeoutTask?.cancel()
        segment.timeoutTask = nil
        let continuation = segment.continuation
        segment.continuation = nil
        segments[segmentID] = segment
        continuation?.resume(returning: result)
    }

    private func finalText(for segmentID: Int, timeoutMilliseconds: Int = 1_500) async -> Result<String, Error> {
        guard let segment = segments[segmentID] else {
            return .failure(RecordingError.noActiveRecording)
        }

        if let result = segment.result {
            return result
        }

        let generation = sessionGeneration
        return await withCheckedContinuation { continuation in
            guard let current = segments[segmentID] else {
                continuation.resume(returning: .failure(RecordingError.noActiveRecording))
                return
            }

            if let result = current.result {
                continuation.resume(returning: result)
                return
            }

            segments[segmentID]?.continuation = continuation
            segments[segmentID]?.timeoutTask = Task { @MainActor [weak self] in
                // The recognizer finalizes the trailing words a moment after
                // endAudio(). Giving up earlier would return a stale partial
                // transcript and silently drop the end of the phrase.
                try? await Task.sleep(for: .milliseconds(timeoutMilliseconds))
                guard let self,
                      self.sessionGeneration == generation,
                      let latest = self.segments[segmentID]?.latestTranscript,
                      self.segments[segmentID]?.result == nil else {
                    return
                }

                self.complete(segmentID, with: .success(latest))
            }
        }
    }

    private func stopAudioInput() {
        if audioEngine.isRunning {
            audioEngine.stop()
        }

        if hasInputTap {
            audioEngine.inputNode.removeTap(onBus: 0)
            hasInputTap = false
        }
    }

    private func cleanup() {
        mlxSegment = nil
        mlxSource = nil
        segments.removeAll()
        activeSegmentID = nil
        recognizer = nil
        localeIdentifier = ""
        partialHandler = nil
        failureHandler = nil
        audioEngine.reset()
    }

    private func recognitionError(_ error: NSError, localeIdentifier: String) -> Error {
        switch (error.domain, error.code) {
        case ("kLSRErrorDomain", 102):
            return RecordingError.speechAssetsMissing(localeIdentifier)
        case ("kLSRErrorDomain", 201):
            return RecordingError.dictationDisabled
        case ("kAFAssistantErrorDomain", 1700):
            return PermissionError.speechDenied
        default:
            return RecordingError.recognitionFailed(localeIdentifier, error)
        }
    }

    private func applyInputDevice(_ device: AudioInputDevice?) throws {
        guard let device else {
            return
        }

        guard let audioUnit = audioEngine.inputNode.audioUnit else {
            throw RecordingError.inputDeviceSelectionFailed(device.name)
        }

        var deviceID = device.audioDeviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )

        guard status == noErr else {
            throw RecordingError.inputDeviceSelectionFailed(device.name)
        }
    }
}
