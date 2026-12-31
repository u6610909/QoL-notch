import SwiftUI
import AppKit

// MARK: - Weather

/// Current weather for a city the user typed in. Uses Open-Meteo, which needs no account;
/// only the city name is sent, and nothing is sent until a city is set.
final class WeatherModule: ObservableObject {
    static let shared = WeatherModule()

    struct Reading: Equatable {
        var place: String
        var temperature: Double
        var feelsLike: Double
        var wind: Double
        var rainChance: Int
        var code: Int
    }

    @Published var city: String {
        didSet {
            guard city != oldValue else { return }
            UserDefaults.standard.set(city, forKey: "weatherCity")
            reading = nil
            error = nil
            lastFetch = .distantPast
        }
    }
    @Published private(set) var reading: Reading?
    @Published private(set) var error: String?
    private var lastFetch = Date.distantPast
    private var loading = false

    private init() { city = UserDefaults.standard.string(forKey: "weatherCity") ?? "" }

    static var usesFahrenheit: Bool { Locale.current.measurementSystem == .us }
    static var unit: String { usesFahrenheit ? "°F" : "°C" }
    static var windUnit: String { usesFahrenheit ? "mph" : "km/h" }

    /// Fetches at most every 20 minutes, and only while something is showing the weather.
    func refreshIfNeeded() {
        let name = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !loading, Date().timeIntervalSince(lastFetch) > 1200 else { return }
        loading = true
        var search = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        search.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "1")]
        URLSession.shared.dataTask(with: search.url!) { [weak self] data, _, _ in
            guard let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let place = (json["results"] as? [[String: Any]])?.first,
                  let latitude = place["latitude"] as? Double, let longitude = place["longitude"] as? Double
            else {
                self?.finish(nil, error: data == nil ? "No connection." : "Could not find that city.")
                return
            }
            var forecast = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
            forecast.queryItems = [
                .init(name: "latitude", value: String(latitude)),
                .init(name: "longitude", value: String(longitude)),
                .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m"),
                .init(name: "hourly", value: "precipitation_probability"),
                .init(name: "forecast_hours", value: "1"),
                .init(name: "temperature_unit", value: Self.usesFahrenheit ? "fahrenheit" : "celsius"),
                .init(name: "wind_speed_unit", value: Self.usesFahrenheit ? "mph" : "kmh"),
            ]
            URLSession.shared.dataTask(with: forecast.url!) { [weak self] data, _, _ in
                guard let data, let reading = Self.parse(data, place: place["name"] as? String ?? name) else {
                    self?.finish(nil, error: "No weather right now.")
                    return
                }
                self?.finish(reading, error: nil)
            }.resume()
        }.resume()
    }

    /// Reads Open-Meteo's forecast answer. Internal so tests can call it.
    static func parse(_ data: Data, place: String) -> Reading? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let current = json["current"] as? [String: Any],
              let temperature = (current["temperature_2m"] as? NSNumber)?.doubleValue
        else { return nil }
        let number = { (key: String) -> Double in (current[key] as? NSNumber)?.doubleValue ?? 0 }
        let rain = ((json["hourly"] as? [String: Any])?["precipitation_probability"] as? [NSNumber])?.first?.intValue ?? 0
        return Reading(place: place, temperature: temperature, feelsLike: number("apparent_temperature"),
                       wind: number("wind_speed_10m"), rainChance: rain, code: Int(number("weather_code")))
    }

    private func finish(_ reading: Reading?, error: String?) {
        DispatchQueue.main.async {
            self.loading = false
            self.lastFetch = Date()
            if let reading { self.reading = reading }
            self.error = error
        }
    }

    /// An SF Symbol and a word for a WMO weather code.
    static func describe(_ code: Int) -> (icon: String, text: String) {
        switch code {
        case 0: ("sun.max.fill", "Clear")
        case 1, 2: ("cloud.sun.fill", "Partly cloudy")
        case 3: ("cloud.fill", "Cloudy")
        case 45, 48: ("cloud.fog.fill", "Fog")
        case 51...57: ("cloud.drizzle.fill", "Drizzle")
        case 61...67, 80...82: ("cloud.rain.fill", "Rain")
        case 71...77, 85, 86: ("cloud.snow.fill", "Snow")
        case 95...99: ("cloud.bolt.rain.fill", "Storm")
        default: ("cloud.fill", "Cloudy")
        }
    }
}

// MARK: - Home

