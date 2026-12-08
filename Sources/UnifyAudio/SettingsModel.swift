import Foundation
import UnifyAudioCore

/// The settings as the menu and the windows show and change them.
@MainActor @Observable
final class SettingsModel {
    var permissionGranted = Permission.isGranted
    /// The version of an update that is waiting for the user.
    private(set) var availableVersion: String?
    /// Matching devices that could play together but don't.
    var outputSuggestion: OutputSuggestion?
    private(set) var outputFailed = false
    private(set) var loginError: String?
    private(set) var enabled = true
    private(set) var stepSize = StepSize.standard
    private(set) var menuBarIcon = MenuBarIcon.unifyAudio
    private(set) var showMenuBarIcon = true
    private(set) var launchAtLogin = false
    private(set) var autoUpdate = false

    /// Called after a setting or the available update changes.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onUseOutput: ((OutputSuggestion) -> Void)?
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let updater: Updater

    init(settings: Settings, updater: Updater) {
        self.settings = settings
        self.updater = updater
        refresh()
        updater.onAvailableVersionChange = { [weak self] version in
            self?.availableVersion = version
            self?.onChange?()
        }
    }

    var canUpdate: Bool { updater.isAvailable }
    var updateTitle: String { availableVersion.map { "Update to \($0)…" } ?? "Check for Updates…" }

    /// A hidden icon comes back while an update is waiting, because its dot is the
    /// only sign of the update.
    var isMenuBarIconVisible: Bool { showMenuBarIcon || availableVersion != nil }

    /// Reads everything again, as macOS and Sparkle can change some of it.
    func refresh() {
        permissionGranted = Permission.isGranted
        enabled = settings.enabled
        stepSize = settings.stepSize
        menuBarIcon = settings.menuBarIcon
        showMenuBarIcon = settings.showMenuBarIcon
        launchAtLogin = settings.launchAtLogin
        autoUpdate = updater.checksAutomatically
    }

    func setEnabled(_ on: Bool) { change { settings.enabled = on } }
    func setStepSize(_ step: StepSize) { change { settings.stepSize = step } }
    func setMenuBarIcon(_ icon: MenuBarIcon) { change { settings.menuBarIcon = icon } }
    func setShowMenuBarIcon(_ on: Bool) { change { settings.showMenuBarIcon = on } }
    func setAutoUpdate(_ on: Bool) { change { updater.checksAutomatically = on } }
    func checkForUpdates() { updater.checkForUpdates() }

    func useSuggestedOutput() {
        outputFailed = false
        if let outputSuggestion { onUseOutput?(outputSuggestion) }
    }

    func finishedUsingOutput(_ succeeded: Bool) { outputFailed = !succeeded }

    func setLaunchAtLogin(_ on: Bool) {
        change {
            do {
                try settings.setLaunchAtLogin(on)
                loginError = nil
            } catch {
                loginError = error.localizedDescription
            }
        }
    }

    private func change(_ body: () -> Void) {
        body()
        refresh()
        onChange?()
    }
}
