import AirPlayRouting
import AVFoundation
import EverywhereProtocol
import os

/// Plays what the driver sends on the AirPlay speakers and on an output of this Mac, in
/// sync. Both renderers share a synchronizer, which makes up for the delay of each.
///
/// Every sound plays `delay` after the Mac played it into the driver. Runs on its own
/// queue, so that menus, alerts and the password prompt can't interrupt the sound.
final class EverywherePlayer: @unchecked Sendable {
    struct Route: Equatable, Sendable {
        /// Whether any AirPlay speakers are chosen. Without any, a renderer for them
        /// would play on this Mac instead.
        var hasSpeakers = false
        /// The output of this Mac to play on as well.
        var localUID: String?
        /// Where the sound for the AirPlay speakers may go in the moment between losing
        /// them and this route being updated. Left to itself, the renderer picks the
        /// Mac's output. That is Everywhere, so the sound would come back around.
        var fallbackUID: String?

        var isSilent: Bool { !hasSpeakers && localUID == nil }
    }

    static let log = Logger(subsystem: "org.zen-labs.UnifyAudio", category: "Everywhere")

    private static let pumpInterval = DispatchTimeInterval.milliseconds(50)
    /// Packets come a little before their time. This allows for some that don't (20 ms).
    private static let margin = Timeline.rate / 50
    /// How long to keep the speakers going after the Mac falls silent. Starting them
    /// again takes a moment.
    private static let idleTime = 30 * Timeline.rate
    /// How much silence counts as a pause, if the speakers reported something when it
    /// began. A HomePod that pauses the music, by Siri or a tap, stops playing by itself
    /// and keeps taking sound. It only plays again when its sound starts over.
    private static let pauseTime = Timeline.rate

    private let queue = DispatchQueue(label: "org.zen-labs.UnifyAudio.everywhere", qos: .userInteractive)
    private let group: AirPlayGroup
    private let onStateChange: @Sendable (DriverConnection.State) -> Void

    // On queue.
    private var connection: DriverConnection?
    private var route = Route()
    private var localVolume: Float = 1
    private var timeline = Timeline()
    private var playback: Playback?
    private var pumpTimer: DispatchSourceTimer?
    private var lastAudio: Timeline.Frame = 0
    /// When the driver last sent something other than silence.
    private var lastSound: Timeline.Frame = 0
    private var lastReport: Timeline.Frame = 0

    init(group: AirPlayGroup, onStateChange: @escaping @Sendable (DriverConnection.State) -> Void) {
        self.group = group
        self.onStateChange = onStateChange
    }

    /// Connects to the driver. Playback starts with the first sound.
    func start(key: Data, route: Route) {
        queue.async { [self] in
            self.route = route
            connection = DriverConnection(
                key: key, queue: queue,
                onStateChange: { [onStateChange] state in
                    Self.log.notice("Driver: \(String(describing: state), privacy: .public)")
                    onStateChange(state)
                },
                onAudio: { [weak self] in self?.receive($0, $1) })
        }
    }

    func stop() {
        queue.async { [self] in
            connection = nil
            endPlayback()
        }
    }

    func setRoute(_ route: Route) {
        queue.async { [self] in
            guard route != self.route else { return }
            self.route = route
            if playback != nil { beginPlayback(at: Self.now) }
        }
    }

    /// The volume of the output of this Mac, for one that has none of its own.
    func setLocalVolume(_ volume: Float) {
        queue.async { [self] in
            localVolume = volume
            playback?.setLocalVolume(volume)
        }
    }

    /// The speakers told macOS something about themselves. They do when one of them
    /// pauses the music, and at other times.
    func speakersReported() {
        queue.async { [self] in lastReport = Self.now }
    }

    /// Core Audio restarted, which breaks renderers.
    func restart() {
        queue.async { [self] in
            if playback != nil { beginPlayback(at: Self.now) }
        }
    }

    // MARK: - On queue

    fileprivate static var now: Timeline.Frame { frame(CMClockGetTime(CMClockGetHostTimeClock())) }

    fileprivate static func frame(_ time: CMTime) -> Timeline.Frame {
        CMTimeConvertScale(time, timescale: CMTimeScale(UAE_SAMPLE_RATE), method: .roundHalfAwayFromZero).value
    }

