import SwiftUI

/// Weather effects simulation + renderer.
///  * back layer  (behind the UI): sun/moon glow, stars, clouds, fog, haze, distant precipitation, lightning bolts
///  * front layer (above the UI) : precipitation that lands on the glass tiles, snow that piles up on them,
///    splashes, water beads running down the glass and drips falling off tile bottoms, lightning flash.
struct FXSurface: Equatable { var id: String; var rect: CGRect; var radius: CGFloat; var pinned = false }

private struct P { // eased parameters
    var sky = 0.5, rain = 0.0, snow = 0.0, ice = 0.0, fog = 0.0, haze = 0.0, wind = 0.0, windX = 0.0, thunder = 0.0, day = 1.0, night = 0.0, cold = 0.0
}

private final class Surf {
    var cols = 0
    var snow: [Double] = []
    var noise: [Double] = []
    var wet = 0.0
    /// Water hanging off the bottom edge: `size` 0…1 grows until the neck pinches and a drop falls.
    struct Drip { var u: Double; var size: Double; var rate: Double }
    var drips: [Drip] = []
    /// Everything below is in the card's own coordinates (origin = its top-left corner), so it moves with the card.
    struct Bead { var x: Double; var y: Double; var r: Double; var crit: Double }          // a drop sitting still on the glass
    var beads: [Bead] = []
    struct Runner { var x: Double; var y: Double; var r: Double; var v = 0.0; var pause: Double; var run = 0.0; var runFor: Double; var wob: Double; var trail: [CGPoint] = [] }
    var runners: [Runner] = []
    struct Streak { var pts: [CGPoint]; var w: Double; var age = 0.0 }                       // wet line left behind a runner, fading out
    var streaks: [Streak] = []
    struct Spark { var x: Double; var y: Double; var vx: Double; var vy: Double; var r: Double; var l: Double; var L: Double }
    var sparks: [Spark] = []
    struct Ripple { var x: Double; var y: Double; var l: Double }
    var ripples: [Ripple] = []
    var width = 0.0, height = 0.0
    var spillAcc = 0.0, spillX = 0.0
    var radius = 26.0
}

/// Frost for one card size, rendered once into a bitmap: fine grain that is densest at the rim and thins toward the middle,
/// plus thin branching dendrites (feathery ice crystals) growing inward from random points on the edge.
private final class FrostArt {
    let size: CGSize, radius: Double
    var image: CGImage?
    let scale = 2.0
    init(size: CGSize, radius: Double) {
        self.size = size; self.radius = radius
        let w = Double(size.width), h = Double(size.height), r = min(radius, min(w, h) / 2)
        let W = Int(w * scale), H = Int(h * scale)
        guard W > 0, H > 0, let cg = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        cg.translateBy(x: 0, y: CGFloat(H)); cg.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))     // y down, in points
        let card = CGPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
        cg.addPath(card); cg.clip()
        let sx = w - 2 * r, sy = h - 2 * r, arc = Double.pi / 2 * r
        let perim = 2 * sx + 2 * sy + 4 * arc
        func at(_ d0: Double) -> (CGPoint, Double) {   // a point on the outline and the angle that points into the card
            var d = d0.truncatingRemainder(dividingBy: perim)
            if d < sx { return (CGPoint(x: r + d, y: 0), .pi / 2) }; d -= sx
            if d < arc { let a = d / r; return (CGPoint(x: w - r + sin(a) * r, y: r - cos(a) * r), .pi / 2 + a) }; d -= arc
            if d < sy { return (CGPoint(x: w, y: r + d), .pi) }; d -= sy
            if d < arc { let a = d / r; return (CGPoint(x: w - r + cos(a) * r, y: h - r + sin(a) * r), .pi + a) }; d -= arc
            if d < sx { return (CGPoint(x: w - r - d, y: h), 3 * .pi / 2) }; d -= sx
            if d < arc { let a = d / r; return (CGPoint(x: r - sin(a) * r, y: h - r + cos(a) * r), 3 * .pi / 2 + a) }; d -= arc
            if d < sy { return (CGPoint(x: 0, y: h - r - d), 0) }; d -= sy
            let a = d / r; return (CGPoint(x: r - cos(a) * r, y: r - sin(a) * r), a)
        }
        let reach = min(20.0, min(w, h) * 0.16)
        // 1. rime: a faint sheet at the rim …
        cg.setStrokeColor(CGColor(red: 0.93, green: 0.97, blue: 1, alpha: 0.05)); cg.setLineWidth(22); cg.addPath(card); cg.strokePath()
        cg.setStrokeColor(CGColor(red: 0.93, green: 0.97, blue: 1, alpha: 0.07)); cg.setLineWidth(8); cg.addPath(card); cg.strokePath()
        cg.setStrokeColor(CGColor(red: 0.95, green: 0.98, blue: 1, alpha: 0.22)); cg.setLineWidth(1.6); cg.addPath(card); cg.strokePath()
        // … and a grain of tiny ice crystals, thinning out toward the middle
        for _ in 0..<Int(perim * 2) {
            let (pt, inward) = at(.random(in: 0...perim)); let d = pow(Double.random(in: 0...1), 2.3) * reach
            let x = pt.x + cos(inward) * d + .random(in: -4...4), y = pt.y + sin(inward) * d + .random(in: -4...4)
            let rad = Double.random(in: 0.3...1.15), a = (1 - d / reach) * .random(in: 0.15...0.55)
            cg.setFillColor(CGColor(red: 0.95, green: 0.98, blue: 1, alpha: a))
            cg.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2 * .random(in: 0.7...1)))
        }
        // 2. dendrites
        var layers = [CGMutablePath(), CGMutablePath(), CGMutablePath()]
        func grow(_ p: CGPoint, _ ang: Double, _ len: Double, _ depth: Int) {
            let n = max(2, Int(len / 3.2)); var q = p, a = ang
            layers[depth].move(to: q)
            for i in 0..<n {
                a += .random(in: -0.16...0.16)
                q = CGPoint(x: q.x + cos(a) * len / Double(n), y: q.y + sin(a) * len / Double(n)); layers[depth].addLine(to: q)
                if depth < 2, i >= 1, Double.random(in: 0...1) < 0.78 {
                    let f = 1 - Double(i) / Double(n) * 0.6
                    if Bool.random() || depth == 0 { grow(q, a + .random(in: 0.7...1.2), len * 0.42 * f, depth + 1) }
                    if Bool.random() || depth == 0 { grow(q, a - .random(in: 0.7...1.2), len * 0.42 * f, depth + 1) }
                    layers[depth].move(to: q)
                }
            }
        }
        for _ in 0..<max(3, Int(perim / 55)) {
            let (pt, inward) = at(.random(in: 0...perim))
            let len = 5 + pow(Double.random(in: 0...1), 1.8) * min(20, min(w, h) * 0.14)
            grow(pt, inward + .random(in: -0.7...0.7), len, 0)
        }
        cg.setLineCap(.round); cg.setLineJoin(.round)
        for (i, lw) in [0.95, 0.7, 0.5].enumerated() {
            cg.setStrokeColor(CGColor(red: 0.9, green: 0.96, blue: 1, alpha: 0.1)); cg.setLineWidth(lw * 3.4); cg.addPath(layers[i]); cg.strokePath()
            cg.setStrokeColor(CGColor(red: 0.97, green: 0.99, blue: 1, alpha: 0.5 - Double(i) * 0.1)); cg.setLineWidth(lw); cg.addPath(layers[i]); cg.strokePath()
        }
        image = cg.makeImage()
    }
}

final class FXEngine {
    // Configuration
    var mode: EffectsMode = .full
    var speed = 1.0                       // time-lapse multiplier for accumulation
    /// Card frames as of the last layout pass, and the scroll offset at that moment. Between layout passes the cards are
    /// moved by the live scroll offset, so snow stays glued to its tile instead of trailing a frame behind.
    var surfaces: [String: FXSurface] = [:] { didSet { surfScroll = scrollY } }
    var scrollY: Double = 0
    private var surfScroll: Double = 0
    var topInset: CGFloat = 70
    var overlayOffset: CGPoint = .zero    // difference between global and canvas origin
    var seed: UInt64 = 1

    // Targets (set from SkyState)
    private var cur = P(), tgt = P()
    func apply(_ s: SkyState) {
        let w = s.wx
        tgt = P(sky: w.sky, rain: w.rain, snow: w.snow, ice: w.ice, fog: w.fog, haze: w.haze, wind: w.wind, windX: s.windX,
                thunder: w.thunder ? 1 : 0,
                day: smooth(clamp((s.altitude + 2) / 10)), night: clamp((-s.altitude - 4) / 8), cold: s.tempF < 32 ? clamp((32 - s.tempF) / 8 + 0.15) : 0)
    }
    func snap() { cur = tgt }
    /// Switching locations: each place has its own weather, so nothing from the previous one may carry over — the new
    /// conditions take effect immediately and every particle in flight is dropped. (Piles/drips live per card, and the
    /// cards are per place, so they are already separate.)
    func switchPlace(_ s: SkyState) {
        apply(s); cur = tgt
        landers.removeAll(); drops.removeAll(); chunks.removeAll(); dust.removeAll()
        flash = 0; nextBolt = t + 6
        frostLevel = min(1, tgt.cold * 1.5)
        states.removeAll(); refSnow = 0; refWet = 0
    }

