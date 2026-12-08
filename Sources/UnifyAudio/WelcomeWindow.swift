import AppKit
import SwiftUI
import UnifyAudioCore

/// The window shown after installing, and whenever the permission is missing.
@MainActor
final class WelcomeWindow: NSObject, NSWindowDelegate {
    private let settings: Settings
    private let model: SettingsModel
    private var window: NSWindow?

    init(settings: Settings, model: SettingsModel) {
        self.settings = settings
        self.model = model
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(
                rootView: WelcomeView(model: model) { [weak self] in self?.window?.close() }))
            window.title = "Welcome to UnifyAudio"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.centerAtFittingSize()
            self.window = window
        }
        model.refresh()
        bringToFront()
    }

    var isVisible: Bool { window?.isVisible == true }

    func update(permissionGranted: Bool) {
        guard model.permissionGranted != permissionGranted else { return }
        model.permissionGranted = permissionGranted
        // Come back from System Settings once the switch is on.
        if permissionGranted && window?.isVisible == true { bringToFront() }
    }

    func windowWillClose(_ notification: Notification) {
        if model.permissionGranted { settings.welcomed = true }
        // Closing the window also answers the question about the output.
        if let suggestion = model.outputSuggestion { settings.setOffered(suggestion) }
    }

    private func bringToFront() {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }
}

struct WelcomeView: View {
    var model: SettingsModel
    var close: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 88, height: 88)
                    .accessibilityHidden(true)
                Text("Welcome to UnifyAudio")
                    .font(.title.bold())
                Text("Your volume keys, working with aggregate and multi\u{2011}output devices.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            permission
            if let suggestion = model.outputSuggestion { output(suggestion) }

            VStack(alignment: .leading, spacing: 8) {
                // Passing the methods directly crashes the Swift 6.3 compiler.
                Toggle(
                    "Launch at login",
                    isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if let error = model.loginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                if model.canUpdate {
                    Toggle(
                        "Check for updates automatically",
                        isOn: Binding(get: { model.autoUpdate }, set: { model.setAutoUpdate($0) }))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: close) {
                Text(model.permissionGranted ? "Done" : "Not Now").frame(maxWidth: .infinity)
            }
            .controlSize(.large)
            .keyboardShortcut(model.permissionGranted ? .defaultAction : .cancelAction)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(EdgeInsets(top: 36, leading: 28, bottom: 24, trailing: 28))
        .frame(width: 420)
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: model.permissionGranted ? "checkmark.circle.fill" : "keyboard")
                    .font(.title2)
                    .foregroundStyle(model.permissionGranted ? AnyShapeStyle(.green) : AnyShapeStyle(.tint))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.permissionGranted ? "Volume keys are ready" : "Allow UnifyAudio to use the volume keys")
                        .font(.headline)
                    Text(explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if !model.permissionGranted {
                Button {
                    Permission.request()
                    Permission.openSettings()
                } label: {
                    Text("Open System Settings").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private func output(_ suggestion: OutputSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "hifispeaker.2.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(suggestion.title).font(.headline)
                    Text(suggestion.explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if model.outputFailed { OutputFailedText() }
            Button { model.useSuggestedOutput() } label: {
                Text(suggestion.actionTitle).frame(maxWidth: .infinity)
            }
            .controlSize(.large)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private var explanation: String {
        model.permissionGranted
            ? (model.showMenuBarIcon
                ? "Find UnifyAudio in the menu bar to change the volume and settings."
                : "The menu bar icon is hidden. Open UnifyAudio again to change its settings.")
            : "Turn on UnifyAudio under \(Permission.name). It only uses the volume and mute keys, "
                + "and never records audio."
    }
}
