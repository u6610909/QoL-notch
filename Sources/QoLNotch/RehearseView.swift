import SwiftUI
import AppKit

private func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return "\(s / 60):" + String(format: "%02d", s % 60)
}

/// Shows how the last run-through went, and how runs compare over time.
struct RehearseView: View {
    @ObservedObject var model: PrompterModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            Section("Team") {
                if model.speakers.isEmpty {
                    Text("Start a line with a name, like **@Itim:**, to mark who says what. Each person then picks their name here and gets a cue before their turn.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("I am", selection: $model.mySpeaker) {
                        Text("Everyone (no cue)").tag("")
                        ForEach(model.speakers, id: \.self) { Text($0).tag($0) }
                    }
                    .help("Pick your name to dim everyone else's lines and get a cue just before your turn.")
                }
            }

            Section("Target") {
                LabeledContent("Time limit") {
                    HStack {
                        Slider(value: $model.targetMinutes, in: 0...30, step: 0.5).frame(maxWidth: 220)
                        Text(model.targetMinutes > 0 ? clock(model.targetMinutes * 60) : "None")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                .help("How long your talk is allowed to run. After each run QoL Notch tells you how far over or under you were.")
            }

            if let report = model.report {
                Section("Last run") {
                    HStack(spacing: 10) {
                        stat(clock(report.duration), "time", tint: timeTint(report))
                        stat("\(Int(report.wordsPerMinute.rounded()))", "words / min")
                        stat("\(report.pauses.count)", "long pauses")
                        stat("\(report.fillerCount)", "filler words")
                    }
                    .padding(.vertical, 2)
                    if !report.finished {
                        Text("Stopped at word \(report.wordsSpoken) of \(report.totalWords).")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let verdict = targetVerdict(report) {
                        Text(verdict).font(.callout)
                    }
                }

                if !report.sections.isEmpty {
                    Section("Time per section") {
                        ForEach(report.sections) { section in
                            JumpRow(helpText: "Jump to the start of \"\(section.title)\"") {
                                model.jump(to: section.firstWord)
                            } label: {
                                Text(section.title).lineLimit(1)
                                Spacer()
                                Text("\(section.words) words").foregroundStyle(.secondary)
                                Text(clock(section.seconds)).monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                }

                if !report.pauses.isEmpty {
                    Section("Where you paused") {
                        ForEach(report.pauses) { pause in
                            JumpRow(helpText: "Jump to this spot") {
                                model.jump(to: pause.wordIndex)
                            } label: {
                                Text("…\(pause.context)…").lineLimit(1)
                                Spacer()
                                Text(String(format: "%.1f s", pause.seconds)).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if !report.fillers.isEmpty {
                    Section("Filler words (approximate)") {
                        Text(report.fillers.map { "\($0.word) ×\($0.count)" }.joined(separator: "   "))
                    }
                }
            } else {
                Section("Last run") {
                    Text("Press Start and read your script. When you pause or finish, your time, pace and pauses show up here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if model.history.count > 1 {
                Section("Earlier runs") {
                    ForEach(model.history.dropFirst().prefix(8)) { run in
                        HStack {
                            Text(run.date, format: .dateTime.day().month().hour().minute())
                            Spacer()
                            Text("\(Int(run.wordsPerMinute.rounded())) wpm").foregroundStyle(.secondary)
                            Text("\(run.pauses.count) pauses").foregroundStyle(.secondary)
                            Text(clock(run.duration)).monospacedDigit().frame(width: 44, alignment: .trailing)
                        }
                    }
                    Button("Clear History", role: .destructive) { model.clearHistory() }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func stat(_ value: String, _ label: String, tint: Color = .primary) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .background(shape.fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035)))
        .overlay(shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5))
    }

    private func timeTint(_ report: RehearsalReport) -> Color {
        guard model.targetMinutes > 0, report.finished else { return .primary }
        return report.duration > model.targetMinutes * 60 ? .red : .green
    }

    /// Compares the run, or its projected full length, with the time limit.
    private func targetVerdict(_ report: RehearsalReport) -> String? {
        guard model.targetMinutes > 0, report.wordsSpoken > 0 else { return nil }
        let target = model.targetMinutes * 60
        let projected = report.finished
            ? report.duration
            : report.duration / Double(report.wordsSpoken) * Double(report.totalWords)
        let difference = projected - target
        let label = report.finished ? "You finished" : "At this pace the full script takes \(clock(projected)),"
        if abs(difference) < 5 { return "\(label) right on your \(clock(target)) limit." }
        return difference > 0
            ? "\(label) \(clock(difference)) over your \(clock(target)) limit."
            : "\(label) \(clock(-difference)) under your \(clock(target)) limit."
    }
}

private struct JumpRow<Content: View>: View {
    let helpText: String
    let action: () -> Void
    @ViewBuilder let label: () -> Content

    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(hovering ? .secondary : .tertiary)
                    .offset(x: hovering && !reduceMotion ? 1.5 : 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.06) : Color.clear)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        .help(helpText)
    }
}

/// Controls for the phone remote.
struct RemoteView: View {
    @ObservedObject var remote = RemoteController.shared
    @State private var copied = false
    @State private var copyResetTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            Section("Phone remote") {
                Toggle("Let a phone on this Wi-Fi control the prompter", isOn: $remote.enabled)
                    .help("Shows a QR code. Scan it to start, pause and step through the script from your phone's browser.")
                if let error = remote.error {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
                if remote.enabled, let image = remote.qrCode, let url = remote.url {
                    let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    let qrShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    HStack(alignment: .center, spacing: 18) {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 142, height: 142)
                            .padding(10)
                            .background(qrShape.fill(.white))
                            .overlay(qrShape.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 5, y: 2)

                        VStack(alignment: .leading, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Scan with your phone's camera")
                                    .font(.headline)
                                Text("No app to install. The phone must be on the same Wi-Fi as this Mac.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }

                            Text(url)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.045))
                                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5))
                                }

                            Button {
                                copyLink(url)
                            } label: {
                                Label(copied ? "Copied" : "Copy Link",
                                      systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .frame(minWidth: 88)
                            }
                            .controlSize(.small)
                            .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm, value: copied)

                            Text("The link holds a private code. Anyone with it can control the prompter until you turn this off.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(14)
                    .background(cardShape.fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03)))
                    .overlay(cardShape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 0.5))
                    .padding(.vertical, 4)
                } else if !remote.enabled {
                    Text("Start, pause, step and resize text from your phone's browser.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear {
            copyResetTask?.cancel()
            copyResetTask = nil
        }
    }

    private func copyLink(_ url: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) {
            copied = true
        }
        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) {
                copied = false
            }
        }
    }
}
