import CoreAudio
import Foundation
import Synchronization

public struct OutputStatus: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        /// The app controls this many sub-devices.
        case controlling(devices: Int)
        /// The output has its own volume, so macOS handles the keys.
        case systemHandled
        /// The output has no volume that can be set anywhere.
        case unavailable
    }

    public var mode: Mode
    public var deviceName: String
    public var state: VolumeState

    public var isControlling: Bool {
        if case .controlling = mode { true } else { false }
    }
}

/// Keeps all sub-devices of the current aggregate output at one volume.
///
/// Mutable state is confined to `queue`; only `isControlling` is read elsewhere.
public final class VolumeController: @unchecked Sendable {
    public typealias Handler = @Sendable (_ status: OutputStatus, _ fromKeyPress: Bool) -> Void

    private let queue = DispatchQueue(label: "org.zen-labs.UnifyAudio.volume", qos: .userInteractive)
    private let controlling = Atomic<Bool>(false)
    private let fixedDeviceUID: String?
    private let onChange: Handler

    private var target: OutputTarget?
    private var status = OutputStatus(
        mode: .unavailable, deviceName: "No Output Device", state: VolumeState(level: 0, muted: false))
    private var outputListener: OutputListener?
    private var targetListeners: [PropertyListener] = []
    /// Devices that were being controlled when they were unplugged. When one
    /// returns, its aggregate goes back to the last state in `lastStates`.
    private var departed: Set<String> = []
    private var lastStates: [String: VolumeState] = [:]
    private var lastWrite = DispatchTime(uptimeNanoseconds: 0)
    private var syncScheduled = false

    /// Hardware rounds levels to its own dB steps, so a level read back within this
    /// distance of the requested one is not treated as a change made elsewhere.
    private static let readBackTolerance: Float = 0.01
    private static let settleTime = DispatchTimeInterval.milliseconds(300)

    /// - Parameter deviceUID: Controls this device instead of the default output.
    public init(deviceUID: String? = nil, onChange: @escaping Handler) {
        fixedDeviceUID = deviceUID
        self.onChange = onChange
    }

    /// Whether volume keys should be taken over right now. Safe to call from any thread.
    public var isControlling: Bool { controlling.load(ordering: .relaxed) }

    public func start() {
        queue.async { [self] in
            outputListener = OutputListener(queue: queue) { [weak self] in self?.resolveTarget(force: $0) }
            resolveTarget(force: true)
        }
    }

    public func press(_ key: VolumeKey, step: StepSize) {
        queue.async { [self] in
            guard status.isControlling else { return }
            write(status.state.applying(key, step: step))
            onChange(status, true)
        }
    }

    /// A press from another app (``VolumeCommands``): what the key does, done now. Returns the state after it,
    /// or nil when this output isn't controlled. `announce` reports it as a key press, so the app shows the level.
    public func pressNow(_ key: VolumeKey, step: StepSize, announce: Bool) -> VolumeState? {
        queue.sync { [self] in
            guard status.isControlling else { return nil }
            write(status.state.applying(key, step: step))
            onChange(status, announce)
            return status.state
        }
    }

    public func setLevel(_ level: Float) {
        queue.async { [self] in
            guard status.isControlling else { return }
            write(VolumeState(level: level, muted: false))
            onChange(status, false)
        }
    }

    /// Returns once all work requested so far has been done.
    public func waitUntilIdle() { queue.sync {} }

    // MARK: - On queue

    private func write(_ state: VolumeState) {
        status.state = state
        lastWrite = .now()
        target?.devices.forEach { $0.apply(state) }
    }

    private func resolveTarget(force: Bool = false) {
        rememberTarget()

        let object = fixedDeviceUID.map(AudioObject.device(uid:)) ?? AudioObject.defaultOutput
        let new = object.map(OutputTarget.init)
        let unchanged = new?.object == target?.object
            && new?.name == target?.name
            && new?.hasOwnVolume == target?.hasOwnVolume
            && new?.devices.map(\.object) == target?.devices.map(\.object)
        if unchanged && !force { return }

        target = new
        status.deviceName = new?.name ?? "No Output Device"
        if let new, new.isControllable {
            status.mode = .controlling(devices: new.devices.count)
        } else {
            status.mode = new?.hasOwnVolume == true ? .systemHandled : .unavailable
        }
        controlling.store(status.isControlling, ordering: .relaxed)
        observeTarget()

        if let new, new.isControllable {
            let returned = departed.intersection(new.devices.map(\.uid))
            departed.subtract(returned)
            if !returned.isEmpty, let state = lastStates[new.uid] {
                write(state)
                // macOS can restore a display's own saved level shortly after it connects.
                queue.asyncAfter(deadline: .now() + 1) { [weak self] in
                    guard let self, status.isControlling, status.state == state else { return }
                    write(state)
                }
            } else if let state = hardwareState(of: new.devices[0]) {
                status.state = state
            }
        }
        onChange(status, false)
    }

    private func rememberTarget() {
        guard let target, target.isControllable else { return }
        lastStates[target.uid] = status.state
        let present = Set(AudioObject.system.objects(kAudioHardwarePropertyDevices).compactMap(\.uid))
        for device in target.devices where !present.contains(device.uid) {
            departed.insert(device.uid)
        }
    }

    private func observeTarget() {
        targetListeners = []
        guard let target else { return }
        if target.object.isAggregate {
            targetListeners.append(
                PropertyListener(
                    target.object, .global(kAudioAggregateDevicePropertyActiveSubDeviceList), queue: queue
                ) { [weak self] in self?.resolveTarget() })
        }
        for device in target.devices {
            for address in device.volumeAddresses + [device.muteAddress].compactMap({ $0 }) {
                targetListeners.append(
                    PropertyListener(device.object, address, queue: queue) { [weak self] in self?.scheduleSync() })
            }
        }
    }

    /// Picks up changes made elsewhere, such as in Audio MIDI Setup. Waits until
    /// our own writes have settled so a late read-back can't undo a key press.
    private func scheduleSync() {
        guard !syncScheduled else { return }
        syncScheduled = true
        queue.asyncAfter(deadline: max(.now(), lastWrite + Self.settleTime)) { [weak self] in
            guard let self else { return }
            syncScheduled = false
            if .now() < lastWrite + Self.settleTime { return scheduleSync() }
            syncFromHardware()
        }
    }

    private func syncFromHardware() {
        guard let main = target?.devices.first, let hardware = hardwareState(of: main) else { return }
        let current = status.state
        let expectedSilent = current.muted || current.level == 0
        if main.muteAddress == nil {
            // Muting such a device means setting it to zero; keep the remembered level.
            if expectedSilent && hardware.level < Self.readBackTolerance { return }
        } else if hardware.muted != expectedSilent {
            status.state = hardware
            return onChange(status, false)
        }
        guard abs(hardware.level - current.level) > Self.readBackTolerance else { return }
        status.state = hardware
        onChange(status, false)
    }

    private func hardwareState(of device: VolumeDevice) -> VolumeState? {
        device.level.map { VolumeState(level: $0, muted: device.muted) }
    }
}
