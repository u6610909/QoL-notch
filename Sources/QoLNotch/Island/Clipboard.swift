import SwiftUI
import AppKit
import CryptoKit

/// One thing that was copied: a piece of text, or a picture such as a screenshot.
struct Clip: Identifiable, Codable, Equatable {
    enum Kind: Equatable {
        case text, link, image
    }

    var id = UUID()
    var text: String?
    /// File name of the saved PNG, for a picture.
    var image: String?
    /// Tells two copies of the same thing apart from two different things.
    var fingerprint: String
    var date = Date()
    var isPinned: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, text, image, fingerprint, date, isPinned
    }

    init(id: UUID = UUID(), text: String? = nil, image: String? = nil, fingerprint: String, date: Date = Date(), isPinned: Bool = false) {
        self.id = id
        self.text = text
        self.image = image
        self.fingerprint = fingerprint
        self.date = date
        self.isPinned = isPinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        image = try container.decodeIfPresent(String.self, forKey: .image)
        fingerprint = try container.decode(String.self, forKey: .fingerprint)
        date = try container.decode(Date.self, forKey: .date)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }

    var isImage: Bool { image != nil }

    /// A valid single-token HTTP/HTTPS URL with a non-empty host, if this text clip is a link.
    var linkURL: URL? {
        guard !isImage, let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        guard raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    var kind: Kind {
        if isImage { return .image }
        if linkURL != nil { return .link }
        return .text
    }
}

