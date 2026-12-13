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
    /// How the outputs follow the Mac's volume.
    var everywhereVolumeMode: VolumeMode { get set }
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
        /// The level of the output of this Mac while Everywhere is the output and it plays along. Its
        /// own level when the volumes are independent, the Mac's when synced. Nil otherwise.
        public var localLevel: Float?

        public init() {}

        /// The chosen local output, if it is connected.
        public var localOutput: LocalOutput? { localOutputs.first { $0.id == localOutputUID } }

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
    private var speakerVolumes: SpeakerVolumes
    /// Everywhere's own volume is the Mac's volume: macOS's keys, slider and mute key change it.
    private var master: (device: VolumeDevice, listeners: [PropertyListener])?
    /// The output of this Mac that plays along, as the devices whose volume is its own.
    /// It is set to its volume at the Mac's like a speaker. Without any, its renderer's is used.
    private var local: [VolumeDevice] = []
    /// An aggregate's sub-devices come and go while it stays, as a display does when it wakes.
    private var localListener: PropertyListener?
    private let nowPlaying = NowPlayingPublisher()
    private var volumeTimer: Timer?
    private var checkTimer: Timer?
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
        speakerVolumes = Self.speakerVolumes(for: store)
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
        for timer in [volumeTimer, checkTimer] { timer?.invalidate() }
        (volumeTimer, checkTimer) = (nil, nil)
        master = nil
        (local, localListener) = ([], nil)
        speakerVolumes = Self.speakerVolumes(for: store)
        nowPlaying.isActive = false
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
                self.volumesRestarted()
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

    /// Whether every output plays at the Mac's volume. Turning it on brings every output to the Mac's
    /// volume, or the Mac's volume down to the quietest, so nothing gets louder. Turning it off changes
    /// nothing that plays.
    public func setSyncVolumes(_ on: Bool) {
        guard on != (store.everywhereVolumeMode == .synced) else { return }
        // Setting the outputs to the Mac's volume would hide how loud the output of this Mac was.
        let localLevel = local.compactMap(\.level).min()
        store.everywhereVolumeMode = on ? .synced : .independent(localGap: 0)
        // The speakers may play something else by now, at levels chosen for that.
        guard status.isOutput, let masterVolume else { return speakerVolumes = Self.speakerVolumes(for: store) }
        let action = speakerVolumes.setSynced(on, master: masterVolume, at: .now)
        if on {
            perform(action)
            updateLocal(status.localOutput?.id, rejoin: true, level: localLevel)
        } else {
            masterChanged()
        }
    }

    /// Sets the output of this Mac to this level. With independent volumes that is its gap, with synced
    /// ones the Mac's volume.
    public func setLocalLevel(_ level: Float) {
        guard let masterVolume else { return }
        switch store.everywhereVolumeMode {
        case .independent:
            guard let mode = store.everywhereVolumeMode.settingLocal(level, at: masterVolume) else { return }
            store.everywhereVolumeMode = mode
            applyLocal(masterVolume)
        case .synced:
            master?.device.apply(VolumeState(level: level, muted: false))
            masterChanged()
        }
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
            volumesRestarted()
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
        let becameOutput = new.isOutput && !status.isOutput
        status = new
        nowPlaying.isActive = new.isOutput && !new.speakers.isEmpty
        // Sound sent to Everywhere would be lost.
        guard let player else { return restoreOutput() }
        observeMaster()
        updateLocal(new.localOutput?.id, rejoin: becameOutput)
        // Speakers that stayed chosen report nothing by themselves.
        if becameOutput { readVolumes(after: 0) }

        let localUID = new.localOutput?.id
        let route = EverywherePlayer.Route(
            hasSpeakers: !new.speakers.isEmpty, localUID: localUID,
            fallbackUID: localUID ?? Self.fallback(among: devices)?.uid)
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
        publishLocalLevel(masterVolume)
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
            MainActor.assumeIsolated { self?.readSpeakerVolumes() }
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// Takes in the speakers that joined, and a change made on one of them elsewhere: by
    /// Siri, on the speaker or in the Home app.
    private func readSpeakerVolumes() {
        guard let group else { return }
        // The speakers may play something else by now, at levels chosen for that.
        guard status.isOutput, let masterVolume else {
            speakerVolumes = Self.speakerVolumes(for: store)
            return
        }
        let levels = group.speakerVolumes.mapValues(\.floatValue)
        EverywherePlayer.log.debug("Speaker volumes: \(levels.sorted { $0.key < $1.key }, privacy: .public)")
        perform(speakerVolumes.read(levels, master: masterVolume, at: .now))
    }

    private static func speakerVolumes(for store: EverywhereStore) -> SpeakerVolumes {
        SpeakerVolumes(synced: store.everywhereVolumeMode == .synced)
    }

    /// Carries out what the speakers' volumes call for.
    private func perform(_ action: SpeakerVolumes.Action?) {
        guard let group else { return }
        let sorted = group.speakerVolumes.mapValues(\.floatValue).sorted { $0.key < $1.key }
        switch action {
        case .set(let set)?:
            EverywherePlayer.log.notice(
                "Speakers joined at \(sorted, privacy: .public), \(set.count) set to the Mac volume")
            for (speaker, level) in set { group.setVolume(level, ofSpeaker: speaker) }
        case .setMaster(let volume)?:
            EverywherePlayer.log.notice("""
                Speakers at \(sorted, privacy: .public), the Mac volume becomes \(volume.level, privacy: .public), \
                muted: \(volume.muted, privacy: .public)
                """)
            master?.device.apply(volume)
            applyMaster(volume)
        case nil: break
        }
        scheduleVolumeCheck()
    }

    /// What the speakers report in between must not put this off.
    private func scheduleVolumeCheck() {
        checkTimer?.invalidate()
        checkTimer = speakerVolumes.nextCheck.map { makeVolumeTimer(after: ($0 - .now) / .seconds(1)) }
    }

    private func observeMaster() {
        let object = AudioObject.device(uid: UAE_DEVICE_UID)
        guard object != master?.device.object else { return }
        master = object.flatMap(VolumeDevice.init).map { device in
            let addresses = device.volumeAddresses + [device.muteAddress].compactMap { $0 }
            return (device, addresses.map { address in
                PropertyListener(device.object, address, queue: .main) { [weak self] in
                    MainActor.assumeIsolated { self?.masterChanged() }
                }
            })
        }
        masterChanged()
    }

    private var masterVolume: VolumeState? {
        guard let device = master?.device, let level = device.level else { return nil }
        return VolumeState(level: level, muted: device.muted)
    }

    private func masterChanged() {
        if let masterVolume { applyMaster(masterVolume) }
    }

    /// An output of this Mac that starts to play along keeps its level with independent volumes. When
    /// synced, it is set to the Mac's volume, unless it is quieter: then the Mac's volume comes down to
    /// it. `rejoin` does this again for an output that was playing along already, and `level` is the
    /// one it had, if it was changed since.
    private func updateLocal(_ uid: String?, rejoin: Bool, level known: Float? = nil) {
        let output = uid.flatMap(AudioObject.device(uid:))
        let devices = output.map(VolumeDevice.devices(of:)) ?? []
        guard rejoin || devices.map(\.object) != local.map(\.object) else { return }
        local = devices
        localListener = nil
        if let output, output.isAggregate {
            localListener = PropertyListener(
                output, .global(kAudioAggregateDevicePropertyActiveSubDeviceList), queue: .main
            ) { [weak self] in
                MainActor.assumeIsolated { self?.update() }
            }
        }
        guard status.isOutput, let masterVolume, let level = known ?? devices.compactMap(\.level).min() else {
            return masterChanged()
        }
        switch store.everywhereVolumeMode.joiningLocal(at: level, master: masterVolume, afterRestart: settled > .now) {
        case .follow:
            masterChanged()
        case .keep(let mode):
            store.everywhereVolumeMode = mode
            masterChanged()
        case .lowerMaster(let lowered):
            EverywherePlayer.log.notice("""
                The output of this Mac is at \(level, privacy: .public), the Mac volume becomes \
                \(lowered.level, privacy: .public)
                """)
            master?.device.apply(lowered)
            applyMaster(lowered)
        }
    }

    /// Each speaker plays at its own volume, which acts at once: the AirPlay speakers and
    /// the output of this Mac. The driver leaves the sound as it is, because the sound
    /// plays 2 s later, and so would a volume applied to it.
    private func applyMaster(_ volume: VolumeState) {
        applyLocal(volume)
        guard status.isOutput, let group else { return }
        let levels = speakerVolumes.setMaster(volume, at: .now)
        if !levels.isEmpty {
            EverywherePlayer.log.notice("""
                The Mac volume is \(volume.level, privacy: .public), muted: \(volume.muted, privacy: .public), \
                \(levels.count) speakers follow
                """)
        }
        for (speaker, level) in levels { group.setVolume(level, ofSpeaker: speaker) }
        scheduleVolumeCheck()
    }

    /// Sets the output of this Mac to its volume at this Mac volume.
    private func applyLocal(_ master: VolumeState) {
        let volume = store.everywhereVolumeMode.localState(at: master)
        player?.setLocalVolume(local.isEmpty ? (volume.muted ? 0 : volume.level) : 1)
        if status.isOutput { for device in local { device.apply(volume) } }
        publishLocalLevel(master)
    }

    private func publishLocalLevel(_ master: VolumeState?) {
        if status.isOutput, status.localOutput != nil, let master {
            status.localLevel = store.everywhereVolumeMode.localState(at: master).level
        } else {
            status.localLevel = nil
        }
    }

    /// After Core Audio restarts, listeners added before are gone, even for a device with
    /// the same ID. Until macOS restores the Mac's volume, it may read full, so the
    /// speakers and the output of this Mac start over as if they had just joined.
    private func volumesRestarted() {
        master = nil
        (local, localListener) = ([], nil)
        speakerVolumes = Self.speakerVolumes(for: store)
        readVolumes(after: 0)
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
