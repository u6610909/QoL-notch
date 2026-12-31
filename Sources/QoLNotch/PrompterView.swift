import SwiftUI

/// The scrolling script, drawn from the current theme. Used inside the island and the floating panel.
struct PrompterContent: View {
    @ObservedObject var model: PrompterModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let theme = model.theme
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                FlowLayout(
                    spacing: CGFloat(theme.fontSize * 0.55),
                    lineSpacing: CGFloat(Theme.lineSpacing),
                    centred: true
                ) {
                    ForEach(model.words) { word in
                        wordView(word, theme: theme)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 90)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.11),
                        .init(color: .black, location: 0.54),
                        .init(color: .clear, location: 0.78),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            )
            .onChange(of: model.current) { _, newValue in
                let target = min(newValue, max(0, model.words.count - 1))
                withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab) {
                    proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: 0.34))
                }
            }
            .onAppear {
                proxy.scrollTo(min(model.current, max(0, model.words.count - 1)), anchor: UnitPoint(x: 0.5, y: 0.34))
            }
        }
        .overlay(alignment: .center) {
            if model.countdown > 0 {
                countdownBadge(theme: theme)
                    .transition(reduceMotion ? .opacity : .focus(6).combined(with: .scale(scale: 0.92)))
            }
        }
        .overlay(alignment: .bottom) {
            hudRail(theme: theme)
        }
        .onHover { hovering in
            let active = hovering
                && model.listening
                && model.followMode == .auto
                && IslandFeature.hoverPauseAutoScroll.isOn
            guard model.hoverPaused != active else { return }
            model.hoverPaused = active
            NotificationCenter.default.post(name: .qolHoverPauseChanged, object: active)
        }
        .onChange(of: model.listening) { _, listening in
            if !listening && model.hoverPaused {
                model.hoverPaused = false
                NotificationCenter.default.post(name: .qolHoverPauseChanged, object: false)
            }
        }
        .onDisappear {
            if model.hoverPaused {
                model.hoverPaused = false
                NotificationCenter.default.post(name: .qolHoverPauseChanged, object: false)
            }
        }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: model.countdown > 0)
        // Words never slide when the typeface or size changes.
        .animation(nil, value: theme.font)
        .animation(nil, value: theme.fontSize)
    }

    @ViewBuilder
    private func wordView(_ word: Word, theme: Theme) -> some View {
        let isCurrent = word.id == model.current
        let spoken = word.id < model.current
        // Other people's lines are dimmed once this Mac's speaker is chosen.
        let othersLine = !model.mySpeaker.isEmpty && word.speaker != nil && word.speaker != model.mySpeaker
        let colour: Color = isCurrent
            ? theme.readableAccent
            : Theme.text.opacity((spoken ? Theme.spokenOpacity : 1) * (othersLine ? 0.55 : 1))

        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if word.speakerStart, let name = word.speaker {
                Text(name)
                    .font(.system(size: max(9, theme.fontSize * 0.48), weight: .bold, design: .rounded))
                    .foregroundStyle(.black.opacity(0.85))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(model.colour(for: name).color))
                    .fixedSize()
            }
            if word.isCue {
                Text(cueLabel(for: word.text))
                    .font(.system(size: max(11, theme.fontSize * 0.56), weight: .medium, design: .rounded).italic())
                    .foregroundStyle(Theme.text.opacity(spoken ? 0.28 : 0.58))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .circular).fill(Color.white.opacity(0.08)))
                    .overlay(Capsule(style: .circular).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            } else {
                Text(word.text)
                    .font(theme.swiftFont)
                    .foregroundStyle(colour)
                    .shadow(color: isCurrent ? theme.readableAccent.opacity(0.45) : .clear, radius: isCurrent ? 8 : 0)
            }
        }
        .paragraphStart(word.paragraphStart)
        .glue(word.glue)
        .id(word.id)
        .onTapGesture { model.jump(to: word.id) }
    }

    private func cueLabel(for text: String) -> String {
        var inner = text
        if inner.hasPrefix("[") { inner.removeFirst() }
        if inner.hasSuffix("]") { inner.removeLast() }
        return inner.trimmingCharacters(in: .whitespaces)
    }

    private func countdownBadge(theme: Theme) -> some View {
        let look = IslandPalette(theme)
        return VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.72))
                    .frame(width: 62, height: 62)
                Circle()
                    .strokeBorder(look.accent.opacity(0.65), lineWidth: 2)
                    .frame(width: 62, height: 62)
                Text("\(model.countdown)")
                    .font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(look.text)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: model.countdown)
            }
            Text("Look at camera · click to skip")
                .font(look.font(10.5, .medium))
                .foregroundStyle(look.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(0.84))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(look.hairline, lineWidth: 0.5)
                )
        }
        .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture { model.skipCountdown() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Starting in \(model.countdown). Click to skip countdown.")
        .accessibilityAddTraits(.isButton)
    }

    private func hudRail(theme: Theme) -> some View {
        let look = IslandPalette(theme)
        let wpmText: String = {
            if let wpm = model.liveWPM { return "\(wpm) wpm" }
            return model.followMode == .auto ? "\(Int(model.autoSpeed.rounded())) wpm" : "— wpm"
        }()

        return HStack(spacing: 8) {
            if model.hideFromCapture {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green.opacity(0.9))
                        .frame(width: 5, height: 5)
                    Image(systemName: "eye.slash.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("Hidden on share")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                }
                .foregroundStyle(Color.white.opacity(0.78))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule(style: .circular).fill(Color.black.opacity(0.62)))
                .overlay(Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5))
            }

            Spacer(minLength: 4)

            if model.listening || model.current > 0 {
                Text(model.hoverPaused ? "Paused on hover" : "\(wpmText) · \(model.formattedETA)")
                    .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(model.hoverPaused ? look.accent : Color.white.opacity(0.78))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule(style: .circular).fill(Color.black.opacity(0.62)))
                    .overlay(Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5))
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .allowsHitTesting(false)
    }
}

