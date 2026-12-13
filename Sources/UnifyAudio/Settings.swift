import Foundation
import ServiceManagement
import UnifyAudioCore
import UnifyAudioEverywhere

@MainActor
final class Settings: EverywhereStore {
    private let defaults = UserDefaults.standard

    init() {
        defaults.register(defaults: [
            "enabled": true, "stepPercent": StepSize.standard.rawValue, "showMenuBarIcon": true,
        ])
    }

    var enabled: Bool {
        get { defaults.bool(forKey: "enabled") }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    var stepSize: StepSize {
        get { StepSize(rawValue: defaults.integer(forKey: "stepPercent")) ?? .standard }
        set { defaults.set(newValue.rawValue, forKey: "stepPercent") }
    }

    var menuBarIcon: MenuBarIcon {
        get { defaults.string(forKey: "menuBarIcon").flatMap(MenuBarIcon.init) ?? .unifyAudio }
        set { defaults.set(newValue.rawValue, forKey: "menuBarIcon") }
    }

    var showMenuBarIcon: Bool {
        get { defaults.bool(forKey: "showMenuBarIcon") }
        set { defaults.set(newValue, forKey: "showMenuBarIcon") }
    }

    /// Whether the user added the Everywhere output.
    var everywhereEnabled: Bool {
        get { defaults.bool(forKey: "everywhereEnabled") }
        set { defaults.set(newValue, forKey: "everywhereEnabled") }
    }

    var everywherePreviousOutput: String? {
        get { defaults.string(forKey: "everywherePreviousOutput") }
        set { defaults.set(newValue, forKey: "everywherePreviousOutput") }
    }

    var everywhereLocalOutput: String? {
        get { defaults.string(forKey: "everywhereLocalOutput") }
        set { defaults.set(newValue, forKey: "everywhereLocalOutput") }
    }

    /// Stored as whether to sync and the gap of the output of this Mac. Both are absent by default,
    /// which is independent volumes.
    var everywhereVolumeMode: VolumeMode {
        get {
            defaults.bool(forKey: "everywhereSyncVolumes")
                ? .synced : .independent(localGap: defaults.float(forKey: "everywhereLocalGap"))
        }
        set {
            switch newValue {
            case .synced:
                defaults.set(true, forKey: "everywhereSyncVolumes")
                defaults.removeObject(forKey: "everywhereLocalGap")
            case .independent(let gap):
                defaults.set(false, forKey: "everywhereSyncVolumes")
                defaults.set(gap, forKey: "everywhereLocalGap")
            }
        }
    }

    /// Whether the user has already been asked about combining these devices.
    func wasOffered(_ suggestion: OutputSuggestion) -> Bool { offeredOutputs.contains(suggestion.key) }

    func setOffered(_ suggestion: OutputSuggestion) {
        if !wasOffered(suggestion) { defaults.set(offeredOutputs + [suggestion.key], forKey: "offeredOutputs") }
    }

    private var offeredOutputs: [String] { defaults.stringArray(forKey: "offeredOutputs") ?? [] }

    /// Whether the welcome window has been completed.
    var welcomed: Bool {
        get { defaults.bool(forKey: "welcomed") }
        set { defaults.set(newValue, forKey: "welcomed") }
    }

    var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    func setLaunchAtLogin(_ on: Bool) throws {
        if on {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
