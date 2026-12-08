import AppKit
import Sparkle

/// Checks for new versions with Sparkle. Only release builds have an update feed
/// and key in their Info.plist; in other builds this does nothing.
@MainActor
final class Updater: NSObject, @MainActor SPUStandardUserDriverDelegate {
    let isAvailable = ["SUFeedURL", "SUPublicEDKey"].allSatisfy {
        Bundle.main.object(forInfoDictionaryKey: $0) is String
    }

    /// Called with the new version when a background check finds one, and with nil
    /// once the user has dealt with it.
    var onAvailableVersionChange: ((String?) -> Void)?

    private var controller: SPUStandardUpdaterController?

    func start() {
        guard isAvailable else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        NSApp.activate()
        controller?.checkForUpdates(nil)
    }

    // A menu bar app is rarely in front, so Sparkle's window could open unnoticed
    // behind others. Unless the app is in focus, mark the menu bar icon instead.

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        if !handleShowingUpdate { onAvailableVersionChange?(update.displayVersionString) }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        onAvailableVersionChange?(nil)
    }

    func standardUserDriverWillFinishUpdateSession() {
        onAvailableVersionChange?(nil)
    }
}
