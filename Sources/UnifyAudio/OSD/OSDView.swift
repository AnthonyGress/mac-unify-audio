import SwiftUI
import UnifyAudioCore

extension VolumeState {
    var symbolName: String {
        if muted { return "speaker.slash.fill" }
        return switch percent {
        case 0: "speaker.fill"
        case ...33: "speaker.wave.1.fill"
        case ...66: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}

struct OSDView: View {
    static let size = CGSize(width: 300, height: 72)

    var deviceName: String
    var state: VolumeState

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(deviceName)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            HStack(spacing: 8) {
                Image(systemName: state.symbolName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(state.muted ? Color(nsColor: .systemRed).opacity(0.85) : .primary.opacity(0.7))
                    .frame(width: 18, height: 18)
                track
                Text("\(state.percent)%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 12, trailing: 14))
        .frame(width: Self.size.width, height: Self.size.height)
        .background(.regularMaterial, in: shape)
        .overlay {
            shape.strokeBorder(colorScheme == .dark ? .white.opacity(0.08) : .black.opacity(0.15), lineWidth: 1)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22) }

    private var track: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.15))
                if state.level > 0 {
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(4, geometry.size.width * CGFloat(state.level)))
                }
            }
        }
        .frame(height: 4)
        .opacity(state.muted ? 0.5 : 1)
    }
}
