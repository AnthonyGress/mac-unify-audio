import AirPlayRouting
import AppKit
import CoreAudio
import EverywhereProtocol
import UnifyAudioCore

/// What the controller remembers between launches.
@MainActor
public protocol EverywhereStore: AnyObject {
    /// The output to go back to when UnifyAudio quits.
    var everywherePreviousOutput: String? { get set }
    /// The output to play on besides the AirPlay speakers. Empty for none, and nil until
    /// Everywhere is first used.
    var everywhereLocalOutput: String? { get set }
}

/// An output of this Mac that can play along with the AirPlay speakers.
public struct LocalOutput: Identifiable, Equatable, Sendable {
    /// The device UID.
    public var id: String
    public var name: String
}

/// Plays through the AirPlay speakers and a local output for as long as Everywhere is
/// the Mac's sound output.
@MainActor
public final class EverywhereController {
    public struct Status: Equatable, Sendable {
        public enum Problem: Equatable, Sendable {
            /// This version of macOS doesn't allow groups of AirPlay speakers.
            case unsupported
            case notInstalled, outdated, notResponding, wrongKey
        }

        /// Whether Everywhere is the Mac's sound output.
        public var isOutput = false
        /// Whether macOS lists it, so that it can be chosen.
        public var isAvailable = false
        /// The chosen AirPlay speakers.
        public var speakers: [String] = []
        public var localOutputs: [LocalOutput] = []
        /// The UID of the chosen local output, which may not be connected now.
        public var localOutputUID: String?
        public var problem: Problem?

        public init() {}

        /// The chosen local output, if it is connected.
        var localOutput: LocalOutput? { localOutputs.first { $0.id == localOutputUID } }

        /// Everything that plays right now.
        public var playingOn: [String] {
            (localOutput.map { [$0.name] } ?? []) + speakers
        }
    }

    public private(set) var status = Status() {
        didSet { if status != oldValue { onChange?() } }
    }
    public var onChange: (() -> Void)?
    /// Called when Everywhere becomes the output without any AirPlay speakers.
    public var onNeedsSpeakers: (() -> Void)?

    private let store: EverywhereStore
    // Nil if this version of macOS doesn't support them.
    private let group: AirPlayGroup?
    private let player: EverywherePlayer?
    private var connection = DriverConnection.State.connecting
    private var outputListener: OutputListener?
    private var speakerObserver: (any NSObjectProtocol)?
    private var volumeObserver: (any NSObjectProtocol)?
    private var volumeFollower = VolumeFollower()
    private var volumeTimer: Timer?
    private var settleTimer: Timer?
    private var speakerLists: [AirPlaySpeakerList] = []
    private var isPlaying = false
    private var stopTimer: Timer?

    /// Until then, the Mac's output may not be what the user chose. When Core Audio
    /// restarts, macOS uses the built-in speakers until other devices are back.
    private var settled = Date.distantPast
    private static let settleTime: TimeInterval = 10

    /// A short switch to another output shouldn't make the speakers start over.
    private static let stopDelay: TimeInterval = 5

    /// A speaker reports many levels while its volume moves. Following starts once it rests.
    private static let volumeRestTime: TimeInterval = 0.3

    public init(store: EverywhereStore) {
        self.store = store
        group = AirPlayGroup.make()
        // The player can't refer to self yet.
        let relay = StateRelay()
        player = group.map { group in
            EverywherePlayer(group: group) { state in
                DispatchQueue.main.async { MainActor.assumeIsolated { relay.controller?.connectionChanged(state) } }
            }
        }
        relay.controller = self
    }

    // MARK: - For the app

    /// Whether this version of macOS allows groups of AirPlay speakers.
    public var isSupported: Bool { group != nil }

