/// What has to be known about an output device to decide whether to combine it.
struct OutputInfo: Equatable {
    var uid: String
    var name: String
    var model: String
    var manufacturer: String

    /// Devices with the same family are meant to play together. Studio Displays of
    /// different generations have different models but belong together.
    var family: String {
        manufacturer.hasPrefix("Apple") && name.hasPrefix("Studio Display") ? "Studio Display" : "\(model)\n\(name)"
    }
}

/// A Multi-Output Device: every device in it plays the same sound.
struct MultiOutputInfo: Equatable {
    var uid: String
    var name: String
    var deviceUIDs: [String]
}

/// A proposal to play through several matching devices at once, such as two displays.
public struct OutputSuggestion: Equatable, Sendable {
    /// The name of the Multi-Output Device to use or create.
    public var name: String
    /// The name the devices share.
    public var deviceName: String
    public var deviceUIDs: [String]
    /// The Multi-Output Device that already combines them, if there is one.
    public var existingUID: String?

    public var needsCreating: Bool { existingUID == nil }
    /// Identifies this set of devices.
    public var key: String { deviceUIDs.sorted().joined(separator: "\n") }

    /// Returns nil when there is nothing to combine or a Multi-Output Device is
    /// already the output. `outputs` must only hold devices that can be combined.
    static func find(
        outputs: [OutputInfo], multiOutputs: [MultiOutputInfo], currentUID: String?
    ) -> OutputSuggestion? {
        guard !multiOutputs.contains(where: { $0.uid == currentUID }) else { return nil }
        let families = Dictionary(grouping: outputs, by: \.family).values
            .filter { $0.count > 1 }
            .sorted { $0[0].family < $1[0].family }
        // Prefer the devices in use, then Studio Displays.
        guard let devices = families.first(where: { $0.contains { $0.uid == currentUID } })
            ?? families.first(where: { $0[0].family == "Studio Display" })
            ?? families.first
        else { return nil }

        let uids = devices.map(\.uid)
        func shared(_ multiOutput: MultiOutputInfo) -> Int { Set(multiOutput.deviceUIDs).intersection(uids).count }
        let existing = multiOutputs.filter { shared($0) > 1 }.max { shared($0) < shared($1) }
        return OutputSuggestion(
            name: existing?.name ?? "\(devices.count == 2 ? "Dual" : "Combined") \(devices[0].name)",
            deviceName: devices[0].name, deviceUIDs: existing?.deviceUIDs ?? uids, existingUID: existing?.uid)
    }
}
