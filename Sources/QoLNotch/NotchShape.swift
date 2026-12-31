import SwiftUI

/// The outline of a grown notch: the top edge flares out into the screen edge with
/// small inward curves, and the bottom corners are rounded.
struct NotchShape: Shape {
    var ear: CGFloat = 10
    var radius: CGFloat = 20

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(ear, radius) }
        set { ear = newValue.first; radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let e = max(0, min(ear, rect.width / 2, rect.height))
        let r = max(0, min(radius, (rect.width - e * 2) / 2, rect.height - e))
        let left = rect.minX + e
        let right = rect.maxX - e
        // Cubic Bézier arms: ~0.62 for the concave bezel ears, 0.60 for continuous G2-like bottom corners.
        let earArm: CGFloat = 0.62
        let cornerPull: CGFloat = 1 - 0.60

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        if e > 0 {
            p.addCurve(to: CGPoint(x: left, y: rect.minY + e),
                       control1: CGPoint(x: rect.minX + e * earArm, y: rect.minY),
                       control2: CGPoint(x: left, y: rect.minY + e * (1 - earArm)))
        }
        p.addLine(to: CGPoint(x: left, y: rect.maxY - r))
        if r > 0 {
            p.addCurve(to: CGPoint(x: left + r, y: rect.maxY),
                       control1: CGPoint(x: left, y: rect.maxY - r * cornerPull),
                       control2: CGPoint(x: left + r * cornerPull, y: rect.maxY))
        }
        p.addLine(to: CGPoint(x: right - r, y: rect.maxY))
        if r > 0 {
            p.addCurve(to: CGPoint(x: right, y: rect.maxY - r),
                       control1: CGPoint(x: right - r * cornerPull, y: rect.maxY),
                       control2: CGPoint(x: right, y: rect.maxY - r * cornerPull))
        }
        p.addLine(to: CGPoint(x: right, y: rect.minY + e))
        if e > 0 {
            p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control1: CGPoint(x: right, y: rect.minY + e * (1 - earArm)),
                       control2: CGPoint(x: rect.maxX - e * earArm, y: rect.minY))
        }
        p.closeSubpath()
        return p
    }
}

extension NotchShape {
    /// Dark-on-dark hardware rim highlight: invisible at the top bezel edge,
    /// catching subtle light along the shoulders and bottom curve.
    static let shellRim = LinearGradient(
        stops: [
            .init(color: .white.opacity(0.0), location: 0),
            .init(color: .white.opacity(0.02), location: 0.12),
            .init(color: .white.opacity(0.11), location: 0.52),
            .init(color: .white.opacity(0.15), location: 1),
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    /// Hairline inner rim clipped to this notch outline. Doubles stroke width so the
    /// outer half trims cleanly to `lineWidth` along the inner bezel.
    func rimOverlay(lineWidth: CGFloat = 0.75, opacity: Double = 1) -> some View {
        stroke(Self.shellRim, lineWidth: lineWidth * 2)
            .opacity(opacity)
            .clipShape(self)
            .allowsHitTesting(false)
    }
}

extension View {
    /// Traces a subtle hardware rim inside `shape` so a black shell stays legible on dark wallpapers.
    func notchRim(_ shape: NotchShape, lineWidth: CGFloat = 0.75, opacity: Double = 1) -> some View {
        overlay { shape.rimOverlay(lineWidth: lineWidth, opacity: opacity) }
    }
}

/// Microphone loudness, kept apart from the main model so the glow can animate
/// without redrawing the whole script.
final class VoiceLevel: ObservableObject {
    static let shared = VoiceLevel()
    @Published private(set) var value: Double = 0

    func push(_ level: Double) {
        if Thread.isMainThread {
            apply(level)
        } else {
            DispatchQueue.main.async { [weak self] in self?.apply(level) }
        }
    }

    private func apply(_ level: Double) {
        value = level == 0 ? 0 : value * 0.55 + level * 0.45
    }
}

/// A soft dual-layer ambient wash bathing the bottom rim of the panel without creating a bright hotspot behind text.
struct AuraView: View {
    @ObservedObject private var level = VoiceLevel.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let colour: RGBA
    let strength: Double
    let listening: Bool

    var body: some View {
        // Gentle lift for the inner wash (26% toward white) so it stays atmospheric, never milky.
        let core = Color(.sRGB,
                         red: colour.r + (1 - colour.r) * 0.26,
                         green: colour.g + (1 - colour.g) * 0.26,
                         blue: colour.b + (1 - colour.b) * 0.26,
                         opacity: 1)
        let base = colour.color
        let voice = listening ? level.value : 0

        GeometryReader { geo in
            ZStack {
                Ellipse()
                    .fill(
                        EllipticalGradient(
                            stops: [
                                .init(color: base.opacity(0.62), location: 0),
                                .init(color: base.opacity(0.36), location: 0.48),
                                .init(color: base.opacity(0), location: 1),
                            ],
                            center: .center
                        )
                    )
                    .frame(width: geo.size.width * 0.84, height: geo.size.height * 0.94)
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.08 * voice)
                    .position(x: geo.size.width / 2, y: geo.size.height * 1.10)
                    .blur(radius: 26)

                Ellipse()
                    .fill(
                        EllipticalGradient(
                            stops: [
                                .init(color: core.opacity(0.48), location: 0),
                                .init(color: base.opacity(0.24), location: 0.52),
                                .init(color: base.opacity(0), location: 1),
                            ],
                            center: .center
                        )
                    )
                    .frame(width: geo.size.width * 0.58, height: geo.size.height * 0.62)
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.12 * voice)
                    .position(x: geo.size.width / 2, y: geo.size.height * 1.12)
                    .blur(radius: 22)
            }
            .opacity(strength * (listening ? 0.68 + 0.20 * voice : 0.62))
            .animation(reduceMotion ? IslandMotion.reduced : .easeOut(duration: 0.22), value: level.value)
        }
        .allowsHitTesting(false)
    }
}
