import SwiftUI

// MARK: - Sky palette

private typealias RGB = (r: Double, g: Double, b: Double)
private func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t) }
private func rgb(_ r: Double, _ g: Double, _ b: Double) -> RGB { (r / 255, g / 255, b / 255) }
private func color(_ c: RGB) -> Color { Color(red: c.r, green: c.g, blue: c.b) }

struct SkyPalette: Equatable {
    var top: Color, mid: Color, bottom: Color
    var luminance: Double
}

enum SkyTheme {
    /// Gradient for a given sun altitude (degrees) and weather. Blends night -> twilight -> day, then greys it by cloud/precip.
    static func palette(altitude alt: Double, wx: WX) -> SkyPalette {
        // keyframes: (altitude, top, bottom)
        let keys: [(Double, RGB, RGB)] = [
            (-14, rgb(5, 9, 30), rgb(22, 38, 86)),
            (-4, rgb(28, 38, 96), rgb(140, 96, 140)),
            (2, rgb(66, 92, 170), rgb(250, 160, 110)),
            (11, rgb(36, 104, 214), rgb(122, 180, 242)),
        ]
        var top = keys[0].1, bot = keys[0].2
        if alt >= keys[3].0 { top = keys[3].1; bot = keys[3].2 }
        else if alt > keys[0].0 {
            for i in 0..<3 where alt >= keys[i].0 && alt <= keys[i + 1].0 {
                let t = (alt - keys[i].0) / (keys[i + 1].0 - keys[i].0)
                top = mix(keys[i].1, keys[i + 1].1, t); bot = mix(keys[i].2, keys[i + 1].2, t)
            }
        }
        let nightW = 1 - smooth(clamp((alt + 8) / 16))
        // grey targets
        var gTopD = rgb(104, 118, 136), gBotD = rgb(170, 182, 196)
        var gTopN = rgb(18, 24, 38), gBotN = rgb(52, 62, 80)
        if wx.thunder { gTopD = rgb(46, 54, 70); gBotD = rgb(96, 106, 124); gTopN = rgb(10, 14, 24); gBotN = rgb(36, 44, 58) }
        else if wx.snow > wx.rain { gTopD = rgb(122, 138, 160); gBotD = rgb(200, 210, 224); gTopN = rgb(30, 38, 56); gBotN = rgb(74, 88, 112) }
        else if wx.rain > 0.5 { gTopD = rgb(70, 84, 102); gBotD = rgb(128, 142, 160) }
        else if wx.fog > 0 { gTopD = rgb(140, 150, 162); gBotD = rgb(198, 205, 212) }
        let gTop = mix(gTopD, gTopN, nightW), gBot = mix(gBotD, gBotN, nightW)
        let m = clamp(wx.sky * 0.85 + (wx.rain + wx.snow) * 0.2 + (wx.thunder ? 0.3 : 0) + wx.fog * 0.5 + wx.haze * 0.2)
        let t = mix(top, gTop, m), b = mix(bot, gBot, m)
        let mid = mix(t, b, 0.5)
        let lum = 0.2126 * mid.r + 0.7152 * mid.g + 0.0722 * mid.b
        return SkyPalette(top: color(t), mid: color(mid), bottom: color(b), luminance: lum)
    }
}

// MARK: - Glass

private struct GlassDarkKey: EnvironmentKey { static let defaultValue = 0.12 }
extension EnvironmentValues { var glassDark: Double { get { self[GlassDarkKey.self] } set { self[GlassDarkKey.self] = newValue } } }

private struct FXEngineKey: EnvironmentKey { static let defaultValue: FXEngine? = nil }
extension EnvironmentValues { var fxEngine: FXEngine? { get { self[FXEngineKey.self] } set { self[FXEngineKey.self] = newValue } } }

/// Draws the snow, beads, drips and icicles that belong to one card. It lives inside the card's own view tree, so it
/// scrolls with the card in the same render pass (a separate full-screen layer always trails the scroll by a frame).
struct FXTileOverlay: View {
    let id: String
    @Environment(\.fxEngine) private var engine
    static let pad: CGFloat = 44
    var body: some View {
        if let engine {
            TimelineView(FXSchedule(engine: engine, tile: true)) { tl in
                Canvas(rendersAsynchronously: false) { ctx, size in
                    _ = tl.date
                    var c = ctx
                    engine.drawTile(&c, id: id, pad: Self.pad, size: size)
                }
            }
            .padding(-Self.pad).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

struct FXSurfaceKey: PreferenceKey {
    static var defaultValue: [FXSurface] = []
    static func reduce(value: inout [FXSurface], nextValue: () -> [FXSurface]) { value += nextValue() }
}

extension View {
    /// Registers this view's frame with the effects engine so snow can settle on it and rain can drip off it.
    func fxSurface(_ id: String, radius: CGFloat = 26, pinned: Bool = false, enabled: Bool = true) -> some View {
        overlay { if enabled { FXTileOverlay(id: id) } }
        .background(GeometryReader { g in
            Color.clear.preference(key: FXSurfaceKey.self, value: enabled ? [FXSurface(id: id, rect: g.frame(in: .global), radius: radius, pinned: pinned)] : [])
        })
    }
}

/// A Liquid Glass card that the weather effects can interact with.
struct GlassCard<Content: View>: View {
    @Environment(\.glassDark) private var dk
    let id: String
    var radius: CGFloat = 26
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 16).padding(.top, 13).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(Color.black.opacity(dk)), in: .rect(cornerRadius: radius))
            .fxSurface(id, radius: radius)
    }
}

struct CardTitle: View {
    let icon: String, text: String
    var trailing: AnyView? = nil
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                Text(text.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(0.5).lineLimit(1)
                Spacer(minLength: 0)
                if let trailing { trailing }
            }
            .foregroundStyle(.white.opacity(0.7))
            Divider().overlay(.white.opacity(0.15))
        }
        .padding(.bottom, 10)
    }
}

struct WXIcon: View {
    let wx: WX, isDay: Bool
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: wx.symbol(isDay: isDay)).symbolRenderingMode(.multicolor)
            .font(.system(size: size)).frame(width: size * 1.3, height: size * 1.1)
    }
}

// MARK: - Time formatting in the forecast point's own time zone
enum Fmt {
    private static var cache: [String: DateFormatter] = [:]
    static func f(_ pattern: String, _ tz: TimeZone) -> DateFormatter {
        let k = pattern + tz.identifier
        if let d = cache[k] { return d }
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = pattern; d.timeZone = tz; cache[k] = d; return d
    }
    static func hour(_ d: Date, _ tz: TimeZone) -> String { f("ha", tz).string(from: d) }
    static func time(_ d: Date, _ tz: TimeZone) -> String { f("h:mm a", tz).string(from: d) }
    static func dow(_ d: Date, _ tz: TimeZone) -> String { f("EEE", tz).string(from: d) }
    static func stamp(_ d: Date, _ tz: TimeZone) -> String { f("EEE h:mm a", tz).string(from: d) }
    static func monthDay(_ d: Date, _ tz: TimeZone) -> String { f("MMM d", tz).string(from: d) }
    static func rel(_ d: Date) -> String { let m = Int(Date().timeIntervalSince(d) / 60); return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : "\(m / 60) hr ago" }
}
