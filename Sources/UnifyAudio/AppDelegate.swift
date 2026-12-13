import AppKit
import UnifyAudioCore
import UnifyAudioEverywhere

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings()
    private let osd = OSDPanel()
    private let feedback = FeedbackSound()
    private var controller: VolumeController!
    private var keyTap: MediaKeyTap!
    private var commands: CommandPort!
    private let updater = Updater()
    private var model: SettingsModel!
    private var menu: StatusMenu!
    private var welcome: WelcomeWindow!
    private var settingsWindow: SettingsWindow!
    private var combiner: OutputCombiner!
    private var everywhere: EverywhereController!
    private var isAsking = false
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = VolumeController { [weak self] status, fromKeyPress in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.statusChanged(status, fromKeyPress: fromKeyPress) }
            }
        }
        keyTap = MediaKeyTap(
            shouldHandle: { [controller] in controller!.isControlling },
            onPress: { [controller, settings] key in controller!.press(key, step: settings.stepSize) }
        )
        commands = CommandPort { [unowned self] request in
            MainActor.assumeIsolated { answer(request) }
        }
        commands.start(name: VolumeCommands.portName)
        everywhere = EverywhereController(store: settings)
        everywhere.onNeedsSpeakers = { [weak self] in self?.menu.openSpeakers() }
        model = SettingsModel(settings: settings, updater: updater, everywhere: everywhere)
        welcome = WelcomeWindow(settings: settings, model: model)
        settingsWindow = SettingsWindow(
            model: model, onGrantPermission: { [weak self] in self?.welcome.show() },
            onChooseSpeakers: { [weak self] in
                // The menu only lists the speakers while Everywhere is the output.
                self?.model.useEverywhere()
                self?.menu.openSpeakers()
            })
        menu = StatusMenu(
            model: model, controller: controller,
            onGrantPermission: { [weak self] in self?.welcome.show() },
            onOpenSettings: { [weak self] in self?.settingsWindow.show() },
            makeSpeakerList: { [everywhere] in everywhere!.makeSpeakerList() })
        model.onChange = { [weak self] in
            self?.menu.updateEverywhere()
            self?.menu.updateIcon()
            self?.updateKeyTap()
        }
        controller.start()
        updater.start()
        if settings.everywhereEnabled { everywhere.start() }

        updateKeyTap()
        if !settings.welcomed || (settings.enabled && !Permission.isGranted) { welcome.show() }

        combiner = OutputCombiner { [weak self] suggestion in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.outputSuggestionChanged(suggestion) }
            }
        }
        model.onUseOutput = { [weak self] in self?.useOutput($0) }
        combiner.start()

        // macOS sends no reliable notification when the permission changes or when
        // a tap stops after sleep, so check both regularly.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateKeyTap() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    func applicationWillTerminate(_ notification: Notification) {
        if settings.everywhereEnabled { everywhere.restoreOutput() }
    }

    /// Opening the app again while it runs. This is the way back to the settings when
    /// the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if settings.enabled && !Permission.isGranted { welcome.show() } else { settingsWindow.show() }
        return false
    }

    /// A volume press from another app, such as ZenTV for a remote macOS never sees: taken as a key press
    /// is, while the app is on and sets this output's volume. It needs no permission, unlike the keys.
    private func answer(_ request: Data) -> Data {
        VolumeCommands.reply(to: request) { [controller, settings] key, announce in
            settings.enabled ? controller!.pressNow(key, step: settings.stepSize, announce: announce) : nil
        }
    }

    private func statusChanged(_ status: OutputStatus, fromKeyPress: Bool) {
        menu.update(status)
        if fromKeyPress {
            osd.show(status)
            if !status.state.muted { feedback.play() }
        }
    }

    private func outputSuggestionChanged(_ suggestion: OutputSuggestion?) {
        model.outputSuggestion = suggestion
        // Ask once for each set of devices. If they already have a Multi-Output Device,
        // using another output, such as headphones, was the user's choice. The welcome
        // window asks by itself.
        guard let suggestion, suggestion.needsCreating, !settings.wasOffered(suggestion) else { return }
        // Wait a little, as macOS may still be setting up its devices after login. A
        // timer also keeps the main queue, and with it the OSD, going during the alert.
        let timer = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.askAboutOutput(suggestion) }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func askAboutOutput(_ suggestion: OutputSuggestion) {
        guard model.outputSuggestion == suggestion, !welcome.isVisible, !isAsking,
            !settings.wasOffered(suggestion)
        else { return }
        settings.setOffered(suggestion)
        isAsking = true
        let agreed = suggestion.ask()
        isAsking = false
        if agreed && model.outputSuggestion == suggestion { useOutput(suggestion) }
    }

    private func useOutput(_ suggestion: OutputSuggestion) {
        settings.setOffered(suggestion)
        combiner.apply(suggestion) { [weak self] succeeded in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.model.finishedUsingOutput(succeeded)
                    if !succeeded && self?.welcome.isVisible == false { self?.settingsWindow.show() }
                }
            }
        }
    }

    private func updateKeyTap() {
        let granted = Permission.isGranted
        if settings.enabled && granted {
            keyTap.start()
        } else {
            keyTap.stop()
        }
        welcome.update(permissionGranted: granted)
        menu.updateControls(permissionGranted: granted, keysActive: keyTap.isRunning)
    }
}
