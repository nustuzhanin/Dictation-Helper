import Foundation

/// The public UI displays the marketing version supplied by Xcode.
nonisolated enum AppInfo {
    static var shortVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "—"
    }

    static var displayVersion: String { shortVersion }
}
