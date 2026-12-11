import AppKit
import SwiftUI
import UnifyAudioCore

/// Opened from the menu, or by opening the app again while it runs. The second way
/// is the only one while the menu bar icon is hidden, so everything needed is here.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private let onGrantPermission: () -> Void
    private let onChooseSpeakers: () -> Void
    private var window: NSWindow?

    init(model: SettingsModel, onGrantPermission: @escaping () -> Void, onChooseSpeakers: @escaping () -> Void) {
        self.model = model
        self.onGrantPermission = onGrantPermission
        self.onChooseSpeakers = onChooseSpeakers
    }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(
                rootView: SettingsView(
                    model: model, grantPermission: onGrantPermission, chooseSpeakers: onChooseSpeakers)))
            window.title = "UnifyAudio Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.centerAtFittingSize()
            self.window = window
        }
        model.refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// Turning on Everywhere adds rows at the bottom. Keep them on the screen.
    func windowDidResize(_ notification: Notification) {
        guard let window, let bottom = window.screen?.visibleFrame.minY, window.frame.minY < bottom else { return }
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: bottom))
    }
}

/// Makes a form as tall as its content, up to the height of the screen. It scrolls
/// beyond that.
private struct FittingHeight: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews[0].sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        // Leaves room for the title bar.
        let limit = MainActor.assumeIsolated { NSScreen.main?.visibleFrame.height ?? .infinity } - 40
        return CGSize(width: ideal.width, height: min(ideal.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension NSWindow {
    /// A window with SwiftUI content only gets its size once it is shown, which is too
    /// late for centering it.
    func centerAtFittingSize() {
        if let size = contentViewController?.view.fittingSize { setContentSize(size) }
        center()
    }
}

struct SettingsView: View {
    var model: SettingsModel
    var grantPermission: () -> Void
    var chooseSpeakers: () -> Void

    // Passing the model's methods directly as setters crashes the Swift 6.3 compiler.
    var body: some View {
        FittingHeight { form }
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 440)
    }

    private var form: some View {
        Form {
            Section {
                LabeledContent("Control volume keys") {
                    Toggle(
                        "Control volume keys",
                        isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) }))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                }
                if model.enabled && !model.permissionGranted {
                    LabeledContent("UnifyAudio isn't allowed to use the keys yet") {
                        Button("Allow…", action: grantPermission)
                    }
                }
                Picker(
                    "Volume steps",
                    selection: Binding(get: { model.stepSize }, set: { model.setStepSize($0) })
                ) {
                    ForEach(StepSize.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle(
                    "Launch at login",
                    isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if let error = model.loginError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            if let suggestion = model.outputSuggestion {
                Section("Output") {
                    LabeledContent {
                        Button(suggestion.actionTitle) { model.useSuggestedOutput() }
                    } label: {
                        Text(suggestion.title)
                        Text(suggestion.explanation)
                    }
                    if model.outputFailed { OutputFailedText() }
                }
            }

            EverywhereSection(model: model, chooseSpeakers: chooseSpeakers)

            Section("Menu Bar") {
                Toggle(isOn: Binding(get: { model.showMenuBarIcon }, set: { model.setShowMenuBarIcon($0) })) {
                    Text("Show icon in menu bar")
                    Text("While it's hidden, open UnifyAudio again to get back to these settings. "
                        + "The icon returns while an update is waiting.")
                }
                Picker(
                    "Icon",
                    selection: Binding(get: { model.menuBarIcon }, set: { model.setMenuBarIcon($0) })
                ) {
                    ForEach(MenuBarIcon.allCases, id: \.self) { icon in
                        Label {
                            Text(icon.label)
                        } icon: {
                            if let image = icon.image(for: nil) { Image(nsImage: image) }
                        }
                        .labelStyle(.titleAndIcon)
                        .tag(icon)
                    }
                }
                .disabled(!model.showMenuBarIcon)
            }

            Section("Updates") {
                Toggle(isOn: Binding(get: { model.autoUpdate }, set: { model.setAutoUpdate($0) })) {
                    Text("Check for updates automatically")
                    if !model.canUpdate {
                        Text("Not available in builds from source. Install the released app to get updates.")
                    }
                }
                LabeledContent("Version \(Self.version)") {
                    Button(model.updateTitle) { model.checkForUpdates() }
                }
            }
            .disabled(!model.canUpdate)

            Section {
                Button("Quit UnifyAudio") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .scrollBounceBehavior(.basedOnSize)
    }

    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
}
