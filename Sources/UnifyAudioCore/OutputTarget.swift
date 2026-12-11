import AudioToolbox
import CoreAudio

/// A real output device whose volume can be set.
struct VolumeDevice {
    let object: AudioObject
    let uid: String
    let volumeAddresses: [AudioObjectPropertyAddress]
    let muteAddress: AudioObjectPropertyAddress?

    /// Returns nil when the device has no settable output volume.
    init?(_ object: AudioObject) {
        guard let uid = object.uid else { return nil }
        let volume = Self.volumeAddresses(of: object)
        guard !volume.isEmpty else { return nil }
        self.object = object
        self.uid = uid
        volumeAddresses = volume
        let mute = AudioObjectPropertyAddress.output(kAudioDevicePropertyMute)
        muteAddress = object.isSettable(mute) ? mute : nil
    }

    /// The virtual main volume is what the system's own slider uses. Devices
    /// without it fall back to the main element, then to the first two channels.
    static func volumeAddresses(of object: AudioObject) -> [AudioObjectPropertyAddress] {
        let candidates: [[AudioObjectPropertyAddress]] = [
            [.output(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)],
            [.output(kAudioDevicePropertyVolumeScalar)],
            [.output(kAudioDevicePropertyVolumeScalar, element: 1),
             .output(kAudioDevicePropertyVolumeScalar, element: 2)],
        ]
        return candidates.lazy.map { $0.filter(object.isSettable) }.first { !$0.isEmpty } ?? []
    }

    var level: Float? {
        volumeAddresses.compactMap { object.get($0, default: Float32(0)) }.max()
    }

    var muted: Bool {
        muteAddress.flatMap { object.get($0, default: UInt32(0)) } == 1
    }

    func apply(_ state: VolumeState) {
        // The lowest hardware level may still be audible, so zero also mutes.
        let silent = state.muted || state.level == 0
        if let muteAddress {
            if silent { object.set(muteAddress, to: UInt32(1)) }
            for address in volumeAddresses { object.set(address, to: Float32(state.level)) }
            if !silent { object.set(muteAddress, to: UInt32(0)) }
        } else {
            for address in volumeAddresses { object.set(address, to: Float32(silent ? 0 : state.level)) }
        }
    }
}

/// An output device resolved to the sub-devices the app should control.
package struct OutputTarget {
    let object: AudioObject
    let uid: String
    let name: String
    /// True when the device has its own volume control, so macOS handles the keys.
    let hasOwnVolume: Bool
    /// Controllable sub-devices, the aggregate's main device first.
    let devices: [VolumeDevice]

    var isControllable: Bool { !devices.isEmpty }

    /// Moves the volume of an output by an amount from -1 to 1: its own volume, or that
    /// of every device inside it.
    package static func changeVolume(ofDevice uid: String, by amount: Float) {
        guard let object = AudioObject.device(uid: uid) else { return }
        for device in VolumeDevice(object).map({ [$0] }) ?? OutputTarget(object).devices {
            guard let level = device.level else { continue }
            // Like the volume keys: louder also turns the sound back on.
            device.apply(VolumeState(level: level + amount, muted: amount < 0 && device.muted))
        }
    }

    init(_ object: AudioObject) {
        self.object = object
        uid = object.uid ?? ""
        name = object.name ?? "Unknown Device"
        hasOwnVolume = !VolumeDevice.volumeAddresses(of: object).isEmpty
        guard !hasOwnVolume, object.isAggregate else {
            devices = []
            return
        }
        let mainUID = object.string(kAudioAggregateDevicePropertyMainSubDevice)
        let all = object.objects(kAudioAggregateDevicePropertyActiveSubDeviceList).compactMap(VolumeDevice.init)
        devices = all.filter { $0.uid == mainUID } + all.filter { $0.uid != mainUID }
    }
}