/// Recent copies, text and pictures, kept on this Mac so they are still there after a restart.
/// Entries that password managers mark as private are never recorded.
final class ClipboardModule: ObservableObject {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", pinned = "Pinned", text = "Text", links = "Links", images = "Images"
        var id: String { rawValue }
    }
    static let shared = ClipboardModule(
        directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("QoL Notch/Clipboard", isDirectory: true),
        watching: true)
    static let limit = 30

    @Published private(set) var items: [Clip] = []
    /// Set when macOS refuses to let QoL Notch read the folder screenshots are saved in.
    @Published private(set) var blockedFolder: URL?
    @Published var enabled: Bool {
        didSet {
            guard watching else { return }
            UserDefaults.standard.set(enabled, forKey: "clipboardHistory")
            refreshWatching()
        }
    }

    private let directory: URL
    private let watching: Bool
    private var timer: Timer?
    private var screenshots: NSMetadataQuery?
    private var screenshotObserver: NSObjectProtocol?
    private var lastChange = NSPasteboard.general.changeCount
    private let thumbnails = NSCache<NSString, NSImage>()
    /// Markers password managers put on the clipboard so history tools skip the entry.
    private static let privateTypes = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"]

    /// `watching` is false in tests, which add clips by hand and never touch the real clipboard.
    init(directory: URL, watching: Bool) {
        self.directory = directory
        self.watching = watching
        enabled = watching ? UserDefaults.standard.bool(forKey: "clipboardHistory") : true
        load()
        refreshWatching()
    }

    // MARK: Watching the clipboard

    /// New screenshots are wanted for history, or for the drop under the notch; either switch is enough.
    private var wantsScreenshots: Bool { watching && (enabled || IslandFeature.screenshotDrop.isOn) }

    /// Starts or stops watching the clipboard and new screenshots to match the two settings.
    func refreshWatching() {
        guard watching else { return }
        if enabled {
            if timer == nil {
                lastChange = NSPasteboard.general.changeCount
                timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.check() }
            }
            // Only history asks about the folder up front; the drop alone waits for the first screenshot.
            checkScreenshotFolder()
        } else {
            timer?.invalidate()
            timer = nil
            blockedFolder = nil
        }
        if wantsScreenshots {
            watchScreenshots()
        } else {
            screenshots?.stop()
            screenshots = nil
            if let screenshotObserver { NotificationCenter.default.removeObserver(screenshotObserver) }
            screenshotObserver = nil
        }
    }

    /// A plain screenshot (Shift-Command-3 or 4) is saved as a file and never reaches the clipboard.
    /// Spotlight marks those files, wherever they are saved, so new ones can be picked up from there.
    private func watchScreenshots() {
        guard screenshots == nil else { return }
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "kMDItemIsScreenCapture == 1 AND kMDItemFSCreationDate > %@", Date() as NSDate)
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        screenshotObserver = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidUpdate, object: query,
                                                                    queue: .main) { [weak self] note in
            let added = note.userInfo?[NSMetadataQueryUpdateAddedItemsKey] as? [NSMetadataItem] ?? []
            for item in added {
                guard let path = item.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
                // Give macOS a moment to finish writing the file.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.addScreenshot(at: URL(fileURLWithPath: path)) }
            }
        }
        query.start()
        screenshots = query
    }

    /// Where macOS saves screenshots: the folder chosen in the Screenshot app, else the Desktop.
    static var screenshotFolder: URL {
        if let path = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }

    /// Reading the folder once is what makes macOS ask for permission, if it is going to;
    /// if it refuses, the Clipboard tab says so and offers a way to allow it.
    private func checkScreenshotFolder() {
        let folder = Self.screenshotFolder
        DispatchQueue.global(qos: .utility).async {
            let readable = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
            DispatchQueue.main.async { self.blockedFolder = readable ? nil : folder }
        }
    }

    /// Picture types a screen capture is saved as; screen recordings carry the same Spotlight mark and are skipped.
    private static let pictureExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]

    private func addScreenshot(at url: URL, attempt: Int = 0) {
        guard wantsScreenshots, Self.pictureExtensions.contains(url.pathExtension.lowercased()) else { return }
        do {
            let data = try Data(contentsOf: url)
            blockedFolder = nil
            if enabled, let png = Self.png(fromFile: data, at: url) { add(png: png) }
            ScreenshotDrop.shared.present(fileAt: url)
        } catch {
            let error = error as NSError
            let posix = (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
            if error.code == NSFileReadNoPermissionError || posix == Int(EPERM) || posix == Int(EACCES) {
                blockedFolder = url.deletingLastPathComponent()
            } else if attempt < 5 {
                // The file is not finished, or was just renamed: try again shortly.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.addScreenshot(at: url, attempt: attempt + 1) }
            }
        }
    }

    /// Choosing the folder in an Open panel lets QoL Notch read it. If that is not enough,
    /// System Settings opens at Full Disk Access.
    func allowScreenshotFolder() {
        let folder = blockedFolder ?? Self.screenshotFolder
        let panel = NSOpenPanel()
        panel.directoryURL = folder
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Allow"
        panel.message = "Choose the folder your screenshots are saved in so QoL Notch can add them to clipboard history."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        if (try? FileManager.default.contentsOfDirectory(atPath: chosen.path)) != nil {
            blockedFolder = nil
        } else if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(settings)
        }
    }

    private func check() {
        let board = NSPasteboard.general
        guard board.changeCount != lastChange else { return }
        lastChange = board.changeCount
        let types = board.types?.map(\.rawValue) ?? []
        guard !types.contains(where: Self.privateTypes.contains) else { return }
        if let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            add(text: text)
        } else if let png = Self.png(from: board) {
            add(png: png)
        }
    }

    /// A screenshot sent to the clipboard arrives as PNG or TIFF; either way it is kept as PNG.
    private static func png(from board: NSPasteboard) -> Data? {
        if let data = board.data(forType: .png) { return data }
        guard let tiff = board.data(forType: .tiff), let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    // MARK: Adding and removing

    func add(text: String) {
        insert(Clip(text: text, fingerprint: Self.fingerprint(Data(text.utf8))))
    }

    func add(png: Data) {
        let print = Self.fingerprint(png)
        // The same picture copied again only moves to the front; its file is already there.
        if let existing = items.first(where: { $0.fingerprint == print }) { return insert(existing) }
        let name = UUID().uuidString + ".png"
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard (try? png.write(to: directory.appendingPathComponent(name), options: .atomic)) != nil else { return }
        insert(Clip(image: name, fingerprint: print))
    }

    private func insert(_ clip: Clip) {
        let wasPinned = items.first(where: { $0.fingerprint == clip.fingerprint })?.isPinned ?? false
        var fresh = clip
        fresh.date = Date()
        fresh.isPinned = clip.isPinned || wasPinned
        items.removeAll { $0.fingerprint == clip.fingerprint }
        items.insert(fresh, at: 0)
        // Keep every pinned clip, plus up to `limit` unpinned clips.
        var unpinnedCount = 0
        var kept: [Clip] = []
        for item in items {
            if item.isPinned {
                kept.append(item)
            } else if unpinnedCount < Self.limit {
                unpinnedCount += 1
                kept.append(item)
            } else {
                deleteFile(of: item)
            }
        }
        items = kept
        save()
    }

    func togglePin(_ clip: Clip) {
        guard let index = items.firstIndex(where: { $0.id == clip.id }) else { return }
        items[index].isPinned.toggle()
        save()
    }

    func remove(_ clip: Clip) {
        items.removeAll { $0.id == clip.id }
        deleteFile(of: clip)
        save()
    }

    func clear() {
        items.forEach(deleteFile)
        items = []
        save()
    }

    /// Removes only unpinned clips and their image files, keeping pinned entries intact.
    func clearUnpinned() {
        let dropped = items.filter { !$0.isPinned }
        dropped.forEach(deleteFile)
        items.removeAll { !$0.isPinned }
        save()
    }

    /// Filters clips by category and case-insensitive search query, stably placing pinned clips first. Pure, for tests.
    static func filtered(_ items: [Clip], query: String, filter: Filter) -> [Clip] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matches = items.filter { clip in
            let categoryOK: Bool
            switch filter {
            case .all: categoryOK = true
            case .pinned: categoryOK = clip.isPinned
            case .text: categoryOK = clip.kind == .text
            case .links: categoryOK = clip.kind == .link
            case .images: categoryOK = clip.isImage
            }
            guard categoryOK else { return false }
            guard !trimmed.isEmpty else { return true }
            if clip.isImage {
                return "image screenshot picture".contains(trimmed)
            }
            return (clip.text ?? "").lowercased().contains(trimmed)
        }
        return matches.filter(\.isPinned) + matches.filter { !$0.isPinned }
    }

    private func deleteFile(of clip: Clip) {
        guard let url = imageURL(clip) else { return }
        try? FileManager.default.removeItem(at: url)
        thumbnails.removeObject(forKey: url.path as NSString)
    }

    // MARK: Using a clip

    /// Puts a clip back on the clipboard and moves it to the front.
    func copy(_ clip: Clip) {
        let board = NSPasteboard.general
        board.clearContents()
        if let text = clip.text {
            board.setString(text, forType: .string)
        } else if let url = imageURL(clip), let data = try? Data(contentsOf: url) {
            board.setData(data, forType: .png)
        }
        lastChange = board.changeCount
        insert(clip)
    }

    /// Puts a picture file on the clipboard, as PNG, and keeps it in history when that is on.
    func copyImage(at url: URL) {
        guard let data = try? Data(contentsOf: url), let png = Self.png(fromFile: data, at: url) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setData(png, forType: .png)
        lastChange = board.changeCount
        if enabled { add(png: png) }
    }

    private static func png(fromFile data: Data, at url: URL) -> Data? {
        if url.pathExtension.lowercased() == "png" { return data }
        return NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:])
    }

    func imageURL(_ clip: Clip) -> URL? { clip.image.map { directory.appendingPathComponent($0) } }

    func thumbnail(_ clip: Clip) -> NSImage? {
        guard let url = imageURL(clip) else { return nil }
        if let cached = thumbnails.object(forKey: url.path as NSString) { return cached }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 420]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let thumbnail = NSImage(cgImage: image, size: .zero)
        thumbnails.setObject(thumbnail, forKey: url.path as NSString)
        return thumbnail
    }

    // MARK: Saving

    private var index: URL { directory.appendingPathComponent("history.json") }

    private func load() {
        guard let data = try? Data(contentsOf: index),
              let saved = try? JSONDecoder().decode([Clip].self, from: data) else { return }
        // Drop pictures whose file has gone missing.
        items = saved.filter { clip in
            imageURL(clip).map { FileManager.default.fileExists(atPath: $0.path) } ?? (clip.text != nil)
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: index, options: .atomic)
        // Only this user can read the history.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.path)
    }

    private static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// Recent copies as a row of cards: click one to copy it again, drag it out, or right-click to delete.
