import AppKit

/// What a music app on this Mac plays.
struct Track: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var artworkURL: URL?
    /// How far into the track it was at `time`.
    var position: TimeInterval
    var time: Date
    var isPlaying: Bool
}

extension Track {
    /// Reads Spotify's answer to `SpotifyPlayer.query`: one value on each line.
    init?(spotifyReply reply: String, at time: Date) {
        let lines = reply.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // In some languages AppleScript writes numbers with a comma.
        func number(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: ".")) }
        guard lines.count >= 7, !lines[0].isEmpty, let duration = number(lines[3]), let position = number(lines[5])
        else { return nil }
        self.init(
            title: lines[0], artist: lines[1], album: lines[2], duration: duration / 1000,
            artworkURL: URL(string: lines[4]).flatMap { $0.scheme == "https" ? $0 : nil }, position: position,
            time: time, isPlaying: lines[6] == "playing")
    }

    /// How far into the track it is at `date`.
    func position(at date: Date) -> TimeInterval {
        let played = isPlaying ? date.timeIntervalSince(time) : 0
        return min(max(0, position + played), duration)
    }

    /// Whether this says nothing that `earlier` didn't: the same track, playing or paused
    /// alike, about where `earlier` put it by now. A jump within the track is new.
    func isPredicted(by earlier: Track) -> Bool {
        title == earlier.title && artist == earlier.artist && album == earlier.album && duration == earlier.duration
            && artworkURL == earlier.artworkURL && isPlaying == earlier.isPlaying
            && abs(position - earlier.position(at: time)) < 1
    }
}

/// Spotify on this Mac, through AppleScript. macOS doesn't let an app see what another
/// one plays, so this asks Spotify itself. The first time, macOS asks the user whether
/// UnifyAudio may control Spotify.
@MainActor
final class SpotifyPlayer {
    private static let bundleID = "com.spotify.client"
    private static let changed = Notification.Name("com.spotify.client.PlaybackStateChanged")
    /// Waits for the user's answer when macOS asks them to allow it. Each value has to be
    /// made into text inside the `tell`, which is what fetches it from Spotify.
    private static let query = """
        tell application id "\(bundleID)"
        set t to current track
        set values to {(name of t) as text, (artist of t) as text, (album of t) as text, (duration of t) as text, \
        (artwork url of t) as text, (player position) as text, (player state) as text}
        end tell
        set AppleScript's text item delimiters to linefeed
        return values as text
        """

    /// Nil unless Spotify runs and has a track.
    private(set) var track: Track?
    var onChange: (() -> Void)?

    /// Spotify doesn't tell anyone about a jump within a track, so while this is on and it
    /// plays, it is asked where it is every few seconds.
    var checksPosition = false {
        didSet {
            guard checksPosition != oldValue else { return }
            checker?.invalidate()
            checker = nil
            guard checksPosition else { return }
            let checker = Timer(timeInterval: 5, repeats: true) { @Sendable [weak self] _ in
                MainActor.assumeIsolated {
                    // A jump while paused shows when it plays again, which Spotify announces.
                    guard let self, self.track?.isPlaying == true else { return }
                    self.refresh()
                }
            }
            // Also while a menu is open, which holds back timers of the default mode.
            RunLoop.main.add(checker, forMode: .common)
            self.checker = checker
        }
    }

    private var checker: Timer?
    private var observer: (any NSObjectProtocol)?
    /// Answers can come back in another order than the questions went out.
    private var lastQuestion = 0

    /// Asking Spotify anything while it doesn't run would start it.
    private var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).isEmpty }

    /// Starts following what Spotify plays, for as long as the app runs. Spotify tells
    /// every app when that changes.
    func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Self.changed, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    private func refresh() {
        lastQuestion += 1
        let question = lastQuestion
        guard isRunning else { return update(nil) }
        Task {
            let reply = await Self.run(Self.query)
            guard question == lastQuestion else { return }
            update(reply.flatMap { Track(spotifyReply: $0, at: .now) })
        }
    }

    private func update(_ new: Track?) {
        if new == nil, track == nil { return }
        if let new, let track, new.isPredicted(by: track) { return }
        track = new
        onChange?()
    }

    /// Returns what the script returned, or nil if it failed: Spotify has no track, or
    /// the user didn't allow UnifyAudio to control it.
    nonisolated static func run(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = script.split(separator: "\n").flatMap { ["-e", String($0)] }
            let pipe = Pipe()
            let output = pipe.fileHandleForReading
            let errorPipe = Pipe()
            let errors = errorPipe.fileHandleForReading
            process.standardOutput = pipe
            process.standardError = errorPipe
            process.terminationHandler = { process in
                let text = String(data: output.readDataToEndOfFile(), encoding: .utf8)
                let problem = String(data: errors.readDataToEndOfFile(), encoding: .utf8) ?? ""
                guard process.terminationStatus != 0 else { return continuation.resume(returning: text) }
                EverywherePlayer.log.notice("A script failed: \(problem.prefix(160), privacy: .public)")
                continuation.resume(returning: nil)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
            }
        }
    }
}
