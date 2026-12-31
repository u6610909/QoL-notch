import SwiftUI
import AppKit
import EventKit
import UniformTypeIdentifiers

// MARK: - Calendar

/// Today's and tomorrow's events, read from the Mac's calendars once the user allows it.
final class CalendarModule: ObservableObject {
    static let shared = CalendarModule()

    struct MeetingLink: Equatable {
        enum Provider: String, Equatable {
            case zoom = "Zoom", meet = "Meet", teams = "Teams", webex = "Webex", discord = "Discord", slack = "Slack", call = "Join"
        }
        let provider: Provider
        let url: URL
    }

    struct Item: Identifiable {
        let id: String
        let title: String
        let start: Date
        let allDay: Bool
        let colour: Color
        var end: Date? = nil
        var meeting: MeetingLink? = nil
    }

    @Published private(set) var events: [Item] = []
    @Published private(set) var authorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    @Published private(set) var denied = false

    private let store = EKEventStore()
    private var reminderTimer: Timer?
    private var announced: Set<String> = []
    private var lastReload = Date.distantPast

    func requestAccess() {
        store.requestFullAccessToEvents { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.authorized = granted
                self?.denied = !granted
                self?.reload()
            }
        }
    }

    func reload() {
        guard authorized else { return }
        lastReload = Date()
        let calendar = Calendar.current
        let now = Date()
        let end = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: now)) ?? now
        let found = store.events(matching: store.predicateForEvents(withStart: now, end: end, calendars: nil))
        events = found
            .sorted { $0.startDate < $1.startDate }
            .prefix(10)
            .map {
                Item(id: ($0.eventIdentifier ?? UUID().uuidString) + "\($0.startDate.timeIntervalSince1970)",
                     title: $0.title ?? "Untitled", start: $0.startDate, allDay: $0.isAllDay,
                     colour: Color(nsColor: $0.calendar.color),
                     end: $0.endDate,
                     meeting: Self.detectMeeting(url: $0.url, location: $0.location, notes: $0.notes))
            }
        // Forget announcements for events that are gone, so the set never grows.
        announced.formIntersection(events.map(\.id))
    }

    /// Called once at launch. Does nothing until the user has allowed Calendar access; never asks for it.
    func startReminders() {
        guard reminderTimer == nil else { return }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.checkReminders() }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        reminderTimer = timer
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    private func checkReminders() {
        guard authorized, IslandFeature.eventPeeks.isOn else { return }
        if Date().timeIntervalSince(lastReload) > 300 { reload() }
        guard let event = Self.dueSoon(events, now: Date(), announced: announced) else { return }
        announced.insert(event.id)
        IslandState.shared.post(Peek(kind: .calendarSoon, icon: "calendar", title: "Soon",
                                     value: event.start.formatted(date: .omitted, time: .shortened),
                                     detail: event.title, tint: .accent,
                                     actionTitle: event.meeting.map { $0.provider == .call ? "Join" : "Join \($0.provider.rawValue)" },
                                     actionURL: event.meeting?.url))
    }

    /// The first timed event starting within the next 75 seconds that has not been announced. Pure, for tests.
    static func dueSoon(_ events: [Item], now: Date, announced: Set<String>) -> Item? {
        events.first { !$0.allDay && !announced.contains($0.id) && (0...75).contains($0.start.timeIntervalSince(now)) }
    }

    /// Finds a supported video-meeting link in an event's URL, location, or notes. Pure, for tests.
    static func detectMeeting(url: URL?, location: String?, notes: String?) -> MeetingLink? {
        if let url, let match = meetingLink(for: url) { return match }
        for field in [location, notes].compactMap({ $0 }) where !field.isEmpty {
            for candidate in extractedURLs(in: field) {
                if let match = meetingLink(for: candidate) { return match }
            }
        }
        return nil
    }

    /// Human-readable countdown for an upcoming or in-progress timed event. Pure, for tests.
    static func countdownText(for start: Date, end: Date? = nil, allDay: Bool = false, now: Date) -> String? {
        guard !allDay else { return nil }
        let effectiveEnd = end ?? start.addingTimeInterval(3600)
        if start <= now && now < effectiveEnd { return "Now" }
        let seconds = start.timeIntervalSince(now)
        guard seconds > 0, seconds <= 180 * 60 else { return nil }
        if seconds < 60 { return "in 1m" }
        let mins = Int(ceil(seconds / 60))
        if mins < 60 { return "in \(mins)m" }
        let hours = mins / 60
        let rem = mins % 60
        return rem == 0 ? "in \(hours)h" : "in \(hours)h \(rem)m"
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private static let customSchemeRegex = try? NSRegularExpression(pattern: #"(?i)\b(?:zoommtg|msteams)://[^\s<>"')\]]+"#)

    private static func extractedURLs(in text: String) -> [URL] {
        var found: [(location: Int, url: URL)] = []
        let range = NSRange(text.startIndex..., in: text)
        linkDetector?.enumerateMatches(in: text, options: [], range: range) { result, _, _ in
            guard let result, let url = result.url else { return }
            found.append((result.range.location, url))
        }
        customSchemeRegex?.enumerateMatches(in: text, options: [], range: range) { result, _, _ in
            guard let result, let swiftRange = Range(result.range, in: text) else { return }
            var raw = String(text[swiftRange])
            while let last = raw.last, ".,;:)".contains(last) { raw.removeLast() }
            if let url = URL(string: raw) {
                found.append((result.range.location, url))
            }
        }
        return found.sorted { $0.location < $1.location }.map(\.url)
    }

    private static func meetingLink(for url: URL) -> MeetingLink? {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "zoommtg" { return MeetingLink(provider: .zoom, url: url) }
        if scheme == "msteams" { return MeetingLink(provider: .teams, url: url) }
        guard scheme == "http" || scheme == "https", let host = url.host?.lowercased() else { return nil }
        let path = url.path.lowercased()
        if host == "zoom.us" || host.hasSuffix(".zoom.us") {
            return MeetingLink(provider: .zoom, url: url)
        }
        if host == "meet.google.com" {
            return MeetingLink(provider: .meet, url: url)
        }
        if host == "teams.microsoft.com" || host == "teams.live.com" {
            return MeetingLink(provider: .teams, url: url)
        }
        if host == "webex.com" || host.hasSuffix(".webex.com") {
            return MeetingLink(provider: .webex, url: url)
        }
        if host == "discord.gg" || ((host == "discord.com" || host == "www.discord.com") && (path == "/channels" || path.hasPrefix("/channels/"))) {
            return MeetingLink(provider: .discord, url: url)
        }
        if host == "app.slack.com" && (path == "/huddle" || path.hasPrefix("/huddle/")) {
            return MeetingLink(provider: .slack, url: url)
        }
        return nil
    }
}

extension CalendarModule {
    /// The weeks of the month holding `date`, as day numbers, with nil for the blanks before and after.
    static func monthGrid(for date: Date, calendar: Calendar = .current) -> [[Int?]] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let days = calendar.range(of: .day, in: .month, for: date) else { return [] }
        let lead = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        var cells: [Int?] = Array(repeating: nil, count: lead) + days.map { Optional($0) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    /// How far through the year `date` is: the day's number and the year's length.
    static func yearProgress(for date: Date, calendar: Calendar = .current) -> (day: Int, total: Int) {
        let day = calendar.ordinality(of: .day, in: .year, for: date) ?? 1
        let total = calendar.range(of: .day, in: .year, for: date)?.count ?? 365
        return (day, total)
    }
}

/// The month, what's next and how much of the year has gone, as three small widgets.
struct CalendarTab: View {
    @Environment(\.islandPalette) private var look
    @ObservedObject private var calendar = CalendarModule.shared

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 8) {
                IslandCard { month(context.date) }.frame(width: 148)
                IslandCard { agenda(context.date) }
                IslandCard { year(context.date) }.frame(width: 150)
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .onAppear { calendar.reload() }
    }

    private func month(_ now: Date) -> some View {
        let cal = Calendar.current
        let today = cal.component(.day, from: now)
        let symbols = cal.veryShortWeekdaySymbols
        let order = (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 }
        let weeks = CalendarModule.monthGrid(for: now, calendar: cal)
        let rowHeight: CGFloat = weeks.count > 5 ? 11.5 : 13
        return VStack(alignment: .leading, spacing: 1) {
            Text(now.formatted(.dateTime.month(.wide)).uppercased())
                .font(look.roundedFont(10, .bold))
                .tracking(0.5)
                .foregroundStyle(look.accent)
                .padding(.leading, 2)
                .padding(.bottom, 1)
            HStack(spacing: 0) {
                ForEach(order, id: \.self) { index in
                    Text(symbols[index])
                        .font(look.roundedFont(9.5, .semibold))
                        .foregroundStyle(look.text.opacity(index == 0 || index == 6 ? 0.36 : 0.68))
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 1)
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        let weekend = order[column] == 0 || order[column] == 6
                        Group {
                            if let day = week[column] {
                                Text("\(day)")
                                    .font(look.roundedFont(9.5, day == today ? .bold : .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(day == today ? look.onAccent : look.text.opacity(weekend ? 0.42 : 0.9))
                                    .frame(width: 17, height: rowHeight)
                                    .background(Capsule(style: .circular).fill(day == today ? look.accent : .clear))
                            } else {
                                Color.clear.frame(width: 17, height: rowHeight)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(now.formatted(date: .complete, time: .omitted))
    }

    private func agenda(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(now.formatted(.dateTime.day()))
                    .font(look.roundedFont(22, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(look.text)
                Text(now.formatted(.dateTime.weekday(.wide)))
                    .font(look.font(12, .semibold))
                    .foregroundStyle(look.accent)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(now.formatted(date: .omitted, time: .shortened))
                    .font(look.roundedFont(10, .medium))
                    .monospacedDigit()
                    .foregroundStyle(look.secondary)
            }
            if !calendar.authorized {
                Text(calendar.denied
                     ? "Calendar access is off. Turn it on in System Settings → Privacy & Security → Calendars."
                     : "Show today's and tomorrow's events here. Nothing leaves this Mac.")
                    .font(look.font(11))
                    .foregroundStyle(look.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !calendar.denied {
                    Button("Show My Events") { calendar.requestAccess() }.buttonStyle(IslandChipStyle(prominent: true))
                }
            } else if calendar.events.isEmpty {
                Label("Nothing today or tomorrow", systemImage: "checkmark.circle")
                    .font(look.font(11.5))
                    .foregroundStyle(look.secondary)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(calendar.events) { event in
                            AgendaEventRow(event: event, whenText: when(event), now: now)
                        }
                    }
                }
                .contentMargins(.vertical, 3, for: .scrollContent)
                .fadedEdges(.vertical, length: 8)
            }
            Spacer(minLength: 0)
        }
    }

    private func year(_ now: Date) -> some View {
        let progress = CalendarModule.yearProgress(for: now)
        let percent = Int((Double(progress.day) / Double(progress.total) * 100).rounded(.down))
        return VStack(alignment: .leading, spacing: 3) {
            Text("YEAR PROGRESS")
                .font(look.roundedFont(9.5, .bold))
                .tracking(0.5)
                .foregroundStyle(look.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(percent)%")
                    .font(look.roundedFont(22, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(look.text)
                Spacer(minLength: 0)
                Text("\(progress.day)/\(progress.total)")
                    .font(look.roundedFont(9.5, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(look.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule(style: .circular).fill(look.accent.opacity(0.14)))
                    .overlay(Capsule(style: .circular).strokeBorder(look.accent.opacity(0.28), lineWidth: 0.5))
            }
            // One sharp dot for every day of the year, fitted safely inside the card.
            Canvas { context, size in
                let columns = 31
                let rows = Int((Double(progress.total) / Double(columns)).rounded(.up))
                guard rows > 0, size.width > 0, size.height > 0 else { return }
                let step = min(size.width / CGFloat(columns), size.height / CGFloat(rows))
                let dot = max(1.5, (step * 0.58 * 2).rounded(.down) / 2)
                let gridW = step * CGFloat(columns)
                let gridH = step * CGFloat(rows)
                let originX = (size.width - gridW) / 2
                let originY = (size.height - gridH) / 2
                for index in 0..<progress.total {
                    let cx = originX + (CGFloat(index % columns) + 0.5) * step
                    let cy = originY + (CGFloat(index / columns) + 0.5) * step
                    if index + 1 == progress.day {
                        let halo = dot * 1.65
                        context.fill(Path(ellipseIn: CGRect(x: cx - halo / 2, y: cy - halo / 2, width: halo, height: halo)),
                                     with: .color(look.accent.opacity(0.38)))
                        let todayDot = dot * 1.15
                        context.fill(Path(ellipseIn: CGRect(x: cx - todayDot / 2, y: cy - todayDot / 2, width: todayDot, height: todayDot)),
                                     with: .color(look.text))
                    } else {
                        let colour = index + 1 < progress.day ? look.accent.opacity(0.88) : look.text.opacity(0.18)
                        context.fill(Path(ellipseIn: CGRect(x: cx - dot / 2, y: cy - dot / 2, width: dot, height: dot)),
                                     with: .color(colour))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(percent) percent of the year has passed, day \(progress.day) of \(progress.total)")
    }

    private func when(_ event: CalendarModule.Item) -> String {
        let day = Calendar.current.isDateInToday(event.start) ? "Today" : "Tomorrow"
        if event.allDay { return "\(day), all day" }
        return "\(day) " + event.start.formatted(date: .omitted, time: .shortened)
    }
}

private struct AgendaEventRow: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let event: CalendarModule.Item
    let whenText: String
    let now: Date
    @State private var hovering = false

    private var countdown: String? {
        CalendarModule.countdownText(for: event.start, end: event.end, allDay: event.allDay, now: now)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        let liveColor = Color(red: 0.2, green: 0.84, blue: 0.4)
        HStack(spacing: 7) {
            Capsule(style: .circular).fill(event.colour).frame(width: 2.5, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title)
                    .font(look.font(11.5, .medium))
                    .foregroundStyle(look.text)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(whenText)
                        .font(look.roundedFont(9.5))
                        .monospacedDigit()
                        .foregroundStyle(look.secondary)
                        .lineLimit(1)
                    if let countdown {
                        let isNow = countdown == "Now"
                        let tint = isNow ? liveColor : look.accent
                        Text(countdown)
                            .font(look.roundedFont(8.5, .semibold))
                            .monospacedDigit()
                            .foregroundStyle(tint)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule(style: .circular).fill(tint.opacity(0.16)))
                            .overlay(Capsule(style: .circular).strokeBorder(tint.opacity(0.32), lineWidth: 0.5))
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            Button {
                IslandState.shared.tab = .prompter
            } label: {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(look.secondary)
                    .frame(width: 20, height: 20)
                    .background(Capsule(style: .circular).fill(look.text.opacity(0.07)))
                    .overlay(Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5))
            }
            .buttonStyle(IslandPressStyle(highlight: false))
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
            .help("Open teleprompter script")
            .accessibilityLabel("Open teleprompter script")
            if let meeting = event.meeting {
                Button {
                    NSWorkspace.shared.open(meeting.url)
                    IslandState.shared.collapse()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(meeting.provider == .call ? "Join" : "Join \(meeting.provider.rawValue)")
                            .font(look.roundedFont(9.5, .semibold))
                    }
                    .foregroundStyle(look.onAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule(style: .circular).fill(look.accent))
                }
                .buttonStyle(IslandPressStyle(highlight: false))
                .help("Open \(meeting.provider.rawValue) meeting")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3.5)
        .background(shape.fill(look.text.opacity(hovering ? 0.085 : 0.04)))
        .overlay(shape.strokeBorder(look.text.opacity(hovering ? 0.14 : 0.05), lineWidth: 0.5))
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        .onHover { hovering = $0 }
    }
}

// MARK: - File shelf

/// A place to park files: drop them on the island, drag them back out later.
final class ShelfModule: ObservableObject {
    static let shared = ShelfModule()

    @Published private(set) var files: [URL] = []

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: "shelf") ?? []
        files = saved.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ urls: [URL]) {
        var added: [URL] = []
        for url in urls where !files.contains(url) && !added.contains(url) { added.append(url) }
        files.append(contentsOf: added)
        files = Array(files.suffix(12))
        save()
        // The island is open during a drop, so this waits and shows as it settles: a quiet receipt.
        guard !added.isEmpty, IslandFeature.eventPeeks.isOn else { return }
        IslandState.shared.post(Peek(kind: .shelfDrop, icon: "tray.and.arrow.down.fill", title: "Shelf",
                                     value: "\(files.count)",
                                     detail: added.count == 1 ? added[0].lastPathComponent : "\(added.count) files added"))
    }

    func remove(_ url: URL) {
        files.removeAll { $0 == url }
        save()
    }

    func clear() {
        files = []
        save()
    }

    /// Formats the combined file size of regular files in `urls`. Pure, for tests.
    static func formattedTotalSize(of urls: [URL]) -> String {
        let total = urls.reduce(Int64(0)) { sum, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            if values?.isRegularFile == true, let size = values?.fileSize {
                return sum + Int64(size)
            }
            return sum
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    /// Chooses a non-colliding `.zip` path inside `directory`. Pure except for checking existence.
    static func uniqueZipURL(for urls: [URL], in directory: URL) -> URL {
        let stem: String
        if urls.count == 1 {
            let raw = urls[0].deletingPathExtension().lastPathComponent
            stem = raw.isEmpty ? "Shelf-Archive" : raw
        } else {
            stem = "Shelf-Archive"
        }
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent("\(stem).zip")
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(stem)-\(counter).zip")
            counter += 1
        }
        return candidate
    }

    /// Creates a ZIP archive of `urls` at `destination` using `/usr/bin/ditto`.
    static func createZip(of urls: [URL], to destination: URL) throws {
        guard !urls.isEmpty else {
            throw NSError(domain: "QoLNotch.Shelf", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "No files to compress."])
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        let errPipe = Pipe()
        process.standardError = errPipe

        var staging: URL?
        defer {
            if let staging { try? fm.removeItem(at: staging) }
        }

        if urls.count == 1 {
            process.arguments = ["-c", "-k", "--keepParent", urls[0].path, destination.path]
        } else {
            let temp = fm.temporaryDirectory.appendingPathComponent("qolnotch-zip-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            staging = temp
            for url in urls {
                let baseName = url.lastPathComponent
                let stem = url.deletingPathExtension().lastPathComponent
                let ext = url.pathExtension
                var target = temp.appendingPathComponent(baseName)
                var counter = 2
                while fm.fileExists(atPath: target.path) {
                    let uniqueName = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
                    target = temp.appendingPathComponent(uniqueName)
                    counter += 1
                }
                try fm.copyItem(at: url, to: target)
            }
            process.arguments = ["-c", "-k", temp.path, destination.path]
        }

        try process.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw NSError(domain: "QoLNotch.Shelf", code: Int(process.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: (message?.isEmpty == false ? message! : "Could not create ZIP archive.")])
        }
    }

    /// Compresses the current shelf items into a `.zip` file and adds the archive back to the Shelf.
    func compressToZip(in directory: URL? = nil, completion: ((URL?) -> Void)? = nil) {
        let snapshot = files
        guard !snapshot.isEmpty else {
            completion?(nil)
            return
        }
        let targetDir: URL
        if let directory {
            targetDir = directory
        } else if let firstDir = snapshot.first?.deletingLastPathComponent(),
                  FileManager.default.isWritableFile(atPath: firstDir.path) {
            targetDir = firstDir
        } else {
            targetDir = FileManager.default.temporaryDirectory
        }
        let destination = Self.uniqueZipURL(for: snapshot, in: targetDir)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try Self.createZip(of: snapshot, to: destination)
                DispatchQueue.main.async {
                    self?.add([destination])
                    completion?(destination)
                }
            } catch {
                DispatchQueue.main.async { completion?(nil) }
            }
        }
    }

    /// Copies all shelf file paths separated by newlines to the system pasteboard.
    @discardableResult
    func copyPaths() -> String {
        let joined = files.map(\.path).joined(separator: "\n")
        guard !joined.isEmpty else { return "" }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(joined, forType: .string)
        return joined
    }

    private func save() {
        UserDefaults.standard.set(files.map(\.path), forKey: "shelf")
    }

    /// Reads dropped file URLs and adds them to the shelf.
    func accept(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        for provider in fileProviders {
            _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
                guard let url else { return }
                DispatchQueue.main.async { self?.add([url]) }
            }
        }
        return true
    }
}

struct ShelfTab: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var shelf = ShelfModule.shared
    @ObservedObject private var island = IslandState.shared
    @State private var zipped = false
    @State private var copiedPaths = false
    @State private var zipping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if shelf.files.isEmpty {
                IslandNotice(icon: "tray.and.arrow.down", title: "Drop files here to keep them handy.",
                             detail: "Drag a file onto the notch, then drag it back out wherever you need it. The files themselves are not moved or copied.")
                    .padding(.horizontal, 10)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(shelf.files, id: \.self) { url in
                            ShelfFileTile(url: url) { shelf.remove(url) }
                                .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.open, value: shelf.files)
                }
                // The row runs out under a fade to near the island's edge; at rest it starts at the usual 14 pt.
                .contentMargins(.horizontal, 10, for: .scrollContent)
                .fadedEdges()
                HStack(spacing: 6) {
                    Button {
                        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: shelf.files)
                    } label: {
                        Label("AirDrop", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(IslandChipStyle(prominent: true))
                    .help("Send everything on the shelf with AirDrop.")
                    Button {
                        guard !zipping else { return }
                        zipping = true
                        shelf.compressToZip { url in
                            zipping = false
                            guard url != nil else { return }
                            withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) { zipped = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) { zipped = false }
                            }
                        }
                    } label: {
                        Label(zipped ? "Zipped" : "ZIP", systemImage: zipped ? "checkmark" : "doc.zipper")
                    }
                    .buttonStyle(IslandChipStyle())
                    .disabled(zipping)
                    .help("Compress shelf items into a ZIP archive and add it to the Shelf.")
                    Button {
                        guard !shelf.copyPaths().isEmpty else { return }
                        withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) { copiedPaths = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) { copiedPaths = false }
                        }
                    } label: {
                        Label(copiedPaths ? "Copied" : "Copy Path", systemImage: copiedPaths ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(IslandChipStyle())
                    .help("Copy all shelf file paths to the clipboard.")
                    Button("Clear") { shelf.clear() }.buttonStyle(IslandChipStyle())
                    Spacer(minLength: 0)
                    let countLabel = shelf.files.count == 1 ? "1 item" : "\(shelf.files.count) items"
                    Text("\(countLabel) · \(ShelfModule.formattedTotalSize(of: shelf.files))")
                        .font(look.roundedFont(10, .medium))
                        .monospacedDigit()
                        .foregroundStyle(look.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule(style: .circular).fill(look.text.opacity(0.06)))
                        .overlay(Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5))
                }
                .padding(.horizontal, 10)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.bottom, 12)
        .overlay {
            if island.dragOpen {
                DropZone(targeted: island.dropTargeted)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .focus(5).combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.tab, value: island.dragOpen)
    }
}

private struct ShelfFileTile: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let url: URL
    let onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 3) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 40, height: 40)
            Text(url.lastPathComponent)
                .font(look.font(10))
                .foregroundStyle(hovering ? look.text : look.text.opacity(0.88))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 66)
        }
        .padding(5)
        .background {
            ZStack {
                shape.fill(look.tileBacking)
                shape.fill(look.tileFill)
                if hovering { shape.fill(look.text.opacity(0.06)) }
            }
        }
        .overlay {
            if hovering {
                shape.strokeBorder(look.text.opacity(0.28), lineWidth: 0.75)
            } else {
                shape.strokeBorder(look.hairline, lineWidth: 0.5)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, Color.black.opacity(0.75))
            }
            .buttonStyle(.plain)
            .padding(3)
            .opacity(hovering ? 1 : 0)
            .scaleEffect(hovering || reduceMotion ? 1 : 0.8)
            .allowsHitTesting(hovering)
            .help("Remove from Shelf")
            .accessibilityLabel("Remove \(url.lastPathComponent) from Shelf")
        }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        .onHover { hovering = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Shelf") { onRemove() }
        }
        .help("Drag out to use. Double-click to open.")
        .accessibilityLabel(url.lastPathComponent)
    }
}

