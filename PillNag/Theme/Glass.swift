import SwiftUI

struct CardGlass: ViewModifier {
    @Environment(\.theme) private var theme
    var cornerRadius: CGFloat
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        content.glassEffect(theme.glass(tint: tint, interactive: interactive), in: .rect(cornerRadius: cornerRadius))
    }
}

struct CapsuleGlass: ViewModifier {
    @Environment(\.theme) private var theme
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        content.glassEffect(theme.glass(tint: tint, interactive: interactive), in: .capsule)
    }
}

extension View {
    /// Rounded-rect Liquid Glass card using the app theme.
    func cardGlass(cornerRadius: CGFloat = 26, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(CardGlass(cornerRadius: cornerRadius, tint: tint, interactive: interactive))
    }

    /// Capsule Liquid Glass using the app theme.
    func capsuleGlass(tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(CapsuleGlass(tint: tint, interactive: interactive))
    }
}

/// A wash of sky behind the top of each screen, fading into a neutral reading surface.
struct AppBackground: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let night = scheme == .dark
        let base = Color(hex: night ? "#0B101C" : "#F2F5FB")
        let light = theme.glassTint ?? Color(hex: night ? "#31BDC9" : "#73DFDF")
        ZStack(alignment: .top) {
            base
            MeshGradient(width: 3, height: 3, points: [
                [0, 0], [0.68, 0], [1, 0],
                [0, 0.46], [0.6, 0.36], [1, 0.69],
                [0, 1], [0.5, 1], [1, 1]
            ], colors: [
                theme.accent.opacity(0.56), light.opacity(0.48), light.opacity(0.82),
                base, theme.accent.opacity(0.38), Color(hex: "#FFA581").opacity(0.52),
                base, base, base
            ])
            .opacity(night ? 0.58 : 0.86)
            .frame(height: 520)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Minute ticks around the medication artwork. The hand shows the scheduled minute.
struct DoseDial<Artwork: View>: View {
    let tint: Color
    let size: CGFloat
    var minute: Int = 0
    @ViewBuilder var artwork: () -> Artwork

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.12).gradient)
            Circle().strokeBorder(.white.opacity(0.32), lineWidth: 1)
            ForEach(0..<60, id: \.self) { i in
                let major = i.isMultiple(of: 5)
                Capsule()
                    .fill(Color.primary.opacity(major ? 0.38 : 0.14))
                    .frame(width: major ? 1.6 : 1, height: size * (major ? 0.07 : 0.032))
                    .offset(y: -size * 0.43)
                    .rotationEffect(.degrees(Double(i) * 6))
            }
            Circle().fill(tint).frame(width: 8, height: 8)
                .offset(y: -size * 0.43)
                .rotationEffect(.degrees(Double(minute) * 6))
            artwork()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Eyebrow: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        Text(title.uppercased())
            .font(.caption2.weight(.bold))
            .tracking(1.6)
            .foregroundStyle(.secondary)
    }
}