    private func receive(_ header: UAEAudioHeader, _ samples: UnsafeRawBufferPointer) {
        let frame = Self.frame(CMClockMakeHostTimeFromSystemUnits(header.hostTime))
        let now = Self.now
        lastAudio = now
        let isSound = samples.contains { $0 != 0 }
        if playback == nil {
            beginPlayback(at: frame)
            lastSound = now
        } else if isSound, now - lastSound > Self.pauseTime, lastReport > lastSound - Self.pauseTime {
            Self.log.notice("Sound is back after \((now - self.lastSound) / Timeline.rate, privacy: .public) s")
            beginPlayback(at: frame)
        }
        if isSound { lastSound = now }
        timeline.write(samples, sampleTime: header.sampleTime, frame: frame)
    }

    private func beginPlayback(at frame: Timeline.Frame) {
        endPlayback()
        guard !route.isSilent else { return }
        timeline.restart(at: frame)
        playback = Playback(route: route, group: group, localVolume: localVolume)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.setEventHandler { [weak self] in self?.pump() }
        timer.schedule(deadline: .now(), repeating: Self.pumpInterval, leeway: .milliseconds(5))
        timer.activate()
        pumpTimer = timer
        Self.log.notice(
            "Playing: AirPlay \(self.route.hasSpeakers, privacy: .public), local \(self.route.localUID != nil, privacy: .public)")
    }

    private func endPlayback() {
        guard playback != nil else { return }
        pumpTimer = nil
        playback = nil
        Self.log.notice("Stopped. Frames that came too late: \(self.timeline.lateFrames, privacy: .public)")
    }

    private func pump() {
        guard let playback else { return }
        let now = Self.now
        if now - lastAudio > Self.idleTime { return endPlayback() }
        if !playback.isHealthy { return beginPlayback(at: now) }
        if !playback.isRunning {
            guard let first = playback.start(from: timeline.position) else { return }
            timeline.skip(to: first)
        }
        let count = Int(now - Self.margin - timeline.position)
        guard count > 0 else { return }
        let time = playback.time(of: timeline.position)
        playback.enqueue(at: time, frames: count) { timeline.read(into: $0) }
    }
}

/// One run of playback on a fixed route.
///
/// The speakers start on silence, because AirPlay speakers take about a second to start,
/// and how long differs each time. Once they run, sound is placed so that it plays
/// exactly UAE_DELAY_FRAMES after the Mac played it. Starting them at a set time instead
/// doesn't work: the AirPlay speakers then start late and stay behind the others.
private final class Playback {
    private static let timescale = CMTimeScale(UAE_SAMPLE_RATE)
    private static let format: CMAudioFormatDescription = {
        var stream = AudioStreamBasicDescription(
            mSampleRate: Float64(UAE_SAMPLE_RATE), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
            mBytesPerFrame: 8, mChannelsPerFrame: UInt32(UAE_CHANNELS), mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &format)
        return format!
    }()

    private static let delay = Int64(UAE_DELAY_FRAMES)
    /// The silence to start on. Speakers that take longer than `patience` get more, in
    /// case they need it.
    private static let silence = Timeline.rate / 2
    private static let patience = Timeline.rate * 6 / 5
    private static let startTimeout = 15 * Timeline.rate
    /// How often to check the clock once it runs, and how far it may move (0.1 s).
    private static let checkInterval = 5 * Timeline.rate
    private static let allowedDrift = Timeline.rate / 10

    private let synchronizer = AVSampleBufferRenderSynchronizer()
    private var renderers: [AVSampleBufferAudioRenderer] = []
    private var local: AVSampleBufferAudioRenderer?
    private let created = EverywherePlayer.now
    /// The host time at which the synchronizer's clock was at 0, once it runs.
    private var origin: Timeline.Frame?
    /// The clock time up to which the renderers have sound.
    private var end: Timeline.Frame = 0
    private var nextCheck: Timeline.Frame

