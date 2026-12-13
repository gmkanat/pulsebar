import SwiftUI

/// Consistent macOS card surface with continuous corners and subtle hairline border.
struct SurfaceCardModifier: ViewModifier {
    var tint: Color? = nil
    var cornerRadius: CGFloat = 11

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.quaternary.opacity(0.42))
                    if let tint {
                        LinearGradient(
                            colors: [tint.opacity(0.14), tint.opacity(0.02)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder((tint ?? .primary).opacity(tint == nil ? 0.08 : 0.22), lineWidth: 1)
            )
    }
}

extension View {
    func surfaceCard(tint: Color? = nil, cornerRadius: CGFloat = 11) -> some View {
        modifier(SurfaceCardModifier(tint: tint, cornerRadius: cornerRadius))
    }
}

/// 3-bar Bluetooth RSSI signal indicator.
struct SignalBarsView: View {
    let rssi: Int

    private var activeBars: Int {
        switch rssi {
        case -55...0: return 3
        case -75 ..< -55: return 2
        default: return 1
        }
    }

    private var barColor: Color {
        switch activeBars {
        case 3: return .green
        case 2: return .orange
        default: return .secondary
        }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...3, id: \.self) { level in
                RoundedRectangle(cornerRadius: 1)
                    .fill(level <= activeBars ? barColor : Color.secondary.opacity(0.28))
                    .frame(width: 3, height: CGFloat(level * 3 + 2))
            }
        }
        .accessibilityLabel("Signal strength \(activeBars) of 3")
    }
}

/// 5-segment Heart Rate Zone progress bar with active glow and BPM range tooltip.
struct ZoneProgressBar: View {
    let activeZone: HeartRateZone?
    let maxHR: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(HeartRateZone.allCases, id: \.self) { zone in
                let isActive = activeZone == zone
                Capsule()
                    .fill(zone.color.opacity(isActive ? 1.0 : 0.22))
                    .frame(height: isActive ? 6 : 3.5)
                    .shadow(color: isActive ? zone.color.opacity(0.45) : .clear, radius: 3, y: 0)
                    .animation(.easeInOut(duration: 0.2), value: activeZone)
                    .help("\(zone.rawValue): \(zone.bpmRange(maxHR: maxHR)) BPM")
            }
        }
        .frame(height: 6)
    }
}
