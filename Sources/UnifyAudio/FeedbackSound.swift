import AppKit

/// Plays the system's volume "pop" when "Play feedback when volume is changed" is
/// on in Sound settings. Playback only, so it never triggers the capture indicator.
@MainActor
final class FeedbackSound {
    private lazy var sound = NSSound(
        contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff",
        byReference: true)

    func play() {
        guard UserDefaults.standard.bool(forKey: "com.apple.sound.beep.feedback") else { return }
        sound?.stop()
        sound?.play()
    }
}
