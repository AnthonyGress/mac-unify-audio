import AppKit
import UnifyAudioCore

/// The menu bar icon and its menu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let settings: Settings
    private let controller: VolumeController
    private let updater: Updater
    private let onEnabledChange: () -> Void
    private let onGrantPermission: () -> Void

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let keysLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let permissionItem = NSMenuItem(title: "", action: #selector(grantPermission), keyEquivalent: "")
    private let sliderItem = NSMenuItem()
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let muteItem = NSMenuItem(title: "Mute", action: #selector(toggleMute), keyEquivalent: "")
    private let enabledItem = NSMenuItem(title: "Control Volume Keys", action: #selector(toggleEnabled), keyEquivalent: "")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
    private let autoUpdateItem = NSMenuItem(
        title: "Check for Updates Automatically", action: #selector(toggleAutoUpdate), keyEquivalent: "")
    private let updateBadge = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
    private var stepItems: [NSMenuItem] = []

    init(
        settings: Settings, controller: VolumeController, updater: Updater,
        onEnabledChange: @escaping () -> Void, onGrantPermission: @escaping () -> Void
    ) {
        self.settings = settings
        self.controller = controller
        self.updater = updater
        self.onEnabledChange = onEnabledChange
        self.onGrantPermission = onGrantPermission
        super.init()
        buildMenu()
        statusItem.menu = menu
        addUpdateBadge()
        updater.onAvailableVersionChange = { [weak self] version in self?.showAvailableUpdate(version) }
    }

    func update(_ status: OutputStatus) {
        switch status.mode {
        case .controlling(let count):
            statusLine.title = "\(status.deviceName) (\(count) \(count == 1 ? "device" : "devices"))"
        case .systemHandled:
            statusLine.title = "\(status.deviceName): volume handled by macOS"
        case .unavailable:
            statusLine.title = "\(status.deviceName): no volume control"
        }
        let controlling = status.isControlling
        sliderItem.isHidden = !controlling
        muteItem.isHidden = !controlling
        muteItem.state = status.state.muted ? .on : .off
        // Don't move the knob while it is being dragged.
        if NSEvent.pressedMouseButtons & 1 == 0 { slider.floatValue = status.state.level }

        let symbol = controlling ? status.state.symbolName : "speaker.wave.2.fill"
        let description = controlling
            ? "UnifyAudio, \(status.state.muted ? "muted" : "\(status.state.percent)%")" : "UnifyAudio, inactive"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: description)
        statusItem.button?.appearsDisabled = !controlling
    }

    func updateControls(permissionGranted: Bool, keysActive: Bool) {
        enabledItem.state = settings.enabled ? .on : .off
        permissionItem.isHidden = permissionGranted || !settings.enabled
        keysLine.isHidden = !settings.enabled || !permissionGranted || keysActive
    }

    func menuWillOpen(_ menu: NSMenu) {
        loginItem.state = settings.launchAtLogin ? .on : .off
        autoUpdateItem.state = updater.checksAutomatically ? .on : .off
        for item in stepItems { item.state = item.tag == settings.stepSize.rawValue ? .on : .off }
    }

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        keysLine.isEnabled = false
        keysLine.title = "Volume keys could not be taken over"
        keysLine.isHidden = true
        permissionItem.title = "Allow in \(Permission.name)…"

        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.isContinuous = true
        slider.setAccessibilityLabel("Volume")
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 28))
        container.autoresizingMask = .width
        slider.frame = container.bounds.insetBy(dx: 14, dy: 4)
        slider.autoresizingMask = .width
        container.addSubview(slider)
        sliderItem.view = container

        let stepMenu = NSMenu()
        stepItems = StepSize.allCases.map { step in
            let item = NSMenuItem(title: step.label, action: #selector(chooseStep), keyEquivalent: "")
            item.target = self
            item.tag = step.rawValue
            stepMenu.addItem(item)
            return item
        }
        let stepItem = NSMenuItem(title: "Volume Key Step", action: nil, keyEquivalent: "")
        stepItem.submenu = stepMenu

        for item in [permissionItem, muteItem, enabledItem, loginItem, updateItem, autoUpdateItem] {
            item.target = self
        }
        updateItem.isHidden = !updater.isAvailable
        autoUpdateItem.isHidden = !updater.isAvailable
        let quit = NSMenuItem(
            title: "Quit UnifyAudio", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menu.items = [
            statusLine, keysLine, permissionItem, sliderItem, muteItem, .separator(),
            enabledItem, stepItem, loginItem, autoUpdateItem, .separator(), updateItem, quit,
        ]
    }

    @objc private func sliderMoved() { controller.setLevel(slider.floatValue) }
    @objc private func toggleMute() { controller.toggleMute() }

    @objc private func chooseStep(_ sender: NSMenuItem) {
        if let step = StepSize(rawValue: sender.tag) { settings.stepSize = step }
    }

    @objc private func toggleEnabled() {
        settings.enabled.toggle()
        onEnabledChange()
    }

    /// A small dot on the menu bar icon while an update is waiting.
    private func addUpdateBadge() {
        guard let button = statusItem.button else { return }
        updateBadge.wantsLayer = true
        updateBadge.layer?.backgroundColor = NSColor.systemBlue.cgColor
        updateBadge.layer?.cornerRadius = 3
        updateBadge.isHidden = true
        updateBadge.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(updateBadge)
        NSLayoutConstraint.activate([
            updateBadge.widthAnchor.constraint(equalToConstant: 6),
            updateBadge.heightAnchor.constraint(equalToConstant: 6),
            updateBadge.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -1),
            updateBadge.topAnchor.constraint(equalTo: button.topAnchor, constant: 3),
        ])
    }

    private func showAvailableUpdate(_ version: String?) {
        updateBadge.isHidden = version == nil
        updateItem.title = version.map { "Update to \($0)…" } ?? "Check for Updates…"
    }

    @objc private func checkForUpdates() { updater.checkForUpdates() }
    @objc private func toggleAutoUpdate() { updater.checksAutomatically.toggle() }
    @objc private func grantPermission() { onGrantPermission() }

    @objc private func toggleLogin() {
        do {
            try settings.setLaunchAtLogin(!settings.launchAtLogin)
        } catch {
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = "Couldn't change Launch at Login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }
}