/// The prompter as a free panel you can drag anywhere and resize, away from the notch.
struct FloatingPrompterView: View {
    @ObservedObject var model: PrompterModel
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let theme = model.theme
        let radius = IslandState.shared.ear
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        PrompterContent(model: model)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                // Grip: appears on hover. Drag to move, double-click to snap back to the notch.
                Capsule()
                    .fill(Color.white.opacity(0.38))
                    .overlay(
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.5), Color.white.opacity(0.15)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.5
                        )
                    )
                    .frame(width: 36, height: 4)
                    .padding(.vertical, 5)
                    .frame(maxWidth: 80)
                    .contentShape(Rectangle())
                    .opacity(hovering ? 1 : 0)
                    .onTapGesture(count: 2) {
                        NotificationCenter.default.post(name: .qolSnapToNotch, object: nil)
                    }
                    .help("Drag to move. Double-click to snap back to the notch.")
            }
            .overlay(alignment: .topTrailing) {
                if let wordsLeft = model.wordsUntilMyTurn {
                    Text(wordsLeft <= 6 ? "You're next" : "Your turn soon")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.black.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(model.colour(for: model.mySpeaker).color))
                        .padding(8)
                        .transition(reduceMotion ? .opacity : .focus(4).combined(with: .scale(scale: 0.9)))
                        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: wordsLeft <= 6)
                }
            }
            .background {
                ZStack {
                    shape.fill(Color.black)
                    AuraView(colour: theme.glowColour, strength: 1, listening: model.listening)
                        .id(model.themeSwitchID)
                        .transition(.opacity)
                        .clipShape(shape)
                }
            }
            .overlay {
                shape.stroke(NotchShape.shellRim, lineWidth: 1.5)
                    .clipShape(shape)
                    .allowsHitTesting(false)
            }
            .onHover { hovering = $0 }
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: model.wordsUntilMyTurn == nil)
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.theme, value: model.themeSwitchID)
    }
}

/// Shows the island when docked at the notch, or the free panel when detached.
struct PanelRoot: View {
    @ObservedObject var model: PrompterModel

    var body: some View {
        if model.docked {
            IslandView(model: model)
        } else {
            FloatingPrompterView(model: model)
        }
    }
}

extension Notification.Name {
    static let qolSnapToNotch = Notification.Name("qolSnapToNotch")
    static let qolHoverPauseChanged = Notification.Name("qolHoverPauseChanged")
}
