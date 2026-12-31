import SwiftUI
import AppKit
import IOKit.pwr_mgt

/// Holds a display-sleep prevention assertion manually or while reading a script.
final class CaffeineModule: ObservableObject {
    static let shared = CaffeineModule()

    enum Preset: Equatable, Identifiable {
        case minutes(Int)
        case indefinite

        static let presets: [Preset] = [.minutes(30), .minutes(60), .minutes(120), .indefinite]

        var id: String {
            switch self {
            case .minutes(let value): "m-\(value)"
            case .indefinite: "indefinite"
            }
        }

        var label: String {
            switch self {
            case .minutes(let value):
                value >= 60 && value % 60 == 0 ? "\(value / 60)h" : "\(value)m"
            case .indefinite:
                "∞"
            }
        }

        var menuTitle: String {
            switch self {
            case .minutes(let value):
                if value >= 60 && value % 60 == 0 {
                    let hours = value / 60
                    return hours == 1 ? "1 Hour" : "\(hours) Hours"
                }
                return "\(value) Minutes"
            case .indefinite:
                return "Indefinitely"
            }
        }

        var duration: TimeInterval? {
            switch self {
            case .minutes(let value): TimeInterval(value * 60)
            case .indefinite: nil
            }
        }
    }

    @Published private(set) var activePreset: Preset?
    @Published private(set) var expiresAt: Date?
    @Published private(set) var isReadingHeld = false

    var isActive: Bool { activePreset != nil || isReadingHeld }

    private var assertionID: IOPMAssertionID = 0
    private var hasAssertion = false
    private var expiryTimer: Timer?

    private init() {}

    deinit {
        expiryTimer?.invalidate()
        if hasAssertion {
            IOPMAssertionRelease(assertionID)
        }
    }

