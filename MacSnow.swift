// --- MacSnow 1.3: 1.1 + Weather Sync + App Icon + Snow Accumulation ---
// --- Based on MacSnow 1.1 (Nov-2-2026) by rblackthorne ---
// --- 1.0 was released on Oct 31, 1.1 includes a better GUI, MacOS 14+ support, snow refinements ---
// --- Added: 讀取天氣資訊同步 (Open-Meteo weather drives speed / amount / drift) ---
// --- Added: 桌面積雪 (snow piles up along the bottom of the screen, max 10 pt) ---

import SwiftUI
import AppKit
import Combine
import CoreGraphics

// --- 1. SNOWFLAKE DATA MODEL ---

struct Snowflake: Identifiable {
    let id = UUID()
    var initialX: CGFloat
    var initialY: CGFloat
    var speedMultiplier: CGFloat
    var size: CGFloat
    var opacity: Double
    var swingWidth: CGFloat
    var swingSpeed: Double
    var type: Int
}

// --- 2. GLOBAL CONTROLLER STATE ---

class SnowSettings: ObservableObject {
    @Published var speedMultiplier: Double = 1.5
    @Published var sizeMultiplier: Double = 1.0
    @Published var isSnowing: Bool = true
    @Published var behindWindows: Bool = false

    // Weather sync (persisted between launches)
    @Published var weatherSync: Bool =
        UserDefaults.standard.bool(forKey: "weatherSync") {
        didSet { UserDefaults.standard.set(weatherSync, forKey: "weatherSync") }
    }
    @Published var weatherCity: String =
        UserDefaults.standard.string(forKey: "weatherCity") ?? "Taipei" {
        didSet { UserDefaults.standard.set(weatherCity, forKey: "weatherCity") }
    }

    // Snow piling up along the bottom of the screen (persisted, on by default)
    @Published var accumulate: Bool =
        UserDefaults.standard.object(forKey: "accumulate") as? Bool ?? true {
        didSet { UserDefaults.standard.set(accumulate, forKey: "accumulate") }
    }
    // Bumped by the "清除" button; each snow window clears its pile when it changes
    @Published var pileClearToken: Int = 0

    // Values computed from the latest weather report
    @Published var weatherSpeedFactor: Double = 1.0    // 1x ... 3x
    @Published var weatherDensityFactor: Double = 1.0  // 1x ... 3x
    @Published var weatherDriftX: Double = 0           // points per second, + = right
    @Published var weatherStatus: String = ""

    static let maxDensity: Double = 3.0

    var effectiveSpeed: Double {
        speedMultiplier * (weatherSync ? weatherSpeedFactor : 1.0)
    }
    var effectiveDensity: Double {
        weatherSync ? min(weatherDensityFactor, SnowSettings.maxDensity) : 1.0
    }
    var effectiveDrift: Double {
        weatherSync ? weatherDriftX : 0
    }
}

// --- 3. WEATHER SERVICE (Open-Meteo, no API key) ---

struct WeatherReport {
    var placeName: String
    var windSpeedKmh: Double
    var windDirectionDeg: Double
    var precipitationMm: Double
    var weatherCode: Int
}

enum WeatherError: LocalizedError {
    case cityNotFound(String)
    case badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .cityNotFound(let c): return "找不到城市「\(c)」，可改用英文名稱試試"
        case .badResponse(let s): return "伺服器回應 \(s)"
        }
    }
}

private struct GeoResponse: Decodable {
    struct Place: Decodable {
        let name: String
        let latitude: Double
        let longitude: Double
        let country: String?
        let population: Int?
    }
    let results: [Place]?
}

private struct ForecastResponse: Decodable {
    struct Current: Decodable {
        let windSpeed: Double
        let windDirection: Double
        let precipitation: Double
        let weatherCode: Int

        enum CodingKeys: String, CodingKey {
            case windSpeed = "wind_speed_10m"
            case windDirection = "wind_direction_10m"
            case precipitation
            case weatherCode = "weather_code"
        }
    }
    let current: Current
}

