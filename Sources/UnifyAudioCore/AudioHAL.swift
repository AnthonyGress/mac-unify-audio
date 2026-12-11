import AudioToolbox
import CoreAudio
import Foundation

// The app must never cause the purple audio-capture indicator. Everything in this
// module only gets, sets and observes device properties, and creates Multi-Output
// Devices: no audio taps, no input streams, no IO procs. UnifyAudioEverywhere plays
// sound, but only what its own sound output hands to it. Scripts/check-no-capture.sh
// enforces this.

/// An address of a CoreAudio property, with output-scope helpers.
extension AudioObjectPropertyAddress {
    package static func global(_ selector: AudioObjectPropertySelector) -> Self {
        Self(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    package static func output(
        _ selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> Self {
        Self(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput, mElement: element)
    }
}

/// Typed access to the properties of one CoreAudio object.
package struct AudioObject: Equatable {
    package let id: AudioObjectID

    package static let system = AudioObject(id: AudioObjectID(kAudioObjectSystemObject))

    package func isSettable(_ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &address)
            && AudioObjectIsPropertySettable(id, &address, &settable) == noErr
            && settable.boolValue
    }

    package func get<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, default value: T) -> T? {
        var address = address
        var value = value
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? value : nil
    }

    @discardableResult
    package func set<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, to value: T) -> Bool {
        var address = address
        return withUnsafeBytes(of: value) {
            AudioObjectSetPropertyData(id, &address, 0, nil, UInt32($0.count), $0.baseAddress!)
        } == noErr
    }

    package func string(_ selector: AudioObjectPropertySelector) -> String? { cfValue(selector) as? String }

    package func dictionary(_ selector: AudioObjectPropertySelector) -> [String: Any]? {
        cfValue(selector) as? [String: Any]
    }

    private func cfValue(_ selector: AudioObjectPropertySelector) -> CFTypeRef? {
        var address = AudioObjectPropertyAddress.global(selector)
        var value: Unmanaged<CFTypeRef>?
        var size = UInt32(MemoryLayout<Unmanaged<CFTypeRef>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue()
    }

    package func objects(_ selector: AudioObjectPropertySelector) -> [AudioObject] {
        var address = AudioObjectPropertyAddress.global(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        // The list can shrink between the two calls.
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).map(AudioObject.init)
    }

    package var uid: String? { string(kAudioDevicePropertyDeviceUID) }
    package var name: String? { string(kAudioObjectPropertyName) }

    package var isAggregate: Bool {
        self.get(.global(kAudioObjectPropertyClass), default: AudioClassID(0)) == kAudioAggregateDeviceClassID
            || self.get(.global(kAudioDevicePropertyTransportType), default: UInt32(0)) == kAudioDeviceTransportTypeAggregate
    }

    package var hasOutput: Bool {
        var address = AudioObjectPropertyAddress.output(kAudioDevicePropertyStreams)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr && size > 0
    }

    /// The UIDs of the devices in an aggregate or Multi-Output Device.
    package var subDeviceUIDs: [String] {
        let devices = dictionary(kAudioAggregateDevicePropertyComposition)?[kAudioAggregateDeviceSubDeviceListKey]
        return (devices as? [[String: Any]] ?? []).compactMap { $0[kAudioSubDeviceUIDKey] as? String }
    }

    package static var defaultOutput: AudioObject? {
        system.get(.global(kAudioHardwarePropertyDefaultOutputDevice), default: AudioObjectID(0))
            .flatMap { $0 == kAudioObjectUnknown ? nil : AudioObject(id: $0) }
    }

    package static func device(uid: String) -> AudioObject? {
        system.objects(kAudioHardwarePropertyDevices).first { $0.uid == uid }
    }
}

/// Observes the list of devices and which one is the output, until it is released.
/// Must be created on `queue`.
package final class OutputListener: @unchecked Sendable {
    private let queue: DispatchQueue
    private let handler: @Sendable (_ restarted: Bool) -> Void
    private var listeners: [PropertyListener] = []

    /// `restarted` tells whether Core Audio has restarted. It then forgets its other
    /// listeners, even if the devices come back with the same IDs.
    package init(queue: DispatchQueue, handler: @escaping @Sendable (_ restarted: Bool) -> Void) {
        self.queue = queue
        self.handler = handler
        observe()
    }

    private func observe() {
        listeners = [
            kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices,
            kAudioHardwarePropertyServiceRestarted,
        ].map { selector in
            PropertyListener(.system, .global(selector), queue: queue) { [weak self] in
                guard let self else { return }
                let restarted = selector == kAudioHardwarePropertyServiceRestarted
                if restarted { observe() }
                handler(restarted)
            }
        }
    }
}

/// Observes one property until it is released.
package final class PropertyListener {
    private let id: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let queue: DispatchQueue
    // Kept as a block value: removal only works with the same block that was added.
    private let block: AudioObjectPropertyListenerBlock

    package init(
        _ object: AudioObject, _ address: AudioObjectPropertyAddress,
        queue: DispatchQueue, handler: @escaping @Sendable () -> Void
    ) {
        id = object.id
        self.address = address
        self.queue = queue
        block = { _, _ in handler() }
        AudioObjectAddPropertyListenerBlock(id, &self.address, queue, block)
    }

    deinit {
        AudioObjectRemovePropertyListenerBlock(id, &address, queue, block)
    }
}