/// Music, what's next and one small widget, side by side.
struct HomeTab: View {
    @Environment(\.islandPalette) private var look
    @ObservedObject private var media = MediaModule.shared
    @ObservedObject private var calendar = CalendarModule.shared
    @ObservedObject private var island = IslandState.shared
    @ObservedObject private var style = IslandLook.shared
    @AppStorage("dailyLine") private var showLine = true
    @AppStorage("dailyLineText") private var ownLine = ""

    var body: some View {
        let slots = style.homeSlots
        // Music takes the spare width. Without it, the other widgets share the width evenly.
        let hasMusic = slots.contains(.music)
        HStack(spacing: 8) {
            if slots.isEmpty {
                IslandNotice(icon: "square.grid.2x2", title: "Home is empty.",
                             detail: "Choose up to three widgets in QoL Notch's Island settings.")
            }
            ForEach(slots) { slot in
                switch slot {
                case .music:
                    IslandCard { MusicSlot() }
                case .agenda:
                    IslandCard { agenda }.frame(maxWidth: hasMusic ? 148 : .infinity)
                case .weather: tile(WeatherWidget(), wide: !hasMusic)
                case .system: tile(SystemWidget(), wide: !hasMusic)
                case .clock: tile(ClockWidget(), wide: !hasMusic)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 12)
        .onAppear { calendar.reload() }
    }

    private func tile(_ content: some View, wide: Bool) -> some View {
        content
            .padding(10)
            .frame(maxWidth: wide ? .infinity : 134, maxHeight: .infinity)
            .islandTile(look)
    }

    private var agenda: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let liveColor = Color(red: 0.2, green: 0.84, blue: 0.4)
            let shown = Array(calendar.events.prefix(showLine ? 1 : 2))
            let hasFirstMeeting = showLine && shown.first?.meeting != nil
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 6) {
                    Text(now.formatted(.dateTime.day()))
                        .font(look.roundedFont(22, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(look.text)
                    Text(now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated)).uppercased())
                        .font(look.roundedFont(9.5, .bold))
                        .tracking(0.3)
                        .foregroundStyle(look.accent)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule(style: .circular).fill(look.accent.opacity(0.14)))
                        .overlay(Capsule(style: .circular).strokeBorder(look.accent.opacity(0.28), lineWidth: 0.5))
                    Spacer(minLength: 0)
                }
                if !calendar.authorized {
                    Button("Show Events") { island.tab = .calendar }
                        .buttonStyle(IslandChipStyle())
                        .padding(.top, 1)
                } else if calendar.events.isEmpty {
                    if !showLine {
                        Text("Nothing coming up")
                            .font(look.font(11))
                            .foregroundStyle(look.secondary)
                    }
                } else {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, event in
                        let countdown = CalendarModule.countdownText(for: event.start, end: event.end, allDay: event.allDay, now: now)
                        VStack(alignment: .leading, spacing: 2.5) {
                            HStack(spacing: 5) {
                                Capsule(style: .circular).fill(event.colour).frame(width: 2.5, height: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(event.title)
                                        .font(look.font(11, .medium))
                                        .foregroundStyle(look.text)
                                        .lineLimit(1)
                                    HStack(spacing: 4) {
                                        Text(event.allDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                                            .font(look.roundedFont(9))
                                            .monospacedDigit()
                                            .foregroundStyle(look.secondary)
                                            .lineLimit(1)
                                        if let countdown {
                                            Text(countdown)
                                                .font(look.roundedFont(8.5, .semibold))
                                                .monospacedDigit()
                                                .foregroundStyle(countdown == "Now" ? liveColor : look.accent)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                Spacer(minLength: 0)
                                if index > 0, let meeting = event.meeting {
                                    agendaMeetingButtons(meeting, compact: true)
                                }
                            }
                            if index == 0, let meeting = event.meeting {
                                agendaMeetingButtons(meeting, compact: false)
                                    .padding(.leading, 7.5)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if showLine {
                    Text(DailyLine.line(for: now, custom: ownLine))
                        .font(.system(size: 10.5, weight: .medium, design: .serif)).italic()
                        .foregroundStyle(look.text.opacity(0.82))
                        .lineLimit(hasFirstMeeting ? 1 : 2)
                        .lineSpacing(1)
                        .fixedSize(horizontal: false, vertical: true)
                        .help("Today's line. Change it in the main window's Island tab.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func agendaMeetingButtons(_ meeting: CalendarModule.MeetingLink, compact: Bool) -> some View {
        HStack(spacing: compact ? 3 : 4) {
            Button {
                NSWorkspace.shared.open(meeting.url)
                island.collapse()
            } label: {
                HStack(spacing: 2.5) {
                    Image(systemName: "video.fill").font(.system(size: compact ? 7 : 7.5, weight: .semibold))
                    Text("Join").font(look.roundedFont(compact ? 8.5 : 9, .semibold))
                }
                .foregroundStyle(look.onAccent)
                .padding(.horizontal, compact ? 5.5 : 7)
                .padding(.vertical, 2)
                .background(Capsule(style: .circular).fill(look.accent))
            }
            .buttonStyle(IslandPressStyle(highlight: false))
            .help("Open \(meeting.provider.rawValue) meeting")
            Button {
                island.tab = .prompter
            } label: {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(look.secondary)
                    .frame(width: compact ? 16 : 18, height: 15)
                    .background(Capsule(style: .circular).fill(look.text.opacity(0.08)))
                    .overlay(Capsule(style: .circular).strokeBorder(look.hairline, lineWidth: 0.5))
            }
            .buttonStyle(IslandPressStyle(highlight: false))
            .help("Open teleprompter script")
            .accessibilityLabel("Open teleprompter script")
            if !compact { Spacer(minLength: 0) }
        }
    }
}

private struct MusicSlot: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var media = MediaModule.shared
    @ObservedObject private var island = IslandState.shared
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            // Concentric with IslandCard's 10pt padding.
            Artwork(size: 56, radius: look.inner(10))
                .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(media.hasTrack ? media.title : "Nothing playing")
                        .font(look.font(13, .semibold))
                        .foregroundStyle(look.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(look.secondary)
                        .opacity(hovering ? 0.9 : 0)
                        .scaleEffect(hovering || reduceMotion ? 1 : 0.85)
                        .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.hover, value: hovering)
                }
                Text(media.hasTrack ? media.artist : "Music, Spotify or a browser tab")
                    .font(look.font(11))
                    .foregroundStyle(look.secondary)
                    .lineLimit(1)
                HStack(spacing: 10) {
                    MediaButton(icon: "backward.fill", label: "Previous track") { media.previous() }
                    MediaButton(icon: media.isPlaying ? "pause.fill" : "play.fill", label: "Play or pause", size: 15) { media.playPause() }
                    MediaButton(icon: "forward.fill", label: "Next track") { media.next() }
                }
                .padding(.top, 5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { island.tab = .media }
        .help("Double-click to open Media.")
    }
}

/// The current track's cover, or a themed placeholder.
struct Artwork: View {
    @Environment(\.islandPalette) private var look
    @ObservedObject private var media = MediaModule.shared
    var size: CGFloat
    /// Corner radius; a fifth of the size unless the cover sits inside a tile.
    var radius: CGFloat?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius ?? size * 0.2, style: .continuous)
        Group {
            if let artwork = media.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [look.glow, look.accent.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white))
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        // Dark covers keep a subtle specular edge on black.
        .overlay(shape.strokeBorder(look.hairline, lineWidth: 0.6))
    }
}

struct MediaButton: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let icon: String
    let label: String
    var size: CGFloat = 13
    var active = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(look.text.opacity(active ? 1 : 0.4))
                .frame(width: max(24, size * 1.5), height: max(22, size * 1.35))
                .contentTransition(.symbolEffect(.replace))
                .swapBlur(icon)
                .contentShape(Circle())
                .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.quick, value: icon)
        }
        .buttonStyle(IslandPressStyle(shape: .circle))
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct WeatherWidget: View {
    @Environment(\.islandPalette) private var look
    @ObservedObject private var weather = WeatherModule.shared

    var body: some View {
        VStack(spacing: 4) {
            if let reading = weather.reading {
                let about = WeatherModule.describe(reading.code)
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: about.icon)
                        .font(.system(size: 20, weight: .semibold))
                        .symbolRenderingMode(.multicolor)
                        .frame(width: 24, height: 22)
                    Text("\(Int(reading.temperature.rounded()))\(WeatherModule.unit)")
                        .font(look.roundedFont(22, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(look.text)
                }
                Text("\(about.text) · \(reading.place)")
                    .font(look.font(10.5, .medium))
                    .foregroundStyle(look.text.opacity(0.9))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Label("\(reading.rainChance)%", systemImage: "drop.fill")
                    Label("\(Int(reading.wind.rounded()))", systemImage: "wind")
                }
                .labelStyle(CompactWeatherMetaLabel())
                .font(look.roundedFont(9.5, .medium))
                .monospacedDigit()
                .foregroundStyle(look.secondary)
                .lineLimit(1)
                .help("Rain \(reading.rainChance)% · Wind \(Int(reading.wind.rounded())) \(WeatherModule.windUnit)")
            } else if weather.city.trimmingCharacters(in: .whitespaces).isEmpty {
                Image(systemName: "cloud.sun.fill")
                    .font(.system(size: 20, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(look.secondary)
                Text("Set your city in Island settings")
                    .font(look.font(10))
                    .foregroundStyle(look.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 20, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(look.secondary)
                Text(weather.error ?? "Loading…")
                    .font(look.font(10.5))
                    .foregroundStyle(look.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { weather.refreshIfNeeded() }
    }
}

private struct CompactWeatherMetaLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2.5) {
            configuration.icon.font(.system(size: 8.5, weight: .semibold))
            configuration.title
        }
    }
}

private struct SystemWidget: View {
    @Environment(\.islandPalette) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var stats = StatsModule.shared

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                gauge("CPU", stats.cpu)
                gauge("MEM", stats.memory)
            }
            footerCapsule
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { stats.startWatching() }
        .onDisappear { stats.stopWatching() }
    }

    @ViewBuilder private var footerCapsule: some View {
        if let battery = stats.battery {
            Label("\(Int((battery * 100).rounded()))%" + (StatsModule.batteryMinutes().map { " · " + StatsModule.timeLeft($0) } ?? ""),
                  systemImage: stats.charging ? "battery.100.bolt" : "battery.75")
                .font(look.roundedFont(9.5, .medium))
                .monospacedDigit()
                .foregroundStyle(battery < 0.2 && !stats.charging ? Color.red : look.secondary)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(look.text.opacity(0.07)))
                .overlay(Capsule().strokeBorder(look.hairline, lineWidth: 0.5))
                .help(stats.charging ? "Battery, and the time until it is full" : "Battery, and the time left")
        } else {
            Text(stats.diskFree.isEmpty ? "—" : "\(stats.diskFree) free")
                .font(look.roundedFont(9.5, .medium))
                .monospacedDigit()
                .foregroundStyle(look.secondary)
                .lineLimit(1)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(look.text.opacity(0.07)))
                .overlay(Capsule().strokeBorder(look.hairline, lineWidth: 0.5))
        }
    }

