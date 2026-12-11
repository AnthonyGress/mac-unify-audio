import CoreAudio
import EverywhereProtocol
import Foundation

/// Watches for matching output devices that could play together, and combines them
/// in a Multi-Output Device when asked. macOS keeps that device, like one made in
/// Audio MIDI Setup.
public final class OutputCombiner: @unchecked Sendable {
    public typealias Handler = @Sendable (OutputSuggestion?) -> Void

    private let queue = DispatchQueue(label: "org.zen-labs.UnifyAudio.combiner")
    private let onChange: Handler
    private var listener: OutputListener?
    private var checkScheduled = false

    /// Displays connect one by one, and macOS then picks an output.
    private static let settleTime = DispatchTimeInterval.seconds(3)

    /// `onChange` is called with the current suggestion after every check.
    public init(onChange: @escaping Handler) {
        self.onChange = onChange
    }

    public func start() {
        queue.async { [self] in
            listener = OutputListener(queue: queue) { [weak self] _ in self?.scheduleCheck() }
            onChange(Self.currentSuggestion())
        }
    }

    /// Makes the suggested device the output, creating it if needed.
    public func apply(_ suggestion: OutputSuggestion, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            // A second click must not create a second device.
            let current = Self.currentSuggestion()
            let done = current == nil || (current == suggestion && Self.use(suggestion))
            onChange(Self.currentSuggestion())
            completion(done)
        }
    }

    private func scheduleCheck() {
        guard !checkScheduled else { return }
        checkScheduled = true
        queue.asyncAfter(deadline: .now() + Self.settleTime) { [weak self] in
            guard let self else { return }
            checkScheduled = false
            onChange(Self.currentSuggestion())
        }
    }

    static func currentSuggestion() -> OutputSuggestion? {
        // Everywhere plays on several outputs already.
        guard AudioObject.defaultOutput?.uid != UAE_DEVICE_UID else { return nil }
        let devices = AudioObject.system.objects(kAudioHardwarePropertyDevices)
        var outputs: [OutputInfo] = []
        var seen: Set<AudioObjectID> = []
        for device in devices where !seen.contains(device.id) {
            guard let info = OutputInfo(device) else { continue }
            outputs.append(info)
            // One headset or audio interface can have several outputs.
            seen.formUnion(device.objects(kAudioDevicePropertyRelatedDevices).map(\.id))
        }
        return OutputSuggestion.find(
            outputs: outputs, multiOutputs: devices.compactMap(MultiOutputInfo.init),
            currentUID: AudioObject.defaultOutput?.uid)
    }

    private static func use(_ suggestion: OutputSuggestion) -> Bool {
        let devices = suggestion.deviceUIDs.compactMap(AudioObject.device(uid:))
        guard devices.count > 1 else { return false }
        let output: AudioObject
        if let uid = suggestion.existingUID {
            guard let existing = AudioObject.device(uid: uid) else { return false }
            output = existing
        } else {
            guard let created = create(suggestion) else { return false }
            output = created
        }
        matchLevels(of: devices.compactMap(VolumeDevice.init))
        return AudioObject.system.set(.global(kAudioHardwarePropertyDefaultOutputDevice), to: output.id)
    }

    private static func create(_ suggestion: OutputSuggestion) -> AudioObject? {
        let uids = suggestion.deviceUIDs
        let description: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "org.zen-labs.UnifyAudio.\(UUID().uuidString)",
            kAudioAggregateDeviceNameKey: suggestion.name,
            kAudioAggregateDeviceIsStackedKey: 1,
            kAudioAggregateDeviceMainSubDeviceKey: uids[0],
            // The others follow the main device's clock, so they stay in sync.
            kAudioAggregateDeviceSubDeviceListKey: uids.map {
                [kAudioSubDeviceUIDKey: $0, kAudioSubDeviceDriftCompensationKey: $0 == uids[0] ? 0 : 1] as [String: Any]
            },
        ]
        var id = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &id) == noErr else { return nil }
        return AudioObject(id: id)
    }

    /// Keeps a device that was left loud from blaring once it joins in. Uses the level
    /// of the device playing now, or else the lowest.
    private static func matchLevels(of devices: [VolumeDevice]) {
        let current = AudioObject.defaultOutput
        guard let reference = devices.first(where: { $0.object == current })
            ?? devices.min(by: { ($0.level ?? 1) < ($1.level ?? 1) }),
            let level = reference.level
        else { return }
        let state = VolumeState(level: level, muted: reference.muted)
        for device in devices where device.uid != reference.uid { device.apply(state) }
    }
}

extension OutputInfo {
    /// Returns nil unless this is a wired output with a volume the app can set.
    /// Wireless devices would play out of step.
    init?(_ object: AudioObject) {
        let wired = [
            kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt,
            kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort,
        ]
        guard let transport = object.get(.global(kAudioDevicePropertyTransportType), default: UInt32(0)),
            wired.contains(transport), !object.isAggregate,
            let device = VolumeDevice(object), let name = object.name,
            let model = object.string(kAudioDevicePropertyModelUID), !model.isEmpty
        else { return nil }
        self.init(
            uid: device.uid, name: name, model: model,
            manufacturer: object.string(kAudioObjectPropertyManufacturer) ?? "")
    }
}

extension MultiOutputInfo {
    /// Returns nil for anything but a Multi-Output Device. A plain aggregate device
    /// doesn't count, because it sends stereo sound to its first device only.
    init?(_ object: AudioObject) {
        guard object.isAggregate, let uid = object.uid,
            let composition = object.dictionary(kAudioAggregateDevicePropertyComposition),
            composition[kAudioAggregateDeviceIsStackedKey] as? Int == 1,
            let devices = composition[kAudioAggregateDeviceSubDeviceListKey] as? [[String: Any]]
        else { return nil }
        self.init(
            uid: uid, name: object.name ?? "Multi-Output Device",
            deviceUIDs: devices.compactMap { $0[kAudioSubDeviceUIDKey] as? String })
    }
}
