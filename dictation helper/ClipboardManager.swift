//
//  ClipboardManager.swift
//  dictation helper
//

import AppKit
import Foundation

final class ClipboardManager {
    private var capturedItems: [NSPasteboardItem] = []
    private var hasCapturedItems = false

    func captureCurrent() {
        let pasteboard = NSPasteboard.general
        hasCapturedItems = true
        capturedItems = pasteboard.pasteboardItems?.compactMap { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        } ?? []
    }

    @discardableResult
    func setText(_ text: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    func restoreCaptured() {
        guard hasCapturedItems else {
            return
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if !capturedItems.isEmpty {
            pasteboard.writeObjects(capturedItems)
        }
        capturedItems = []
        hasCapturedItems = false
    }
}
