import AppKit
import UnifyAudioCore

/// Takes over the volume and mute keys while `shouldHandle` returns true.
///
/// The tap sits at the HID level, ahead of the session-level taps that apps such
/// as Lunar install, so it gets the keys first. Swallowing a key also keeps the
/// system's volume display from appearing.
@MainActor
final class MediaKeyTap {
    private static let systemDefined = CGEventType(rawValue: 14)!  // NX_SYSDEFINED
    private static let mediaKeySubtype: Int16 = 8  // NX_SUBTYPE_AUX_CONTROL_BUTTONS
    private static let keys: [Int: VolumeKey] = [0: .up, 1: .down, 7: .mute]  // NX_KEYTYPE_*

    private let shouldHandle: () -> Bool
    private let onPress: (VolumeKey) -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// For each key being held, whether its press was taken over. Repeats and the
    /// release follow the press, so macOS never sees half a key press.
    private var held: [VolumeKey: Bool] = [:]

    init(shouldHandle: @escaping () -> Bool, onPress: @escaping (VolumeKey) -> Void) {
        self.shouldHandle = shouldHandle
        self.onPress = onPress
    }

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    /// Creates the tap, or re-enables it if macOS turned it off.
    func start() {
        if let tap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        // The delegate keeps this object alive for the life of the app.
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: 1 << Self.systemDefined.rawValue,
            callback: { _, type, event, context in
                // The run loop source is on the main run loop.
                nonisolated(unsafe) let event = event
                let tap = Unmanaged<MediaKeyTap>.fromOpaque(context!).takeUnretainedValue()
                let swallow = MainActor.assumeIsolated { tap.handle(type, event) }
                return swallow ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: context
        ) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.tap = tap
        self.source = source
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(tap)
        self.tap = nil
        source = nil
        held = [:]
    }

    /// Returns true to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            held = [:]
            if Permission.isGranted { start() } else { stop() }
            return false
        }
        guard type == Self.systemDefined,
              let nsEvent = NSEvent(cgEvent: event),
              nsEvent.subtype.rawValue == Self.mediaKeySubtype,
              let key = Self.keys[(nsEvent.data1 & 0xFFFF_0000) >> 16]
        else { return false }

        let isDown = (nsEvent.data1 & 0xFF00) >> 8 == 0x0A
        let isRepeat = nsEvent.data1 & 0x1 != 0

        guard isDown else { return held.removeValue(forKey: key) ?? false }

        let take = isRepeat ? held[key] ?? wantsKey(event) : wantsKey(event)
        held[key] = take
        if take && !(isRepeat && key == .mute) { onPress(key) }
        return take
    }

    private func wantsKey(_ event: CGEvent) -> Bool {
        // Media key events can lack modifier flags, so ask for the current ones too.
        let flags = event.flags.union(CGEventSource.flagsState(.hidSystemState))
            .intersection([.maskAlternate, .maskShift, .maskCommand, .maskControl])
        // Option plus a volume key opens Sound settings; leave that to macOS.
        return flags != .maskAlternate && shouldHandle()
    }
}