    static func formatRemaining(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        if total >= 3600 {
            let hours = total / 3600
            let minutes = (total % 3600) / 60
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if total >= 60 {
            return "\(total / 60)m"
        }
        return "\(total)s"
    }

    func activate(_ preset: Preset) {
        activePreset = preset
        expiresAt = preset.duration.map { Date().addingTimeInterval($0) }
        if expiresAt != nil {
            startExpiryTimer()
        } else {
            stopExpiryTimer()
        }
        syncAssertion()
        Haptics.tap()
        IslandState.shared.post(
            Peek(kind: .caffeine, icon: "cup.and.saucer.fill", title: "Awake", value: preset.label, tint: .accent)
        )
    }

    func deactivate() {
        let wasActive = isActive
        activePreset = nil
        expiresAt = nil
        isReadingHeld = false
        stopExpiryTimer()
        syncAssertion()
        guard wasActive else { return }
        Haptics.tap()
        IslandState.shared.post(
            Peek(kind: .caffeine, icon: "cup.and.saucer.fill", title: "Awake", value: "Off", tint: .accent)
        )
    }

    func setReadingActive(_ active: Bool) {
        let shouldHold = active && IslandFeature.keepAwakeWhileReading.isOn
        guard isReadingHeld != shouldHold else { return }
        isReadingHeld = shouldHold
        syncAssertion()
    }

    private func startExpiryTimer() {
        stopExpiryTimer()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard let expiresAt = self.expiresAt else {
                self.stopExpiryTimer()
                return
            }
            if Date() >= expiresAt {
                self.expire()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    private func stopExpiryTimer() {
        expiryTimer?.invalidate()
        expiryTimer = nil
    }

    private func expire() {
        stopExpiryTimer()
        activePreset = nil
        expiresAt = nil
        syncAssertion()
    }

    private func syncAssertion() {
        if isActive && !hasAssertion {
            var id: IOPMAssertionID = 0
            let status = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "QoL Notch Keep Awake" as CFString,
                &id
            )
            if status == kIOReturnSuccess {
                assertionID = id
                hasAssertion = true
            }
        } else if !isActive && hasAssertion {
            IOPMAssertionRelease(assertionID)
            assertionID = 0
            hasAssertion = false
        }
    }
}

/// Lists and runs macOS Shortcuts via `/usr/bin/shortcuts`, keeping pinned items first.
final class ShortcutsModule: ObservableObject {
    static let shared = ShortcutsModule()

    private static let pinnedKey = "pinnedShortcuts"
    private static let shortcutsURL = URL(fileURLWithPath: "/usr/bin/shortcuts")

    @Published private(set) var allShortcuts: [String] = []
    @Published private(set) var pinned: [String]
    @Published private(set) var runningName: String?
    @Published private(set) var lastFinishedName: String?
    @Published private(set) var lastError: String?
    @Published private(set) var loading = false

    private var finishResetWork: DispatchWorkItem?

    private init() {
        pinned = UserDefaults.standard.stringArray(forKey: Self.pinnedKey) ?? []
    }

    static func parseShortcutList(_ raw: String) -> [String] {
        raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var displayedShortcuts: [String] {
        let available = Set(allShortcuts)
        let pinnedOrdered = pinned.filter { available.contains($0) }
        let pinnedSet = Set(pinnedOrdered)
        return pinnedOrdered + allShortcuts.filter { !pinnedSet.contains($0) }
    }

    func isPinned(_ name: String) -> Bool {
        pinned.contains(name)
    }

    func togglePin(_ name: String) {
        if let index = pinned.firstIndex(of: name) {
            pinned.remove(at: index)
        } else {
            pinned.append(name)
        }
        UserDefaults.standard.set(pinned, forKey: Self.pinnedKey)
        Haptics.tap()
    }

    func refresh() {
        guard !loading else { return }
        loading = true
        lastError = nil

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Self.execute(["list"])
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                if result.status == 0 && result.error == nil {
                    self.allShortcuts = Self.parseShortcutList(result.output)
                    self.lastError = nil
                } else {
                    self.lastError = Self.firstLine(result.error) ?? "Couldn't load Shortcuts"
                }
            }
        }
    }

    func run(_ name: String) {
        guard runningName == nil else { return }
        finishResetWork?.cancel()
        lastFinishedName = nil
        lastError = nil
        runningName = name

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Self.execute(["run", name])
            DispatchQueue.main.async {
                guard let self else { return }
                self.runningName = nil
                if result.status == 0 && result.error == nil {
                    self.lastFinishedName = name
                    Haptics.tap()
                    let work = DispatchWorkItem { [weak self] in
                        if self?.lastFinishedName == name {
                            self?.lastFinishedName = nil
                        }
                    }
                    self.finishResetWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
                } else {
                    self.lastError = Self.firstLine(result.error) ?? "Failed to run \(name)"
                }
            }
        }
    }

    static func openApp() {
        guard let url = URL(string: "shortcuts://") else { return }
        NSWorkspace.shared.open(url)
    }

    private static func execute(_ arguments: [String]) -> (status: Int32, output: String, error: String?) {
        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.executableURL = shortcutsURL
        process.arguments = arguments
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
        } catch {
            return (-1, "", error.localizedDescription)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let output = String(decoding: outData, as: UTF8.self)
        let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let errorMessage: String? = process.terminationStatus == 0 ? nil : (errText.isEmpty ? "Exit \(process.terminationStatus)" : errText)
        return (process.terminationStatus, output, errorMessage)
    }

    private static func firstLine(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return line
    }
}

