import Darwin
import EverywhereProtocol
import Foundation
import Synchronization
import Testing
@testable import UnifyAudioEverywhere

/// Plays the part of the driver on a port of its own.
private final class FakeDriver: Sendable {
    let port: UInt16
    private let descriptor: Int32

    init() throws {
        descriptor = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let descriptor = descriptor
        let bound = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, length) == 0 && getsockname(descriptor, $0, &length) == 0
            }
        }
        try #require(bound)
        port = UInt16(bigEndian: address.sin_port)
    }

    deinit { close(descriptor) }

    func receive() throws -> (packet: UAEControlPacket, from: sockaddr_in) {
        var packet = UAEControlPacket()
        var sender = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let count = withUnsafeMutablePointer(to: &sender) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                recvfrom(descriptor, &packet, MemoryLayout<UAEControlPacket>.size, 0, $0, &length)
            }
        }
        try #require(count == MemoryLayout<UAEControlPacket>.size)
        #expect(packet.magic == UAE_CONTROL_MAGIC)
        return (packet, sender)
    }

    func send(_ bytes: [UInt8], to receiver: sockaddr_in) {
        var receiver = receiver
        _ = withUnsafePointer(to: &receiver) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                sendto(descriptor, bytes, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
    }

    func send(_ type: Int, _ data: [UInt8] = [], version: Int32 = UAE_PROTOCOL_VERSION, to receiver: sockaddr_in) {
        var packet = UAEControlPacket()
        packet.magic = UAE_CONTROL_MAGIC
        packet.version = UInt16(version)
        packet.type = UInt16(type)
        withUnsafeMutableBytes(of: &packet.data) { $0.copyBytes(from: data) }
        send(withUnsafeBytes(of: packet) { Array($0) }, to: receiver)
    }
}

private final class Recorder: Sendable {
    let states = Mutex<[DriverConnection.State]>([])
    let audio = Mutex<[(sampleTime: Int64, samples: [Float])]>([])

    func wait(until condition: () -> Bool) async -> Bool {
        for _ in 0..<500 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
}

@Suite struct DriverConnectionTests {
    private let queue = DispatchQueue(label: "test")
    private let key = Data((0..<32).map { UInt8($0) })
    private let recorder = Recorder()

    private func connect(to driver: FakeDriver) throws -> DriverConnection {
        let recorder = recorder
        return try #require(queue.sync {
            DriverConnection(
                key: key, controlPort: driver.port, queue: queue,
                onStateChange: { state in recorder.states.withLock { $0.append(state) } },
                onAudio: { header, bytes in
                    let samples = (0..<(bytes.count / 4)).map { bytes.loadUnaligned(fromByteOffset: 4 * $0, as: Float.self) }
                    recorder.audio.withLock { $0.append((header.sampleTime, samples)) }
                })
        })
    }

    @Test func provesThatItHasTheKeyAndReceivesSound() async throws {
        let driver = try FakeDriver()
        let connection = try connect(to: driver)
        defer { withExtendedLifetime(connection) {} }

        let hello = try driver.receive()
        #expect(Int(hello.packet.type) == UAE_HELLO)
        let challenge = (0..<32).map { _ in UInt8.random(in: 0...255) }
        driver.send(UAE_CHALLENGE, challenge, to: hello.from)

        let response = try driver.receive()
        #expect(Int(response.packet.type) == UAE_RESPONSE)
        var expected = [UInt8](repeating: 0, count: 32)
        UAEAnswerChallenge(Array(key), challenge, UInt16(bigEndian: response.from.sin_port), &expected)
        #expect(withUnsafeBytes(of: response.packet.data) { Array($0) } == expected)
        driver.send(UAE_ACCEPTED, to: response.from)
        #expect(await recorder.wait { recorder.states.withLock { $0 } == [.connected] })

        var header = UAEAudioHeader()
        header.magic = UAE_AUDIO_MAGIC
        header.version = UInt16(UAE_PROTOCOL_VERSION)
        header.frameCount = 2
        header.sampleTime = 77
        let samples: [Float] = [0.5, -0.5, 0.25, -0.25]
        let bytes = withUnsafeBytes(of: header) { Array($0) } + samples.withUnsafeBytes { Array($0) }
        // One sample short, so it must be ignored.
        driver.send(bytes.dropLast(4), to: response.from)
        driver.send(bytes, to: response.from)
        #expect(await recorder.wait { !recorder.audio.withLock { $0.isEmpty } })
        let received = recorder.audio.withLock { $0 }
        #expect(received.count == 1)
        #expect(received.first?.sampleTime == 77)
        #expect(received.first?.samples == samples)
    }

    @Test func reportsAWrongKey() async throws {
        let driver = try FakeDriver()
        let connection = try connect(to: driver)
        defer { withExtendedLifetime(connection) {} }
        let hello = try driver.receive()
        driver.send(UAE_REFUSED, to: hello.from)
        #expect(await recorder.wait { recorder.states.withLock { $0 } == [.refused] })
        // It keeps trying, as the driver may be about to restart with the right key.
        #expect(Int(try driver.receive().packet.type) == UAE_HELLO)
    }

    @Test func reportsADriverFromAnotherVersion() async throws {
        let driver = try FakeDriver()
        let connection = try connect(to: driver)
        defer { withExtendedLifetime(connection) {} }
        driver.send(UAE_REFUSED, version: UAE_PROTOCOL_VERSION + 1, to: try driver.receive().from)
        #expect(await recorder.wait { recorder.states.withLock { $0 } == [.incompatible] })
    }

    @Test func noticesThatTheDriverIsNotRunning() async throws {
        let driver = try FakeDriver()
        let connection = try connect(to: driver)
        defer { withExtendedLifetime(connection) {} }
        #expect(await recorder.wait { recorder.states.withLock { $0 } == [.silent] })
    }

    @Test func differentPortsNeedDifferentAnswers() {
        let challenge = [UInt8](repeating: 7, count: 32)
        var first = [UInt8](repeating: 0, count: 32), second = first
        UAEAnswerChallenge(Array(key), challenge, 50_000, &first)
        UAEAnswerChallenge(Array(key), challenge, 50_001, &second)
        #expect(UAEIsEqual(first, first) == 1)
        #expect(UAEIsEqual(first, second) == 0)
    }
}