final class WeatherService {

    private let settings: SnowSettings
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?
    private var task: Task<Void, Never>?
    private let refreshInterval: TimeInterval = 600 // 10 minutes

    init(settings: SnowSettings) {
        self.settings = settings

        settings.$weatherSync
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in self?.setEnabled(on) }
            .store(in: &cancellables)

        // Re-fetch shortly after the user stops typing a new city
        settings.$weatherCity
            .removeDuplicates()
            .dropFirst()
            .debounce(for: .seconds(1.2), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, self.settings.weatherSync else { return }
                self.refresh()
            }
            .store(in: &cancellables)
    }

    private func setEnabled(_ on: Bool) {
        timer?.invalidate()
        timer = nil
        task?.cancel()

        guard on else {
            settings.weatherSpeedFactor = 1.0
            settings.weatherDensityFactor = 1.0
            settings.weatherDriftX = 0
            settings.weatherStatus = ""
            return
        }

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func refresh() {
        task?.cancel()

        let city = settings.weatherCity.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !city.isEmpty else {
            settings.weatherStatus = "請輸入城市名稱"
            return
        }

        settings.weatherStatus = "讀取天氣中…"

        task = Task { @MainActor [weak self] in
            do {
                let report = try await WeatherService.fetch(city: city)
                guard !Task.isCancelled else { return }
                self?.apply(report)
            } catch is CancellationError {
                // superseded by a newer request
            } catch let error as URLError where error.code == .cancelled {
                // superseded by a newer request
            } catch {
                self?.settings.weatherStatus =
                    "天氣讀取失敗：\(error.localizedDescription)（維持上次效果）"
            }
        }
    }

    private static func getJSON<T: Decodable>(_ type: T.Type, _ url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw WeatherError.badResponse(http.statusCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // Chinese names are matched loosely by the geocoder ("台北" finds nothing,
    // "台北市" does; "上海市" finds a town in the US). Try a few spellings and
    // keep the most populous match.
    private static func nameCandidates(_ city: String) -> [String] {
        let base = city.replacingOccurrences(of: "臺", with: "台")
        var names = [base]
        let hasCJK = base.unicodeScalars.contains { $0.value >= 0x2E80 }
        if hasCJK, let last = base.last {
            if "市縣县都".contains(last) {
                if base.count > 1 { names.append(String(base.dropLast())) }
            } else {
                names.append(base + "市")
            }
        }
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    static func fetch(city: String) async throws -> WeatherReport {
        // 1) City name -> coordinates
        var places: [GeoResponse.Place] = []
        for name in nameCandidates(city) {
            var geo = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            geo.queryItems = [
                URLQueryItem(name: "name", value: name),
                URLQueryItem(name: "count", value: "10"),
                URLQueryItem(name: "language", value: "zh"),
                URLQueryItem(name: "format", value: "json")
            ]
            places += try await getJSON(GeoResponse.self, geo.url!).results ?? []
        }
        guard let place = places.max(by: { ($0.population ?? 0) < ($1.population ?? 0) }) else {
            throw WeatherError.cityNotFound(city)
        }

        // 2) Current conditions
        var fc = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        fc.queryItems = [
            URLQueryItem(name: "latitude", value: String(place.latitude)),
            URLQueryItem(name: "longitude", value: String(place.longitude)),
            URLQueryItem(name: "current",
                         value: "wind_speed_10m,wind_direction_10m,precipitation,weather_code"),
            URLQueryItem(name: "wind_speed_unit", value: "kmh")
        ]
        let forecast = try await getJSON(ForecastResponse.self, fc.url!)
        let c = forecast.current

        return WeatherReport(
            placeName: [place.name, place.country].compactMap { $0 }.joined(separator: ", "),
            windSpeedKmh: max(0, c.windSpeed),
            windDirectionDeg: c.windDirection,
            precipitationMm: max(0, c.precipitation),
            weatherCode: c.weatherCode
        )
    }

    private func apply(_ r: WeatherReport) {
        // Wind -> faster fall: 0 km/h = 1x, 30 km/h = 2x, 60+ km/h = 3x
        let wind = min(r.windSpeedKmh, 60)
        let speed = 1.0 + wind / 30.0

        // Rain / snow -> more flakes: 0 mm = 1x, 5 mm = 2x, 10+ mm = 3x
        var density = 1.0 + min(r.precipitationMm, 10) / 5.0
        if WeatherService.isWet(r.weatherCode) { density = max(density, 1.5) }
        if r.weatherCode >= 95 { density = max(density, 2.5) }   // thunderstorm
        density = min(density, SnowSettings.maxDensity)

        // Wind direction is where the wind comes FROM (meteorological).
        // A westerly (270°) blows toward the east -> flakes drift right.
        let radians = r.windDirectionDeg * .pi / 180
        let drift = -sin(radians) * wind * 3.0  // 30 km/h ≈ 90 pt/s sideways

        settings.weatherSpeedFactor = speed
        settings.weatherDensityFactor = density
        settings.weatherDriftX = drift

        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        settings.weatherStatus = String(
            format: "%@：%@，風速 %.0f km/h，降水 %.1f mm\n→ 速度 ×%.1f、雪量 ×%.1f（%@ 更新）",
            r.placeName, WeatherService.describe(r.weatherCode),
            r.windSpeedKmh, r.precipitationMm, speed, density, time
        )
    }

    static func isWet(_ code: Int) -> Bool {
        switch code {
        case 51...67, 71...77, 80...86, 95...99: return true
        default: return false
        }
    }

    static func describe(_ code: Int) -> String {
        switch code {
        case 0: return "晴"
        case 1...3: return "多雲"
        case 45, 48: return "霧"
        case 51...57: return "毛毛雨"
        case 61...67: return "下雨"
        case 71...77: return "下雪"
        case 80...82: return "陣雨"
        case 85, 86: return "陣雪"
        case 95...99: return "雷雨"
        default: return "天氣代碼 \(code)"
        }
    }

    deinit {
        timer?.invalidate()
        task?.cancel()
    }
}

// --- 4. MAIN APPLICATION LIFECYCLE ---

@main
struct MacSnowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

// --- 5. APP DELEGATE AND WINDOW MANAGEMENT ---

class AppDelegate: NSObject, NSApplicationDelegate {

    var snowWindows: [NSWindow] = []
    var controlWindow: NSWindow?

    var settingsObserver: AnyCancellable?
    var workspaceObserver: NSObjectProtocol?

    let settings = SnowSettings()
    var weatherService: WeatherService?

    func applicationDidFinishLaunching(_ notification: Notification) {

        // Create transparent snow overlay for each monitor

        for screen in NSScreen.screens {

            let frame = screen.frame

            let snowWindow = NSWindow(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )

            snowWindow.isOpaque = false
            snowWindow.backgroundColor = .clear
            snowWindow.hasShadow = false

            snowWindow.level = .mainMenu + 1
            snowWindow.ignoresMouseEvents = true

            snowWindow.collectionBehavior = [
                .canJoinAllSpaces,
                .stationary,
                .ignoresCycle
            ]

            let contentView = NSHostingView(
                rootView: SnowCanvasView(
                    screenSize: frame.size,
                    settings: settings
                )
            )

            snowWindow.contentView = contentView
            snowWindow.makeKeyAndOrderFront(nil)

            snowWindows.append(snowWindow)
        }

        // Create control panel

        let controlBox = NSWindow(
            contentRect: NSRect(
                x: 150,
                y: 150,
                width: 320,
                height: 450
            ),
            styleMask: [
                .titled,
                .closable,
                .miniaturizable
            ],
            backing: .buffered,
            defer: false
        )

        controlBox.title = "MacSnow"
        controlBox.level = .floating
        controlBox.isReleasedWhenClosed = false

        let controlView = NSHostingView(
            rootView: ControlPanelView(settings: settings, onRefreshWeather: { [weak self] in
                self?.weatherService?.refresh()
            })
        )

        controlBox.contentView = controlView
        controlBox.center()
        controlBox.makeKeyAndOrderFront(nil)

        controlWindow = controlBox

        weatherService = WeatherService(settings: settings)

        // Observe Behind App Windows setting

        settingsObserver = settings.$behindWindows.sink { [weak self] behind in

            DispatchQueue.main.async {
                self?.updateSnowWindowLevels(behind: behind)
            }
        }

        // Update snow layering when switching applications

        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in

            guard let self = self else { return }

            self.updateSnowWindowLevels(
                behind: self.settings.behindWindows
            )
        }

        updateSnowWindowLevels(behind: settings.behindWindows)
    }

    // Position snow relative to the foreground application window

    func updateSnowWindowLevels(behind: Bool) {

        guard behind else {

            for window in snowWindows {
                window.level = .mainMenu + 1
                window.orderFront(nil)
            }

            return
        }

        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)

        let frontmostPID = NSWorkspace.shared.frontmostApplication?
            .processIdentifier

        let windowList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly],
            kCGNullWindowID
        ) as? [[String: Any]] ?? []

        let foregroundWindow = windowList.first { info in

            guard
                let ownerPID = info[kCGWindowOwnerPID as String] as? Int,
                let layer = info[kCGWindowLayer as String] as? Int,
                layer == 0,
                ownerPID != ownPID
            else {
                return false
            }

            if let frontmostPID = frontmostPID,
               Int(frontmostPID) != ownPID {
                return ownerPID == Int(frontmostPID)
            }

            return true
        }

        guard let windowNumber = foregroundWindow?[
            kCGWindowNumber as String
        ] as? Int else {
            return
        }

        for window in snowWindows {

            window.level = .normal

            window.order(
                .below,
                relativeTo: windowNumber
            )
        }
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {

        controlWindow?.makeKeyAndOrderFront(nil)

        NSApp.activate(ignoringOtherApps: true)

        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication
    ) -> Bool {
        return true
    }

    deinit {
        if let observer = workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }
}