    // Simulation state
    private var last: Date?
    private var t = 0.0
    private var size = CGSize(width: 390, height: 844)
    private var states: [String: Surf] = [:]
    private struct Lander { var x: Double; var y: Double; var v: Double; var rain: Bool; var r: Double; var p: Double; var id: String; var tx: Double }
    private var landers: [Lander] = []
    private struct Chunk { var x: Double; var y: Double; var vx: Double; var vy: Double; var r: Double; var l: Double; var ice: Bool; var from: String; var rot = 0.0; var spin = 0.0; var seed = 0.0 }
    private var chunks: [Chunk] = []
    private struct Dust { var x: Double; var y: Double; var vx: Double; var vy: Double; var r: Double; var l: Double; var L: Double }
    private var dust: [Dust] = []
    private var shakeRequested = false
    /// Sideways gravity from the phone's tilt, −1 (left edge down) … 1 (right edge down). Set from the motion sensor.
    var tilt = 0.0
    private var tiltS = 0.0
    private var frostLevel = 0.0
    /// What a typical tile would have collected so far, kept for every tile whether or not it is on screen. A tile that is
    /// created later (scrolled into view for the first time) starts with this much instead of starting from nothing.
    private var refSnow = 0.0, refWet = 0.0
    /// Only tiles of the place being shown accumulate (surface ids start with the place's short id). Empty = all.
    var activePrefix = ""
    func pileProfile(_ id: String) -> [Double]? { states[id]?.snow }
    func wetness(_ id: String) -> Double? { states[id]?.wet }
    func averagePile(_ id: String) -> Double? { states[id].map { $0.snow.reduce(0, +) / Double(max(1, $0.cols)) } }
    /// Tallest a pile gets: low and lumpy, never a flat slab filling the gap between cards.
    private var snowCap: Double { 3.2 + 4.3 * clamp(cur.snow * 1.3) }
    /// How tall column `i` may get: neighbouring columns differ a lot, so the top stays uneven even when full.
    private func columnCap(_ st: Surf, _ i: Int) -> Double { snowCap * (0.45 + 0.55 * clamp((st.noise[i] - 0.6) / 0.5)) }
    private func meltRate() -> Double { (cur.rain * 0.9 + (cur.snow < 0.05 ? 0.12 : 0) + (cur.day > 0.5 && cur.snow < 0.05 ? 0.1 : 0)) * (speed > 1 ? speed * 0.5 : 1) * (1 - cur.cold) }
    /// Advances the reference with the same rates the per-tile simulation uses.
    private func updateReference(_ dt: Double) {
        let rainK = cur.rain * red, snowK = cur.snow * red
        if snowK > 0.02 { refSnow += snowK * max(1, speed * 0.6) * speed * (cur.rain < 0.3 ? 1 : 0.3) * 0.0613 * dt }
        let melt = meltRate() * dt
        if melt > 0, refSnow > 0 { let d = min(refSnow, melt); refSnow -= d; refWet = min(1, refWet + d * 0.08) }
        refSnow = min(refSnow, snowCap * 0.7)
        if rainK > 0.02 { refWet = min(1, refWet + 15.3 * pow(rainK, 1.15) * (0.004 + cur.rain * 0.004) * dt) }
        refWet = max(0, refWet - dt * (cur.rain > 0.05 ? 0.004 : 0.035))
    }
    /// Shake the phone: knock snow off the tiles. Precipitation keeps collecting afterwards.
    func shake() { shakeRequested = true }
    private var gust: Double { sin(t * 0.7) * 0.5 + sin(t * 1.9 + 1) * 0.3 + sin(t * 4.1) * 0.2 }
    private struct Drop { var x: Double; var y: Double; var vx = 0.0; var v: Double; var r: Double; var from: String }
    private var drops: [Drop] = []
    private struct Far { var x: Double; var y: Double; var v: Double; var l: Double; var a: Double }
    private var far: [Far] = []
    private struct Flake { var x: Double; var y: Double; var v: Double; var r: Double; var p: Double; var a: Double }
    private var flakes: [Flake] = []
    private struct Cloud { var x: Double; var y: Double; var w: Double; var v: Double; var a: Double; var sprite: Int }
    private var clouds: [Cloud] = []
    private struct Star { var x: Double; var y: Double; var r: Double; var p: Double; var s: Double }
    private var stars: [Star] = []
    private struct Fog { var x: Double; var y: Double; var s: Double; var v: Double }
    private var fogs: [Fog] = []
    private var flash = 0.0, nextBolt = 5.0
    private var bolt: (age: Double, paths: [([CGPoint], Double)])?
    private var shoot: (x: Double, y: Double, l: Double)?, nextShoot = 8.0

    /// Set while a full-height sheet covers the effects, so no work is done.
    var suspended = false
    /// Seconds between frames: full rate only while something is actually moving fast (precipitation, piles, lightning).
    var frameInterval: Double {
        if suspended { return 0.5 }
        let low = ProcessInfo.processInfo.isLowPowerModeEnabled
        let busy = cur.rain > 0.02 || cur.snow > 0.02 || cur.ice > 0.02 || cur.thunder > 0.1 || flash > 0.01 || stats.hanging > 0 || stats.runners > 0 || stats.landers > 0 || stats.splashing > 0 || !chunks.isEmpty || !dust.isEmpty || stats.maxPile > 0.5
        return busy ? (low ? 1.0 / 30 : 1.0 / 60) : (low ? 1.0 / 15 : 1.0 / 24)
    }

    /// Tile overlays only matter when there is something attached to a card (snow, drips, frost, beads); otherwise they idle.
    var tileInterval: Double {
        let active = stats.maxPile > 0.15 || stats.hanging > 0 || stats.runners > 0 || stats.splashing > 0 || stats.frosting > 0 || cur.snow > 0.02 || cur.rain > 0.02 || abs(tiltS) > 0.05
        return active ? frameInterval : 0.5
    }

    // Statistics for tests/diagnostics
    private(set) var stats = Stats()
    struct Stats { var surfaces = 0, maxPile = 0.0, hanging = 0, falling = 0, runners = 0, flashes = 0, landers = 0, clouds = 0, splashing = 0, frosting = 0, beads = 0, maxFrost = 0.0 }

    init() {
        for _ in 0..<150 { stars.append(Star(x: .random(in: 0...1), y: .random(in: 0...0.75), r: .random(in: 0.4...1.5), p: .random(in: 0...6.28), s: .random(in: 0.6...2.2))) }
        for _ in 0..<10 { clouds.append(newCloud(initial: true)) }
        for _ in 0..<6 { fogs.append(Fog(x: .random(in: 0...1), y: .random(in: 0.1...0.95), s: .random(in: 0.55...1.1), v: .random(in: 0.004...0.012) * (Bool.random() ? 1 : -1))) }
    }

    func resetSurfaces() { states.removeAll(); landers.removeAll(); drops.removeAll() }
    /// Test hook: immediately lay down `amount` points of snow on every known surface.
    func prefillSnow(_ amount: Double) { for (_, s) in states { for i in 0..<s.snow.count { s.snow[i] = amount * s.noise[i] } } }

    // MARK: Step (idempotent per timestamp, so both canvases can call it)
    func step(_ date: Date, size: CGSize) {
        self.size = size
        if suspended { last = date; return }
        if let l = last, date <= l { return }
        let dt = min(0.05, date.timeIntervalSince(last ?? date.addingTimeInterval(-0.016))); last = date; t += dt
        let k = min(1, dt * 1.2)
        func e(_ a: inout Double, _ b: Double) { a += (b - a) * k }
        e(&cur.sky, tgt.sky); e(&cur.rain, tgt.rain); e(&cur.snow, tgt.snow); e(&cur.ice, tgt.ice); e(&cur.fog, tgt.fog); e(&cur.haze, tgt.haze)
        tiltS += (max(-1, min(1, abs(tilt) < 0.05 ? 0 : tilt)) - tiltS) * min(1, dt * 7)
        e(&cur.wind, tgt.wind); e(&cur.windX, tgt.windX); e(&cur.thunder, tgt.thunder); e(&cur.day, tgt.day); e(&cur.night, tgt.night); e(&cur.cold, tgt.cold)
        guard mode != .off else { return }
        updateReference(dt)
        frostLevel = min(1, tgt.cold * 1.5)   // frost is simply there whenever it is freezing: no fade-in, no growth
        simulateFront(dt)
    }

    private var red: Double { mode == .reduced ? 0.35 : 1 }
    private var slant: Double { cur.windX * 180 + cur.wind * 40 * (cur.windX < 0 ? -1 : 1) + gust * cur.wind * 55 }

