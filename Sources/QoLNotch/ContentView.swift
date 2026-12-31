import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// The main window: write the script, shape the look, and control the prompter.
struct ContentView: View {
    @ObservedObject var model: PrompterModel
    var toggleListening: () -> Void
    @State private var tab = Tab.script
    @Namespace private var tabBar
    @AppStorage(IslandFeature.prompterCountdown.rawValue) private var prompterCountdown = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private enum Tab: String, CaseIterable, Identifiable {
        case script = "Script"
        case rehearse = "Rehearse"
        case remote = "Remote"
        case theme = "Theme"
        case island = "Island"
        var id: String { rawValue }

        var icon: String {
            switch self {
            case .script: "doc.text"
            case .rehearse: "waveform"
            case .remote: "iphone"
            case .theme: "paintpalette"
            case .island: "rectangle.topthird.inset.filled"
            }
        }
    }

    private let languages: [(id: String, name: String)] = [
        ("auto", "Auto (match script)"),
        ("en-US", "English (US)"),
        ("en-GB", "English (UK)"),
        ("th-TH", "ไทย"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            tabStrip
            Divider()

            Group {
                switch tab {
                case .script:
                    scriptCard
                case .rehearse:
                    RehearseView(model: model)
                case .theme:
                    ThemeView(model: model)
                case .island:
                    IslandSettingsView()
                case .remote:
                    RemoteView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            controlDeck
        }
    }

    // MARK: Studio Tab Strip

    private var tabStrip: some View {
        HStack {
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(Tab.allCases) { item in
                    TabBarPill(
                        title: item.rawValue,
                        icon: item.icon,
                        selected: tab == item,
                        namespace: tabBar,
                        reduceMotion: reduceMotion
                    ) {
                        withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab) {
                            tab = item
                        }
                    }
                }
            }
            .padding(3)
            .background {
                Capsule(style: .circular)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055))
                    .overlay(Capsule(style: .circular).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: Studio Script Card

    private var scriptCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    NoteImporter.pick(into: model)
                } label: {
                    Label("Import Note…", systemImage: "square.and.arrow.down")
                }
                .controlSize(.small)

                if let name = model.sourceName {
                    Button {
                        do { try model.reloadNote() }
                        catch { model.status = "Could not reload \(name): \(error.localizedDescription)" }
                    } label: {
                        Label("Reload", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                    .help("Reload \(name)")
                }

                HStack(spacing: 3) {
                    Image(systemName: "at")
                        .font(.system(size: 10, weight: .semibold))
                    Text("Speaker: · [cue]")
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background {
                    Capsule(style: .circular)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
                        .overlay(Capsule(style: .circular).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5))
                }
                .help("Start a line with @Name: to mark speakers. Wrap stage directions like [pause] in brackets so Voice Follow skips them.")

                Spacer(minLength: 8)

                Text(scriptSummaryText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background {
                        Capsule(style: .circular)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
                            .overlay(Capsule(style: .circular).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5))
                    }
                    .help(model.followMode == .auto
                          ? "Estimated speaking time at \(Int(model.autoSpeed)) wpm."
                          : "Estimated speaking time at 140 wpm.")
            }
            .disabled(model.listening)

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(colorScheme == .dark ? 0.6 : 0.92))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.2 : 0.04), radius: 3, y: 1)

                TextEditor(text: $model.text)
                    .font(.system(size: 14, design: .monospaced))
                    .lineSpacing(4)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .disabled(model.listening)
                    .opacity(model.listening ? 0.72 : 1)
                    .accessibilityLabel("Script editor")
                    .help("Write or paste your script. Start a line with @Name: to mark speakers and use [pause] for stage directions.")
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.1), lineWidth: 0.5)
            }
        }
        .padding(14)
    }

    // MARK: Prompter Control Deck

    private var controlDeck: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: toggleListening) {
                    Label(model.listening ? "Pause" : "Start",
                          systemImage: model.listening ? "pause.fill" : model.followMode.startIcon)
                        .frame(minWidth: 64)
                }
                .buttonStyle(.borderedProminent)
                .tint(model.listening ? .orange : .accentColor)

                Button {
                    model.restart()
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Label("Restart", systemImage: "arrow.counterclockwise")
                        Image(systemName: "arrow.counterclockwise")
                    }
                }
                .help("Restart from top (⌘R)")
                .accessibilityLabel("Restart")

                Picker("Mode", selection: $model.followMode) {
                    Text("Voice").tag(FollowMode.voice)
                    Text("Auto").tag(FollowMode.auto)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(model.listening)
                .help("Voice Follow moves the script as you speak. Auto Scroll moves it on its own at the speed you set.")

                if model.followMode == .voice {
                    Picker("Language", selection: $model.localeID) {
                        ForEach(languages, id: \.id) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(minWidth: 118, maxWidth: 175)
                    .disabled(model.listening)
                    .help("The language QoL Notch listens for. Auto picks Thai or English from your script.")
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "tortoise.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: $model.autoSpeed, in: AutoScroller.speedRange, step: 5)
                            .frame(minWidth: 68, maxWidth: 120)
                            .accessibilityLabel("Scroll speed")
                            .accessibilityValue("\(Int(model.autoSpeed)) words a minute")
                        Image(systemName: "hare.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(Int(model.autoSpeed)) wpm")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .leading)
                    }
                    .help("How fast the script moves, in words a minute. Most people speak at 130 to 160. Change it while it runs with ⌘+ and ⌘−.")
                }

                Spacer(minLength: 4)

                Text(progressText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background {
                        Capsule(style: .circular)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055))
                            .overlay(Capsule(style: .circular).strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.09), lineWidth: 0.5))
                    }
                    .fixedSize()
            }

            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Image(systemName: model.hideFromCapture ? "eye.slash" : "eye")
                        .font(.caption)
                        .foregroundStyle(model.hideFromCapture ? Color.accentColor : .secondary)
                    Toggle("Hide from screen sharing", isOn: $model.hideFromCapture)
                        .help("Keeps the island out of screen shares, recordings and screenshots, so only you see it.")
                }
                .controlSize(.small)

                HStack(spacing: 4) {
                    Image(systemName: model.panelVisible ? "rectangle.topthird.inset.filled" : "rectangle")
                        .font(.caption)
                        .foregroundStyle(model.panelVisible ? Color.accentColor : .secondary)
                    Toggle("Show island", isOn: $model.panelVisible)
                        .help("Shows or hides the island at the notch.")
                }
                .controlSize(.small)

                Button {
                    prompterCountdown.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                            .font(.system(size: 10, weight: .semibold))
                        Text("3-2-1")
                            .font(.caption.weight(.medium).monospacedDigit())
                    }
                    .foregroundStyle(prompterCountdown ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background {
                        Capsule(style: .circular)
                            .fill(prompterCountdown
                                  ? Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12)
                                  : Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
                            .overlay(
                                Capsule(style: .circular)
                                    .strokeBorder(
                                        prompterCountdown
                                            ? Color.accentColor.opacity(0.35)
                                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08),
                                        lineWidth: 0.5
                                    )
                            )
                    }
                    .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .help("Play a 3-2-1 camera pre-roll countdown before reading starts.")
                .accessibilityLabel("3-2-1 countdown")
                .accessibilityValue(prompterCountdown ? "On" : "Off")

                Spacer()

                Button {
                    NotificationCenter.default.post(name: model.docked ? .qolFloat : .qolSnapToNotch, object: nil)
                } label: {
                    Label(model.docked ? "Detach" : "Snap",
                          systemImage: model.docked ? "pip.exit" : "pip.enter")
                }
                .controlSize(.small)
                .help("Detach to get a free panel you can drag anywhere and resize. Snap puts it back at the notch.")
            }

            HStack(spacing: 6) {
                StatusIndicatorDot(active: model.listening,
                                   tint: model.followMode == .voice ? .green : .orange,
                                   reduceMotion: reduceMotion)
                Text(model.status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(model.status)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private var scriptSummaryText: String {
        let count = model.words.count
        let wpm = model.followMode == .auto ? max(1.0, model.autoSpeed) : 140.0
        let totalSeconds = count == 0 ? 0 : Int((Double(count) / wpm * 60).rounded())
        let minutes = totalSeconds / 60
        let seconds = totalSeconds % 60
        let duration = minutes > 0 ? "~\(minutes)m \(seconds)s" : "~\(seconds)s"
        return "\(count) \(count == 1 ? "word" : "words") · \(duration)"
    }

    private var progressText: String {
        "\(min(model.current, model.words.count)) / \(model.words.count) words"
    }
}

private struct TabBarPill: View {
    let title: String
    let icon: String
    let selected: Bool
    let namespace: Namespace.ID
    let reduceMotion: Bool
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                Text(title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
            }
            .foregroundStyle(selected ? Color.primary : hovering ? Color.primary.opacity(0.85) : Color.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .contentShape(Capsule(style: .circular))
            .background {
                if selected {
                    activePill
                        .modifier(TabPillMatch(namespace: namespace, enabled: !reduceMotion))
                        .transition(.opacity)
                } else if hovering {
                    Capsule(style: .circular)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var activePill: some View {
        Capsule(style: .circular)
            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color(nsColor: .controlBackgroundColor))
            .overlay {
                Capsule(style: .circular)
                    .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.11), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.25 : 0.08), radius: 2, y: 1)
    }
}

private struct TabPillMatch: ViewModifier {
    let namespace: Namespace.ID
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled { content.matchedGeometryEffect(id: "mainTab", in: namespace) } else { content }
    }
}

