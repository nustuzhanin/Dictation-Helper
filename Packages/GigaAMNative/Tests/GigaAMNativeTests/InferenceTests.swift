import AVFoundation
import Darwin
import Foundation
import MLX
import XCTest
@testable import GigaAMNative

final class InferenceTests: XCTestCase {
    func testNumericReference() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let modelPath = environment["GIGAAM_TEST_MODEL"] else {
            throw XCTSkip("Set GIGAAM_TEST_MODEL to run numerical parity checks")
        }
        let referenceURL = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
            .appendingPathComponent("numerical-reference.safetensors")
        let reference = try loadArrays(url: referenceURL)
        let model = try GigaAMModel(directory: URL(fileURLWithPath: modelPath))
        let samples = try XCTUnwrap(reference["samples"]).asArray(Float.self)
        let features = model.features(samples)
        let state = EncoderState()
        var length = 32
        let frontend = model.frontend(features.asType(.float16).transposed(0, 2, 1), length: &length, state: state)
        let encoded = try XCTUnwrap(model.encode(features, state: EncoderState(), final: false))
        for (name, array) in [("features", features), ("frontend", frontend), ("encoded", encoded)] {
            let expected = try XCTUnwrap(reference[name])
            XCTAssertEqual(array.shape, expected.shape)
            let difference = max(abs(array.asType(.float32) - expected.asType(.float32))).item(Float.self)
            print("GigaAM numeric \(name) max difference: \(difference)")
            XCTAssertLessThan(difference, name == "features" ? 1e-4 : 0.02)
        }
    }

    /// Regression for MEDIUM-7: a long feature buffer must be processed as
    /// 32-frame chunks, not one oversized batch. Feeding the same features in
    /// explicit 32-frame slices must match the single-call output, including the
    /// final padded tail.
    func testLongEncodeMatchesExplicitChunks() throws {
        guard let modelPath = ProcessInfo.processInfo.environment["GIGAAM_TEST_MODEL"] else {
            throw XCTSkip("Set GIGAAM_TEST_MODEL to run the long-buffer chunking check")
        }
        let fixtures = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let model = try GigaAMModel(directory: URL(fileURLWithPath: modelPath))
        let samples = try readAudio(fixtures.appendingPathComponent("en_test.wav"))
        let features = model.features(samples)
        var total = features.dim(2)
        // Guarantee a non-empty <32-frame tail so the final padded path is tested.
        if total % 32 == 0 { total -= 1 }
        XCTAssertGreaterThan(total, 64, "Fixture must span multiple 32-frame chunks")
        let longFeatures = features[0..., 0..., ..<total]

        let state = EncoderState()
        let all = try XCTUnwrap(model.encode(longFeatures, state: state, final: false))
        let tail = try XCTUnwrap(model.encode(nil, state: state, final: true))

        let manualState = EncoderState()
        var pieces: [MLXArray] = []
        var offset = 0
        while offset + 32 <= total {
            let slice = longFeatures[0..., 0..., offset..<(offset + 32)]
            pieces.append(try XCTUnwrap(model.encode(slice, state: manualState, final: false)))
            offset += 32
        }
        let manual = concatenated(pieces, axis: 1)
        let tailSlice = longFeatures[0..., 0..., offset..<total]
        let manualTail = try XCTUnwrap(model.encode(tailSlice, state: manualState, final: true))

        XCTAssertEqual(all.shape, manual.shape)
        XCTAssertEqual(tail.shape, manualTail.shape)
        let difference = max(abs(all.asType(.float32) - manual.asType(.float32))).item(Float.self)
        let tailDifference = max(abs(tail.asType(.float32) - manualTail.asType(.float32))).item(Float.self)
        print("GigaAM long-buffer chunk difference: \(difference), tail: \(tailDifference)")
        // The fixed path is exactly 0.0; the old single-batch implementation
        // differs by ~0.0146 on this fixture.
        XCTAssertLessThan(difference, 1e-3)
        XCTAssertLessThan(tailDifference, 1e-3)
    }

    func testPreparationReusesPinnedHuggingFaceSnapshot() async throws {
        guard let modelPath = ProcessInfo.processInfo.environment["GIGAAM_TEST_MODEL"],
              modelPath.contains("models--vanch007--GigaAM-v4-MLX/snapshots/\(GigaAMModelStore.revision)") else {
            throw XCTSkip("Requires the pinned snapshot in the Hugging Face cache")
        }
        let directory = try await GigaAMModelStore.prepare { _ in
            XCTFail("A complete cached snapshot must not trigger a download")
        }
        XCTAssertEqual(directory.resolvingSymlinksInPath().path,
                       URL(fileURLWithPath: modelPath).resolvingSymlinksInPath().path)
    }

    /// Opt-in, offline integration test. No network, Python, microphone, or permissions.
    /// Set GIGAAM_TEST_MODEL to a snapshot directory; audio fixtures are bundled.
    func testNativeStreamingInference() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let modelPath = environment["GIGAAM_TEST_MODEL"] else {
            throw XCTSkip("Set GIGAAM_TEST_MODEL to run offline inference checks")
        }
        let fixtures = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let model = try GigaAMModel(directory: URL(fileURLWithPath: modelPath))
        for language in ["en", "ru"] {
            let samples = try readAudio(fixtures.appendingPathComponent("\(language)_test.wav"))
            let smallPackets = try transcribe(model, samples: samples, packet: 1_024)
            let largePackets = try transcribe(model, samples: samples, packet: 16_000)
            XCTAssertFalse(smallPackets.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertEqual(smallPackets, largePackets, "Packet boundaries must not affect the transcript")
            // Captured from the upstream fp16/Q8, 320 ms streaming runtime at
            // the revision documented in THIRD_PARTY_NOTICES.md.
            let expected = language == "en"
                ? "PureApple Silicon MLX speech recognition runs fast and accurately in streaming mode."
                : "Привет, мир. Это тест распознавания речи на русском языке."
            XCTAssertEqual(smallPackets, expected)
            print("GigaAM native \(language): \(smallPackets)")
        }

        let silence = try transcribe(model, samples: Array(repeating: 0, count: 16_000), packet: 1_024)
        XCTAssertEqual(silence, "")
        for count in [1, 159, 160, 319, 320, 5_119, 5_120, 5_279, 5_280] {
            XCTAssertEqual(try transcribe(model, samples: Array(repeating: 0, count: count), packet: 159), "",
                           "Finalization must handle partial FFT frames and partial 320 ms chunks (\(count) samples)")
        }
        let empty = model.makeStream()
        XCTAssertEqual(try empty.finish(), "")
        XCTAssertEqual(try empty.finish(), "")
        XCTAssertThrowsError(try empty.append([0]))
        let cancelled = model.makeStream()
        _ = try cancelled.append(Array(repeating: 0, count: 5_000))
        cancelled.cancel()
        XCTAssertThrowsError(try cancelled.append([0]))
        XCTAssertEqual(try cancelled.finish(), "")
        let invalid = model.makeStream()
        XCTAssertThrowsError(try invalid.append([.nan]))
    }

    func testMissingModelIsARecoverableError() {
        XCTAssertThrowsError(try GigaAMModel(directory: URL(fileURLWithPath: "/nonexistent/gigaam-model")))
    }

    /// Regression: every streaming decode step used to call
    /// `Stream.withNewDefaultStream`, which allocates a new MLX CPU stream.
    /// MLX's scheduler spawns one OS thread per CPU stream and never reaps it,
    /// so long dictation leaked a thread roughly every 320 ms until thread
    /// creation failed and the process trapped (SIGTRAP). Decode must reuse
    /// the shared default CPU stream instead.
    func testStreamingDecodeDoesNotLeakThreads() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let modelPath = environment["GIGAAM_TEST_MODEL"] else {
            throw XCTSkip("Set GIGAAM_TEST_MODEL to run the thread-leak regression check")
        }
        let model = try GigaAMModel(directory: URL(fileURLWithPath: modelPath))
        let silence = [Float](repeating: 0, count: 16_000)

        // Warm up MLX and its backend worker threads before measuring.
        _ = try transcribe(model, samples: silence, packet: 1_024)
        let baseline = Self.processThreadCount()

        for _ in 0..<5 {
            _ = try transcribe(model, samples: silence, packet: 1_024)
        }

        // About 20 decode steps. The leaking implementation added a thread per
        // step; the threshold leaves room for unrelated short-lived threads.
        let growth = Self.processThreadCount() - baseline
        XCTAssertLessThan(growth, 8, "Streaming decode leaked \(growth) threads")
    }

    private static func processThreadCount() -> Int {
        var threads: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &threads, &count) == KERN_SUCCESS,
              let threads else {
            return 0
        }
        for index in 0..<Int(count) {
            mach_port_deallocate(mach_task_self_, threads[index])
        }
        vm_deallocate(
            mach_task_self_,
            vm_address_t(UInt(bitPattern: threads)),
            vm_size_t(Int(count) * MemoryLayout<thread_t>.stride)
        )
        return Int(count)
    }

    private func transcribe(_ model: GigaAMModel, samples: [Float], packet: Int) throws -> String {
        let stream = model.makeStream()
        var text = ""
        for offset in stride(from: 0, to: samples.count, by: packet) {
            text += try stream.append(Array(samples[offset..<min(offset + packet, samples.count)]))
        }
        return text + (try stream.finish())
    }

    private func readAudio(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.processingFormat.sampleRate, 16_000)
        XCTAssertEqual(file.processingFormat.channelCount, 1)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                   frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}