struct ClipboardTab: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var clipboard = ClipboardModule.shared
    @State private var query = ""
    @State private var filter: ClipboardModule.Filter = .all
    @FocusState private var searching: Bool

    var body: some View {
        Group {
            if !clipboard.enabled {
                IslandNotice(icon: "doc.on.clipboard", title: "Clipboard history is off.",
                             detail: "When on, QoL Notch keeps the last \(ClipboardModule.limit) things you copy, text and screenshots, on this Mac. Entries from password managers are skipped.",
                             button: "Turn On") { clipboard.enabled = true }
            } else if let folder = clipboard.blockedFolder, clipboard.items.isEmpty {
                screenshotNotice(folder)
            } else if clipboard.items.isEmpty {
                IslandNotice(icon: "doc.on.clipboard", title: "Nothing copied yet.",
                             detail: "Copy some text, or take a screenshot to the clipboard with Control-Shift-Command-4, and it appears here.",
                             button: "Turn Off") { clipboard.enabled = false }
            } else {
                let hasPinned = clipboard.items.contains(where: \.isPinned)
                let visibleFilters = ClipboardModule.Filter.allCases.filter { $0 != .pinned || hasPinned || filter == .pinned }
                let visible = ClipboardModule.filtered(clipboard.items, query: query, filter: filter)
                VStack(spacing: 6) {
                    controlBar(hasPinned: hasPinned, filters: visibleFilters)
                    HStack(spacing: 8) {
                        if let folder = clipboard.blockedFolder {
                            // History still works for text; this only explains why screenshots are missing.
                            Button { clipboard.allowScreenshotFolder() } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: "lock").font(.system(size: 16, weight: .medium))
                                    Text("Allow\nscreenshots").font(look.font(10, .medium)).multilineTextAlignment(.center)
                                }
                                .foregroundStyle(look.accent)
                                .frame(width: 92)
                                .frame(maxHeight: .infinity)
                                .background(RoundedRectangle(cornerRadius: look.tileRadius, style: .continuous).fill(look.accent.opacity(0.14)))
                                .overlay(RoundedRectangle(cornerRadius: look.tileRadius, style: .continuous)
                                    .strokeBorder(look.accent.opacity(0.32), lineWidth: 0.5))
                            }
                            .buttonStyle(IslandPressStyle(highlight: false))
                            .help("macOS is blocking QoL Notch from \(folder.lastPathComponent), where screenshots are saved. Click to allow it.")
                        }
                        if visible.isEmpty {
                            VStack(spacing: 5) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(look.secondary)
                                Text("No matching clips")
                                    .font(look.font(11.5, .medium))
                                    .foregroundStyle(look.secondary)
                                if !query.isEmpty || filter != .all {
                                    Button("Clear Filter") {
                                        query = ""
                                        filter = .all
                                    }
                                    .buttonStyle(IslandChipStyle())
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .islandTile(look)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(visible) { clip in
                                        ClipboardCard(clip: clip)
                                    }
                                }
                            }
                            .contentMargins(.horizontal, 10, for: .scrollContent)
                            .fadedEdges()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .onChange(of: searching) { _, active in
            IslandState.shared.editing = active
        }
        .onDisappear {
            IslandState.shared.editing = false
        }
    }

    private func controlBar(hasPinned: Bool, filters: [ClipboardModule.Filter]) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(look.secondary)
                TextField("Search…", text: $query)
                    .textFieldStyle(.plain)
                    .font(look.font(10.5))
                    .foregroundStyle(look.text)
                    .focused($searching)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(look.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 8)
            .frame(width: 148, height: 22)
            .background(Capsule(style: .circular).fill(look.text.opacity(0.07)))
            .overlay {
                if searching {
                    Capsule(style: .circular).strokeBorder(look.accent.opacity(0.6), lineWidth: 0.5)
                } else {
                    Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5)
                }
            }

            HStack(spacing: 4) {
                ForEach(filters) { option in
                    let selected = filter == option
                    Button {
                        withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick) {
                            filter = option
                        }
                    } label: {
                        Text(option.rawValue)
                            .font(look.roundedFont(9.5, selected ? .semibold : .medium))
                            .foregroundStyle(selected ? look.onAccent : look.secondary)
                            .padding(.horizontal, 7.5)
                            .frame(height: 22)
                            .background(Capsule(style: .circular).fill(selected ? look.accent : look.text.opacity(0.06)))
                            .overlay {
                                if !selected {
                                    Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5)
                                }
                            }
                    }
                    .buttonStyle(IslandPressStyle(highlight: false))
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                ClipboardBarIconButton(icon: "trash",
                                       label: hasPinned ? "Clear unpinned history" : "Delete all history") {
                    if hasPinned {
                        clipboard.clearUnpinned()
                    } else {
                        clipboard.clear()
                    }
                }
                .contextMenu {
                    if hasPinned {
                        Button("Clear Unpinned") { clipboard.clearUnpinned() }
                        Button("Clear All (Including Pinned)", role: .destructive) { clipboard.clear() }
                    } else {
                        Button("Delete All History", role: .destructive) { clipboard.clear() }
                    }
                }
                ClipboardBarIconButton(icon: "power", label: "Turn clipboard history off") {
                    clipboard.enabled = false
                }
            }
        }
        .frame(height: 22)
    }

    private func screenshotNotice(_ folder: URL) -> some View {
        IslandNotice(icon: "lock", title: "Screenshots can't be read yet.",
                     detail: "macOS is blocking QoL Notch from the \(folder.lastPathComponent) folder, where your screenshots are saved. Copied text and pictures still work.",
                     button: "Allow…") { clipboard.allowScreenshotFolder() }
    }
}

