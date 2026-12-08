import AppKit
import UnifyAudioCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = Settings()
    private let osd = OSDPanel()
    private let feedback = FeedbackSound()
    private var controller: VolumeController!
    private var keyTap: MediaKeyTap!
    private let updater = Updater()
    private var menu: StatusMenu!
    private var welcome: WelcomeWindow!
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
        welcome = WelcomeWindow(settings: settings, updater: updater)
        menu = StatusMenu(
            settings: settings, controller: controller, updater: updater,
            onEnabledChange: { [weak self] in self?.updateKeyTap() },
            onGrantPermission: { [weak self] in self?.welcome.show() })
        controller.start()
        updater.start()

        updateKeyTap()
        if !settings.welcomed || (settings.enabled && !Permission.isGranted) { welcome.show() }

        // macOS sends no reliable notification when the permission changes or when
        // a tap stops after sleep, so check both regularly.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateKeyTap() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    private func statusChanged(_ status: OutputStatus, fromKeyPress: Bool) {
        menu.update(status)
        if fromKeyPress {
            osd.show(status)
            if !status.state.muted { feedback.play() }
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
