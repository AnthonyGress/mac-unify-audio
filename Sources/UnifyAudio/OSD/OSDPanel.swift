import AppKit
import SwiftUI
import UnifyAudioCore

/// Shows the volume in the top-right corner of the active screen, then fades out.
@MainActor
final class OSDPanel {
    private static let margin: CGFloat = 8
    private static let visibleTime: TimeInterval = 1.1

    private let panel: NSPanel
    private let content = NSHostingView(
        rootView: OSDView(deviceName: "", state: VolumeState(level: 0, muted: false)))
    private var hideTimer: Timer?
    /// Whether the panel is shown or fading in, as opposed to hidden or fading out.
    private var isShown = false

    init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: OSDView.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.alphaValue = 0
        panel.contentView = content
    }

    func show(_ status: OutputStatus) {
        content.rootView = OSDView(deviceName: status.deviceName, state: status.state)
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let area = screen.visibleFrame
            panel.setFrame(
                NSRect(
                    x: area.maxX - OSDView.size.width - Self.margin,
                    y: area.maxY - OSDView.size.height - Self.margin,
                    width: OSDView.size.width, height: OSDView.size.height),
                display: true)
        }
        panel.orderFrontRegardless()
        if !isShown {
            isShown = true
            fade(to: 1, duration: 0.12, timing: .easeOut)
        }

        hideTimer?.invalidate()
        let timer = Timer(timeInterval: Self.visibleTime, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func hide() {
        isShown = false
        fade(to: 0, duration: 0.11, timing: .easeInEaseOut) { [weak self] in
            // A key press during the fade brings the panel back.
            guard let self, !isShown else { return }
            panel.orderOut(nil)
        }
    }

    private func fade(
        to alpha: CGFloat, duration: TimeInterval, timing: CAMediaTimingFunctionName,
        completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0.08 : duration
            context.timingFunction = CAMediaTimingFunction(name: timing)
            panel.animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }
}