// --- 6. NATIVE MACOS CONTROL PANEL ---

struct ControlPanelView: View {

    @ObservedObject var settings: SnowSettings
    var onRefreshWeather: () -> Void

    var body: some View {

        VStack(spacing: 15) {

            // Header

            HStack {

                Image(systemName: "snowflake")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 2) {

                    Text("MacSnow")
                        .font(.title3.weight(.semibold))

                    Text("Customize your snowfall")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 5) {

                    Circle()
                        .fill(settings.isSnowing ? .green : .secondary)
                        .frame(width: 7, height: 7)

                    Text(settings.isSnowing ? "Active" : "Paused")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            // Start / Pause Snowfall

            Button {
                settings.isSnowing.toggle()
            } label: {

                Label(
                    settings.isSnowing ? "Pause Snowfall" : "Resume Snowfall",
                    systemImage: settings.isSnowing ? "pause.fill" : "play.fill"
                )
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            // Behind App Windows

            Toggle(
                "Behind App Windows",
                isOn: $settings.behindWindows
            )
            .toggleStyle(.switch)

            // Snow accumulation

            HStack {
                Toggle(isOn: $settings.accumulate) {
                    Label("桌面積雪", systemImage: "mountain.2")
                }
                .toggleStyle(.switch)

                Spacer()

                Button("清除") {
                    settings.pileClearToken += 1
                }
                .disabled(!settings.accumulate)
                .help("清除螢幕底部的積雪")
            }

            // Weather sync

            VStack(alignment: .leading, spacing: 8) {

                Toggle(isOn: $settings.weatherSync) {
                    Label("讀取天氣資訊同步", systemImage: "cloud.sun.rain")
                }
                .toggleStyle(.switch)

                if settings.weatherSync {

                    HStack {
                        TextField("城市（例如 Taipei、台北）", text: $settings.weatherCity)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { onRefreshWeather() }

                        Button {
                            onRefreshWeather()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .help("立即更新天氣")
                    }

                    Text(settings.weatherStatus.isEmpty ? " " : settings.weatherStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // Snow Velocity

            VStack(alignment: .leading, spacing: 8) {

                HStack {

                    Label("Snow Velocity", systemImage: "wind")
                        .font(.subheadline.weight(.medium))

                    Spacer()

                    Text(
                        settings.speedMultiplier < 1.5 ? "Heavy" :
                        settings.speedMultiplier > 2.5 ? "Blizzard" : "Gentle"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }

                Slider(
                    value: $settings.speedMultiplier,
                    in: 2.0...15.0
                )
                .disabled(!settings.isSnowing)
            }

            // Snowflake Size

            VStack(alignment: .leading, spacing: 8) {

                HStack {

                    Label("Flake Size", systemImage: "snowflake")
                        .font(.subheadline.weight(.medium))

                    Spacer()

                    Text(
                        String(format: "%.1fx", settings.sizeMultiplier)
                    )
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                Slider(
                    value: $settings.sizeMultiplier,
                    in: 0.25...4.0
                )
                .disabled(!settings.isSnowing)
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 320, height: 450)
    }
}

// --- 7. SNOWFALL ANIMATION AND RENDERING ---

// Integrates fall / drift over time so that changing the speed (by slider or
// weather) changes how fast flakes move, instead of making them jump.
final class SnowClock {
    private var lastTime: TimeInterval?
    private(set) var fallPhase: Double = 0
    private(set) var driftPhase: Double = 0

    func advance(to time: TimeInterval, speed: Double, drift: Double) {
        if let last = lastTime {
            let dt = min(max(time - last, 0), 0.1)
            fallPhase += dt * speed * 0.5
            driftPhase += dt * drift
        }
        lastTime = time
    }
}

// --- 7a. SNOW ACCUMULATION ON THE BOTTOM OF THE SCREEN ---
//
// The ground is split into thin columns. Every flake that reaches the
// surface adds a small bump where it lands (bigger flakes add more), and a
// relaxation pass smooths steep steps so the pile looks like a soft drift.
// The pile never grows taller than `maxHeight`, so it only covers a thin
// strip along the bottom edge of the Dock.
final class SnowPile {

    static let maxHeight: CGFloat = 10          // points
    static let depositFactor: CGFloat = 0.12    // pile area added per flake = factor × size²

    let columnWidth: CGFloat = 2
    private(set) var heights: [CGFloat]
    private(set) var peak: CGFloat = 0

    // Which fall cycle each flake last landed in (so it lands once per pass)
    var landedCycle: [Int]
    var clearToken = 0

    // Fixed surface shape (0...1): a random mix of big mounds, medium lumps
    // and small clumps, so the drift is uneven even when it is full
    private let lumps: [CGFloat]

    init(width: CGFloat, flakeCount: Int) {
        let count = max(2, Int(ceil(width / 2)) + 1)
        heights = Array(repeating: 0, count: count)
        landedCycle = Array(repeating: Int.min, count: flakeCount)

        var shape = [CGFloat](repeating: 0, count: count)
        let span = CGFloat(count) * 2

        // (number of bumps per 100 pt, width range in pt, strength range)
        let layers: [(CGFloat, ClosedRange<CGFloat>, ClosedRange<CGFloat>)] = [
            (1.5, 30...70, 0.6...1.0),   // big mounds
            (6.0, 10...24, 0.4...0.8),   // lumps
            (14.0, 3...8,  0.2...0.5)    // small clumps
        ]
        for (perHundred, widths, strengths) in layers {
            for _ in 0..<Int(span / 100 * perHundred) {
                let centre = CGFloat.random(in: 0...span)
                let sigma = CGFloat.random(in: widths) / 2
                let amp = CGFloat.random(in: strengths)
                let lo = max(0, Int((centre - 3 * sigma) / 2))
                let hi = min(count - 1, Int((centre + 3 * sigma) / 2))
                guard lo <= hi else { continue }
                for i in lo...hi {
                    let d = CGFloat(i) * 2 - centre
                    shape[i] += amp * exp(-(d * d) / (2 * sigma * sigma))
                }
            }
        }
        let top = shape.max() ?? 1
        let bottom = shape.min() ?? 0
        lumps = shape.map { top > bottom ? ($0 - bottom) / (top - bottom) : 1 }
    }

    // What is drawn: the real height shaped by the lumps (15%...100% of it)
    private func shownHeight(_ i: Int) -> CGFloat {
        heights[i] * (0.15 + 0.85 * lumps[i])
    }

    func height(atX x: CGFloat) -> CGFloat {
        let i = Int(x / columnWidth)
        guard i >= 0, i < heights.count else { return 0 }
        return shownHeight(i)
    }

    func clear() {
        for i in heights.indices { heights[i] = 0 }
        peak = 0
    }

    // Spread `area` (pt²) over a triangular bump of the given radius
    func deposit(atX x: CGFloat, area: CGFloat, radius: CGFloat) {
        let c = x / columnWidth
        let rc = max(radius / columnWidth, 1)
        let lo = max(0, Int(floor(c - rc)))
        let hi = min(heights.count - 1, Int(ceil(c + rc)))
        guard lo <= hi else { return }

        var total: CGFloat = 0
        for i in lo...hi { total += max(0, 1 - abs(CGFloat(i) - c) / rc) }
        guard total > 0 else { return }

        for i in lo...hi {
            let w = max(0, 1 - abs(CGFloat(i) - c) / rc) / total
            heights[i] = min(SnowPile.maxHeight, heights[i] + area * w / columnWidth)
            peak = max(peak, heights[i])
        }
    }

    // Let steep steps slide down to neighbours (material is conserved)
    func settle() {
        guard peak > 0 else { return }
        let maxStep: CGFloat = 0.8   // allow steeper steps -> rougher surface
        for _ in 0..<1 {
            for i in 0..<(heights.count - 1) {
                let d = heights[i] - heights[i + 1]
                if abs(d) > maxStep {
                    let move = (abs(d) - maxStep) / 2 * (d > 0 ? 1 : -1)
                    heights[i] -= move
                    heights[i + 1] += move
                }
            }
        }
    }

    func draw(in context: GraphicsContext, size: CGSize) {
        guard peak > 0.05 else { return }

        let H = size.height
        var path = Path()
        path.move(to: CGPoint(x: 0, y: H))
        path.addLine(to: CGPoint(x: 0, y: H - shownHeight(0)))

        for i in 1..<heights.count {
            let prevX = CGFloat(i - 1) * columnWidth
            let x = CGFloat(i) * columnWidth
            path.addQuadCurve(
                to: CGPoint(x: (prevX + x) / 2, y: H - (shownHeight(i - 1) + shownHeight(i)) / 2),
                control: CGPoint(x: prevX, y: H - shownHeight(i - 1))
            )
        }

        path.addLine(to: CGPoint(x: size.width, y: H - shownHeight(heights.count - 1)))
        path.addLine(to: CGPoint(x: size.width, y: H))
        path.closeSubpath()

        context.fill(
            path,
            with: .linearGradient(
                Gradient(colors: [
                    Color.white,
                    Color(red: 0.86, green: 0.91, blue: 0.97)
                ]),
                startPoint: CGPoint(x: 0, y: H - SnowPile.maxHeight),
                endPoint: CGPoint(x: 0, y: H)
            )
        )

        // Faint outline so the drift is visible on white windows too
        context.stroke(path, with: .color(Color(white: 0.7).opacity(0.6)), lineWidth: 0.7)
    }
}

struct SnowCanvasView: View {

    let screenSize: CGSize

    @ObservedObject var settings: SnowSettings

    @State private var flakes: [Snowflake] = []
    @State private var clock = SnowClock()
    @State private var pile: SnowPile

    private let baseFlakeCount: Int

    init(screenSize: CGSize, settings: SnowSettings) {

        self.screenSize = screenSize
        self.settings = settings

        let base = Int(screenSize.width / 18)
        self.baseFlakeCount = base

        // Pre-generate enough flakes for the heaviest weather; only
        // `base * effectiveDensity` of them are drawn at any time.
        let total = Int(Double(base) * SnowSettings.maxDensity)

        var temporaryFlakes: [Snowflake] = []

        for _ in 0..<total {

            temporaryFlakes.append(
                Snowflake(
                    initialX: CGFloat.random(
                        in: -50...screenSize.width + 50
                    ),
                    initialY: CGFloat.random(
                        in: 0...screenSize.height + 60
                    ),
                    speedMultiplier: CGFloat.random(in: 30...90),
                    size: CGFloat.random(in: 5...10),
                    opacity: Double.random(in: 0.65...0.95),
                    swingWidth: CGFloat.random(in: 6...18),
                    swingSpeed: Double.random(in: 0.4...1.2),
                    type: Int.random(in: 0...2)
                )
            )
        }

        _flakes = State(initialValue: temporaryFlakes)
        _pile = State(initialValue: SnowPile(width: screenSize.width, flakeCount: total))
    }

    // Apply "clear" requests and the on/off switch from the control panel
    private func syncPile() {
        if pile.clearToken != settings.pileClearToken || !settings.accumulate {
            pile.clear()
            pile.clearToken = settings.pileClearToken
        }
    }

    var body: some View {

        Group {

            if settings.isSnowing {

                TimelineView(.animation) { timeline in

                    Canvas { context, size in

                        syncPile()

                        let timeSeconds = timeline.date.timeIntervalSince1970

                        clock.advance(
                            to: timeSeconds,
                            speed: settings.effectiveSpeed,
                            drift: settings.effectiveDrift
                        )

                        let fallPhase = CGFloat(clock.fallPhase)
                        let driftPhase = CGFloat(clock.driftPhase)
                        let currentGlobalSize = CGFloat(settings.sizeMultiplier)
                        let accumulate = settings.accumulate

                        let visibleCount = min(
                            flakes.count,
                            Int(Double(baseFlakeCount) * settings.effectiveDensity)
                        )

                        let wrapHeight = screenSize.height + 60
                        let wrapWidth = screenSize.width + 100

                        for index in 0..<visibleCount {

                            let flake = flakes[index]

                            guard let resolvedFlake = context.resolveSymbol(
                                id: flake.type
                            ) else {
                                continue
                            }

                            // Falling position

                            let fall = flake.initialY + flake.speedMultiplier * fallPhase
                            let cycle = Int(fall / wrapHeight)
                            let currentY = fall.truncatingRemainder(dividingBy: wrapHeight) - 30

                            // Horizontal: gentle sway + wind drift (faster flakes
                            // are "closer" and drift a bit more), wrapped around

                            let currentSway =
                                sin(timeSeconds * flake.swingSpeed) *
                                Double(flake.swingWidth)

                            let windOffset = driftPhase * (flake.speedMultiplier / 60)
                            var x = (flake.initialX + 50 + windOffset)
                                .truncatingRemainder(dividingBy: wrapWidth)
                            if x < 0 { x += wrapWidth }
                            let currentX = x - 50 + CGFloat(currentSway)

                            let dynamicSize =
                                flake.size * currentGlobalSize

                            // Landing: once a flake touches the snow surface it
                            // joins the pile and stays hidden until it wraps
                            // back to the top.

                            if accumulate {

                                if pile.landedCycle[index] == cycle {
                                    continue
                                }

                                let surface = screenSize.height - pile.height(atX: currentX)

                                if currentY >= surface - dynamicSize * 0.3 {
                                    pile.landedCycle[index] = cycle
                                    if currentX >= 0 && currentX <= screenSize.width {
                                        pile.deposit(
                                            atX: currentX,
                                            area: SnowPile.depositFactor * dynamicSize * dynamicSize,
                                            radius: max(dynamicSize * 0.8, 3)
                                        )
                                    }
                                    continue
                                }
                            }

                            var innerContext = context

                            innerContext.opacity = flake.opacity

                            innerContext.translateBy(
                                x: currentX,
                                y: currentY
                            )

                            // Rotation

                            let calculatedRotation =
                                timeSeconds *
                                Double(flake.speedMultiplier * 0.2)

                            innerContext.rotate(
                                by: Angle(degrees: calculatedRotation)
                            )

                            // Size

                            let scale = dynamicSize / 30.0

                            innerContext.scaleBy(
                                x: scale,
                                y: scale
                            )

                            innerContext.draw(
                                resolvedFlake,
                                at: .zero
                            )
                        }

                        if accumulate {
                            pile.settle()
                            pile.draw(in: context, size: size)
                        }

                    } symbols: {

                        CrystalTemplateView(type: 0).tag(0)
                        CrystalTemplateView(type: 1).tag(1)
                        CrystalTemplateView(type: 2).tag(2)

                    }
                }

            } else if settings.accumulate {

                // Paused: snow stops falling, but what has piled up stays
                Canvas { context, size in
                    syncPile()
                    pile.draw(in: context, size: size)
                }

            } else {

                Color.clear

            }
        }
        .background(Color.clear)
    }
}

// --- 8. SNOWFLAKE GEOMETRIES ---

struct CrystalTemplateView: View {

    let type: Int

    var body: some View {

        Group {

            if type == 0 {

                Path { path in

                    for i in 0..<6 {

                        let angle = CGFloat(i) * .pi / 3.0

                        path.move(to: .zero)

                        path.addLine(
                            to: CGPoint(
                                x: 15 * cos(angle),
                                y: 15 * sin(angle)
                            )
                        )

                        let midX = 10 * cos(angle)
                        let midY = 10 * sin(angle)

                        path.move(to: CGPoint(x: midX, y: midY))

                        path.addLine(
                            to: CGPoint(
                                x: midX + 5 * cos(angle + .pi/4),
                                y: midY + 5 * sin(angle + .pi/4)
                            )
                        )

                        path.move(to: CGPoint(x: midX, y: midY))

                        path.addLine(
                            to: CGPoint(
                                x: midX + 5 * cos(angle - .pi/4),
                                y: midY + 5 * sin(angle - .pi/4)
                            )
                        )
                    }
                }
                .stroke(
                    Color.white,
                    style: StrokeStyle(
                        lineWidth: 2.2,
                        lineCap: .round
                    )
                )

            } else if type == 1 {

                Path { path in

                    for i in 0..<6 {

                        let angle = CGFloat(i) * .pi / 3.0

                        path.move(to: .zero)

                        path.addLine(
                            to: CGPoint(
                                x: 14 * cos(angle),
                                y: 14 * sin(angle)
                            )
                        )

                        let tipX = 9 * cos(angle)
                        let tipY = 9 * sin(angle)

                        path.move(to: CGPoint(x: tipX, y: tipY))

                        path.addLine(
                            to: CGPoint(
                                x: tipX + 4 * cos(angle + .pi/3),
                                y: tipY + 4 * sin(angle + .pi/3)
                            )
                        )

                        path.move(to: CGPoint(x: tipX, y: tipY))

                        path.addLine(
                            to: CGPoint(
                                x: tipX + 4 * cos(angle - .pi/3),
                                y: tipY + 4 * sin(angle - .pi/3)
                            )
                        )
                    }
                }
                .stroke(
                    Color.white,
                    style: StrokeStyle(
                        lineWidth: 1.8,
                        lineCap: .round
                    )
                )

            } else {

                Circle()
                    .fill(Color.white)
                    .frame(width: 10, height: 10)
                    .shadow(
                        color: Color.white.opacity(0.6),
                        radius: 1
                    )
            }
        }
        .frame(width: 32, height: 32)
    }
}
