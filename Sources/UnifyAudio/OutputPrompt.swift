import AppKit
import SwiftUI
import UnifyAudioCore

/// How the offer to combine devices reads in the windows and the alert.
extension OutputSuggestion {
    var title: String {
        deviceUIDs.count == 2 ? "Play through both \(deviceName)?" : "Play through all \(deviceUIDs.count) \(deviceName)?"
    }

    var explanation: String {
        needsCreating
            ? "UnifyAudio can create a Multi\u{2011}Output Device named \u{201C}\(name)\u{201D} and make it your sound "
                + "output. You can remove it in Audio MIDI Setup."
            : "Your Multi\u{2011}Output Device \u{201C}\(name)\u{201D} isn\u{2019}t the sound output right now."
    }

    var actionTitle: String { needsCreating ? "Create and Use" : "Use It" }

    /// Asks in an alert. Returns whether the user agreed.
    @MainActor
    func ask() -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = explanation
        alert.addButton(withTitle: actionTitle)
        alert.addButton(withTitle: "Not Now")
        // macOS may not let a menu bar app come to the front by itself.
        alert.window.level = .floating
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}

struct OutputFailedText: View {
    var body: some View {
        Text("That didn\u{2019}t work. Check that the devices are connected and try again.")
            .font(.caption)
            .foregroundStyle(.red)
    }
}