private struct ClipboardCard: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var clipboard = ClipboardModule.shared
    let clip: Clip
    @State private var copied = false
    @State private var hovering = false

    private var timestamp: String {
        let elapsed = Date().timeIntervalSince(clip.date)
        if elapsed < 45 { return "now" }
        if elapsed < 3600 { return "\(Int(elapsed / 60))m" }
        return clip.date.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: look.tileRadius, style: .continuous)
        let isLink = clip.kind == .link
        let showPin = clip.isPinned || hovering
        return Button {
            clipboard.copy(clip)
            withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.confirm) { copied = false }
            }
        } label: {
            ZStack {
                Group {
                    if let image = clipboard.thumbnail(clip) {
                        ZStack(alignment: .top) {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 142)
                                .frame(maxHeight: .infinity)
                                .clipped()
                            // Scrim behind the metadata strip so bright screenshots keep it readable.
                            LinearGradient(colors: [Color.black.opacity(0.66), Color.black.opacity(0.18), .clear],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: 30)
                            metadataStrip(icon: "photo", iconTint: nil, label: timestamp, foreground: .white.opacity(0.88), reservePin: showPin)
                                .padding(.horizontal, 8)
                                .padding(.top, 5)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            metadataStrip(icon: isLink ? "link" : "doc.plaintext",
                                          iconTint: isLink ? look.accent : nil,
                                          label: timestamp,
                                          foreground: look.secondary,
                                          reservePin: showPin)
                                .padding(.horizontal, 8)
                                .padding(.top, 5)
                                .padding(.bottom, 3)
                            Rectangle()
                                .fill(look.text.opacity(0.07))
                                .frame(height: 0.5)
                            Text(clip.text ?? "")
                                .font(look.font(11))
                                .foregroundStyle(look.text.opacity(0.9))
                                .lineLimit(4)
                                .lineSpacing(1)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                        }
                    }
                }
                .blur(radius: copied && !reduceMotion ? 6 : 0)
                .opacity(copied ? 0.38 : 1)

                if copied {
                    Color.black.opacity(clip.isImage ? 0.52 : 0.38)
                        .transition(.opacity)
                    Label("Copied", systemImage: "checkmark")
                        .font(look.font(12, .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(Capsule(style: .circular).fill(Color.black.opacity(0.55)))
                        .overlay(Capsule(style: .circular).strokeBorder(Color.white.opacity(0.24), lineWidth: 0.5))
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.86)))
                }
            }
            .frame(width: 142)
            .frame(maxHeight: .infinity)
            .background {
                ZStack {
                    shape.fill(look.tileBacking)
                    shape.fill(look.tileFill)
                    if hovering && !clip.isImage { shape.fill(look.text.opacity(0.045)) }
                }
            }
            .clipShape(shape)
            .overlay {
                if hovering {
                    shape.strokeBorder(look.text.opacity(0.30), lineWidth: 0.75)
                } else if clip.isPinned {
                    shape.strokeBorder(look.accent.opacity(0.42), lineWidth: 0.65)
                } else {
                    shape.strokeBorder(look.hairline, lineWidth: 0.5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(IslandPressStyle(highlight: false))
        .overlay(alignment: .topTrailing) {
            Button {
                withAnimation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick) {
                    clipboard.togglePin(clip)
                }
            } label: {
                Image(systemName: clip.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(clip.isPinned ? look.accent : (clip.isImage ? Color.white.opacity(0.88) : look.secondary))
                    .frame(width: 18, height: 18)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2.5)
            .padding(.trailing, 4)
            .opacity(showPin && !copied ? 1 : 0)
            .allowsHitTesting(showPin && !copied)
            .help(clip.isPinned ? "Unpin clip" : "Pin clip")
            .accessibilityLabel(clip.isPinned ? "Unpin clip" : "Pin clip")
        }
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        .onHover { hovering = $0 }
        .onDrag {
            if let url = clipboard.imageURL(clip) { return NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            return NSItemProvider(object: (clip.text ?? "") as NSString)
        }
        .contextMenu {
            Button("Copy") { clipboard.copy(clip) }
            if let url = clip.linkURL {
                Button("Open Link") { NSWorkspace.shared.open(url) }
            }
            Button(clip.isPinned ? "Unpin" : "Pin") { clipboard.togglePin(clip) }
            if let url = clipboard.imageURL(clip) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            Button("Delete", role: .destructive) { clipboard.remove(clip) }
        }
        .help(clip.isImage ? "Click to copy this picture. Drag it out to use it." : "Click to copy again.")
        .accessibilityLabel(clip.isImage ? "Picture copied \(clip.date.formatted(date: .omitted, time: .shortened))" : (clip.text ?? ""))
    }

    private func metadataStrip(icon: String, iconTint: Color?, label: String, foreground: Color, reservePin: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(iconTint ?? foreground)
            Text(label)
                .font(look.roundedFont(9.5, .medium))
                .monospacedDigit()
            Spacer(minLength: 0)
        }
        .padding(.trailing, reservePin ? 16 : 0)
        .foregroundStyle(foreground)
    }
}

private struct ClipboardBarIconButton: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    let label: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(hovering ? look.text : look.secondary)
                .frame(width: 22, height: 22)
                .background(Capsule(style: .circular).fill(look.text.opacity(hovering ? 0.12 : 0.06)))
                .overlay {
                    if hovering {
                        Capsule(style: .circular).strokeBorder(look.text.opacity(0.28), lineWidth: 0.5)
                    } else {
                        Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5)
                    }
                }
                .contentShape(Capsule(style: .circular))
        }
        .buttonStyle(IslandPressStyle(highlight: false))
        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
