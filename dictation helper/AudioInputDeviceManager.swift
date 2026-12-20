//
//  AudioInputDeviceManager.swift
//  dictation helper
//

import CoreAudio
import Foundation

struct AudioInputDevice: Identifiable, Equatable {
    let id: String
    let audioDeviceID: AudioDeviceID
    let name: String
    let isBuiltIn: Bool
}

enum AudioInputDeviceError: LocalizedError {
    case selectedDeviceUnavailable(String)
    case couldNotSetInputDevice(String)

    var errorDescription: String? {
        switch self {
        case .selectedDeviceUnavailable(let name):
            return "Selected microphone is unavailable: \(name). Choose another microphone from the menu."
        case .couldNotSetInputDevice(let name):
            return "Could not use selected microphone: \(name)."
        }
    }
}

@MainActor
final class AudioInputDeviceManager: AudioInputDeviceProviding {
    func inputDevices() -> [AudioInputDevice] {
        allAudioDeviceIDs().compactMap { deviceID in
            guard hasInputStreams(deviceID), let uid = stringProperty(kAudioDevicePropertyDeviceUID, for: deviceID) else {
                return nil
            }

            let name = stringProperty(kAudioObjectPropertyName, for: deviceID) ?? "Microphone \(deviceID)"
            return AudioInputDevice(
                id: uid,
                audioDeviceID: deviceID,
                name: name,
                isBuiltIn: transportType(for: deviceID) == kAudioDeviceTransportTypeBuiltIn
            )
        }
        .sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn {
                return lhs.isBuiltIn
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func defaultBuiltInDevice(from devices: [AudioInputDevice]) -> AudioInputDevice? {
        devices.first { $0.isBuiltIn } ?? devices.first
    }

    func resolveDevice(selectedUID: String, devices: [AudioInputDevice]) throws -> AudioInputDevice? {
        guard !selectedUID.isEmpty else {
            return defaultBuiltInDevice(from: devices)
        }

        guard let selectedDevice = devices.first(where: { $0.id == selectedUID }) else {
            throw AudioInputDeviceError.selectedDeviceUnavailable(selectedUID)
        }

        return selectedDevice
    }

    private func allAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        ) == noErr else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &deviceIDs
        ) == noErr else {
            return []
        }

        return deviceIDs
    }

    private func hasInputStreams(_ deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        return AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr && dataSize > 0
    }

    private func stringProperty(_ selector: AudioObjectPropertySelector, for deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize = UInt32(MemoryLayout<CFString?>.size)
        var value: CFString?
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            pointer.withMemoryRebound(to: Optional<CFString>.self, capacity: 1) { reboundPointer in
                AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, reboundPointer)
            }
        }

        guard status == noErr, let value else {
            return nil
        }

        return value as String
    }

    private func transportType(for deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &value) == noErr else {
            return 0
        }

        return value
    }
}
