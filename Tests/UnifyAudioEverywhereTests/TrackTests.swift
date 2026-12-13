import Foundation
import Testing

@testable import UnifyAudioEverywhere

@Suite struct TrackTests {
    private let time = Date(timeIntervalSince1970: 1000)

    private func reply(position: String = "12.5", state: String = "playing", artwork: String = "https://i.scdn.co/image/ab") -> String {
        ["Song", "Artist", "Album", "215000", artwork, position, state].joined(separator: "\n") + "\n"
    }

    @Test func readsSpotifysAnswer() {
        let track = Track(spotifyReply: reply(), at: time)
        #expect(
            track
                == Track(
                    title: "Song", artist: "Artist", album: "Album", duration: 215,
                    artworkURL: URL(string: "https://i.scdn.co/image/ab"), position: 12.5, time: time, isPlaying: true))
    }

    @Test func readsNumbersWrittenWithAComma() {
        #expect(Track(spotifyReply: reply(position: "12,5"), at: time)?.position == 12.5)
    }

    @Test(arguments: ["paused", "stopped"]) func onlyPlaysWhenSpotifySaysSo(state: String) {
        #expect(Track(spotifyReply: reply(state: state), at: time)?.isPlaying == false)
    }

    @Test func movesOnWhileItPlays() {
        let track = Track(spotifyReply: reply(), at: time)
        #expect(track?.position(at: time + 10) == 22.5)
        #expect(track?.position(at: time + 1000) == 215)
    }

    @Test func staysWhereItIsWhilePaused() {
        #expect(Track(spotifyReply: reply(state: "paused"), at: time)?.position(at: time + 10) == 12.5)
    }

    @Test func aLaterAnswerAtTheExpectedPlaceSaysNothingNew() throws {
        let earlier = try #require(Track(spotifyReply: reply(), at: time))
        let later = try #require(Track(spotifyReply: reply(position: "22.8"), at: time + 10))
        #expect(later.isPredicted(by: earlier))
    }

    @Test(arguments: ["60", "2"]) func aJumpWithinTheSongIsNew(position: String) throws {
        let earlier = try #require(Track(spotifyReply: reply(), at: time))
        let later = try #require(Track(spotifyReply: reply(position: position), at: time + 10))
        #expect(!later.isPredicted(by: earlier))
    }

    @Test func pausingIsNew() throws {
        let earlier = try #require(Track(spotifyReply: reply(), at: time))
        let later = try #require(Track(spotifyReply: reply(position: "12.5", state: "paused"), at: time))
        #expect(!later.isPredicted(by: earlier))
    }

    @Test func anotherSongIsNew() throws {
        let earlier = try #require(Track(spotifyReply: reply(), at: time))
        let later = try #require(Track(spotifyReply: reply(artwork: "https://i.scdn.co/image/cd"), at: time))
        #expect(!later.isPredicted(by: earlier))
    }

    @Test func stayingPausedSaysNothingNew() throws {
        let earlier = try #require(Track(spotifyReply: reply(state: "paused"), at: time))
        let later = try #require(Track(spotifyReply: reply(state: "paused"), at: time + 60))
        #expect(later.isPredicted(by: earlier))
    }

    @Test(arguments: ["missing value", "", "file:///tmp/cover.jpg"]) func leavesOutAPictureItCantLoad(artwork: String) {
        let track = Track(spotifyReply: reply(artwork: artwork), at: time)
        #expect(track != nil)
        #expect(track?.artworkURL == nil)
    }

    @Test(arguments: ["", "Song\nArtist\n", "\nArtist\nAlbum\n215000\n\n1\nplaying\n", "Song\nArtist\nAlbum\nlong\n\n1\nplaying\n"])
    func rejectsAnAnswerWithoutATrack(text: String) {
        #expect(Track(spotifyReply: text, at: time) == nil)
    }
}
