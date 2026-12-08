import AppKit
import UnifyAudioCore

/// The icon to show in the menu bar.
enum MenuBarIcon: String, CaseIterable {
    case unifyAudio
    case sound

    var label: String {
        switch self {
        case .unifyAudio: "UnifyAudio"
        case .sound: "Sound"
        }
    }

    /// `state` is nil while the app isn't controlling the output.
    func image(for state: VolumeState?) -> NSImage? {
        switch self {
        case .unifyAudio: Self.rings(muted: state?.muted ?? false)
        case .sound:
            NSImage(systemSymbolName: state?.symbolName ?? "speaker.wave.2.fill", accessibilityDescription: nil)
        }
    }

    /// The app icon's two overlapping speakers in one color, crossed out when muted.
    private static func rings(muted: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let left = CGRect(x: 1, y: 2.5, width: 11, height: 11)
            let right = left.offsetBy(dx: 7, dy: 0)

            context.saveGState()
            context.addEllipse(in: left)
            context.clip()
            context.addEllipse(in: right)
            context.clip()
            context.fill(left)
            context.restoreGState()

            context.setLineWidth(1.5)
            for circle in [left, right] { context.strokeEllipse(in: circle.insetBy(dx: 0.75, dy: 0.75)) }

            if muted {
                context.setLineCap(.round)
                // Clear a gap around the slash so that it stands out from the rings.
                for (mode, width) in [(.clear, 4.5), (.normal, 1.5)] as [(CGBlendMode, CGFloat)] {
                    context.setBlendMode(mode)
                    context.setLineWidth(width)
                    context.move(to: CGPoint(x: 3.5, y: 14.5))
                    context.addLine(to: CGPoint(x: 16.5, y: 1.5))
                    context.strokePath()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
