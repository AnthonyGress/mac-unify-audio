import AppKit
import UnifyAudioCore
import UnifyAudioEverywhere

/// The menu bar icon and its menu.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let model: SettingsModel
    private let controller: VolumeController
    private let onGrantPermission: () -> Void
    private let onOpenSettings: () -> Void
    private let makeSpeakerList: () -> NSView?
    private var status: OutputStatus?
    private var isOpen = false
    private var isOpening = false
    private var needsPermission = false
    private var keysFailed = false

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let outputItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let outputMenu = NSMenu()
    private let keysLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let permissionItem = NSMenuItem(title: "", action: #selector(grantPermission), keyEquivalent: "")
    private let localSliderItem = NSMenuItem()
    private let localSlider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let sliderItem = NSMenuItem()
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let topSeparator = NSMenuItem.separator()
    private let everywhereItem = NSMenuItem(title: "", action: #selector(toggleEverywhere), keyEquivalent: "")
    private let everywhereCheckbox = NSButton(checkboxWithTitle: "AirPlay Everywhere", target: nil, action: nil)
    private lazy var everywhereRow = Self.row(icon: "airplay.audio", control: everywhereCheckbox, margin: 16)
    private let everywhereSeparator = NSMenuItem.separator()
    private let speakersItem = NSMenuItem()
    private let speakersSeparator = NSMenuItem.separator()
    private let stepItem = NSMenuItem(title: "Volume Steps", action: nil, keyEquivalent: "")
    private let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
    private let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
    private let quitItem = NSMenuItem(
        title: "Quit UnifyAudio", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    private let updateBadge = NSView(frame: NSRect(x: 0, y: 0, width: 6, height: 6))
    private var stepItems: [NSMenuItem] = []

    /// The width that the list of speakers needs: ListWidth - IconOffset in AirPlayRouting.m.
    private static let rowWidth: CGFloat = 300

    init(
        model: SettingsModel, controller: VolumeController,
        onGrantPermission: @escaping () -> Void, onOpenSettings: @escaping () -> Void,
        makeSpeakerList: @escaping () -> NSView?
    ) {
        self.model = model
        self.controller = controller
        self.onGrantPermission = onGrantPermission
        self.onOpenSettings = onOpenSettings
        self.makeSpeakerList = makeSpeakerList
        super.init()
        buildMenu()
        statusItem.menu = menu
        addUpdateBadge()
        updateIcon()
    }

    func update(_ status: OutputStatus) {
        self.status = status
        slider.isEnabled = status.isControlling
        // Don't move the knob while it is being dragged.
        if NSEvent.pressedMouseButtons & 1 == 0 { slider.floatValue = status.state.level }
        updateItems()
        updateIcon()
    }

    /// Opens the menu for choosing AirPlay speakers, unless it is open already.
    func openSpeakers() {
        guard !isOpen, !isOpening else { return }
        isOpening = true
        // The menu keeps this call waiting until it closes. From a timer, the main queue
        // still runs meanwhile, which the list of speakers needs.
        let timer = Timer(timeInterval: 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isOpening = false
                if self.statusItem.isVisible, let button = self.statusItem.button {
                    button.performClick(nil)
                } else {
                    self.menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .default)
    }

    /// Puts the items that apply now in the menu. The output is there with its volume. For
    /// Everywhere, whose volume macOS handles, the output of this Mac is there instead, if it
    /// plays along. Waits while the menu is open: choosing a speaker can change the output,
    /// and the list must not move away from under the pointer.
    ///
    /// Other items are left out instead of hidden. If an item above the list of speakers is
    /// hidden, macOS resizes the menu with the list but doesn't move the items, which cuts
    /// off the list and leaves an empty space at the bottom.
    private func updateItems() {
        guard !isOpen else { return }
        var items: [NSMenuItem] = []
        if let status, !model.everywhere.isOutput {
            items.append(outputItem)
            // As long as fits without making the menu wider than its rows.
            outputItem.title = status.deviceName.truncated(to: 192)
            outputItem.toolTip = switch status.mode {
            case .controlling(let count): "\(status.deviceName) (\(count) \(count == 1 ? "device" : "devices"))"
            case .systemHandled: "\(status.deviceName): volume handled by macOS"
            case .unavailable: "\(status.deviceName): no volume control"
            }
        } else if model.everywhere.isOutput, model.everywhere.localLevel != nil {
            items.append(localSliderItem)
        }
        if keysFailed { items.append(keysLine) }
        if needsPermission { items.append(permissionItem) }
        if status?.isControlling == true { items.append(sliderItem) }
        if !items.isEmpty { items.append(topSeparator) }
        if model.everywhereEnabled {
            items += [everywhereItem, everywhereSeparator, speakersItem, speakersSeparator]
        }
        items.append(stepItem)
        if model.canUpdate { items.append(updateItem) }
        items += [settingsItem, quitItem]
        guard menu.items != items else { return }
        // A wider item that has gone would otherwise leave them wide.
        for view in items.compactMap(\.view) {
            view.setFrameSize(NSSize(width: Self.rowWidth, height: view.frame.height))
        }
        menu.items = items
    }

    func updateEverywhere() {
        let everywhere = model.everywhere
        let isOn = model.everywhereEnabled
        if let level = everywhere.localLevel, let name = everywhere.localOutput?.name {
            // Don't move the knob while it is being dragged.
            if NSEvent.pressedMouseButtons & 1 == 0 { localSlider.floatValue = level }
            localSliderItem.view?.toolTip = "Volume of \(name)"
            localSlider.setAccessibilityLabel("Volume of \(name)")
        }
        if isOn && speakersItem.view == nil { speakersItem.view = makeSpeakerList() }
        everywhereCheckbox.state = everywhere.isOutput ? .on : .off
        everywhereCheckbox.isEnabled = everywhere.isAvailable
        everywhereItem.view = everywhere.problem == nil ? everywhereRow : nil
        everywhereItem.title = "\(everywhere.problem?.explanation ?? "")…"
        speakersItem.isHidden = !isOn || !everywhere.isOutput || everywhere.problem != nil
        speakersSeparator.isHidden = speakersItem.isHidden
        updateItems()
    }

    /// Applies the settings and shows whether an update is waiting.
    func updateIcon() {
        let state = status.flatMap { $0.isControlling ? $0.state : nil }
        let image = model.menuBarIcon.image(for: state)
        image?.accessibilityDescription =
            state.map { "UnifyAudio, \($0.muted ? "muted" : "\($0.percent)%")" }
            ?? (model.everywhere.isOutput ? "UnifyAudio, playing everywhere" : "UnifyAudio, inactive")
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = state == nil && !model.everywhere.isOutput
        updateBadge.isHidden = model.availableVersion == nil
        updateItem.title = model.updateTitle
        // Setting this makes macOS lay out the menu bar again, so only do it when needed.
        if statusItem.isVisible != model.isMenuBarIconVisible { statusItem.isVisible = model.isMenuBarIconVisible }
    }

    func updateControls(permissionGranted: Bool, keysActive: Bool) {
        needsPermission = model.enabled && !permissionGranted
        keysFailed = model.enabled && permissionGranted && !keysActive
        updateItems()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === outputMenu else { return }
        menu.items = SoundOutput.all().map { output in
            let item = NSMenuItem(title: output.name, action: #selector(chooseOutput), keyEquivalent: "")
            item.target = self
            item.representedObject = output
            item.state = output.isCurrent ? .on : .off
            return item
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = true
        for item in stepItems { item.state = item.tag == model.stepSize.rawValue ? .on : .off }
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        isOpen = false
        updateEverywhere()
    }

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false
        // Checkmarks would come before the icons.
        menu.showsStateColumn = false
        outputMenu.delegate = self
        outputItem.submenu = outputMenu
        keysLine.isEnabled = false
        keysLine.title = "Volume keys could not be taken over"
        permissionItem.title = "Allow in \(Permission.name)…"

        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.isContinuous = true
        slider.setAccessibilityLabel("Volume")
        // Only the checkboxes get the accent color, see MenuRow.
        slider.trackFillColor = .tertiarySystemFill
        sliderItem.view = Self.row(icon: "speaker.wave.2.fill", control: slider, margin: 14)
        // Follows a wider menu. The checkbox doesn't, as those of the speakers can't.
        slider.autoresizingMask = .width

        localSlider.target = self
        localSlider.action = #selector(localSliderMoved)
        localSlider.isContinuous = true
        localSlider.trackFillColor = .tertiarySystemFill
        localSliderItem.view = Self.row(icon: "desktopcomputer", control: localSlider, margin: 14)
        localSlider.autoresizingMask = .width

        everywhereCheckbox.target = self
        everywhereCheckbox.action = #selector(toggleEverywhere)
        everywhereCheckbox.font = .menuFont(ofSize: 0)
        // Puts the box on the right, in line with those of the speakers below it.
        everywhereCheckbox.imagePosition = .imageTrailing

        let stepMenu = NSMenu()
        stepItems = StepSize.allCases.map { step in
            let item = NSMenuItem(title: step.label, action: #selector(chooseStep), keyEquivalent: "")
            item.target = self
            item.tag = step.rawValue
            stepMenu.addItem(item)
            return item
        }
        stepItem.submenu = stepMenu

        for item in [permissionItem, everywhereItem, updateItem, settingsItem] {
            item.target = self
        }
        for (item, icon) in [
            outputItem: "hifispeaker.fill", keysLine: "exclamationmark.triangle.fill",
            permissionItem: "lock.open.fill", everywhereItem: "exclamationmark.triangle.fill",
            stepItem: "dial.high.fill", updateItem: "arrow.triangle.2.circlepath",
            settingsItem: "gearshape.fill", quitItem: "power",
        ] { item.setIcon(icon) }
        updateEverywhere()
    }

    /// A menu item's view with a control, in line with the icons and titles of other items.
    private static func row(icon: String, control: NSControl, margin: CGFloat) -> NSView {
        let row = MenuRow(frame: NSRect(x: 0, y: 0, width: rowWidth, height: 28))
        row.autoresizingMask = .width
        let image = NSImageView(image: .symbol(icon) ?? NSImage())
        image.frame = NSRect(x: 12, y: 2, width: 28, height: 24)
        control.frame = NSRect(x: 54, y: 4, width: rowWidth - 54 - margin, height: 20)
        row.addSubview(image)
        row.addSubview(control)
        return row
    }

    @objc private func sliderMoved() { controller.setLevel(slider.floatValue) }
    @objc private func localSliderMoved() {
        model.setLocalLevel(localSlider.floatValue)
        // Once let go, the knob shows where the output is. At a Mac volume of 0 that stays 0.
        if NSEvent.pressedMouseButtons & 1 == 0, let level = model.everywhere.localLevel {
            localSlider.floatValue = level
        }
    }
    @objc private func chooseOutput(_ sender: NSMenuItem) { (sender.representedObject as? SoundOutput)?.use() }

    @objc private func chooseStep(_ sender: NSMenuItem) {
        if let step = StepSize(rawValue: sender.tag) { model.setStepSize(step) }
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

    @objc private func checkForUpdates() { model.checkForUpdates() }
    /// The settings have the button that fixes a problem.
    @objc private func toggleEverywhere() {
        if model.everywhere.problem == nil { model.toggleEverywhere() } else { onOpenSettings() }
    }

    @objc private func openSettings() { onOpenSettings() }
    @objc private func grantPermission() { onGrantPermission() }
}

/// Gives the menu's window the look of an active one, as checked checkboxes are gray in others.
/// The list of speakers passes this on to its own checkboxes. The window doesn't get the keyboard.
private final class MenuRow: NSView {
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let window, window != newWindow, window.isKeyWindow { window.resignKey() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window, !window.isKeyWindow { window.becomeKey() }
    }
}

extension String {
    /// Shortens it to this width in a menu.
    fileprivate func truncated(to width: CGFloat) -> String {
        func fits(_ text: String) -> Bool {
            (text as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width <= width
        }
        if fits(self) { return self }
        var text = self
        while !text.isEmpty && !fits(text + "…") { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces) + "…"
    }
}

extension NSImage {
    /// A symbol as large as those in the list of speakers.
    fileprivate static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
    }

    /// The symbol as the icon of a menu item. Menus make symbols smaller, but not other images.
    /// All icons have the same size, which puts the titles in line with the names of the speakers.
    fileprivate static func menuIcon(_ name: String) -> NSImage? {
        guard let symbol = symbol(name) else { return nil }
        let icon = NSImage(size: NSSize(width: 32, height: 22), flipped: false) { bounds in
            let size = symbol.size
            let origin = NSPoint(x: 11 - size.width / 2, y: bounds.midY - size.height / 2)
            symbol.draw(in: NSRect(origin: origin, size: size))
            return true
        }
        icon.isTemplate = true
        return icon
    }
}

extension NSMenuItem {
    fileprivate func setIcon(_ name: String) {
        image = .menuIcon(name)
        // macOS 27 hides most icons in menus unless they ask to be visible (1). Looked up at
        // runtime, as the app can also be built with an older SDK.
        if responds(to: Selector(("setPreferredImageVisibility:"))) { setValue(1, forKey: "preferredImageVisibility") }
    }
}
