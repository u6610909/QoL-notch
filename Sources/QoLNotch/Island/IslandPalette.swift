import SwiftUI

/// The island's own look: white on black in one system face, like the notch it grows from.
/// The theme supplies only the accent and the glow; the script keeps its theme in full.
struct IslandPalette {
    var text = Color.white
    var accent = Color.white
    var glow = Color.blue
    /// The island's own colour, for text that sits on top of the accent.
    var onAccent = Color.black

    init() {}

    init(_ theme: Theme) {
        accent = theme.readableAccent
        glow = theme.glowColour.color
    }

    /// Quieter text: labels, hints, inactive icons.
    var secondary: Color { text.opacity(0.62) }
    /// Faint surfaces behind widgets and chips.
    var fill: Color { text.opacity(0.1) }
    /// Corner radius for tiles that sit against the island's edge: the island's own radius minus the margin (concentric).
    var tileRadius: CGFloat = 14
    /// A surface that sits on a tile: a step lighter, so depth reads on black.
    var raised: Color { text.opacity(0.16) }
    /// Subtle obsidian-glass vertical gradient for tiles and cards.
    var tileFill: LinearGradient {
        LinearGradient(colors: [text.opacity(0.095), text.opacity(0.045)], startPoint: .top, endPoint: .bottom)
    }
    /// Dark backing behind glass tiles so the ambient aura never turns card surfaces muddy.
    var tileBacking: Color { Color.black.opacity(0.32) }
    /// A 0.5pt top-lit specular edge: crisp where overhead light catches, dissolving toward the bottom.
    var hairline: LinearGradient {
        LinearGradient(colors: [text.opacity(0.18), text.opacity(0.04)], startPoint: .top, endPoint: .bottom)
    }
    /// The radius for something inset by `padding` inside a tile.
    func inner(_ padding: CGFloat) -> CGFloat { max(4, tileRadius - padding) }
    /// Outer radius minus padding, kept within a sensible range. Pure, for tests.
    static func concentric(outer: CGFloat, padding: CGFloat) -> CGFloat { min(22, max(8, outer - padding)) }

    /// One optical type scale across every tab: 9.5pt floor, 0.5pt-snapped steps below 16pt
    /// (preserving distinct 12pt subtitles, 13pt body, and 15pt titles), exact sizes >= 16pt.
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let optical = size >= 16 ? size : max(9.5, (size * 2).rounded() / 2)
        return .system(size: optical, weight: weight)
    }

    /// Rounded companion on the same optical scale, for timers, counters, and badges.
    func roundedFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let optical = size >= 16 ? size : max(9.5, (size * 2).rounded() / 2)
        return .system(size: optical, weight: weight, design: .rounded)
    }

    /// A colour as drawn on black: lifted just enough to read.
    static func readable(_ colour: RGBA) -> Color { colour.liftedForBlack().color }
}

extension View {
    /// The standard tile: dark backing + obsidian-glass gradient (or explicit `fill`), continuous radius, 0.5pt specular hairline.
    func islandTile(_ look: IslandPalette, radius: CGFloat? = nil, fill: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius ?? look.tileRadius, style: .continuous)
        return background {
            if let fill {
                shape.fill(fill)
            } else {
                ZStack {
                    shape.fill(look.tileBacking)
                    shape.fill(look.tileFill)
                }
            }
        }
        .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.5))
    }

    /// Fades a scrolling row out at its ends instead of cutting it off.
    func fadedEdges(_ axis: Axis = .horizontal, length: CGFloat = 14) -> some View {
        mask {
            if axis == .horizontal {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: length)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: length)
                }
            } else {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: length)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: length)
                }
            }
        }
    }
}

private struct IslandPaletteKey: EnvironmentKey {
    static let defaultValue = IslandPalette()
}

extension EnvironmentValues {
    var islandPalette: IslandPalette {
        get { self[IslandPaletteKey.self] }
        set { self[IslandPaletteKey.self] = newValue }
    }
}

/// Small pill button used across the island's tabs.
struct IslandChipStyle: ButtonStyle {
    /// Prominent chips take the theme's highlight colour.
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Chip(configuration: configuration, prominent: prominent)
    }

    private struct Chip: View {
        let configuration: ButtonStyleConfiguration
        let prominent: Bool
        @State private var hovering = false
        @Environment(\.islandPalette) private var look
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let colour = prominent ? look.accent : look.text
            let lit = hovering && enabled
            let fillOpacity: Double = configuration.isPressed ? 0.32
                : lit ? (prominent ? 0.28 : 0.19)
                : (prominent ? 0.20 : 0.12)
            let rimOpacity: Double = prominent ? (lit ? 0.48 : 0.35) : (lit ? 0.24 : 0.14)

            configuration.label
                .font(look.font(11.5, .semibold))
                .foregroundStyle(colour)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule(style: .circular).fill(colour.opacity(fillOpacity)))
                .overlay(Capsule(style: .circular).strokeBorder(colour.opacity(rimOpacity), lineWidth: 0.5))
                .contentShape(Capsule(style: .circular))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
                .opacity(configuration.isPressed && reduceMotion ? 0.65 : 1)
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: configuration.isPressed)
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// A soft panel, like a widget, that groups one piece of a tab.
struct IslandCard<Content: View>: View {
    @Environment(\.islandPalette) private var look
    var padding: CGFloat = 10
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .islandTile(look)
    }
}

/// An icon, a line and a hint: what a tab shows before it has anything of its own.
struct IslandNotice: View {
    @Environment(\.islandPalette) private var look
    let icon: String
    let title: String
    let detail: String
    var button: String?
    var action: () -> Void = {}

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(look.accent)
                .frame(width: 52, height: 52)
                .background {
                    ZStack {
                        Circle().fill(look.tileBacking)
                        Circle().fill(look.tileFill)
                        Circle().fill(look.accent.opacity(0.08))
                    }
                }
                .overlay(Circle().strokeBorder(look.hairline, lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(look.font(13, .semibold)).foregroundStyle(look.text)
                Text(detail).font(look.font(11)).foregroundStyle(look.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let button {
                    Button(button, action: action).buttonStyle(IslandChipStyle(prominent: true)).padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
