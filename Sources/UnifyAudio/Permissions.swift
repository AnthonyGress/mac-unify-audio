import AppKit
import ApplicationServices

/// The permission needed to take over the volume keys. macOS 27 calls it
/// "Device Control and Data Access"; earlier versions call it "Accessibility".
@MainActor
enum Permission {
    static var name: String {
        if #available(macOS 27, *) { "Device Control and Data Access" } else { "Accessibility" }
    }

    static var isGranted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt. macOS only does so when the app isn't listed yet.
    static func request() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 can't import safely.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    static func openSettings() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        NSWorkspace.shared.open(URL(string: url)!)
    }
}