    /// Starts following the Mac's sound output.
    public func start() {
        guard outputListener == nil else { return }
        observeOutput()
        speakerObserver = NotificationCenter.default.addObserver(
            forName: AirPlayGroup.speakersDidChangeNotification, object: group, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.speakersChanged() }
        }
        volumeObserver = NotificationCenter.default.addObserver(
            forName: AirPlayGroup.speakerVolumesDidChangeNotification, object: group, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.readVolumes(after: Self.volumeRestTime) }
        }
        update()
    }

    /// Gives the sound back to another output and stops.
    public func stop() {
        restoreOutput()
        stopPlaying()
        outputListener = nil
        if let speakerObserver { NotificationCenter.default.removeObserver(speakerObserver) }
        speakerObserver = nil
        if let volumeObserver { NotificationCenter.default.removeObserver(volumeObserver) }
        volumeObserver = nil
        for timer in [volumeTimer, settleTimer] { timer?.invalidate() }
        (volumeTimer, settleTimer) = (nil, nil)
        status = Status()
    }

    /// Installs or updates the driver, which restarts Core Audio. Returns false if the
    /// user cancelled.
    public func install() throws -> Bool {
        stopPlaying()
        rememberOutput(among: Self.localDevices())
        defer { update() }
        guard try DriverInstaller.install() else { return false }
        settled = .now + Self.settleTime
        // Core Audio may not notice listeners that are added before it is back.
        let timer = Timer(timeInterval: 3, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.outputListener != nil else { return }
                self.observeOutput()
                self.update()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        return true
    }

    /// Stops and removes the driver. Returns false if the user cancelled.
    public func remove() throws -> Bool {
        let wasOutput = status.isOutput
        restoreOutput()
        var removed = false
        defer { if !removed && wasOutput { use() } }
        // It may have been deleted by hand.
        removed = try !DriverInstaller.isInstalled || DriverInstaller.remove()
        if removed { stop() }
        return removed
    }

    /// Makes Everywhere the Mac's sound output.
    public func use() {
        guard let device = AudioObject.device(uid: UAE_DEVICE_UID) else { return }
        AudioObject.system.set(.global(kAudioHardwarePropertyDefaultOutputDevice), to: device.id)
    }

    public func setLocalOutput(_ uid: String?) {
        store.everywhereLocalOutput = uid ?? ""
        update()
    }

    /// macOS's list of AirPlay speakers, to put in a menu or a window. Choosing one there
    /// makes Everywhere the Mac's sound output.
    public func makeSpeakerList() -> NSView? {
        guard let list = group.map({ AirPlaySpeakerList(group: $0) }) else { return nil }
        speakerLists.append(list)
        return list
    }

    /// Without UnifyAudio nothing plays what goes to Everywhere, so it must not stay the
    /// output once the app quits.
    public func restoreOutput() {
        guard AudioObject.defaultOutput?.uid == UAE_DEVICE_UID else { return }
        let outputs = Self.localDevices()
        let wanted = [store.everywherePreviousOutput, store.everywhereLocalOutput].lazy
            .compactMap { uid in outputs.first { $0.uid == uid } }.first
        guard let output = wanted ?? Self.fallback(among: outputs) else { return }
        AudioObject.system.set(.global(kAudioHardwarePropertyDefaultOutputDevice), to: output.id)
    }

    // MARK: - Following changes

    private func observeOutput() {
        outputListener = OutputListener(queue: .main) { [weak self] restarted in
            MainActor.assumeIsolated {
                self?.outputChanged(restarted: restarted)
            }
        }
    }

    private func outputChanged(restarted: Bool) {
        if restarted {
            settled = .now + Self.settleTime
            player?.restart()
        }
        update()
    }

    private func rememberOutput(among devices: [AudioObject]) {
        guard settled <= .now, let uid = AudioObject.defaultOutput?.uid, devices.contains(where: { $0.uid == uid })
        else { return }
        store.everywherePreviousOutput = uid
    }

    private func update() {
        let devices = Self.localDevices()
        let output = AudioObject.defaultOutput
        var new = status
        new.isOutput = output?.uid == UAE_DEVICE_UID
        new.isAvailable = AudioObject.device(uid: UAE_DEVICE_UID) != nil
        new.speakers = group?.speakerNames ?? []
        new.localOutputs = devices.compactMap { device in
            device.uid.flatMap { uid in device.name.map { LocalOutput(id: uid, name: $0) } }
        }
        rememberOutput(among: devices)
        // At first, keep playing where the sound is now.
        if store.everywhereLocalOutput == nil { store.everywhereLocalOutput = store.everywherePreviousOutput }
        new.localOutputUID = store.everywhereLocalOutput.flatMap { $0.isEmpty ? nil : $0 }
        new.problem = problem(isOutput: new.isOutput)
        status = new
        // Sound sent to Everywhere would be lost.
        guard let player else { return restoreOutput() }

        let local = new.localOutput?.id
        let route = EverywherePlayer.Route(
            hasSpeakers: !new.speakers.isEmpty, localUID: local, fallbackUID: local ?? Self.fallback(among: devices)?.uid)
        if new.isOutput {
            stopTimer?.invalidate()
            stopTimer = nil
            if isPlaying { player.setRoute(route) } else { startPlaying(on: route) }
        } else if isPlaying, stopTimer == nil {
            player.setRoute(route)
            let timer = Timer(timeInterval: Self.stopDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopPlaying() }
            }
            RunLoop.main.add(timer, forMode: .common)
            stopTimer = timer
        }
    }

    private func startPlaying(on route: EverywherePlayer.Route) {
        guard let player, let key = ReceiverKey.load() else {
            connection = .refused
            status.problem = problem(isOutput: true)
            return
        }
        isPlaying = true
        connection = .connecting
        player.start(key: key, route: route)
        if !route.hasSpeakers { onNeedsSpeakers?() }
    }

    private func stopPlaying() {
        stopTimer?.invalidate()
        stopTimer = nil
        guard isPlaying else { return }
        isPlaying = false
        player?.stop()
        connection = .connecting
    }

    private func speakersChanged() {
        player?.speakersReported()
        // macOS sends several notifications for each change.
        let old = status.speakers
        guard let speakers = group?.speakerNames, speakers != old else { return }
        update()
        // A new speaker's level has to be known before it changes.
        readVolumes(after: 0)
        EverywherePlayer.log.info(
            "\(speakers.count) speakers, was \(old.count), output: \(self.status.isOutput), chosen: \(self.isChoosing)")
        if speakers.isEmpty {
            // Another one may be about to take over.
            let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { if self?.status.speakers.isEmpty == true { self?.restoreOutput() } }
            }
            RunLoop.main.add(timer, forMode: .common)
        } else if isChoosing, !Set(speakers).isSubset(of: old), status.problem == nil {
            use()
        }
    }

    // MARK: - Speaker volume

    private func readVolumes(after delay: TimeInterval) {
        volumeTimer?.invalidate()
        volumeTimer = makeVolumeTimer(after: delay)
    }

    private func makeVolumeTimer(after delay: TimeInterval) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.followVolumes() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// When the volume of one speaker was changed, by Siri or on the speaker, moves the
    /// other speakers and the local output by the same amount.
    private func followVolumes() {
        guard let group else { return }
        // The speakers may play something else by now, at levels chosen for that.
        if !status.isOutput { volumeFollower = VolumeFollower() }
        let levels = group.speakerVolumes.mapValues(\.floatValue)
        EverywherePlayer.log.debug("Speaker volumes: \(levels.sorted { $0.key < $1.key }, privacy: .public)")
        guard let change = volumeFollower.read(levels, at: .now) else { return }
        EverywherePlayer.log.notice(
            "A speaker's volume moved by \(change.amount, privacy: .public), \(change.levels.count) follow")
        for (speaker, level) in change.levels { group.setVolume(level, ofSpeaker: speaker) }
        if let local = status.localOutput { OutputTarget.changeVolume(ofDevice: local.id, by: change.amount) }
        // What the speakers report in between must not put this off.
        settleTimer?.invalidate()
        settleTimer = makeVolumeTimer(after: VolumeFollower.settleTime / .seconds(1))
    }

    /// A speaker can also come back by itself, which shouldn't change the output.
    private var isChoosing: Bool { speakerLists.contains(where: \.isInUse) }

    private func connectionChanged(_ state: DriverConnection.State) {
        guard isPlaying else { return }
        connection = state
        status.problem = problem(isOutput: status.isOutput)
    }

    private func problem(isOutput: Bool) -> Status.Problem? {
        if !isSupported { return .unsupported }
        if !DriverInstaller.isInstalled { return .notInstalled }
        if DriverInstaller.isOutdated || connection == .incompatible { return .outdated }
        guard isOutput else { return nil }
        return switch connection {
        case .silent: .notResponding
        case .refused: .wrongKey
        default: nil
        }
    }

    // MARK: - Devices

    /// The outputs that can play along. Leaves out Everywhere, anything that contains
    /// it, which would send the sound in circles, and AirPlay, which is chosen separately.
    private static func localDevices() -> [AudioObject] {
        let devices = AudioObject.system.objects(kAudioHardwarePropertyDevices)
        func transport(_ device: AudioObject) -> UInt32 {
            device.get(.global(kAudioDevicePropertyTransportType), default: UInt32(0)) ?? 0
        }
        let excluded = devices.filter {
            $0.uid == UAE_DEVICE_UID
                || [kAudioDeviceTransportTypeAirPlay, kAudioDeviceTransportTypeVirtual].contains(transport($0))
        }
        let excludedUIDs = Set(excluded.compactMap(\.uid))
        return devices.filter { device in
            device.hasOutput && !excluded.contains(device) && excludedUIDs.isDisjoint(with: device.subDeviceUIDs)
                && device.get(.global(kAudioDevicePropertyIsHidden), default: UInt32(0)) != 1
        }
    }

    private static func fallback(among devices: [AudioObject]) -> AudioObject? {
        devices.first {
            $0.get(.global(kAudioDevicePropertyTransportType), default: UInt32(0)) == kAudioDeviceTransportTypeBuiltIn
        } ?? devices.first
    }
}

@MainActor
private final class StateRelay {
    weak var controller: EverywhereController?
}
