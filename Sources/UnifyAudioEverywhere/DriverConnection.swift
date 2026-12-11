import Darwin
import EverywhereProtocol
import Foundation

/// Talks to the Everywhere driver: proves that this app may receive its sound, and
/// receives it. See EverywhereProtocol.h. Must be created and used on `queue`.
final class DriverConnection {
    enum State: Equatable, Sendable {
        case connecting, connected
        /// The driver doesn't answer, so it isn't running.
        case silent
        /// The driver has another key.
        case refused
        /// The driver uses other packets.
        case incompatible
    }

    private let key: Data
    private let onStateChange: (State) -> Void
    private let onAudio: (UAEAudioHeader, UnsafeRawBufferPointer) -> Void
    private let source: DispatchSourceRead
    private let timer: DispatchSourceTimer
    private let descriptor: Int32
    private let port: UInt16
    private var answer: [UInt8]?
    private var lastReply = DispatchTime.now()
    private var buffer = [UInt8](repeating: 0, count: 8192)
    private(set) var state = State.connecting {
        didSet { if state != oldValue { onStateChange(state) } }
    }

    /// Returns nil if there's no socket to be had.
    init?(
        key: Data, controlPort: UInt16 = UInt16(UAE_CONTROL_PORT), queue: DispatchQueue,
        onStateChange: @escaping (State) -> Void, onAudio: @escaping (UAEAudioHeader, UnsafeRawBufferPointer) -> Void
    ) {
        let descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard key.count == Int(UAE_KEY_SIZE), descriptor >= 0 else { return nil }
        var size: Int32 = 1 << 20
        setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = controlPort.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        // A connected socket only receives packets from that address and port.
        let connected = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
            }
        }
        guard connected else {
            close(descriptor)
            return nil
        }
        self.key = key
        self.onStateChange = onStateChange
        self.onAudio = onAudio
        self.descriptor = descriptor
        port = UInt16(bigEndian: address.sin_port)
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        timer = DispatchSource.makeTimerSource(queue: queue)

        source.setEventHandler { [weak self] in self?.receive() }
        source.setCancelHandler { close(descriptor) }
        timer.setEventHandler { [weak self] in self?.keepAlive() }
        timer.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(100))
        source.activate()
        timer.activate()
    }

    deinit {
        source.cancel()
        timer.cancel()
    }

    private func keepAlive() {
        if .now() > lastReply + .seconds(Int(UAE_TIMEOUT)) {
            // The driver may have restarted, and then it has a new challenge.
            answer = nil
            state = .silent
        }
        if let answer { send(UAE_RESPONSE, answer) } else { send(UAE_HELLO) }
    }

    private func send(_ type: Int, _ data: [UInt8] = []) {
        var packet = UAEControlPacket()
        packet.magic = UAE_CONTROL_MAGIC
        packet.version = UInt16(UAE_PROTOCOL_VERSION)
        packet.type = UInt16(type)
        withUnsafeMutableBytes(of: &packet.data) { $0.copyBytes(from: data) }
        // Fails while the driver isn't running, which the missing reply shows as well.
        _ = withUnsafeBytes(of: packet) { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) }
    }

    private func receive() {
        while true {
            let count = recv(descriptor, &buffer, buffer.count, MSG_DONTWAIT)
            if count < 0 { return }
            buffer.withUnsafeBytes { handle(UnsafeRawBufferPointer(rebasing: $0.prefix(count))) }
        }
    }

    private func handle(_ packet: UnsafeRawBufferPointer) {
        let headerSize = MemoryLayout<UAEAudioHeader>.size
        if packet.count >= headerSize {
            let header = packet.loadUnaligned(as: UAEAudioHeader.self)
            if header.magic == UAE_AUDIO_MAGIC {
                let samples = UnsafeRawBufferPointer(rebasing: packet.dropFirst(headerSize))
                let frameSize = Int(UAE_CHANNELS) * MemoryLayout<Float>.size
                guard header.version == UAE_PROTOCOL_VERSION, samples.count == Int(header.frameCount) * frameSize
                else { return }
                return onAudio(header, samples)
            }
        }
        guard packet.count == MemoryLayout<UAEControlPacket>.size else { return }
        let reply = packet.loadUnaligned(as: UAEControlPacket.self)
        guard reply.magic == UAE_CONTROL_MAGIC else { return }
        lastReply = .now()
        guard reply.version == UAE_PROTOCOL_VERSION else { return state = .incompatible }
        switch Int(reply.type) {
        case UAE_CHALLENGE:
            var result = [UInt8](repeating: 0, count: 32)
            withUnsafeBytes(of: reply.data) { challenge in
                key.withUnsafeBytes {
                    UAEAnswerChallenge(
                        $0.bindMemory(to: UInt8.self).baseAddress,
                        challenge.bindMemory(to: UInt8.self).baseAddress, port, &result)
                }
            }
            answer = result
            send(UAE_RESPONSE, result)
        case UAE_ACCEPTED: state = .connected
        case UAE_REFUSED:
            answer = nil
            state = .refused
        default: break
        }
    }
}
