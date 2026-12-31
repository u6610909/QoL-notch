import SwiftUI

/// The island: rests inside the notch, grows open on hover or while you are reading.
struct IslandView: View {
    @ObservedObject var model: PrompterModel
    @ObservedObject private var island = IslandState.shared
    @ObservedObject private var timer = TimerModule.shared
    @ObservedObject private var media = MediaModule.shared
    @ObservedObject private var caffeine = CaffeineModule.shared
    @ObservedObject private var style = IslandLook.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Namespace private var strip

    /// How content arrives when the island opens: it grows and comes into focus, or only fades when motion is reduced.
    private var enter: AnyTransition {
        reduceMotion ? .opacity : .focus().combined(with: .scale(scale: 0.9, anchor: .top))
    }

    /// How one tab replaces another: the new one slides in from the side it lives on.
    private var slide: AnyTransition {
        reduceMotion ? .opacity : .focus(5).combined(with: .offset(x: 16 * island.tabDirection))
    }

    static func hasActivity(timer: TimerModule, media: MediaModule, caffeine: CaffeineModule = .shared) -> Bool {
        timer.isActive || timer.finished || media.isPlaying || caffeine.isActive
    }

    var body: some View {
        let theme = model.theme
        let expanded = island.isExpanded(listening: model.listening)
        let tab = island.shownTab
        let prompting = expanded && tab == .prompter
        let size = island.size(listening: model.listening, hasActivity: Self.hasActivity(timer: timer, media: media, caffeine: caffeine))
        let ear = expanded ? island.ear : IslandState.collapsedEar
        // By default the bottom corners take the size of the curves that flare into the screen edge.
        let radius = island.ear
        let peek = island.peek
        // A peek with a line underneath is taller, so its corners round a little more.
        let shape = NotchShape(ear: ear, radius: expanded ? radius : (peek?.detail != nil ? 13 : 9))
        let palette = Self.palette(theme, islandRadius: radius)

        ZStack(alignment: .top) {
            // The island is black, like the notch it grows from. Only the script wears the theme's own surface.
            // The script's surface is always solid, so a see-through theme never turns the island grey.
            shape.fill(Color.black)
            // Behind the script the glow is the theme's own and follows the voice. Behind the tools it is
            // the user's choice: off, the theme's colour, or the colour of the cover that is playing.
            let coverGlow = style.glow == .cover && !island.greeting && (tab == .media || tab == .home) && media.hasTrack
                ? media.artworkColour : nil
            let glowStrength: Double = prompting ? 1
                : style.glow == .off ? 0
                : coverGlow != nil ? 0.5 : 0.25
            if expanded && glowStrength > 0 {
                AuraView(colour: coverGlow ?? theme.glowColour, strength: glowStrength, listening: model.listening)
                    // A new identity on each theme switch, so the old glow fades out while the new one fades in.
                    .id(model.themeSwitchID)
                    .clipShape(shape)
                    .transition(.opacity)
            }
            Group {
                if expanded {
                    expandedContent(tab: island.greeting ? .home : tab)
                        .transition(.asymmetric(
                            insertion: enter.animation(reduceMotion ? IslandMotion.reduced : IslandMotion.arrive),
                            removal: (reduceMotion ? AnyTransition.opacity : .focus(6)).animation(IslandMotion.leave)
                        ))
                } else if let peek {
                    PeekView(peek: peek, notchWidth: island.notchWidth, inset: island.inset)
                        .id(peek.id)
                        .transition(reduceMotion ? .opacity : .focus(5).combined(with: .scale(scale: 0.86)))
                } else {
                    CollapsedActivity(notchWidth: island.notchWidth)
                        .transition(.opacity.animation(reduceMotion ? IslandMotion.reduced : IslandMotion.arrive))
                }
            }
            .environment(\.islandPalette, palette)
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.peekIn, value: peek?.id)
            .padding(.horizontal, ear)
            .frame(width: size.width, height: size.height, alignment: .top)
        }
        .frame(width: size.width, height: size.height)
        // Clip everything to the island so content fading out never spills past its edge.
        .clipShape(shape)
        .notchRim(shape)
        .onDrop(of: [.fileURL], isTargeted: $island.dropTargeted) { providers in
            guard ShelfModule.shared.accept(providers) else { return false }
            island.noteDrop()
            island.open(.shelf)
            return true
        }
        // Opening bounces a little; closing is quick and flat; the resting notch stretches softly for an activity.
        // The closest of these to fire wins, so opening and closing never borrow the stretch's bounce.
        // Switching theme cross-fades the accent and glow; the settings window's own animations cannot reach this panel.
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.theme, value: model.themeSwitchID)
        .animation(reduceMotion ? IslandMotion.reduced : expanded ? IslandMotion.open : IslandMotion.close, value: expanded)
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.stretch,
                   value: Self.hasActivity(timer: timer, media: media, caffeine: caffeine))
        // A peek widens with its own spring and settles without bounce; everything else uses the open spring.
        .animation(reduceMotion ? IslandMotion.reduced
                   : peek != nil ? IslandMotion.peekIn
                   : island.peekSettling ? IslandMotion.peekOut : IslandMotion.open, value: size)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// The island's palette, with tile corners running parallel to the island's own bottom corners.
    private static func palette(_ theme: Theme, islandRadius: CGFloat) -> IslandPalette {
        var palette = IslandPalette(theme)
        // 12 is the bottom margin between the tiles and the island's edge.
        palette.tileRadius = IslandPalette.concentric(outer: islandRadius, padding: 12)
        return palette
    }

    @ViewBuilder
    private func expandedContent(tab: IslandTab) -> some View {
        let browsing = island.browsing && !island.greeting
        VStack(spacing: 0) {
            // The strip beside the notch: three tools on each side, hugging the notch, with the
            // prompter's controls at the far ends. Everything else opens from More.
            let pins = island.pinnedTabs
            let half = (pins.count + 1) / 2
            let ink = tab == .prompter ? Theme.text : Color.white
            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    if tab == .prompter && !island.showingMore {
                        stripButton(model.listening ? "pause.fill" : model.followMode.startIcon,
                                    model.followMode == .auto ? "Start or pause scrolling" : "Start or pause listening", ink) {
                            NotificationCenter.default.post(name: .qolToggleListening, object: nil)
                        }
                        stripButton("arrow.counterclockwise", "Restart from the top", ink) { model.restart() }
                    }
                    Spacer(minLength: 4)
                    ForEach(pins.prefix(half)) { tabButton($0, current: tab, ink) }
                }
                .padding(.trailing, 6)
                .frame(maxWidth: .infinity)
                .opacity(browsing ? 1 : 0)

                Color.clear.frame(width: island.notchWidth)

                HStack(spacing: 2) {
                    if browsing {
                        ForEach(pins.dropFirst(half)) { tabButton($0, current: tab, ink) }
                        if !island.moreTabs.isEmpty {
                            StripToggleButton(
                                icon: "ellipsis",
                                title: "More tools",
                                on: island.showingMore || !pins.contains(tab),
                                ink: ink,
                                activeTint: ink,
                                namespace: strip
                            ) {
                                island.showingMore.toggle()
                            }
                        }
                        Spacer(minLength: 4)
                        if tab == .prompter && !island.showingMore {
                            stripButton(island.pinned ? "pin.fill" : "pin", "Keep the prompter open", ink) {
                                island.pinned.toggle()
                            }
                        }
                        stripButton("chevron.up", "Close", ink) { island.collapse() }
                    } else if let wordsLeft = model.wordsUntilMyTurn {
                        Spacer(minLength: 0)
                        Text(wordsLeft <= 6 ? "You're next" : "Your turn soon")
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.black.opacity(0.85))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(model.colour(for: model.mySpeaker).color))
                            .fixedSize()
                            .transition(reduceMotion ? .opacity : .focus(4).combined(with: .scale(scale: 0.9)))
                            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: wordsLeft <= 6)
                    }
                }
                .padding(.leading, 6)
                .frame(maxWidth: .infinity)
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: model.wordsUntilMyTurn == nil)
            }
            .frame(height: island.inset)

            Group {
                if island.greeting {
                    WelcomeView().id(island.greetRun)
                } else if island.showingMore {
                    MoreTools().transition(enter)
                } else {
                switch tab {
                case .prompter:
                    // Keep the reading width fixed so the lines do not reflow when the island widens on hover.
                    PrompterContent(model: model)
                        .frame(width: island.prompterWidth - island.ear * 2)
                case .home: HomeTab()
                case .media: MediaTab()
                case .calendar: CalendarTab()
                case .mirror: MirrorTab()
                case .notes: LockGate(name: "Notes") { NotesTab(model: model) }
                case .shelf: ShelfTab()
                case .timer: TimerTab()
                case .clipboard: LockGate(name: "Clipboard") { ClipboardTab() }
                case .apps: AppsTab()
                case .shortcuts: ShortcutsTab()
                }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // One view at a time: the old one goes, then the new one grows in.
            .id(island.showingMore ? "more" : tab.rawValue)
            .transition(.asymmetric(insertion: slide.animation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab.delay(0.05)),
                                    removal: .opacity.animation(IslandMotion.leave)))
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab, value: tab)
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab, value: island.showingMore)
        }
    }

    private func tabButton(_ item: IslandTab, current: IslandTab, _ ink: Color) -> some View {
        let on = item == current && !island.showingMore
        let activeTint = item == .prompter ? model.theme.readableAccent : ink
        return StripToggleButton(icon: item.icon, title: item.title, on: on, ink: ink,
                                 activeTint: activeTint, namespace: strip) {
            island.tab = item
        }
    }

    private func stripButton(_ icon: String, _ help: String, _ ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(ink.opacity(0.7))
                .frame(width: 22, height: 22)
                .contentTransition(.symbolEffect(.replace))
                .swapBlur(icon)
                .contentShape(Rectangle())
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: icon)
        }
        .buttonStyle(IslandPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

/// A tool toggle in the top strip: rides inside a compact sliding translucent capsule pill when active.
private struct StripToggleButton: View {
    let icon: String
    let title: String
    let on: Bool
    let ink: Color
    let activeTint: Color
    let namespace: Namespace.ID
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? activeTint : ink.opacity(hovering ? 0.88 : 0.58))
                .frame(width: 25, height: 22)
                .contentTransition(.symbolEffect(.replace))
                .background {
                    if on {
                        Capsule()
                            .fill(ink.opacity(0.14))
                            .overlay(
                                Capsule().strokeBorder(
                                    LinearGradient(
                                        colors: [ink.opacity(0.18), ink.opacity(0.05)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 0.5
                                )
                            )
                            .matchedGeometryEffect(id: "tabPill", in: namespace)
                    } else if hovering {
                        Capsule().fill(ink.opacity(0.07))
                    }
                }
                .contentShape(Capsule())
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab, value: on)
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        }
        .buttonStyle(IslandPressStyle(highlight: false))
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The tools that are not pinned beside the notch, as labelled tiles.
private struct MoreTools: View {
    @ObservedObject private var island = IslandState.shared

    var body: some View {
        HStack(spacing: 8) {
            ForEach(island.moreTabs) { tab in
                MoreToolTile(tab: tab, isSelected: tab == island.tab) {
                    island.tab = tab
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

private struct MoreToolTile: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    let tab: IslandTab
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.tileRadius, style: .continuous)
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: tab.icon).font(.system(size: 20, weight: .medium))
                Text(tab.title).font(look.font(11, isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? look.accent : look.text.opacity(hovering ? 1 : 0.9))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    shape.fill(look.tileBacking)
                    shape.fill(look.tileFill)
                    if isSelected {
                        shape.fill(look.accent.opacity(hovering ? 0.14 : 0.09))
                    } else if hovering {
                        shape.fill(look.text.opacity(0.06))
                    }
                }
            }
            .overlay {
                if isSelected {
                    shape.strokeBorder(look.accent.opacity(hovering ? 0.55 : 0.42), lineWidth: 0.75)
                } else if hovering {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [look.text.opacity(0.28), look.text.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                } else {
                    shape.strokeBorder(look.hairline, lineWidth: 0.5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isSelected {
                    Circle()
                        .fill(look.accent)
                        .frame(width: 5, height: 5)
                        .padding(9)
                }
            }
            .contentShape(shape)
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        }
        .buttonStyle(IslandPressStyle(highlight: false))
        .onHover { hovering = $0 }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Collapsed live activity

/// What shows either side of the notch while the island is resting.
private struct CollapsedActivity: View {
    let notchWidth: CGFloat
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var timer = TimerModule.shared
    @ObservedObject private var media = MediaModule.shared
    @ObservedObject private var caffeine = CaffeineModule.shared
    @AppStorage("vinylArtwork") private var vinyl = true

    private var mediaTint: Color {
        media.artworkColour?.liftedForBlack().color ?? look.accent
    }

    var body: some View {
        let popTransition: AnyTransition = reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)
        HStack(spacing: 0) {
            Group {
                if timer.isActive || timer.finished {
                    Image(systemName: timer.finished ? "bell.fill" : "timer")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(timer.finished ? Color.orange : Color.white.opacity(0.85))
                        .contentTransition(.symbolEffect(.replace))
                        .swapBlur(timer.finished)
                } else if media.isPlaying {
                    if media.artwork != nil, vinyl {
                        VinylArtwork(size: 20).transition(popTransition)
                    } else if let artwork = media.artwork {
                        Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 18, height: 18)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(mediaTint)
                    }
                } else if caffeine.isActive {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(look.accent)
                        .transition(popTransition)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 8)

            Color.clear.frame(width: notchWidth)

            Group {
                if timer.isActive || timer.finished {
                    Text(timer.finished ? "Done" : TimerModule.clock(timer.remaining))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: timer.remaining.rounded(.up))
                        .foregroundStyle(timer.finished ? Color.orange : Color.white.opacity(0.85))
                } else if media.isPlaying {
                    PlayingBars(colour: mediaTint).transition(popTransition)
                } else if caffeine.isActive {
                    if let expiresAt = caffeine.expiresAt {
                        TimelineView(.everyMinute) { context in
                            Text(CaffeineModule.formatRemaining(max(0, ceil(expiresAt.timeIntervalSince(context.date)))))
                                .font(look.roundedFont(11, .semibold))
                                .monospacedDigit()
                                .foregroundStyle(look.accent)
                                .lineLimit(1)
                        }
                        .transition(popTransition)
                    } else {
                        Text("Awake")
                            .font(look.roundedFont(11, .semibold))
                            .foregroundStyle(look.accent)
                            .lineLimit(1)
                            .transition(popTransition)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 8)
        }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.stretch.delay(0.08), value: media.isPlaying)
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.stretch.delay(0.08), value: timer.isActive)
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.stretch.delay(0.08), value: caffeine.isActive)
    }
}

/// Four little bars that bounce while music plays.
private struct PlayingBars: View {
    let colour: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let restingHeights: [CGFloat] = [5.5, 11, 7.5, 9.5]
    private static let speeds: [Double] = [3.1, 4.3, 3.6, 4.9]
    private static let phases: [Double] = [0.0, 1.4, 2.7, 4.1]

    var body: some View {
        if reduceMotion {
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<4, id: \.self) { i in
                    Capsule()
                        .fill(colour)
                        .frame(width: 2.5, height: Self.restingHeights[i])
                }
            }
            .frame(height: 14)
        } else {
            TimelineView(.animation(minimumInterval: 0.05)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<4, id: \.self) { i in
                        let wave = 0.5 + 0.5 * sin(t * Self.speeds[i] + Self.phases[i])
                        let ripple = 0.5 + 0.5 * cos(t * (Self.speeds[i] * 0.53) + Self.phases[i] * 0.7)
                        let level = 0.15 + 0.85 * (wave * 0.65 + ripple * 0.35)
                        Capsule()
                            .fill(colour)
                            .frame(width: 2.5, height: 3.5 + 9.0 * level)
                    }
                }
                .frame(height: 14)
            }
        }
    }
}

