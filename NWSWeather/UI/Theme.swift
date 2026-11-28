import SwiftUI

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
