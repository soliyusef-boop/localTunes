import SwiftUI

/// Apple Liquid Glass material helpers & studio ambient backdrop.
/// Follows Apple HIG (`liquid-glass.md`): glass belongs strictly to floating
/// navigation, tabs, and playback controls; content sits cleanly underneath.
struct StudioBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            if !reduceTransparency {
                GeometryReader { geo in
                    Circle()
                        .fill(Color.accentColor.opacity(scheme == .dark ? 0.20 : 0.11))
                        .frame(width: geo.size.width * 0.9, height: geo.size.width * 0.9)
                        .blur(radius: 90)
                        .offset(x: -geo.size.width * 0.18, y: -geo.size.height * 0.14)

                    Circle()
                        .fill(Color(red: 0.92, green: 0.44, blue: 0.26).opacity(scheme == .dark ? 0.12 : 0.08))
                        .frame(width: geo.size.width * 0.7, height: geo.size.width * 0.7)
                        .blur(radius: 95)
                        .offset(x: geo.size.width * 0.45, y: geo.size.height * 0.62)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
    }
}

struct LiquidGlassCapsuleModifier: ViewModifier {
    var cornerRadius: CGFloat = 28
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .background {
                if reduceTransparency {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                } else {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(scheme == .dark ? 0.28 : 0.78),
                                Color.white.opacity(scheme == .dark ? 0.06 : 0.18)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            }
            .shadow(color: .black.opacity(scheme == .dark ? 0.36 : 0.10), radius: 18, x: 0, y: 8)
    }
}

extension View {
    func liquidGlassSurface(cornerRadius: CGFloat = 28) -> some View {
        modifier(LiquidGlassCapsuleModifier(cornerRadius: cornerRadius))
    }
}