// MARK: - Tabs

private struct MediaTab: View {
    @Environment(\.islandPalette) private var look
    @ObservedObject private var media = MediaModule.shared
    @AppStorage("vinylArtwork") private var vinyl = true

    var body: some View {
        HStack(spacing: 14) {
            if vinyl { VinylArtwork(size: 96).padding(.trailing, 8) } else { Artwork(size: 76) }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(media.hasTrack ? media.title : "Nothing playing")
                        .font(look.font(15, .semibold))
                        .foregroundStyle(look.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if media.hasTrack && !media.source.isEmpty {
                        Text(media.source)
                            .font(look.font(9.5, .medium))
                            .foregroundStyle(look.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 6.5).padding(.vertical, 2)
                            .background(Capsule().fill(look.fill))
                            .overlay(Capsule().strokeBorder(look.hairline, lineWidth: 0.5))
                            .fixedSize()
                    }
                    MediaButton(icon: "arrow.up.left.and.arrow.down.right", label: "Show full screen", size: 11) {
                        NowPlayingScreen.shared.open()
                    }
                }
                Text(media.hasTrack ? media.artist : "Play something in Music, Spotify, Chrome or Safari")
                    .font(look.font(12))
                    .foregroundStyle(look.secondary)
                    .lineLimit(1)
                ScrubBar()
                    .padding(.top, 3)
                HStack(spacing: 14) {
                    MediaButton(icon: "shuffle", label: media.canShuffle ? "Shuffle" : "Shuffle is not available for this app",
                                size: 11, active: media.shuffle == true) { media.toggleShuffle() }
                        .disabled(!media.canShuffle)
                    Spacer(minLength: 0)
                    MediaButton(icon: "backward.fill", label: "Previous track") { media.previous() }
                    PlayPauseButton(isPlaying: media.isPlaying) { media.playPause() }
                    MediaButton(icon: "forward.fill", label: "Next track") { media.next() }
                    Spacer(minLength: 0)
                    MediaButton(icon: "repeat", label: media.canShuffle ? "Repeat" : "Repeat is not available for this app",
                                size: 11, active: media.repeating == true) { media.toggleRepeat() }
                        .disabled(!media.canShuffle)
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
    }
}

private struct PlayPauseButton: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    let isPlaying: Bool
    let action: () -> Void

    var body: some View {
        let icon = isPlaying ? "pause.fill" : "play.fill"
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(look.text)
                .offset(x: isPlaying ? 0 : 1)
                .frame(width: 34, height: 34)
                .background {
                    Circle().fill(hovering ? look.raised : look.fill)
                }
                .overlay {
                    Circle().strokeBorder(look.hairline, lineWidth: 0.5)
                }
                .contentTransition(.symbolEffect(.replace))
                .swapBlur(icon)
                .contentShape(Circle())
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: icon)
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        }
        .buttonStyle(IslandPressStyle(highlight: false))
        .onHover { hovering = $0 }
        .help("Play or pause")
        .accessibilityLabel("Play or pause")
    }
}

