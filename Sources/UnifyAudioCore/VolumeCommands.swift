import CoreFoundation
import Foundation

/// Volume presses from other apps, such as ZenTV for a remote it keeps from macOS, which UnifyAudio's key
/// tap never hears. Each request is one press, sent to a local message port named ``portName``.
///
/// The request is JSON, `{"key": "up" | "down" | "mute", "announce": true | false}`; `announce` has
/// UnifyAudio show its level and play its sound, as for a key. The reply is `{"level": 0...1, "muted": Bool}`,
/// the volume after the press, or `{}` when UnifyAudio doesn't set this output's volume, so the sender can
/// do something else with the press.
public enum VolumeCommands {
    public static let portName = "org.zen-labs.UnifyAudio.volume"

    public struct Request: Codable, Equatable, Sendable {
        public var key: VolumeKey
        public var announce: Bool

        public init(key: VolumeKey, announce: Bool) {
            self.key = key
            self.announce = announce
        }
    }

    public struct Reply: Codable, Equatable, Sendable {
        /// Nil when the press wasn't taken.
        public var level: Float?
        public var muted: Bool?

        public init(_ state: VolumeState?) {
            level = state?.level
            muted = state?.muted
        }
    }

    /// The reply to `request`: the state `press` returns for its key and announce, or nothing for a request
    /// it can't read.
    public static func reply(to request: Data, press: (VolumeKey, Bool) -> VolumeState?) -> Data {
        let state = (try? JSONDecoder().decode(Request.self, from: request)).flatMap { press($0.key, $0.announce) }
        return (try? JSONEncoder().encode(Reply(state))) ?? Data("{}".utf8)
    }

    /// Sends `request` to the app listening on `name`, as another app does. Nil when nobody listens there or
    /// no reply comes within `timeout` seconds. The wait runs the thread's run loop in a mode of its own, so
    /// nothing else on that thread runs in the middle of it.
    public static func send(_ request: Request, to name: String = portName, timeout: CFTimeInterval = 0.25) -> Reply? {
        guard let port = CFMessagePortCreateRemote(nil, name as CFString) else { return nil }
        defer { CFMessagePortInvalidate(port) }
        guard let body = try? JSONEncoder().encode(request) else { return nil }
        var reply: Unmanaged<CFData>?
        let sent = CFMessagePortSendRequest(
            port, 0, body as CFData, timeout, timeout, "org.zen-labs.UnifyAudio.reply" as CFString, &reply)
        guard sent == kCFMessagePortSuccess, let data = reply?.takeRetainedValue() as Data? else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: data)
    }
}

/// Answers the requests other apps send to a local message port, on the thread of the run loop it listens on.
public final class CommandPort: @unchecked Sendable {
    private let answer: (Data) -> Data
    private var port: CFMessagePort?

    public init(answer: @escaping (Data) -> Data) {
        self.answer = answer
    }

    /// Listens under `name` on `runLoop`. Returns false when another process already listens there.
    @discardableResult
    public func start(name: String, on runLoop: CFRunLoop = CFRunLoopGetMain()) -> Bool {
        var context = CFMessagePortContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        guard let port = CFMessagePortCreateLocal(nil, name as CFString, { _, _, data, info in
            let port = Unmanaged<CommandPort>.fromOpaque(info!).takeUnretainedValue()
            // The port releases the reply once it is sent.
            return Unmanaged.passRetained(port.answer(data.map { $0 as Data } ?? Data()) as CFData)
        }, &context, nil)
        else { return false }
        CFRunLoopAddSource(runLoop, CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
        self.port = port
        return true
    }

    public func stop() {
        port.map(CFMessagePortInvalidate)
        port = nil
    }
}