    // MARK: Surfaces
    private func visibleSurfaces() -> [FXSurface] {
        let dy = CGFloat(surfScroll - scrollY)
        return surfaces.values.map { s -> FXSurface in
            var q = s; if !s.pinned { q.rect = s.rect.offsetBy(dx: 0, dy: dy) }; return q
        }.filter { s in
            let r = s.rect
            return r.width >= 60 && r.height >= 30 && r.maxY > -40 && r.minY < size.height + 40 && r.maxX > 0 && r.minX < size.width
                && (s.pinned || r.minY > topInset)
        }
    }
    private func state(for s: FXSurface) -> Surf {
        let cols = max(8, Int(ceil(s.rect.width / 4)))
        if let st = states[s.id], st.cols == cols { st.width = s.rect.width; st.height = s.rect.height; return st }
        let st = Surf(); let old = states[s.id]
        st.cols = cols; st.width = s.rect.width; st.height = s.rect.height
        st.snow = Array(repeating: 0, count: cols)
        var n = Double.random(in: 0...6)
        st.noise = (0..<cols).map { _ in n += .random(in: -0.4...0.4); return 0.8 + sin(n) * 0.2 + .random(in: 0...0.1) }
        if let o = old { st.wet = o.wet; for i in 0..<cols { st.snow[i] = o.snow[min(o.cols - 1, Int(Double(i) / Double(cols) * Double(o.cols)))] } }
        if let o = old { st.beads = o.beads; st.runners = o.runners; st.streaks = o.streaks; st.sparks = o.sparks; st.ripples = o.ripples}
        let nd = max(2, Int((s.rect.width - s.radius * 2) / 78))
        st.drips = (0..<nd).map { i in Surf.Drip(u: (Double(i) + 0.25 + .random(in: 0...0.5)) / Double(nd), size: .random(in: 0...0.4), rate: .random(in: 0.5...1.5)) }
        st.radius = Double(s.radius)
        if old == nil {   // first time this tile exists: it has been snowing/raining on it all along
            for i in 0..<cols {
                let x = Double(s.rect.minX) + (Double(i) + 0.5) / Double(cols) * Double(s.rect.width)
                st.snow[i] = min(columnCap(st, i) * env(s, x), refSnow * st.noise[i])
            }
            st.wet = refWet
            let nb = Int(refWet * Double(min(14, max(5, Double(s.rect.width * s.rect.height) / 2400))) * 0.6)
            for _ in 0..<nb { addBead(st, Double(s.rect.width), Double(s.rect.height)) }
        }
        states[s.id] = st
        return st
    }
    private func edgeY(_ s: FXSurface, _ x: Double) -> Double {
        let dx = min(x - s.rect.minX, s.rect.maxX - x), r = Double(s.radius)
        if dx >= r { return s.rect.minY }
        let k = r - max(0, dx)
        return s.rect.minY + r - (max(0, r * r - k * k)).squareRoot()
    }
    private func env(_ s: FXSurface, _ x: Double) -> Double {
        let dx = min(x - s.rect.minX, s.rect.maxX - x)
        return smooth(clamp(dx / (Double(s.radius) * 1.1)))
    }
    private func addSnow(_ s: FXSurface, _ st: Surf, x: Double, amount: Double) {
        let i0 = (x - s.rect.minX) / s.rect.width * Double(st.cols)
        for d in -2...2 {
            let i = Int(i0.rounded()) + d
            guard i >= 0, i < st.cols else { continue }
            let g = exp(-Double(d * d) / 2.2)
            let cap = columnCap(st, i) * env(s, s.rect.minX + (Double(i) + 0.5) / Double(st.cols) * s.rect.width)
            let room = max(0, cap - st.snow[i])
            // growth slows as a column fills (the pile levels off gradually), so it stays lumpy rather than ending up flat
            st.snow[i] += min(room, amount * g * speed * (0.25 + 0.75 * (cap > 0 ? room / cap : 0)))
        }
    }
    private func relax(_ st: Surf) {
        let lim = 1.15
        for _ in 0..<2 { for i in 0..<(st.cols - 1) {
            let d = st.snow[i] - st.snow[i + 1]
            if d > lim { let m = (d - lim) * 0.25; st.snow[i] -= m; st.snow[i + 1] += m }
            else if d < -lim { let m = (-d - lim) * 0.25; st.snow[i] += m; st.snow[i + 1] -= m }
        } }
    }

    // MARK: Shedding (scroll / shake)
    private func throwChunk(x: Double, y: Double, vx: Double, vy: Double, r: Double, from: String) {
        guard chunks.count < 240 else { return }
        chunks.append(Chunk(x: x, y: y, vx: vx, vy: vy, r: r, l: 0, ice: false, from: from, rot: .random(in: 0...6.3), spin: .random(in: -5...5), seed: .random(in: 0...100)))
    }
    /// Snow lets go in slabs: a run of neighbouring columns breaks away together (ragged at the break line) and the clump
    /// is thrown off, rather than the whole pile thinning evenly.
    private func shedSnow(_ s: FXSurface, _ st: Surf, fraction f: Double, vy: Double, all: Bool) {
        var i = 0
        while i < st.cols {
            let end = min(st.cols, i + Int.random(in: 10...26))
            var vol = 0.0, accX = 0.0
            for j in i..<end {
                let h = st.snow[j]; if h <= 0.05 { continue }
                let ragged = (j == i || j == end - 1) ? (all ? Double.random(in: 0.85...1) : Double.random(in: 0.3...0.8)) : 1
                let take = h * (all ? 1 : f) * ragged
                st.snow[j] = h - take
                vol += take; accX += take * (Double(s.rect.minX) + (Double(j) + 0.5) / Double(st.cols) * Double(s.rect.width))
            }
            if vol > 1.2 {
                let cx = accX / vol, base = min(7.5, 1.6 + vol.squareRoot() * 0.3)
                for k in 0..<(1 + Int(min(3, vol / 25))) {   // the slab breaks into a big clump and some smaller ones
                    throwChunk(x: cx + .random(in: -10...10), y: edgeY(s, cx) - 3, vx: .random(in: -60...60) + slant * 0.1, vy: vy - .random(in: 20...(k == 0 ? 120 : 170)),
                               r: k == 0 ? base : base * .random(in: 0.35...0.6), from: s.id)
                }
            }
            i = end
        }
    }
    /// Powder thrown up where a clump lands.
    private func puff(_ x: Double, _ y: Double, _ r: Double, ice: Bool) {
        guard dust.count < 400 else { return }
        for _ in 0..<(6 + Int(r * 2.5)) {
            let sp = 25 + r * 9
            dust.append(Dust(x: x + .random(in: -r...r), y: y - .random(in: 0...3), vx: .random(in: -sp...sp), vy: -.random(in: 15...(60 + r * 12)), r: .random(in: 0.7...2.0), l: .random(in: 0.4...1.0), L: 1.0))
        }
    }