    init(route: EverywherePlayer.Route, group: AirPlayGroup, localVolume: Float) {
        nextCheck = created + Self.startTimeout
        if route.hasSpeakers {
            let renderer = AVSampleBufferAudioRenderer()
            renderer.audioOutputDeviceUniqueID = route.localUID ?? route.fallbackUID
            group.attach(renderer)
            renderers.append(renderer)
        }
        if let uid = route.localUID {
            let renderer = AVSampleBufferAudioRenderer()
            renderer.audioOutputDeviceUniqueID = uid
            renderer.volume = localVolume
            renderers.append(renderer)
            local = renderer
        }
        renderers.forEach(synchronizer.addRenderer)
        enqueueSilence(until: Self.silence)
        synchronizer.setRate(1, time: .zero)
    }

    deinit {
        synchronizer.rate = 0
        renderers.forEach { $0.flush() }
    }

    var isRunning: Bool { origin != nil }

    func setLocalVolume(_ volume: Float) { local?.volume = volume }

    /// Returns nil until the speakers run, and then the first frame they can still play,
    /// which is `frame` unless they took very long.
    func start(from frame: Timeline.Frame) -> Timeline.Frame? {
        let (now, clock) = (EverywherePlayer.now, clock)
        guard clock > 0 else {
            enqueueSilence(until: Self.silence + now - created - Self.patience)
            return nil
        }
        origin = now - clock
        nextCheck = now + Self.checkInterval
        let first = max(frame, frame + end - time(of: frame))
        enqueueSilence(until: time(of: first))
        EverywherePlayer.log.notice("""
            Speakers started after \(Self.seconds(now - clock - self.created), privacy: .public) s, \
            skipping \(Self.seconds(first - frame), privacy: .public) s
            """)
        return first
    }

    /// When a frame has to play, on the synchronizer's clock.
    func time(of frame: Timeline.Frame) -> Timeline.Frame { frame + Self.delay - (origin ?? 0) }

    /// False once a renderer has failed or the clock has moved, such as after sleep.
    var isHealthy: Bool {
        // Checking rarely also keeps a lasting problem from restarting playback nonstop.
        let (now, clock) = (EverywherePlayer.now, clock)
        guard now >= nextCheck else { return true }
        nextCheck = now + Self.checkInterval
        if let failed = renderers.first(where: { $0.status == .failed }) {
            EverywherePlayer.log.error("Playback failed: \(failed.error?.localizedDescription ?? "?", privacy: .public)")
            return false
        }
        guard let origin else {
            EverywherePlayer.log.error("The speakers didn't start")
            return false
        }
        let moved = now - clock - origin
        if abs(moved) <= Self.allowedDrift { return true }
        EverywherePlayer.log.notice("The clock moved by \(Self.seconds(moved), privacy: .public) s")
        return false
    }

    func enqueue(at time: Timeline.Frame, frames: Int, fill: (UnsafeMutableBufferPointer<Float>) -> Void) {
        guard let buffer = Self.makeBuffer(at: time, frames: frames, fill: fill) else { return }
        renderers.forEach { $0.enqueue(buffer) }
        end = time + Int64(frames)
    }

    private func enqueueSilence(until time: Timeline.Frame) {
        if time > end { enqueue(at: end, frames: Int(time - end)) { $0.update(repeating: 0) } }
    }

    private var clock: Timeline.Frame { EverywherePlayer.frame(synchronizer.currentTime()) }

    private static func seconds(_ frames: Timeline.Frame) -> String {
        String(format: "%.3f", Double(frames) / Double(Timeline.rate))
    }

    private static func makeBuffer(
        at time: Timeline.Frame, frames: Int, fill: (UnsafeMutableBufferPointer<Float>) -> Void
    ) -> CMSampleBuffer? {
        let count = frames * Timeline.channels
        let size = count * MemoryLayout<Float>.stride
        var block: CMBlockBuffer?
        var bytes: UnsafeMutablePointer<CChar>?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil,
                offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
            ) == noErr, let block,
            CMBlockBufferGetDataPointer(
                block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: nil, dataPointerOut: &bytes) == noErr,
            let bytes
        else { return nil }
        bytes.withMemoryRebound(to: Float.self, capacity: count) {
            fill(UnsafeMutableBufferPointer(start: $0, count: count))
        }
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: frames,
            presentationTimeStamp: CMTime(value: time, timescale: timescale), packetDescriptions: nil,
            sampleBufferOut: &buffer)
        return buffer
    }
}