private struct StatusIndicatorDot: View {
    let active: Bool
    let tint: Color
    let reduceMotion: Bool
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if active {
                Circle()
                    .fill(tint.opacity(0.28))
                    .frame(width: 10, height: 10)
                    .scaleEffect(pulsing && !reduceMotion ? 1.15 : 0.8)
                    .opacity(pulsing && !reduceMotion ? 0.35 : 0.85)
            }
            Circle()
                .fill(active ? tint : Color.secondary.opacity(0.38))
                .frame(width: 6, height: 6)
        }
        .frame(width: 10, height: 10)
        .onAppear { syncPulse() }
        .onChange(of: active) { _, _ in syncPulse() }
        .onChange(of: reduceMotion) { _, _ in syncPulse() }
    }

    private func syncPulse() {
        if active && !reduceMotion {
            pulsing = false
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        } else {
            withAnimation(IslandMotion.quick) {
                pulsing = false
            }
        }
    }
}

/// Lets the user pick a Markdown note, starting in their Obsidian vault when one is found.
enum NoteImporter {
    static func pick(into model: PrompterModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a note to use as your script"
        if let vault = ObsidianVaults.mostRecent() { panel.directoryURL = vault }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try model.importNote(from: url)
            model.status = "Imported \(url.lastPathComponent)"
        } catch {
            model.status = "Could not read that note: \(error.localizedDescription)"
        }
    }
}
