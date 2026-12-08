import AudioToolbox
import CoreAudio
import Foundation

// The app must never cause the purple audio-capture indicator. Everything in this
// module only gets, sets and observes device properties, and creates Multi-Output
// Devices: no audio taps, no input streams, no IO procs.

/// An address of a CoreAudio property, with output-scope helpers.
extension AudioObjectPropertyAddress {
    static func global(_ selector: AudioObjectPropertySelector) -> Self {
        Self(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func output(
        _ selector: AudioObjectPropertySelector,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> Self {
        Self(mSelector: selector, mScope: kAudioObjectPropertyScopeOutput, mElement: element)
    }
}

/// Typed access to the properties of one CoreAudio object.
struct AudioObject: Equatable {
    let id: AudioObjectID

    static let system = AudioObject(id: AudioObjectID(kAudioObjectSystemObject))

    func isSettable(_ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &address)
            && AudioObjectIsPropertySettable(id, &address, &settable) == noErr
            && settable.boolValue
    }

    func get<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, default value: T) -> T? {
        var address = address
        var value = value
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0.baseAddress!)
        }
        return status == noErr ? value : nil
    }

    @discardableResult
    func set<T: BitwiseCopyable>(_ address: AudioObjectPropertyAddress, to value: T) -> Bool {
        var address = address
        return withUnsafeBytes(of: value) {
            AudioObjectSetPropertyData(id, &address, 0, nil, UInt32($0.count), $0.baseAddress!)
        } == noErr
    }

    func string(_ selector: AudioObjectPropertySelector) -> String? { cfValue(selector) as? String }

    func dictionary(_ selector: AudioObjectPropertySelector) -> [String: Any]? {
        cfValue(selector) as? [String: Any]
    }

    private func cfValue(_ selector: AudioObjectPropertySelector) -> CFTypeRef? {
        var address = AudioObjectPropertyAddress.global(selector)
        var value: Unmanaged<CFTypeRef>?
        var size = UInt32(MemoryLayout<Unmanaged<CFTypeRef>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue()
    }

    func objects(_ selector: AudioObjectPropertySelector) -> [AudioObject] {
        var address = AudioObjectPropertyAddress.global(selector)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ids) == noErr else { return [] }
        // The list can shrink between the two calls.
        return ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size).map(AudioObject.init)
    }

    var uid: String? { string(kAudioDevicePropertyDeviceUID) }
    var name: String? { string(kAudioObjectPropertyName) }

    var isAggregate: Bool {
        self.get(.global(kAudioObjectPropertyClass), default: AudioClassID(0)) == kAudioAggregateDeviceClassID
            || self.get(.global(kAudioDevicePropertyTransportType), default: UInt32(0)) == kAudioDeviceTransportTypeAggregate
    }

    static var defaultOutput: AudioObject? {
        system.get(.global(kAudioHardwarePropertyDefaultOutputDevice), default: AudioObjectID(0))
            .flatMap { $0 == kAudioObjectUnknown ? nil : AudioObject(id: $0) }
    }

    static func device(uid: String) -> AudioObject? {
        system.objects(kAudioHardwarePropertyDevices).first { $0.uid == uid }
    }
}

/// Observes one property until it is released.
final class PropertyListener {
    private let id: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let queue: DispatchQueue
    // Kept as a block value: removal only works with the same block that was added.
    private let block: AudioObjectPropertyListenerBlock

    init(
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