/// The track's progress. Drag or click anywhere on it to jump.
struct ScrubBar: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var media = MediaModule.shared
    @State private var dragging: Double?
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let hasDuration = media.duration > 0
            let isDragging = dragging != nil
            let position = dragging ?? media.position(at: context.date)
            let fraction = hasDuration ? min(1, max(0, position / media.duration)) : 0
            let trackHeight: CGFloat = isDragging ? 7 : (hovering && hasDuration ? 6 : 4)
            let showThumb = (hovering || isDragging) && hasDuration
            let thumbSize: CGFloat = isDragging ? 11 : 9

            HStack(spacing: 7) {
                Text(Self.clock(position)).lineLimit(1).fixedSize().frame(minWidth: 34, alignment: .leading)
                GeometryReader { geo in
                    let fillWidth = fraction > 0 ? max(trackHeight, geo.size.width * fraction) : 0
                    let thumbOffset = min(
                        max(0, geo.size.width * fraction - thumbSize / 2),
                        max(0, geo.size.width - thumbSize)
                    )
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(look.fill)
                            .frame(height: trackHeight)
                        Capsule()
                            .fill(look.accent)
                            .frame(width: fillWidth, height: trackHeight)
                        if showThumb {
                            Circle()
                                .fill(look.text)
                                .frame(width: thumbSize, height: thumbSize)
                                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                                .offset(x: thumbOffset)
                                .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.6)))
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: isDragging)
                    .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
                    .onHover { hovering = $0 }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard hasDuration else { return }
                                dragging = media.duration * min(1, max(0, value.location.x / geo.size.width))
                            }
                            .onEnded { _ in
                                if let target = dragging { media.seek(to: target) }
                                dragging = nil
                            }
                    )
                }
                .frame(height: 14)
                Text(hasDuration ? Self.clock(media.duration) : "–:––").lineLimit(1).fixedSize().frame(minWidth: 34, alignment: .trailing)
            }
            .font(look.font(9.5, .medium))
            .monospacedDigit()
            .foregroundStyle(look.secondary)
            .opacity(hasDuration ? 1 : 0.5)
        }
        .accessibilityLabel("Track progress")
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

