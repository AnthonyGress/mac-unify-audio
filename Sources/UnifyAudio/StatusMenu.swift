import AppKit
import UnifyAudioCore

/// The menu bar icon and its menu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let model: SettingsModel
    private let controller: VolumeController
    private let onGrantPermission: () -> Void
    private let onOpenSettings: () -> Void
    private var status: OutputStatus?

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let keysLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let permissionItem = NSMenuItem(title: "", action: #selector(grantPermission), keyEquivalent: "")
    private let sliderItem = NSMenuItem()
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let muteItem = NSMenuItem(title: "Mute", action: #selector(toggleMute), keyEquivalent: "")
    private let enabledItem = NSMenuItem(title: "Control Volume Keys", action: #selector(toggleEnabled), keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
    private let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
    private let updateBadge = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
    private var stepItems: [NSMenuItem] = []

    init(
        model: SettingsModel, controller: VolumeController,
        onGrantPermission: @escaping () -> Void, onOpenSettings: @escaping () -> Void
    ) {
        self.model = model
        self.controller = controller
        self.onGrantPermission = onGrantPermission
        self.onOpenSettings = onOpenSettings
        super.init()
        buildMenu()
        statusItem.menu = menu
        addUpdateBadge()
        updateIcon()
    }

    func update(_ status: OutputStatus) {
        self.status = status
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
        updateIcon()
    }

    /// Applies the settings and shows whether an update is waiting.
    func updateIcon() {
        let state = status.flatMap { $0.isControlling ? $0.state : nil }
        let image = model.menuBarIcon.image(for: state)
        image?.accessibilityDescription =
            state.map { "UnifyAudio, \($0.muted ? "muted" : "\($0.percent)%")" } ?? "UnifyAudio, inactive"
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = state == nil
        updateBadge.isHidden = model.availableVersion == nil
        updateItem.title = model.updateTitle
        // Setting this makes macOS lay out the menu bar again, so only do it when needed.
        if statusItem.isVisible != model.isMenuBarIconVisible { statusItem.isVisible = model.isMenuBarIconVisible }
    }

    func updateControls(permissionGranted: Bool, keysActive: Bool) {
        enabledItem.state = model.enabled ? .on : .off
        permissionItem.isHidden = permissionGranted || !model.enabled
        keysLine.isHidden = !model.enabled || !permissionGranted || keysActive
    }

    func menuWillOpen(_ menu: NSMenu) {
        for item in stepItems { item.state = item.tag == model.stepSize.rawValue ? .on : .off }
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

        for item in [permissionItem, muteItem, enabledItem, updateItem, settingsItem] {
            item.target = self
        }
        updateItem.isHidden = !model.canUpdate
        let quit = NSMenuItem(
            title: "Quit UnifyAudio", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        menu.items = [
            statusLine, keysLine, permissionItem, sliderItem, muteItem, .separator(),
            enabledItem, stepItem, .separator(), updateItem, settingsItem, quit,
        ]
    }

    @objc private func sliderMoved() { controller.setLevel(slider.floatValue) }
    @objc private func toggleMute() { controller.toggleMute() }

    @objc private func chooseStep(_ sender: NSMenuItem) {
        if let step = StepSize(rawValue: sender.tag) { model.setStepSize(step) }
    }

    @objc private func toggleEnabled() { model.setEnabled(!model.enabled) }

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

    @objc private func checkForUpdates() { model.checkForUpdates() }
    @objc private func openSettings() { onOpenSettings() }
    @objc private func grantPermission() { onGrantPermission() }
}
