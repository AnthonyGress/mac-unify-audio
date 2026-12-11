import CoreAudio
import EverywhereProtocol

/// A sound output that people can choose.
public struct SoundOutput: Identifiable, Equatable, Sendable {
    /// The device UID.
    public var id: String
    public var name: String
    /// Whether it is the Mac's sound output.
    public var isCurrent: Bool

    /// The outputs that macOS offers now. Leaves out Everywhere, which is turned on separately.
    public static func all() -> [SoundOutput] {
        let current = AudioObject.defaultOutput
        return AudioObject.system.objects(kAudioHardwarePropertyDevices).compactMap { device in
            guard device.hasOutput,
                device.get(.output(kAudioDevicePropertyDeviceCanBeDefaultDevice), default: UInt32(0)) == 1,
                device.get(.global(kAudioDevicePropertyIsHidden), default: UInt32(0)) != 1,
                let uid = device.uid, uid != UAE_DEVICE_UID, let name = device.name
            else { return nil }
            return SoundOutput(id: uid, name: name, isCurrent: device == current)
        }
    }

    /// Makes it the Mac's sound output, if it is still connected.
    public func use() {
        guard let device = AudioObject.device(uid: id) else { return }
        AudioObject.system.set(.global(kAudioHardwarePropertyDefaultOutputDevice), to: device.id)
    }
}