    private func gauge(_ label: String, _ value: Double) -> some View {
        let clamped = max(0.001, min(1, value))
        return VStack(spacing: 3) {
            ZStack {
                Circle().stroke(look.raised, lineWidth: 3.5)
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(look.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? IslandMotion.reduced : IslandMotion.theme, value: value)
                HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                    Text("\(Int((value * 100).rounded()))")
                        .font(look.roundedFont(11, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(look.text)
                    Text("%")
                        .font(.system(size: 7, weight: .semibold, design: .rounded))
                        .foregroundStyle(look.secondary)
                }
            }
            .frame(width: 44, height: 44)
            Text(label)
                .font(look.roundedFont(9.5, .medium))
                .tracking(0.3)
                .foregroundStyle(look.secondary)
        }
    }
}

/// Battery level for the strip beside the notch. Hidden on a Mac without a battery.
struct BatteryBadge: View {
    let colour: Color

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let state = StatsModule.batteryState()
            if let level = state.0 {
                HStack(spacing: 3) {

                    Text("\(Int((level * 100).rounded()))%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Image(systemName: state.1 ? "battery.100.bolt" : Self.icon(level))
                        .font(.system(size: 11, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .swapBlur(state.1)
                }
                .foregroundStyle(level < 0.2 && !state.1 ? Color.red : colour)
                .fixedSize()
                .help(Self.detail(charging: state.1))
            }
        }
    }

    /// The time left stays out of the strip to keep it quiet; it shows when you point at the battery.
    private static func detail(charging: Bool) -> String {
        guard let minutes = StatsModule.batteryMinutes() else { return charging ? "Charging" : "Battery" }
        return StatsModule.timeLeft(minutes) + (charging ? " until full" : " left")
    }

    private static func icon(_ level: Double) -> String {
        switch level {
        case ..<0.13: "battery.0"
        case ..<0.38: "battery.25"
        case ..<0.63: "battery.50"
        case ..<0.88: "battery.75"
        default: "battery.100"
        }
    }
}
