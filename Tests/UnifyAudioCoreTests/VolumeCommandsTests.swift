import Foundation
import Testing
@testable import UnifyAudioCore

/// Volume presses other apps send, such as ZenTV for a remote macOS never sees. The JSON is written out
/// here as the other app sends and reads it, so a change to it shows up as a failure.
@Suite struct VolumeCommandsTests {
    private func object(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func aPressItTakesIsAnsweredWithTheVolumeAfterIt() throws {
        var pressed: [(VolumeKey, Bool)] = []
        let reply = VolumeCommands.reply(to: Data(#"{"key":"up","announce":false}"#.utf8)) { key, announce in
            pressed.append((key, announce))
            return VolumeState(percent: 45, muted: false)
        }
        #expect(pressed.map(\.0) == [.up])
        #expect(pressed.map(\.1) == [false])
        let answer = try object(reply)
        #expect((answer["level"] as? Double).map { ($0 * 100).rounded() } == 45)
        #expect(answer["muted"] as? Bool == false)
    }

    @Test func everyKeyAndAnnouncingAreRead() {
        var pressed: [(VolumeKey, Bool)] = []
        for json in [#"{"key":"down","announce":true}"#, #"{"key":"mute","announce":false}"#] {
            _ = VolumeCommands.reply(to: Data(json.utf8)) { key, announce in
                pressed.append((key, announce))
                return nil
            }
        }
        #expect(pressed.map(\.0) == [.down, .mute])
        #expect(pressed.map(\.1) == [true, false])
    }

    @Test func aPressItDoesntTakeIsAnsweredWithNothing() throws {
        let reply = VolumeCommands.reply(to: Data(#"{"key":"up","announce":false}"#.utf8)) { _, _ in nil }
        #expect(try object(reply).isEmpty)
    }

    @Test func aRequestItCantReadPressesNothing() throws {
        var pressed = false
        for request in [Data(), Data("up".utf8), Data(#"{"key":"louder","announce":false}"#.utf8)] {
            let reply = VolumeCommands.reply(to: request) { _, _ in
                pressed = true
                return VolumeState(level: 1, muted: false)
            }
            #expect(try object(reply).isEmpty)
        }
        #expect(!pressed)
    }

    @Test func aRequestTravelsThroughARealPortAndBack() throws {
        let name = "org.zen-labs.UnifyAudio.tests.\(UUID().uuidString)"
        let port = CommandPort { request in
            VolumeCommands.reply(to: request) { key, _ in key == .up ? VolumeState(percent: 60, muted: false) : nil }
        }
        nonisolated(unsafe) var loop: CFRunLoop?
        let ready = DispatchSemaphore(value: 0)
        // The semaphore orders these writes before the reads below.
        nonisolated(unsafe) var started = false
        let thread = Thread {
            loop = CFRunLoopGetCurrent()
            started = port.start(name: name, on: CFRunLoopGetCurrent())
            ready.signal()
            CFRunLoopRun()
        }
        thread.start()
        ready.wait()
        defer {
            port.stop()
            loop.map(CFRunLoopStop)
        }
        #expect(started)

        let up = try #require(VolumeCommands.send(VolumeCommands.Request(key: .up, announce: false), to: name))
        #expect(up.level.map { ($0 * 100).rounded() } == 60)
        #expect(up.muted == false)
        let mute = try #require(VolumeCommands.send(VolumeCommands.Request(key: .mute, announce: false), to: name))
        #expect(mute.level == nil)
    }

    @Test func nobodyListeningIsNoReply() {
        #expect(VolumeCommands.send(VolumeCommands.Request(key: .up, announce: false), to: "org.zen-labs.UnifyAudio.tests.nobody") == nil)
    }
}
