import Testing
@testable import UnifyAudioCore

@Suite struct OutputSuggestionTests {
    private let left = OutputInfo(uid: "L", name: "Studio Display Speakers", model: "1118", manufacturer: "Apple Inc.")
    private let right = OutputInfo(uid: "R", name: "Studio Display Speakers", model: "1118", manufacturer: "Apple Inc.")
    private let older = OutputInfo(uid: "O", name: "Studio Display Speakers", model: "1114", manufacturer: "Apple Inc.")
    private let dac1 = OutputInfo(uid: "D1", name: "DAC", model: "d", manufacturer: "Acme")
    private let dac2 = OutputInfo(uid: "D2", name: "DAC", model: "d", manufacturer: "Acme")
    private let dual = MultiOutputInfo(uid: "M", name: "Desk", deviceUIDs: ["L", "R"])

    private func find(
        _ outputs: [OutputInfo], _ multiOutputs: [MultiOutputInfo] = [], current: String? = "built-in"
    ) -> OutputSuggestion? {
        OutputSuggestion.find(outputs: outputs, multiOutputs: multiOutputs, currentUID: current)
    }

    @Test func suggestsCreatingADeviceForTwoDisplays() {
        let suggestion = find([left, right])
        #expect(suggestion?.name == "Dual Studio Display Speakers")
        #expect(suggestion?.deviceUIDs == ["L", "R"])
        #expect(suggestion?.needsCreating == true)
    }

    @Test func needsTwoMatchingDevices() {
        #expect(find([]) == nil)
        #expect(find([left]) == nil)
        #expect(find([left, dac1]) == nil)
    }

    @Test func combinesStudioDisplaysOfDifferentGenerations() {
        #expect(find([left, older])?.deviceUIDs == ["L", "O"])
        #expect(find([left, right, older])?.name == "Combined Studio Display Speakers")
    }

    @Test func staysQuietWhenAMultiOutputDeviceIsInUse() {
        #expect(find([left, right], [dual], current: "M") == nil)
        #expect(find([left, right, older], [dual], current: "M") == nil)
    }

    @Test func reusesAnExistingMultiOutputDevice() {
        let suggestion = find([left, right], [dual])
        #expect(suggestion?.existingUID == "M")
        #expect(suggestion?.name == "Desk")
    }

    @Test func ignoresUnrelatedMultiOutputDevices() {
        let other = MultiOutputInfo(uid: "X", name: "X", deviceUIDs: ["L", "built-in"])
        #expect(find([left, right], [other])?.needsCreating == true)
    }

    @Test func prefersDevicesInUseThenStudioDisplays() {
        #expect(find([dac1, dac2, left, right])?.deviceUIDs == ["L", "R"])
        #expect(find([dac1, dac2, left, right], current: "D2")?.deviceUIDs == ["D1", "D2"])
    }

    @Test func keyDoesNotDependOnOrder() {
        #expect(find([left, right])?.key == find([right, left])?.key)
    }
}