    // MARK: Front simulation
    private func simulateFront(_ dt: Double) {
        let S = visibleSurfaces()
        stats.surfaces = S.count
        let seen = Set(S.map(\.id))
        // tiles that are off screen (or not currently on the page) keep collecting snow and water at the same rate
        let off: [FXSurface] = states.compactMap { id, st in
            guard !seen.contains(id), st.width >= 60, activePrefix.isEmpty || id.hasPrefix(activePrefix + ".") else { return nil }
            return FXSurface(id: id, rect: CGRect(x: 0, y: 0, width: st.width, height: st.height), radius: CGFloat(st.radius))
        }
        let byID = Dictionary(S.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rainK = cur.rain * red, snowK = cur.snow * red
        var maxPile = 0.0, hanging = 0, runnersN = 0

        let gx = tiltS * 1500, gyAcc = 1900 * max(0.3, 1 - 0.55 * tiltS * tiltS)
        gAcc = (gx, gyAcc)
        var splashing = 0, beadsN = 0
        let maxFrost = frostLevel, frosting = 0
        for s in S + off {
            let isOff = !seen.contains(s.id)
            let st = state(for: s)
            let w = Double(s.rect.width), h = Double(s.rect.height)
            if shakeRequested {
                if isOff { for i in 0..<st.cols { st.snow[i] = 0 } } else { shedSnow(s, st, fraction: 1, vy: 0, all: true) }
                st.wet = 0; st.beads.removeAll(); st.runners.removeAll(); st.streaks.removeAll(); for k in st.drips.indices { st.drips[k].size = 0 }
            }

            // frost creeps in from the edges while it is freezing and melts away when it warms up
            if rainK > 0.02 {
                var n = w / 100 * 9 * pow(rainK, 1.15) * dt
                n = n.rounded(.down) + (Double.random(in: 0...1) < n.truncatingRemainder(dividingBy: 1) ? 1 : 0)
                for _ in 0..<Int(n) {
                    if isOff {   // no one is looking: the drop just lands
                        st.wet = min(1, st.wet + 0.004 + cur.rain * 0.004)
                        if Double.random(in: 0...1) < 0.5, st.beads.count < Int(min(14, max(5, w * h / 2400))) { addBead(st, w, h) }
                        continue
                    }
                    let x = Double.random(in: (s.rect.minX + s.radius * 0.6)...(s.rect.maxX - s.radius * 0.6))
                    landers.append(Lander(x: x - slant * 0.12, y: edgeY(s, x) - .random(in: 30...110), v: .random(in: 760...980), rain: true, r: 0, p: 0, id: s.id, tx: x))
                }
            }
            if snowK > 0.02 {
                var n = w / 100 * 5.5 * snowK * dt * max(1, speed * 0.6)
                n = n.rounded(.down) + (Double.random(in: 0...1) < n.truncatingRemainder(dividingBy: 1) ? 1 : 0)
                for _ in 0..<Int(n) {
                    let x = Double.random(in: (s.rect.minX + s.radius * 0.7)...(s.rect.maxX - s.radius * 0.7))
                    let fr = Double.random(in: 1.2...2.8)
                    if isOff {
                        if cur.rain < 0.3 || Double.random(in: 0...1) < 0.3 { addSnow(s, st, x: x, amount: (fr * 0.5 + 0.2) * 0.09) }
                        continue
                    }
                    landers.append(Lander(x: x - slant * 0.15, y: edgeY(s, x) - .random(in: 20...64), v: 36 + fr * 21 + .random(in: 0...14), rain: false, r: fr, p: .random(in: 0...6.3), id: s.id, tx: x))
                }
            }
            // melt: rain, and a slow thaw once snowfall stops
            let melt = meltRate() * dt
            if melt > 0 {
                var melted = 0.0
                for i in 0..<st.cols where st.snow[i] > 0 { let d = min(st.snow[i], melt * (0.6 + st.noise[i] * 0.4)); st.snow[i] -= d; melted += d }
                st.wet = min(1, st.wet + melted / Double(st.cols) * 0.08)
            }

            // tilting the phone: the pile slides toward the low side and spills over the corner
            if abs(tiltS) > 0.1, st.cols > 6, st.snow.contains(where: { $0 > 0.3 }) {
                let dir = tiltS > 0 ? 1 : -1
                let f = clamp((abs(tiltS) - 0.1) * 1.2) * dt * 5
                let order = dir > 0 ? Array((0..<(st.cols - 1)).reversed()) : Array(1..<st.cols)
                for i in order {
                    let j = i + dir
                    let edgeZone = dir > 0 ? j >= st.cols - 3 : j <= 2      // the last columns spill over the corner instead of filling up
                    let xj = Double(s.rect.minX) + (Double(j) + 0.5) / Double(st.cols) * w
                    let room = edgeZone ? Double.infinity : max(0, columnCap(st, j) * env(s, xj) - st.snow[j])
                    let m = min(room, st.snow[i] * min(0.5, f * (0.55 + 0.45 * st.noise[i])))
                    st.snow[i] -= m; st.snow[j] += m
                }
                for i in (dir > 0 ? [st.cols - 1, st.cols - 2, st.cols - 3] : [0, 1, 2]) {
                    let x = Double(s.rect.minX) + (Double(i) + 0.5) / Double(st.cols) * w
                    let cap = columnCap(st, i) * env(s, x)
                    if st.snow[i] > cap { st.spillAcc += st.snow[i] - cap; st.spillX = x; st.snow[i] = cap }
                }
                if st.spillAcc > 2.4, isOff { st.spillAcc = 0 }
                if st.spillAcc > 2.4, chunks.count < 240 {
                    throwChunk(x: dir > 0 ? Double(s.rect.maxX) - 3 : Double(s.rect.minX) + 3, y: Double(s.rect.minY) + Double(s.radius) * 0.75, vx: Double(dir) * .random(in: 25...80), vy: .random(in: -15...40), r: min(6, 1.4 + st.spillAcc * 0.6), from: s.id)
                    st.spillAcc = 0
                }
            } else { st.spillAcc = 0 }
            relax(st)
            st.wet = max(0, st.wet - dt * (cur.rain > 0.05 ? 0.004 : 0.035))

            // ---- water on the glass (all in the card's own coordinates)
            let gy = max(0.15, 1 - 0.6 * tiltS * tiltS)
            let freezing = cur.cold > 0.02          // below freezing the water just freezes where it is: nothing runs and nothing hangs
            if freezing {
                for q in st.runners { st.beads.append(.init(x: q.x, y: q.y, r: min(q.r, 2.2), crit: 9)) }
                st.runners.removeAll(); st.streaks.removeAll()
                for k in st.drips.indices { st.drips[k].size = 0 }
            }
            let maxBeads = Int(min(14, max(5, w * h / 2400)))
            if st.wet > 0.12, st.beads.count < maxBeads / 2, Double.random(in: 0...1) < dt * st.wet * 1.5 { addBead(st, w, h) }
            let grow = (cur.rain * 0.09 + st.wet * 0.07) * dt
            let dry = cur.rain < 0.05 && st.wet < 0.05
            var bi = 0
            while bi < st.beads.count {
                st.beads[bi].r += grow * (dry ? 0 : 1) - (dry ? dt * 0.012 : 0)
                if st.beads[bi].r < 0.45 { st.beads.remove(at: bi); continue }
                bi += 1
            }
            var ba = 0   // drops that touch pool into one bigger drop
            while ba < st.beads.count {
                var bb = ba + 1
                while bb < st.beads.count {
                    let A = st.beads[ba], B = st.beads[bb]
                    if hypot(A.x - B.x, A.y - B.y) < (A.r + B.r) * 0.85 {
                        let a2 = A.r * A.r, b2 = B.r * B.r
                        st.beads[ba] = Surf.Bead(x: (A.x * a2 + B.x * b2) / (a2 + b2), y: (A.y * a2 + B.y * b2) / (a2 + b2), r: (a2 + b2).squareRoot() * 0.98, crit: max(A.crit, B.crit))
                        st.beads.remove(at: bb)
                    } else { bb += 1 }
                }
                ba += 1
            }
            bi = 0
            while bi < st.beads.count {   // heavy enough to overcome the surface tension: it lets go and runs
                let b = st.beads[bi]
                if b.r >= b.crit, !freezing {
                    st.runners.append(.init(x: b.x, y: b.y, r: b.r, pause: 0, runFor: .random(in: 0.3...0.9), wob: .random(in: 0...6.3)))
                    st.beads.remove(at: bi)
                } else { bi += 1 }
            }
            var i = 0
            while i < st.runners.count {
                var q = st.runners[i]
                if q.pause > 0 { q.pause -= dt; q.v *= pow(0.002, dt) }
                else {
                    q.v += (6 * q.r * q.r + 8 - q.v) * min(1, dt * 7)           // heavier drops run faster
                    q.run += dt
                    if q.run > q.runFor { q.pause = .random(in: 0.25...1.3); q.run = 0; q.runFor = .random(in: 0.3...0.9) }
                }
                let step = q.v * dt
                q.y += step * gy
                q.x += step * (tiltS * 1.1 + sin(q.y * 0.07 + q.wob) * 0.3)
                q.x = min(max(q.x, Double(s.radius) * 0.35), w - Double(s.radius) * 0.35)
                q.r = max(0.9, q.r - step * 0.0012)                              // it leaves water behind in its track
                if let l = q.trail.last { if hypot(q.x - l.x, q.y - l.y) > 2 { q.trail.append(CGPoint(x: q.x, y: q.y)) } } else { q.trail.append(CGPoint(x: q.x, y: q.y)) }
                if q.trail.count > 30 { q.trail.removeFirst() }
                var bk = 0
                while bk < st.beads.count {   // it swallows any drop it runs over
                    let b = st.beads[bk]
                    if abs(b.x - q.x) < q.r + b.r * 0.8, b.y > q.y - q.r, b.y < q.y + q.r * 1.6 { q.r = min(3.8, (q.r * q.r + b.r * b.r * 0.85).squareRoot()); st.beads.remove(at: bk) } else { bk += 1 }
                }
                if q.y >= h - 1 {
                    var best = 0, bd = Double.infinity
                    for (j, d) in st.drips.enumerated() { let dx = abs(Double(s.radius) + d.u * (w - Double(s.radius) * 2) - q.x); if dx < bd { bd = dx; best = j } }
                    if !st.drips.isEmpty { st.drips[best].size += 0.4 * q.r / 2 }
                    if q.trail.count > 3 { st.streaks.append(.init(pts: q.trail, w: q.r * 0.5)) }
                    st.runners.remove(at: i); continue
                }
                if q.r <= 1.05, q.pause > 0 {   // spent: it stops for good as a small drop
                    st.beads.append(.init(x: q.x, y: q.y, r: 1.0, crit: .random(in: 2.5...3.4)))
                    if q.trail.count > 3 { st.streaks.append(.init(pts: q.trail, w: 0.8)) }
                    st.runners.remove(at: i); continue
                }
                st.runners[i] = q; i += 1
            }
            var ra = 0
            while ra < st.runners.count {   // runners that meet merge into one bigger, faster drop
                var rb = ra + 1
                while rb < st.runners.count {
                    let A = st.runners[ra], B = st.runners[rb]
                    if abs(A.x - B.x) < A.r + B.r, abs(A.y - B.y) < (A.r + B.r) * 1.6 {
                        var m = A.r >= B.r ? A : B; m.r = min(3.8, (A.r * A.r + B.r * B.r).squareRoot()); m.v = max(A.v, B.v); m.pause = 0
                        st.runners[ra] = m; st.runners.remove(at: rb)
                    } else { rb += 1 }
                }
                ra += 1
            }
            for k in st.streaks.indices { st.streaks[k].age += dt }
            st.streaks.removeAll { $0.age > 5 }
            if st.streaks.count > 14 { st.streaks.removeFirst(st.streaks.count - 14) }

            // ---- water along the bottom edge: it gathers into a drop, necks, pinches off and falls
            let bottom = Double(s.rect.maxY)
            for k in 0..<st.drips.count {
                if abs(tiltS) > 0.05 { st.drips[k].u = min(0.97, max(0.03, st.drips[k].u + tiltS * dt * 0.05)) }
                let atLow = (tiltS > 0.2 && st.drips[k].u > 0.9) || (tiltS < -0.2 && st.drips[k].u < 0.1)
                if st.wet > 0.06, !freezing {
                    st.drips[k].size += dt * (st.wet * st.drips[k].rate * 0.25 + (atLow ? abs(tiltS) * 0.12 : 0))
                    if st.drips[k].size >= 1 {
                        let g = Self.dripShape(1)
                        if !isOff { drops.append(Drop(x: Double(s.rect.minX + s.radius) + st.drips[k].u * (w - Double(s.radius) * 2) + tiltS * 2, y: bottom + g.length - g.r, vx: tiltS * 25, v: 18, r: g.r * 0.92, from: s.id)) }
                        st.drips[k].size = .random(in: 0.06...0.16)
                        st.wet = max(0, st.wet - 0.012)
                    }
                } else { st.drips[k].size = max(0, st.drips[k].size - dt * (freezing ? 1 : 0.12)) }
            }

            // ---- splashes that landed on this card
            var sq = 0
            while sq < st.sparks.count { st.sparks[sq].l -= dt; if st.sparks[sq].l <= 0 { st.sparks.remove(at: sq); continue }; st.sparks[sq].vy += 900 * dt; st.sparks[sq].x += st.sparks[sq].vx * dt; st.sparks[sq].y += st.sparks[sq].vy * dt; sq += 1 }
            sq = 0
            while sq < st.ripples.count { st.ripples[sq].l -= dt; if st.ripples[sq].l <= 0 { st.ripples.remove(at: sq) } else { sq += 1 } }
            splashing += st.sparks.count + st.ripples.count
            runnersN += st.runners.count; beadsN += st.beads.count
            for j in 0..<st.cols { maxPile = max(maxPile, st.snow[j]) }
            hanging += st.drips.filter { $0.size >= 0.08 }.count
        }
        stats.splashing = splashing; stats.frosting = frosting; stats.beads = beadsN; stats.maxFrost = maxFrost

        // landers
        var i = 0
        while i < landers.count {
            var p = landers[i]
            guard let s = byID[p.id] else { landers.remove(at: i); continue }
            var ty = edgeY(s, p.tx)
            if !p.rain, let st = states[s.id] {
                let c = min(max(Int((p.x - Double(s.rect.minX)) / Double(s.rect.width) * Double(st.cols)), 0), st.cols - 1)
                ty = edgeY(s, p.x) - st.snow[c] * 0.9
            }
            if p.rain {
                p.y += p.v * dt; p.x += slant * dt * 0.9
                if p.y >= ty {
                    splashOn(s, p.x, ty, 1)
                    let st = state(for: s); st.wet = min(1, st.wet + 0.004 + cur.rain * 0.004)
                    if Double.random(in: 0...1) < 0.5, st.beads.count < Int(min(14, max(5, Double(s.rect.width * s.rect.height) / 2400))) { addBead(st, Double(s.rect.width), Double(s.rect.height)) }
                    landers.remove(at: i); continue
                }
            } else {   // snow builds up slowly (minutes, not seconds); the Settings time-lapse speeds it up
                p.y += p.v * dt; p.p += dt * (1.2 + 2.4 / p.r); p.x += (sin(p.p) * (15 - p.r * 2.4) + slant * 0.25 + gust * 14) * dt
                if p.y >= ty {
                    if cur.rain < 0.3 || Double.random(in: 0...1) < 0.3 { addSnow(s, state(for: s), x: min(max(p.x, Double(s.rect.minX + s.radius * 0.7)), Double(s.rect.maxX - s.radius * 0.7)), amount: (p.r * 0.5 + 0.2) * 0.09) }
                    landers.remove(at: i); continue
                }
            }
            landers[i] = p; i += 1
        }
        if landers.count > 1800 { landers.removeFirst(300) }

        // falling drips
        i = 0
        while i < drops.count {
            var d = drops[i]; let py = d.y
            d.v += gAcc.y * dt; d.vx += gAcc.x * dt; d.y += d.v * dt; d.x += d.vx * dt
            var hit: FXSurface?
            for s in S where s.id != d.from {
                let ty = edgeY(s, d.x)
                if d.x > Double(s.rect.minX + s.radius * 0.5), d.x < Double(s.rect.maxX - s.radius * 0.5), py < ty, d.y >= ty { hit = s; break }
            }
            if let h = hit { splashOn(h, d.x, edgeY(h, d.x), 1.4); let st = state(for: h); st.wet = min(1, st.wet + 0.03); drops.remove(at: i); continue }
            if d.y > Double(size.height) + 20 || d.x < -40 || d.x > Double(size.width) + 40 { drops.remove(at: i); continue }
            drops[i] = d; i += 1
        }
        // chunks of snow falling off tiles: they land on whatever tile is below
        i = 0
        while i < chunks.count {
            var c = chunks[i]; let py = c.y
            c.vy += gAcc.y * 0.8 * dt; c.vx += gAcc.x * 0.8 * dt; c.vx *= pow(0.5, dt); c.vy *= pow(0.2, dt)   // air drag: it settles to a terminal speed
            c.x += c.vx * dt; c.y += c.vy * dt; c.l += dt; c.rot += c.spin * dt
            var hit: FXSurface?
            for s in S where s.id != c.from {
                let ty = edgeY(s, c.x)
                if c.x > Double(s.rect.minX + s.radius * 0.5), c.x < Double(s.rect.maxX - s.radius * 0.5), py < ty, c.y >= ty { hit = s; break }
            }
            if let h = hit {
                puff(c.x, edgeY(h, c.x), c.r, ice: c.ice)
                if !c.ice { addSnow(h, state(for: h), x: c.x, amount: c.r * 0.5) }
                chunks.remove(at: i); continue
            }
            if c.y > Double(size.height) + 30 || c.l > 3 { chunks.remove(at: i); continue }
            // a loose clump crumbles as it falls: it splits in two and sheds powder
            if c.r > 2.6, c.l > 0.25, chunks.count < 230, Double.random(in: 0...1) < dt * (0.9 + c.r * 0.15) {
                let n = Chunk(x: c.x + .random(in: -2...2), y: c.y, vx: c.vx + .random(in: 25...70) * (Bool.random() ? 1 : -1), vy: c.vy * 0.9, r: c.r * 0.55, l: c.l, ice: false, from: c.from, rot: .random(in: 0...6.3), spin: .random(in: -6...6), seed: .random(in: 0...100))
                c.r *= 0.75; c.vx -= (n.vx - c.vx) * 0.4
                chunks.append(n)
                for _ in 0..<4 where dust.count < 400 { dust.append(Dust(x: c.x + .random(in: -c.r...c.r), y: c.y + .random(in: -c.r...c.r), vx: .random(in: -35...35), vy: .random(in: -20...25), r: .random(in: 0.6...1.6), l: .random(in: 0.4...0.9), L: 0.9)) }
            }
            if !c.ice, dust.count < 400, Double.random(in: 0...1) < dt * (10 + c.r * 4) {
                dust.append(Dust(x: c.x + .random(in: -c.r...c.r), y: c.y + .random(in: -c.r * 0.5...c.r), vx: .random(in: -18...18) + c.vx * 0.1, vy: .random(in: -10...25), r: .random(in: 0.5...1.5), l: .random(in: 0.45...1.1), L: 1.1))
            }
            chunks[i] = c; i += 1
        }
        i = 0
        while i < dust.count { dust[i].l -= dt; if dust[i].l <= 0 { dust.remove(at: i); continue }; dust[i].vy += 90 * dt; dust[i].vx *= pow(0.3, dt); dust[i].x += dust[i].vx * dt; dust[i].y += dust[i].vy * dt; i += 1 }
        if shakeRequested { refSnow = 0; refWet = 0 }
        shakeRequested = false
        // lightning scheduling
        if cur.thunder > 0.3, red == 1 {
            nextBolt -= dt
            if nextBolt < 0 { nextBolt = .random(in: 5...13); strike() }
        }
        if flash > 0.01 { flash *= pow(0.0009, dt) }
        if var b = bolt { b.age += dt; bolt = b.age > 0.55 ? nil : b }

        stats.maxPile = maxPile; stats.hanging = hanging; stats.falling = drops.count + chunks.count; stats.runners = runnersN; stats.landers = landers.count
    }

    /// A splash is stored on the card it hit, in that card's coordinates, so it rides along with the card when scrolling.
    private func splashOn(_ s: FXSurface, _ x: Double, _ y: Double, _ k: Double) {
        let st = state(for: s)
        let lx = x - Double(s.rect.minX), ly = y - Double(s.rect.minY)
        if st.sparks.count < 70 {
            for _ in 0..<(2 + Int(Double.random(in: 0...2) * k)) {
                st.sparks.append(.init(x: lx, y: ly, vx: .random(in: -70...70), vy: -.random(in: 70...170) * k, r: .random(in: 0.6...1.3), l: .random(in: 0.22...0.4), L: 0.4))
            }
        }
        if st.ripples.count < 16 { st.ripples.append(.init(x: lx, y: ly + 1, l: 0.35)) }
    }
    private func addBead(_ st: Surf, _ w: Double, _ h: Double) {
        st.beads.append(.init(x: .random(in: 8...max(9, w - 8)), y: .random(in: 10...max(11, h - 12)), r: .random(in: 0.5...1.0), crit: .random(in: 2.1...2.7)))
    }
    private var gAcc: (x: Double, y: Double) = (0, 1900)
    /// Shape of a drop hanging from an edge: bulb radius, total length below the edge and how far the neck has thinned (0…1).
    static func dripShape(_ size: Double) -> (r: Double, length: Double, pinch: Double) {
        let s = max(0, min(1, size))
        let r = 1.1 + 2.5 * pow(s, 0.8)
        let neck = pow(max(0, s - 0.35), 1.6) * 7.5
        return (r, r * 2 + neck, max(0, min(1, (s - 0.72) / 0.28)))
    }

    private func strike() {
        var paths: [([CGPoint], Double)] = []
        func make(_ x0: Double, _ y0: Double, _ ang: Double, _ len: Double, _ w: Double, _ depth: Int) {
            var x = x0, y = y0; var pts = [CGPoint(x: x, y: y)]; let n = 14
            for _ in 0..<n {
                x += sin(ang) * len / Double(n) + .random(in: -14...14); y += cos(ang) * len / Double(n); pts.append(CGPoint(x: x, y: y))
                if depth < 2, Double.random(in: 0...1) < 0.12 { make(x, y, ang + .random(in: -0.9...0.9), len * .random(in: 0.25...0.5), w * 0.55, depth + 1) }
            }
            paths.append((pts, w))
        }
        make(.random(in: 0.15...0.85) * Double(size.width), -10, .random(in: -0.25...0.25), Double(size.height) * .random(in: 0.4...0.65), 2.6, 0)
        bolt = (0, paths); flash = 1; stats.flashes += 1
    }

    // MARK: Back layer drawing
    private func newCloud(initial: Bool) -> Cloud {
        let sprite = Int.random(in: 0..<CloudSprites.images.count)
        let flat = sprite >= CloudSprites.cumulusCount
        return Cloud(x: initial ? .random(in: -0.2...1.2) : -0.45, y: .random(in: flat ? 0.1...0.5 : 0.03...0.38), w: .random(in: flat ? 300...460 : 220...380), v: .random(in: 0.004...0.011), a: 0, sprite: sprite)
    }

    /// Falling flakes, chunks and snow dust. Drawn on the layer *behind* the cards so snow never passes in front of one.
    private func drawFallingSnow(_ ctx: inout GraphicsContext) {
        let S = visibleSurfaces(); let byID = Dictionary(S.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // falling rain streaks / flakes that will land on tiles
        for p in landers {
            guard let s = byID[p.id] else { continue }
            let ty = edgeY(s, p.tx)
            if p.rain {
                let prog = clamp((p.y - (ty - 110)) / 30)
                var q = Path(); q.move(to: CGPoint(x: p.x - slant * 0.011, y: p.y - 15)); q.addLine(to: CGPoint(x: p.x, y: p.y))
                ctx.stroke(q, with: .color(Color(red: 0.84, green: 0.91, blue: 1).opacity(0.5 * prog)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
            } else {
                let prog = clamp((p.y - (ty - 64)) / 20)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - p.r, y: p.y - p.r, width: p.r * 2, height: p.r * 2)), with: .color(.white.opacity(0.9 * prog)))
            }
        }
        for c in chunks {
            let a = clamp(1 - c.l / 3)
            if c.ice {
                let L = max(4, c.r), ang = atan2(c.vy, c.vx) - .pi / 2
                var q = Path(); q.move(to: CGPoint(x: 0, y: -L / 2)); q.addLine(to: CGPoint(x: 1.6, y: L / 2)); q.addLine(to: CGPoint(x: -1.6, y: L / 2)); q.closeSubpath()
                var l = ctx; l.translateBy(x: c.x, y: c.y); l.rotate(by: .radians(ang))
                l.fill(q, with: .color(Color(red: 0.88, green: 0.96, blue: 1).opacity(0.85 * a)))
            } else {
                // an irregular lump: a handful of overlapping blobs, tumbling, with a bluish shaded underside
                func fr(_ v: Double) -> Double { abs(sin(v) * 43758.5453).truncatingRemainder(dividingBy: 1) }
                var body = Path(), shade = Path()
                for k in 0..<5 {
                    let ang = c.seed * 1.7 + Double(k) * 1.26, d = c.r * (0.2 + 0.32 * fr(c.seed * 12.9 + Double(k) * 4.1)), rr = c.r * (0.46 + 0.3 * fr(c.seed * 7.3 + Double(k) * 2.7))
                    let rect = CGRect(x: cos(ang) * d - rr, y: sin(ang) * d - rr * 0.85, width: rr * 2, height: rr * 1.7)
                    body.addEllipse(in: rect); shade.addEllipse(in: rect.offsetBy(dx: 0, dy: c.r * 0.2))
                }
                var l = ctx; l.translateBy(x: c.x, y: c.y); l.rotate(by: .radians(c.rot))
                l.fill(shade, with: .color(Color(red: 0.6, green: 0.7, blue: 0.87).opacity(0.55 * a)))
                l.fill(body, with: .color(.white.opacity(0.96 * a)))
            }
        }
        for d in dust {
            ctx.fill(Path(ellipseIn: CGRect(x: d.x - d.r, y: d.y - d.r, width: d.r * 2, height: d.r * 2)), with: .color(.white.opacity(clamp(d.l / d.L) * 0.75)))
        }
    }

    func drawBack(_ ctx: inout GraphicsContext, size: CGSize, date: Date) {
        step(date, size: size)
        guard mode != .off else { return }
        drawFallingSnow(&ctx)
        let W = Double(size.width), H = Double(size.height), c = cur
        let dt = 1.0 / 60
        let dark = clamp(c.rain * 0.6 + c.snow * 0.3 + c.thunder * 0.5 + (c.sky > 0.85 ? 0.25 : 0))
        let clearness = 1 - c.sky * 0.85 - c.fog * 0.4

        if c.day > 0.05, clearness > 0.05 {
            let a = c.day * clearness, sx = W * 0.78, sy = H * 0.12 + sin(t * 0.2) * 3
            let glow = Path(CGRect(x: 0, y: 0, width: W, height: H))
            ctx.fill(glow, with: .radialGradient(Gradient(stops: [
                .init(color: Color(red: 1, green: 0.97, blue: 0.84).opacity(0.55 * a), location: 0),
                .init(color: Color(red: 1, green: 0.93, blue: 0.67).opacity(0.28 * a), location: 0.12),
                .init(color: Color(red: 1, green: 0.86, blue: 0.59).opacity(0.07 * a), location: 0.5),
                .init(color: .clear, location: 1)]), center: CGPoint(x: sx, y: sy), startRadius: 0, endRadius: max(W, H) * 0.6))
            ctx.drawLayer { l in
                l.addFilter(.shadow(color: Color(red: 1, green: 0.94, blue: 0.7).opacity(0.9), radius: 28))
                l.fill(Path(ellipseIn: CGRect(x: sx - 34, y: sy - 34, width: 68, height: 68)), with: .color(Color(red: 1, green: 1, blue: 0.94).opacity(0.85 * a)))
            }
            for (f, r, al) in [(0.25, 26.0, 0.06), (0.45, 16.0, 0.05), (0.7, 40.0, 0.04)] {
                let x = sx + (W * 0.18 - sx) * f, y = sy + (H * 0.75 - sy) * f
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(al * a)))
            }
        }
        if c.night > 0.05, clearness > 0.05 {
            let a = c.night * clearness
            for s in stars {
                let tw = 0.55 + 0.45 * sin(t * s.s + s.p)
                ctx.fill(Path(ellipseIn: CGRect(x: s.x * W - s.r, y: s.y * H - s.r, width: s.r * 2, height: s.r * 2)), with: .color(.white.opacity(a * tw * (s.y > 0.5 ? 0.6 : 1))))
            }
            let mx = W * 0.2, my = H * 0.13
            ctx.fill(Path(CGRect(x: 0, y: 0, width: W, height: 320)), with: .radialGradient(Gradient(colors: [Color(red: 0.86, green: 0.9, blue: 1).opacity(0.3 * a), .clear]), center: CGPoint(x: mx, y: my), startRadius: 0, endRadius: 160))
            ctx.drawLayer { l in
                l.addFilter(.shadow(color: Color(red: 0.78, green: 0.84, blue: 1).opacity(0.8), radius: 16))
                l.fill(Path(ellipseIn: CGRect(x: mx - 20, y: my - 20, width: 40, height: 40)), with: .color(Color(red: 0.96, green: 0.97, blue: 1).opacity(0.9 * a)))
            }
            if red == 1, a > 0.5 {
                if shoot == nil { nextShoot -= dt; if nextShoot < 0 { shoot = (.random(in: 0.2...0.9) * W, .random(in: 0.02...0.3) * H, 0); nextShoot = .random(in: 10...25) } }
                if var s = shoot {
                    s.l += dt * 1.6; let x1 = s.x - s.l * 420, y1 = s.y + s.l * 200, al = sin(clamp(s.l) * .pi)
                    var p = Path(); p.move(to: CGPoint(x: x1, y: y1)); p.addLine(to: CGPoint(x: x1 + 99, y: y1 - 47))
                    ctx.stroke(p, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(al * 0.9)]), startPoint: CGPoint(x: x1, y: y1), endPoint: CGPoint(x: x1 + 99, y: y1 - 47)), lineWidth: 1.6)
                    shoot = s.l > 1 ? nil : s
                }
            }
        }
        // clouds
        let want = Int((clamp(c.sky) * Double(clouds.count)).rounded())
        let night = c.night > 0.5
        let tone: (Double, Double, Double) = night ? (0.55 - dark * 0.3, 0.62 - dark * 0.33, 0.78 - dark * 0.4) : (1 - dark * 0.55, 1 - dark * 0.5, 1 - dark * 0.42)
        for i in 0..<clouds.count {
            var cl = clouds[i]
            let target = i < want ? 0.55 + 0.4 * clamp(c.sky) : 0
            cl.a += (target - cl.a) * min(1, dt * 0.8)
            cl.x += dt * cl.v * (1 + c.wind * 3 + abs(c.windX) * 1.5) * (c.windX < 0 ? -1 : 1)
            if cl.x > 1.3 { cl.x = -0.35 }; if cl.x < -0.4 { cl.x = 1.3 }
            clouds[i] = cl
            if cl.a < 0.01 { continue }
            let sc = max(1, W / 500), alpha = cl.a * 0.66 * (1 - c.fog * 0.3)
            let sprite = CloudSprites.images[cl.sprite]
            let w = cl.w * sc * 1.5, h = w * Double(sprite.height) / Double(sprite.width)
            let col = Color(red: tone.0, green: tone.1, blue: tone.2)
            let img = ctx.resolve(Image(decorative: sprite, scale: 1))
            ctx.drawLayer { l in
                l.opacity = min(1, alpha * 1.25)
                l.addFilter(.colorMultiply(col))
                l.draw(img, in: CGRect(x: cl.x * W - w / 2, y: cl.y * H * 0.8 - h * 0.78, width: w, height: h))
            }
        }
        stats.clouds = want
        // fog + haze
        if c.fog > 0.02 || c.haze > 0.02 {
            for i in 0..<fogs.count {
                fogs[i].x += fogs[i].v * dt; if fogs[i].x > 1.4 { fogs[i].x = -0.4 }; if fogs[i].x < -0.4 { fogs[i].x = 1.4 }
                let r = max(W, H) * 0.55 * fogs[i].s, cx = fogs[i].x * W, cy = fogs[i].y * H
                let col = night ? Color(red: 0.59, green: 0.65, blue: 0.75) : Color(red: 0.92, green: 0.94, blue: 0.96)
                var l = ctx
                l.translateBy(x: cx, y: cy); l.scaleBy(x: 1.8, y: 0.6); l.translateBy(x: -cx, y: -cy)
                l.fill(Path(CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)), with: .radialGradient(Gradient(colors: [col.opacity(0.5 * c.fog), col.opacity(0)]), center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: r))
            }
            if c.haze > 0.02 { ctx.fill(Path(CGRect(x: 0, y: 0, width: W, height: H)), with: .color(Color(red: 0.82, green: 0.72, blue: 0.59).opacity(c.haze * 0.22))) }
        }
        // distant precipitation (seen through the blur of the glass)
        let wantRain = Int(c.rain * 150 * (W / 1200 + 0.5) * red), wantSnow = Int(c.snow * 170 * (W / 1200 + 0.5) * red)
        let sl = slant
        while far.count < wantRain { far.append(Far(x: .random(in: -100...(W + 100)), y: .random(in: -50...H), v: .random(in: 700...1100), l: .random(in: 10...22), a: .random(in: 0.12...0.32))) }
        if far.count > wantRain { far.removeLast(far.count - wantRain) }
        let rc = night ? Color(red: 0.69, green: 0.78, blue: 0.94) : Color(red: 0.82, green: 0.89, blue: 1)
        var rainPath = [Path](repeating: Path(), count: 3)
        for i in 0..<far.count {
            far[i].y += far[i].v * dt; far[i].x += sl * dt * (far[i].v / 900)
            if far[i].y > H + 20 { far[i].y = -30; far[i].x = .random(in: -100...(W + 100)) }
            let d = far[i], b = min(2, Int(d.a * 8) - 1 + 1) % 3
            rainPath[b].move(to: CGPoint(x: d.x, y: d.y)); rainPath[b].addLine(to: CGPoint(x: d.x - sl * d.l / d.v, y: d.y - d.l))
        }
        for (b, p) in rainPath.enumerated() { ctx.stroke(p, with: .color(rc.opacity(0.14 + Double(b) * 0.09)), style: StrokeStyle(lineWidth: 1.1, lineCap: .round)) }
        while flakes.count < wantSnow { flakes.append(Flake(x: .random(in: 0...W), y: .random(in: -20...H), v: .random(in: 30...80), r: .random(in: 0.9...3.2), p: .random(in: 0...6.3), a: .random(in: 0.35...0.85))) }
        if flakes.count > wantSnow { flakes.removeLast(flakes.count - wantSnow) }
        for i in 0..<flakes.count {
            flakes[i].y += flakes[i].v * dt; flakes[i].p += dt * 1.4; flakes[i].x += (sin(flakes[i].p) * 22 + sl * 0.35) * dt
            if flakes[i].y > H + 6 { flakes[i].y = -8; flakes[i].x = .random(in: 0...W) }
            if flakes[i].x > W + 10 { flakes[i].x = -10 }; if flakes[i].x < -10 { flakes[i].x = W + 10 }
            let f = flakes[i]
            ctx.fill(Path(ellipseIn: CGRect(x: f.x - f.r, y: f.y - f.r, width: f.r * 2, height: f.r * 2)), with: .color(.white.opacity(f.a)))
        }
        // lightning bolt
        if let b = bolt {
            let al = b.age < 0.08 ? 1 : b.age < 0.14 ? 0.2 : b.age < 0.2 ? 0.9 : max(0, 1 - (b.age - 0.2) / 0.35)
            if al > 0 {
                ctx.drawLayer { l in
                    l.addFilter(.shadow(color: Color(red: 0.67, green: 0.75, blue: 1), radius: 12))
                    for (pts, w) in b.paths {
                        var p = Path(); p.addLines(pts)
                        l.stroke(p, with: .color(Color(red: 0.92, green: 0.94, blue: 1).opacity(al)), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
                    }
                }
            }
        }
    }

    // MARK: Front layer drawing

    /// Draws everything attached to one card (frost, snow pile, drops and streaks on the glass, hanging drops, splashes) in
    /// the card's own local space. It is called from a canvas that is part of the scrolling content, so it moves with the card exactly.
    func drawTile(_ ctx: inout GraphicsContext, id: String, pad: CGFloat, size: CGSize) {
        guard mode != .off, let base = surfaces[id] else { return }
        let s = FXSurface(id: id, rect: CGRect(x: pad, y: pad, width: base.rect.width, height: base.rect.height), radius: base.radius, pinned: base.pinned)
        let o = Double(pad)
        // frost belongs to the tile, not to the on-screen simulation, so a tile that is only partly visible is frosted too
        if frostLevel > 0.01 { drawFrost(&ctx, s, frostArt(for: id, base)) }
        guard let st = states[id] else { return }
        var any = false; for i in stride(from: 0, to: st.cols, by: 2) where st.snow[i] > 0.15 { any = true; break }
        if any { drawPile(&ctx, s, st) }

        // wet streaks left by running drops, fading as they dry
        for sk in st.streaks where sk.pts.count > 1 {
            var p = Path(); p.addLines(sk.pts.map { CGPoint(x: $0.x + o, y: $0.y + o) })
            ctx.stroke(p, with: .color(.white.opacity(0.06 * clamp(1 - sk.age / 5))), style: StrokeStyle(lineWidth: max(0.7, sk.w), lineCap: .round, lineJoin: .round))
        }
        // drops sitting on the glass: one path each for body, rim, highlight and the bright lower caustic
        if !st.beads.isEmpty {
            var body = Path(), rim = Path(), glint = Path(), caustic = Path()
            for b in st.beads {
                let x = b.x + o, y = b.y + o, r = b.r
                let e = CGRect(x: x - r, y: y - r * 0.95, width: r * 2, height: r * 1.9)
                body.addEllipse(in: e); rim.addEllipse(in: e)
                let gr = max(0.35, r * 0.2)
                glint.addEllipse(in: CGRect(x: x - r * 0.42 - gr, y: y - r * 0.45 - gr, width: gr * 2, height: gr * 1.7))
                caustic.move(to: CGPoint(x: x + cos(0.35) * r * 0.68, y: y - r * 0.1 + sin(0.35) * r * 0.68))
                caustic.addArc(center: CGPoint(x: x, y: y - r * 0.1), radius: r * 0.68, startAngle: .degrees(20), endAngle: .degrees(160), clockwise: false)
            }
            ctx.fill(body, with: .color(Color(red: 0.8, green: 0.9, blue: 1).opacity(0.1)))
            ctx.stroke(rim, with: .color(.black.opacity(0.08)), lineWidth: 1.1)
            ctx.stroke(rim, with: .color(.white.opacity(0.28)), lineWidth: 0.5)
            ctx.stroke(caustic, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
            ctx.fill(glint, with: .color(.white.opacity(0.7)))
        }
        // drops running down: a trail that thins out behind a round head with a short tapering tail
        for q in st.runners {
            let n = q.trail.count
            if n > 2 {
                for (lo, hi, a, wk) in [(0, n / 3, 0.025, 0.25), (n / 3, 2 * n / 3, 0.05, 0.35), (2 * n / 3, n, 0.085, 0.45)] where hi - lo > 1 {
                    var tp = Path(); tp.addLines(q.trail[lo..<hi].map { CGPoint(x: $0.x + o, y: $0.y + o) })
                    ctx.stroke(tp, with: .color(.white.opacity(a)), style: StrokeStyle(lineWidth: max(0.7, q.r * wk), lineCap: .round, lineJoin: .round))
                }
            }
            let x = q.x + o, y = q.y + o, r = q.r, tail = r * (1.2 + min(2.2, q.v / 45))
            var p = Path()
            p.move(to: CGPoint(x: x, y: y - r - tail))
            p.addQuadCurve(to: CGPoint(x: x + r, y: y), control: CGPoint(x: x + r * 0.85, y: y - r * 1.1))
            for k in 1...10 { let a = Double(k) / 10 * .pi; p.addLine(to: CGPoint(x: x + cos(a) * r, y: y + sin(a) * r * 1.05)) }
            p.addQuadCurve(to: CGPoint(x: x, y: y - r - tail), control: CGPoint(x: x - r * 0.85, y: y - r * 1.1))
            p.closeSubpath()
            ctx.fill(p, with: .color(Color(red: 0.8, green: 0.9, blue: 1).opacity(0.12)))
            ctx.stroke(p, with: .color(.black.opacity(0.07)), lineWidth: 1.1)
            ctx.stroke(p, with: .color(.white.opacity(0.32)), lineWidth: 0.5)
            let gr = max(0.45, r * 0.24)
            ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.4 - gr, y: y - r * 0.2 - gr, width: gr * 2, height: gr * 1.8)), with: .color(.white.opacity(0.7)))
            var cc = Path(); cc.addArc(center: CGPoint(x: x, y: y), radius: r * 0.7, startAngle: .degrees(25), endAngle: .degrees(155), clockwise: false)
            ctx.stroke(cc, with: .color(.white.opacity(0.3)), style: StrokeStyle(lineWidth: 0.7, lineCap: .round))
        }

        let bottom = Double(s.rect.maxY)
        if st.wet > 0.1, cur.cold <= 0.02 {   // a thin glossy film of water along the lower edge
            var film = Path(); film.move(to: CGPoint(x: Double(s.rect.minX + s.radius), y: bottom - 0.6)); film.addLine(to: CGPoint(x: Double(s.rect.maxX - s.radius), y: bottom - 0.6))
            ctx.stroke(film, with: .color(.white.opacity(min(0.3, st.wet * 0.5))), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
        }
        // water hanging from the bottom edge: a bulge that grows, hangs from a thinning neck, then pinches off
        let lean = tiltS * 2.5
        for d in st.drips where d.size >= 0.06 {
            let x0 = Double(s.rect.minX + s.radius) + d.u * Double(s.rect.width - s.radius * 2)
            let g = Self.dripShape(d.size), r = g.r, len = g.length
            let cyB = len - r                                               // bulb centre, below the edge
            let neckHalf = r * (0.82 - 0.55 * g.pinch), foot = r * 1.55     // half-width of the neck and where it meets the edge
            func half(_ t: Double) -> Double {                              // half width at depth t below the edge
                if t >= cyB { let k = t - cyB; return (max(0, r * r - k * k)).squareRoot() }
                let k = t / max(0.001, cyB)
                return neckHalf + (foot - neckHalf) * pow(1 - k, 3) * (cyB > 1 ? 1 : 0) + (r - neckHalf) * pow(k, 6)
            }
            func sx(_ t: Double) -> Double { x0 + lean * pow(t / max(1, len), 1.5) * 1.4 }
            var left: [CGPoint] = [], right: [CGPoint] = []
            let n = 18
            for k in 0...n { let t = len * Double(k) / Double(n); let hw = half(t); left.append(CGPoint(x: sx(t) - hw, y: bottom - 0.5 + t)); right.append(CGPoint(x: sx(t) + hw, y: bottom - 0.5 + t)) }
            var p = Path(); p.addLines(left); p.addLines(right.reversed()); p.closeSubpath()
            ctx.fill(p, with: .linearGradient(Gradient(colors: [Color(red: 0.85, green: 0.93, blue: 1).opacity(0.38), Color(red: 0.7, green: 0.84, blue: 1).opacity(0.22), Color(red: 0.92, green: 0.97, blue: 1).opacity(0.5)]),
                                              startPoint: CGPoint(x: x0 - r, y: bottom), endPoint: CGPoint(x: x0 + r, y: bottom + len)))
            ctx.stroke(p, with: .color(.white.opacity(0.62)), lineWidth: 0.7)
            let hr = max(0.5, r * 0.24), hx = sx(cyB) - r * 0.38, hy = bottom - 0.5 + cyB - r * 0.25
            ctx.fill(Path(ellipseIn: CGRect(x: hx - hr, y: hy - hr, width: hr * 2, height: hr * 1.7)), with: .color(.white.opacity(0.95)))
            var cc = Path(); cc.addArc(center: CGPoint(x: sx(cyB), y: bottom - 0.5 + cyB - r * 0.05), radius: r * 0.65, startAngle: .degrees(30), endAngle: .degrees(150), clockwise: false)
            ctx.stroke(cc, with: .color(.white.opacity(0.5)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
        }

        // splashes: they belong to this card, so they stay on it
        for sp in st.sparks {
            ctx.fill(Path(ellipseIn: CGRect(x: sp.x + o - sp.r, y: sp.y + o - sp.r, width: sp.r * 2, height: sp.r * 2)), with: .color(Color(red: 0.86, green: 0.93, blue: 1).opacity(clamp(sp.l / sp.L) * 0.85)))
        }
        for r in st.ripples {
            let k = 1 - r.l / 0.35
            ctx.stroke(Path(ellipseIn: CGRect(x: r.x + o - (2 + k * 9), y: r.y + o - (0.8 + k * 2.2), width: (2 + k * 9) * 2, height: (0.8 + k * 2.2) * 2)), with: .color(.white.opacity((1 - k) * 0.5)), lineWidth: 1)
        }
    }

    private var frostArts: [String: FrostArt] = [:]
    private func frostArt(for id: String, _ s: FXSurface) -> FrostArt {
        if let a = frostArts[id], abs(a.size.width - s.rect.width) < 1, abs(a.size.height - s.rect.height) < 1 { return a }
        let a = FrostArt(size: s.rect.size, radius: Double(s.radius)); frostArts[id] = a; return a
    }
    /// Frost: the pre-rendered rime and dendrites, clipped to the card. Colder means denser.
    private func drawFrost(_ ctx: inout GraphicsContext, _ s: FXSurface, _ art: FrostArt) {
        guard let img = art.image else { return }
        var c = ctx; c.clip(to: Path(roundedRect: s.rect, cornerRadius: s.radius, style: .continuous))
        c.opacity = 0.3 + 0.2 * frostLevel
        c.draw(Image(decorative: img, scale: art.scale), in: s.rect)
    }

    func drawFront(_ ctx: inout GraphicsContext, size: CGSize, date: Date) {
        step(date, size: size)
        guard mode != .off else { return }
        let S = visibleSurfaces(); let byID = Dictionary(S.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })


        // falling drips
        for d in drops {
            let len = min(26, 4 + hypot(d.v, d.vx) * 0.012)
            var l = ctx; l.translateBy(x: d.x, y: d.y); l.rotate(by: .radians(-atan2(d.vx, d.v)))   // streak points along the fall
            let body = CGRect(x: -d.r * 0.75, y: -len * 0.35 - (len * 0.75 + d.r), width: d.r * 1.5, height: (len * 0.75 + d.r) * 2)
            l.fill(Path(ellipseIn: body), with: .linearGradient(Gradient(colors: [Color(red: 0.86, green: 0.92, blue: 1).opacity(0), Color(red: 0.92, green: 0.96, blue: 1).opacity(0.75)]), startPoint: CGPoint(x: 0, y: -len), endPoint: CGPoint(x: 0, y: d.r)))
            l.fill(Path(ellipseIn: CGRect(x: -d.r * 0.8, y: -d.r * 0.8, width: d.r * 1.6, height: d.r * 1.6)), with: .color(.white.opacity(0.95)))
            l.fill(Path(ellipseIn: CGRect(x: -d.r * 0.45, y: -d.r * 0.5, width: d.r * 0.5, height: d.r * 0.5)), with: .color(.white))
        }
        if flash > 0.01 {
            let f = flash * (0.5 + 0.5 * sin(t * 90))
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.88, green: 0.91, blue: 1).opacity(clamp(f) * 0.42)))
        }
    }

    private func drawPile(_ ctx: inout GraphicsContext, _ s: FXSurface, _ st: Surf) {
        let n = st.cols
        var top: [CGPoint] = [], base: [CGPoint] = []
        top.reserveCapacity(n); base.reserveCapacity(n)
        for i in 0..<n {
            let x = Double(s.rect.minX) + (Double(i) + 0.5) / Double(n) * Double(s.rect.width)
            let ey = edgeY(s, x)
            top.append(CGPoint(x: x, y: ey - st.snow[i] * env(s, x))); base.append(CGPoint(x: x, y: ey + 3 * clamp(st.snow[i] / 2.5)))
        }
        var peak = 0.0; for h in st.snow { peak = max(peak, h) }
        let fade = smooth(clamp((peak - 0.15) / 1.6))       // a new pile grows out of nothing instead of popping in
        var fill = Path()
        fill.move(to: base[0]); fill.addLines(top); fill.addLine(to: base[n - 1])
        for p in base.reversed() { fill.addLine(to: p) }
        fill.closeSubpath()
        let y0 = Double(s.rect.minY)
        ctx.drawLayer { l in
            l.opacity = fade
            l.addFilter(.shadow(color: Color(red: 0.08, green: 0.16, blue: 0.35).opacity(0.28), radius: 4, x: 0, y: 1.5))
            let wetK = min(1, st.wet * 1.6) * 0.55
            func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Color { Color(red: a.0 + (b.0 - a.0) * wetK, green: a.1 + (b.1 - a.1) * wetK, blue: a.2 + (b.2 - a.2) * wetK) }
            l.fill(fill, with: .linearGradient(Gradient(colors: [mix((1, 1, 1), (0.82, 0.89, 0.97)), mix((0.93, 0.96, 1), (0.74, 0.84, 0.95)), mix((0.8, 0.87, 0.96), (0.6, 0.72, 0.88))]),
                                               startPoint: CGPoint(x: 0, y: y0 - 18), endPoint: CGPoint(x: 0, y: y0 + 3)))
        }
        var line = Path(); line.addLines(top)
        ctx.stroke(line, with: .color(.white.opacity(0.95 * fade)), style: StrokeStyle(lineWidth: 1.2 * (0.4 + 0.6 * fade), lineCap: .round, lineJoin: .round))
    }
}



