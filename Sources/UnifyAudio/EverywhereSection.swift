import SwiftUI
import UnifyAudioEverywhere

/// The part of the Settings window about playing on AirPlay speakers.
struct EverywhereSection: View {
    var model: SettingsModel
    var chooseSpeakers: () -> Void

    private var status: EverywhereController.Status { model.everywhere }

    var body: some View {
        Section("AirPlay (Experimental)") {
            Toggle(isOn: Binding(get: { model.everywhereEnabled }, set: { model.setEverywhereEnabled($0) })) {
                Text("Play on several AirPlay speakers")
                Text(model.canUseEverywhere || model.everywhereEnabled
                    ? "Adds a sound output named \u{201C}AirPlay Everywhere\u{201D}. It plays 2 seconds late, so it "
                        + "suits music better than video. Turning this on or off takes an administrator "
                        + "password and stops all sound for a moment."
                    : "Not available in this version of macOS.")
            }
            .disabled(model.isChangingEverywhere || !(model.canUseEverywhere || model.everywhereEnabled))

            if model.everywhereEnabled {
                if let problem = status.problem {
                    LabeledContent(problem.explanation) {
                        if let action = problem.actionTitle {
                            Button(action) { model.reinstallEverywhere() }.disabled(model.isChangingEverywhere)
                        }
                    }
                }
                LabeledContent {
                    Button("Choose\u{2026}", action: chooseSpeakers).disabled(!status.isAvailable)
                } label: {
                    Text("AirPlay speakers")
                    Text(status.speakers.isEmpty
                        ? "None. macOS forgets them when UnifyAudio quits."
                        : status.speakers.formatted(.list(type: .and)))
                }
                Picker(selection: Binding(get: { status.localOutputUID }, set: { model.setLocalOutput($0) })) {
                    Text("None").tag(String?.none)
                    ForEach(status.localOutputs) { Text($0.name).tag(Optional($0.id)) }
                    if let uid = status.localOutputUID, !status.localOutputs.contains(where: { $0.id == uid }) {
                        Text("Not connected").tag(Optional(uid))
                    }
                } label: {
                    Text("Also play through")
                }
                Toggle(isOn: Binding(get: { model.syncVolumes }, set: { model.setSyncVolumes($0) })) {
                    Text("Sync volumes")
                    Text("Every AirPlay speaker and the output of this Mac play at the Mac\u{2019}s volume. When off, "
                        + "each keeps its own level. The volume keys then move them all together, and a change on "
                        + "one moves only that one.")
                }
            }
            if let error = model.everywhereError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }
}

extension EverywhereController.Status.Problem {
    var explanation: String {
        switch self {
        case .unsupported: "This version of macOS doesn\u{2019}t allow it anymore"
        case .notInstalled: "AirPlay Everywhere isn\u{2019}t installed"
        case .outdated: "AirPlay Everywhere needs an update"
        case .notResponding: "AirPlay Everywhere isn\u{2019}t sending any sound"
        case .wrongKey: "AirPlay Everywhere doesn\u{2019}t accept this copy of UnifyAudio"
        }
    }

    var actionTitle: String? {
        switch self {
        case .unsupported: nil
        case .outdated: "Update\u{2026}"
        case .notInstalled, .notResponding, .wrongKey: "Reinstall\u{2026}"
        }
    }
}