private struct TimerTab: View {
    @Environment(\.islandPalette) private var look
    @ObservedObject private var timer = TimerModule.shared
    @AppStorage("timerChime") private var chime = "Glass"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .leading) {
                    if timer.finished {
                        Text("Done").font(look.roundedFont(54, .semibold)).foregroundStyle(look.accent)
                            .transition(reduceMotion ? .opacity : .focus(6).combined(with: .scale(scale: 0.9, anchor: .leading)))
                    } else {
                        // Each digit rolls to the next as it changes, like the system's own timers.
                        Text(TimerModule.clock(timer.remaining))
                            .font(.system(size: 54, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(look.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: timer.remaining.rounded(.up))
                    }
                }
                .frame(height: 60, alignment: .leading)
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab, value: timer.finished)
                // How much of the timer is left.
                GeometryReader { geo in
                    let fraction = timer.total > 0 ? min(1, max(0, timer.remaining / timer.total)) : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(look.fill)
                        Capsule()
                            .fill(look.accent)
                            .frame(width: geo.size.width * fraction)
                            .shadow(color: look.accent.opacity(timer.isActive || timer.finished ? 0.32 : 0), radius: 3)
                            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.level, value: fraction)
                    }
                }
                .frame(height: 4.5)
                .accessibilityHidden(true)
            }
            .frame(width: 200, alignment: .leading)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    ForEach([1, 5, 10, 25], id: \.self) { minutes in
                        let isSelected = timer.total > 0 && timer.total == Double(minutes * 60)
                        Button("\(minutes)m") { timer.start(minutes: Double(minutes)) }
                            .buttonStyle(IslandChipStyle(prominent: isSelected))
                            .accessibilityLabel("Start \(minutes) minute timer")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                HStack(spacing: 6) {
                    if timer.isRunning {
                        Button("Pause") { timer.pause() }.buttonStyle(IslandChipStyle(prominent: true))
                    } else if timer.remaining > 0 {
                        Button("Resume") { timer.resume() }.buttonStyle(IslandChipStyle(prominent: true))
                    }
                    if timer.total > 0 || timer.finished {
                        Button("Reset") { timer.reset() }.buttonStyle(IslandChipStyle())
                    }
                    Button {
                        let all = TimerModule.chimes
                        chime = all[((all.firstIndex(of: chime) ?? 0) + 1) % all.count]
                        TimerModule.playChime()
                    } label: {
                        Label(chime, systemImage: chime == "None" ? "bell.slash" : "bell")
                            .contentTransition(.symbolEffect(.replace))
                            .swapBlur(chime)
                    }
                    .buttonStyle(IslandChipStyle())
                    .help("The sound when the timer ends. Click to hear the next one.")
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
    }
}

extension Notification.Name {
    static let qolToggleListening = Notification.Name("qolToggleListening")
    static let qolFloat = Notification.Name("qolFloat")
}