// MARK: - Pre-rendered cloud sprites

/// Soft, realistic cloud sprites rendered once with Core Graphics: dozens of low-alpha puffs layered over a dome-shaped
/// envelope, brighter on top and shaded underneath, with a feathered flat base. Greyscale + alpha so they can be tinted per sky.
enum CloudSprites {
    static let cumulusCount = 4
    static let images: [CGImage] = (0..<cumulusCount).map { _ in render(flat: false) } + (0..<2).map { _ in render(flat: true) }

    private static func render(flat: Bool) -> CGImage {
        let W = 720, H = flat ? 260 : 420
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)           // y down
        let base = Double(H) * (flat ? 0.78 : 0.86)
        let top = Double(H) * (flat ? 0.34 : 0.06)
        let span = base - top
        // dome envelope with a couple of random towers
        let towers = (0..<(flat ? 2 : 3)).map { _ in (x: Double.random(in: 0.25...0.75), h: Double.random(in: 0.55...1.0), w: Double.random(in: 0.12...0.2)) }
        func height(_ u: Double) -> Double {
            let dome = pow(max(0, sin(u * .pi)), flat ? 0.9 : 0.75) * (flat ? 0.45 : 0.55)
            let t = towers.map { $0.h * exp(-pow((u - $0.x) / $0.w, 2)) * (flat ? 0.5 : 1) }.max() ?? 0
            return min(1, dome + t * 0.5) * span
        }
        func puff(_ cx: Double, _ cy: Double, _ r: Double, _ lightness: Double, _ a: Double) {
            let g = CGGradient(colorsSpace: cs, colors: [CGColor(red: lightness, green: lightness, blue: min(1, lightness + 0.03), alpha: a),
                                                         CGColor(red: lightness, green: lightness, blue: min(1, lightness + 0.03), alpha: a * 0.92),
                                                         CGColor(red: lightness, green: lightness, blue: min(1, lightness + 0.03), alpha: 0)] as CFArray, locations: [0, 0.62, 1])!
            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy); ctx.scaleBy(x: 1, y: flat ? 0.55 : 0.85)
            ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: r, options: [])
            ctx.restoreGState()
        }
        // 1) body: many soft puffs, bottom-up so tops land on top
        let n = flat ? 60 : 85
        var puffs: [(Double, Double, Double)] = []
        for _ in 0..<n {
            let u = Double.random(in: 0.06...0.94), hh = height(u)
            let y = base - Double.random(in: 0...1) * hh
            let r = Double.random(in: 0.07...0.17) * Double(W) * (flat ? 0.7 : 0.62) * (0.5 + 0.8 * (hh / span))
            puffs.append((u * Double(W), y, r))
        }
        for p in puffs.sorted(by: { $0.1 > $1.1 }) {
            let t = max(0, min(1, (base - p.1) / span))                           // 0 at the base … 1 at the top
            puff(p.0, p.1, p.2, 0.62 + 0.38 * pow(t, 0.8), 0.55)
        }
        // 2) bright highlights on the sunlit upper edges
        for p in puffs where (base - p.1) / span > 0.45 {
            puff(p.0 - p.2 * 0.15, p.1 - p.2 * 0.3, p.2 * 0.55, 1.0, 0.5)
        }
        // 2b) shaded belly: darken toward the base so each cloud has volume
        ctx.setBlendMode(.sourceAtop)
        let belly = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0.35, alpha: 0), CGColor(red: 0.42, green: 0.46, blue: 0.58, alpha: 0.75)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(belly, start: CGPoint(x: 0, y: base - span * 0.55), end: CGPoint(x: 0, y: base), options: [.drawsAfterEndLocation])
        ctx.setBlendMode(.normal)
        // 3) feathered flat base: erase below the base line with a soft ramp
        ctx.setBlendMode(.destinationOut)
        let ramp = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(ramp, start: CGPoint(x: 0, y: base - Double(H) * 0.07), end: CGPoint(x: 0, y: base + Double(H) * 0.025), options: [.drawsAfterEndLocation])
        // 4) feather the left/right ends
        for (x0, x1) in [(0.0, 0.16), (1.0, 0.84)] {
            let side = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 0)] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(side, start: CGPoint(x: x0 * Double(W), y: 0), end: CGPoint(x: x1 * Double(W), y: 0), options: [])
        }
        return ctx.makeImage()!
    }
}
