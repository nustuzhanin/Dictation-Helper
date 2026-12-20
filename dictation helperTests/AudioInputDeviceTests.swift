//
//  AudioInputDeviceTests.swift
//  dictation helperTests
//
//  Risk map R5: microphone selection must not crash or pick the wrong device.
//

import Foundation
import Testing
@testable import Dictation_Helper

@MainActor
@Suite("Audio input device resolution")
struct AudioInputDeviceTests {
    @Test("An empty UID resolves to the built-in microphone")
    func emptyUIDSelectsBuiltIn() throws {
        let manager = AudioInputDeviceManager()
        let usb = device(id: "usb", name: "USB Microphone", isBuiltIn: false)
        let builtIn = device(id: "built-in", name: "Mac Microphone", isBuiltIn: true)

        let resolved = try manager.resolveDevice(selectedUID: "", devices: [usb, builtIn])

        #expect(resolved?.id == "built-in")
    }

    @Test("A missing selected device throws a readable error")
    func unknownUIDThrows() {
        let manager = AudioInputDeviceManager()

        #expect(throws: AudioInputDeviceError.self) {
            _ = try manager.resolveDevice(selectedUID: "missing", devices: [])
        }
    }

    @Test("A known UID resolves to that exact device")
    func knownUIDResolves() throws {
        let manager = AudioInputDeviceManager()
        let usb = device(id: "usb", name: "USB Microphone", isBuiltIn: false)

        let resolved = try manager.resolveDevice(selectedUID: "usb", devices: [usb])

        #expect(resolved?.id == "usb")
    }

    private func device(id: String, name: String, isBuiltIn: Bool) -> AudioInputDevice {
        AudioInputDevice(
            id: id,
            audioDeviceID: 1,
            name: name,
            isBuiltIn: isBuiltIn
        )
    }
}
