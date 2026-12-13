import AppKit
import EverywhereProtocol
import MediaPlayer

/// Tells macOS what plays, for the AirPlay speakers to pass on to an iPhone. The speakers
/// ask about the app that sends them the sound, which is this one, and without this
/// macOS has no answer for them.
///
/// Shows Spotify's track, how far it is and whether it plays. For anything else it only
/// gives a name. It takes no commands: an app that does is listed among the Mac's players
/// in Control Center and the menu bar. Play and pause from an iPhone or a HomePod still
/// reach Spotify, as macOS sends them to the Mac's player when no app here takes them.
@MainActor
final class NowPlayingPublisher {
    /// The speakers play everything this much later than the Mac does.
    private static let delay = TimeInterval(UAE_DELAY_FRAMES) / TimeInterval(UAE_SAMPLE_RATE)

    /// Whether the AirPlay speakers play this app's sound.
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            EverywherePlayer.log.notice("Now playing: \(self.isActive ? "on" : "off", privacy: .public)")
            if isActive { spotify.start() }
            spotify.checksPosition = isActive
            publish()
        }
    }

    private let spotify = SpotifyPlayer()
    /// One object for as long as the picture stays, so that a new position doesn't send
    /// the picture again.
    private var artwork: (url: URL, item: MPMediaItemArtwork)?
    private var lastLogged = ""

    init() {
        spotify.onChange = { [weak self] in
            guard let self, self.isActive else { return }
            self.publish()
        }
    }

    private func publish() {
        let center = MPNowPlayingInfoCenter.default()
        guard isActive else {
            center.nowPlayingInfo = nil
            center.playbackState = .unknown
            return
        }
        guard let track = spotify.track else {
            center.nowPlayingInfo = [MPMediaItemPropertyTitle: "Mac audio", MPMediaItemPropertyArtist: "UnifyAudio"]
            center.playbackState = .unknown
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title, MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.album, MPMediaItemPropertyPlaybackDuration: track.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, track.position(at: .now) - Self.delay),
            MPNowPlayingInfoPropertyPlaybackRate: track.isPlaying ? 1.0 : 0.0,
        ]
        if let artwork, artwork.url == track.artworkURL {
            info[MPMediaItemPropertyArtwork] = artwork.item
        } else if let url = track.artworkURL {
            loadArtwork(from: url)
        }
        let logged = "a Spotify track, playing \(track.isPlaying), picture \(info[MPMediaItemPropertyArtwork] != nil)"
        if logged != lastLogged { EverywherePlayer.log.notice("Now playing: \(logged, privacy: .public)") }
        lastLogged = logged
        center.nowPlayingInfo = info
        center.playbackState = track.isPlaying ? .playing : .paused
    }

    private func loadArtwork(from url: URL) {
        Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data),
                  spotify.track?.artworkURL == url
            else { return }
            // macOS asks for it on a queue of its own.
            artwork = (url, MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image })
            publish()
        }
    }
}