/// Side-by-side Keep Awake controls and a compact 2-row Shortcuts launcher.
struct ShortcutsTab: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var caffeine = CaffeineModule.shared
    @ObservedObject private var shortcuts = ShortcutsModule.shared

    var body: some View {
        HStack(spacing: 8) {
            keepAwakeCard
                .frame(width: 196)
            shortcutsCard
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .onAppear {
            if shortcuts.allShortcuts.isEmpty {
                shortcuts.refresh()
            }
        }
    }

    private var keepAwakeCard: some View {
        IslandCard(padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(caffeine.isActive ? look.accent : look.secondary)
                        .frame(width: 28, height: 28)
                        .background {
                            Circle().fill(caffeine.isActive ? look.accent.opacity(0.16) : look.fill)
                        }
                        .overlay {
                            if caffeine.isActive {
                                Circle().strokeBorder(look.accent.opacity(0.4), lineWidth: 0.5)
                            } else {
                                Circle().strokeBorder(look.hairline, lineWidth: 0.5)
                            }
                        }
                        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: caffeine.isActive)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(caffeine.isActive ? "Mac Stays Awake" : "Keep Mac Awake")
                            .font(look.font(12, .semibold))
                            .foregroundStyle(look.text)
                            .lineLimit(1)

                        TimelineView(.periodic(from: .now, by: 15)) { context in
                            Text(caffeineSubtitle(at: context.date))
                                .font(look.font(10.5, .medium))
                                .monospacedDigit()
                                .foregroundStyle(caffeine.isActive ? look.accent : look.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    ForEach(CaffeineModule.Preset.presets) { preset in
                        let selected = caffeine.activePreset == preset
                        Button {
                            if selected {
                                caffeine.deactivate()
                            } else {
                                caffeine.activate(preset)
                            }
                        } label: {
                            Text(preset.label)
                                .font(look.roundedFont(10.5, .semibold))
                                .foregroundStyle(selected ? look.onAccent : look.text)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 4)
                                .background(Capsule(style: .circular).fill(selected ? look.accent : look.fill))
                                .overlay(
                                    Capsule(style: .circular).strokeBorder(
                                        selected ? look.accent.opacity(0.6) : look.text.opacity(0.14),
                                        lineWidth: 0.5
                                    )
                                )
                                .contentShape(Capsule(style: .circular))
                        }
                        .buttonStyle(IslandPressStyle(highlight: false))
                        .accessibilityLabel("Keep awake \(preset.menuTitle)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                if caffeine.isActive {
                    HStack(spacing: 6) {
                        Button("Off") {
                            caffeine.deactivate()
                        }
                        .buttonStyle(IslandChipStyle())
                        .accessibilityLabel("Turn off Keep Mac Awake")
                        Spacer(minLength: 0)
                    }
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: caffeine.isActive)
        }
    }

    private func caffeineSubtitle(at date: Date) -> String {
        if let expiresAt = caffeine.expiresAt {
            return "\(CaffeineModule.formatRemaining(max(0, ceil(expiresAt.timeIntervalSince(date))))) left"
        }
        if caffeine.activePreset == .indefinite {
            return "Indefinite"
        }
        if caffeine.isReadingHeld {
            return "While reading"
        }
        return "Display won't sleep"
    }

    private var shortcutsCard: some View {
        IslandCard(padding: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Shortcuts")
                        .font(look.font(12, .semibold))
                        .foregroundStyle(look.text)
                        .lineLimit(1)

                    if let error = shortcuts.lastError, !shortcuts.allShortcuts.isEmpty {
                        Text(error)
                            .font(look.font(9.5, .medium))
                            .foregroundStyle(Color.orange)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .help(error)
                    }

                    Spacer(minLength: 4)

                    Button {
                        shortcuts.refresh()
                    } label: {
                        Group {
                            if shortcuts.loading {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(look.secondary)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .contentShape(Circle())
                    }
                    .buttonStyle(IslandPressStyle())
                    .disabled(shortcuts.loading)
                    .help("Refresh Shortcuts")
                    .accessibilityLabel("Refresh Shortcuts")

                    Button {
                        ShortcutsModule.openApp()
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(look.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Circle())
                    }
                    .buttonStyle(IslandPressStyle())
                    .help("Open App")
                    .accessibilityLabel("Open App")
                }

                if shortcuts.allShortcuts.isEmpty {
                    shortcutsEmptyState
                } else {
                    let rows = [
                        GridItem(.fixed(31), spacing: 6),
                        GridItem(.fixed(31), spacing: 6),
                    ]
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHGrid(rows: rows, alignment: .top, spacing: 6) {
                            ForEach(shortcuts.displayedShortcuts, id: \.self) { name in
                                ShortcutTile(
                                    name: name,
                                    isPinned: shortcuts.isPinned(name),
                                    isRunning: shortcuts.runningName == name,
                                    justFinished: shortcuts.lastFinishedName == name,
                                    dimmed: shortcuts.runningName != nil && shortcuts.runningName != name,
                                    run: { shortcuts.run(name) },
                                    togglePin: { shortcuts.togglePin(name) }
                                )
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                    .fadedEdges(.horizontal, length: 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var shortcutsEmptyState: some View {
        HStack(spacing: 10) {
            if shortcuts.loading {
                ProgressView().controlSize(.small)
                Text("Loading Shortcuts…")
                    .font(look.font(11))
                    .foregroundStyle(look.secondary)
            } else if let error = shortcuts.lastError {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shortcuts unavailable")
                        .font(look.font(11.5, .semibold))
                        .foregroundStyle(look.text)
                    Text(error)
                        .font(look.font(10))
                        .foregroundStyle(look.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Button("Retry") { shortcuts.refresh() }
                    .buttonStyle(IslandChipStyle())
            } else {
                Image(systemName: "bolt.horizontal.circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(look.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No Shortcuts yet")
                        .font(look.font(11.5, .semibold))
                        .foregroundStyle(look.text)
                    Text("Create one in the Shortcuts app to run it here.")
                        .font(look.font(10))
                        .foregroundStyle(look.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Button("Open App") { ShortcutsModule.openApp() }
                    .buttonStyle(IslandChipStyle(prominent: true))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

private struct ShortcutTile: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    let name: String
    let isPinned: Bool
    let isRunning: Bool
    let justFinished: Bool
    let dimmed: Bool
    let run: () -> Void
    let togglePin: () -> Void

    var body: some View {
        let shape = Capsule(style: .circular)
        let fill: Color = isRunning
            ? look.accent.opacity(0.16)
            : justFinished ? PeekView.green.opacity(0.16)
            : hovering ? look.raised : look.fill
        let border: Color = isRunning
            ? look.accent.opacity(0.45)
            : justFinished ? PeekView.green.opacity(0.45)
            : look.text.opacity(hovering ? 0.22 : 0.12)

        HStack(spacing: 4) {
            Button(action: run) {
                HStack(spacing: 5) {
                    stateIcon
                        .frame(width: 12, height: 12)
                    Text(name)
                        .font(look.font(11, .medium))
                        .foregroundStyle(look.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 132, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle(highlight: false))
            .accessibilityLabel("Run \(name)")

            Button(action: togglePin) {
                Image(systemName: isPinned ? "star.fill" : "star")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isPinned ? look.accent : look.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Circle())
                    .opacity(isPinned || hovering ? 1 : 0)
            }
            .buttonStyle(IslandPressStyle(highlight: false))
            .help(isPinned ? "Unpin Shortcut" : "Pin Shortcut")
            .accessibilityLabel(isPinned ? "Unpin \(name)" : "Pin \(name)")
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .frame(height: 31)
        .background(shape.fill(fill))
        .overlay(shape.strokeBorder(border, lineWidth: 0.5))
        .opacity(dimmed ? 0.6 : 1)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: isRunning)
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: justFinished)
    }

    @ViewBuilder
    private var stateIcon: some View {
        if isRunning {
            ProgressView()
                .controlSize(.mini)
        } else if justFinished {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(PeekView.green)
        } else {
            Image(systemName: "play.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(hovering ? look.accent : look.secondary)
        }
    }
}