/// Marks the Shelf as a place to drop the file being dragged; solid and brighter once the file is over it.
private struct DropZone: View {
    let targeted: Bool
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.tileRadius, style: .continuous)
        HStack(spacing: 12) {
            Image(systemName: targeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(look.accent)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, options: .repeating, isActive: !targeted && !reduceMotion)
            VStack(alignment: .leading, spacing: 2) {
                Text(targeted ? "Let go to keep it here" : "Drop here to keep it handy")
                    .font(look.font(13, .semibold))
                    .foregroundStyle(look.text)
                    .contentTransition(.opacity)
                Text("The file stays where it is.")
                    .font(look.font(11))
                    .foregroundStyle(look.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Solid dark obsidian backing so the shelf underneath stays quiet, tinted with the accent.
            ZStack {
                shape.fill(Color.black.opacity(0.84))
                shape.fill(look.accent.opacity(targeted ? 0.20 : 0.09))
            }
        }
        .overlay(shape.strokeBorder(look.accent.opacity(targeted ? 0.95 : 0.62),
                                    style: StrokeStyle(lineWidth: targeted ? 1.5 : 1, dash: targeted ? [] : [5, 4])))
        .scaleEffect(targeted && !reduceMotion ? 1.015 : 1)
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: targeted)
        // The drop must still reach the island underneath.
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}
