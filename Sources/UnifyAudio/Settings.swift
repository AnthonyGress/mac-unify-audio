import Foundation
import ServiceManagement
import UnifyAudioCore

@MainActor
final class Settings {
    private let defaults = UserDefaults.standard

    init() {
        defaults.register(defaults: ["enabled": true, "stepPercent": StepSize.standard.rawValue])
    }

    var enabled: Bool {
        get { defaults.bool(forKey: "enabled") }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    var stepSize: StepSize {
        get { StepSize(rawValue: defaults.integer(forKey: "stepPercent")) ?? .standard }
        set { defaults.set(newValue.rawValue, forKey: "stepPercent") }
    }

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
