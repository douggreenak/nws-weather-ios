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
    struct Drip { var u: Double; var size: Double; var rate: Double }
    var drips: [Drip] = []
    struct Runner { var x: Double; var y: Double; var r: Double; var v = 0.0; var pause: Double; var run = 0.0; var runFor: Double; var trail: [CGPoint] = [] }
    var runners: [Runner] = []
    var width = 0.0
    var prevY: Double?
    var ox = 0.0, oy = 0.0, hasOrigin = false
    struct Icicle { var u: Double; var len: Double; var target: Double; var w: Double; var lean: Double }
    var icicles: [Icicle] = []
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
        landers.removeAll(); drops.removeAll(); sparks.removeAll(); ripples.removeAll(); chunks.removeAll(); dust.removeAll()
        flash = 0; nextBolt = t + 6
    }

    // Simulation state
    private var last: Date?
    private var t = 0.0
    private var size = CGSize(width: 390, height: 844)
    private var states: [String: Surf] = [:]
    private struct Lander { var x: Double; var y: Double; var v: Double; var rain: Bool; var r: Double; var p: Double; var id: String; var tx: Double }
    private var landers: [Lander] = []
    private struct Chunk { var x: Double; var y: Double; var vx: Double; var vy: Double; var r: Double; var l: Double; var ice: Bool; var from: String }
    private var chunks: [Chunk] = []
    private struct Dust { var x: Double; var y: Double; var vx: Double; var vy: Double; var r: Double; var l: Double; var L: Double }
    private var dust: [Dust] = []
    private var shakeRequested = false
    /// Shake the phone: knock snow off the tiles and break the icicles. Precipitation keeps collecting afterwards.
    func shake() { shakeRequested = true }
    private var gust: Double { sin(t * 0.7) * 0.5 + sin(t * 1.9 + 1) * 0.3 + sin(t * 4.1) * 0.2 }
    private struct Drop { var x: Double; var y: Double; var v: Double; var r: Double; var from: String }
    private var drops: [Drop] = []
    private struct Spark { var x: Double; var y: Double; var vx: Double; var vy: Double; var r: Double; var l: Double; var L: Double }
    private var sparks: [Spark] = []
    private struct Ripple { var x: Double; var y: Double; var l: Double }
    private var ripples: [Ripple] = []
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
        let busy = cur.rain > 0.02 || cur.snow > 0.02 || cur.ice > 0.02 || cur.thunder > 0.1 || flash > 0.01 || stats.hanging > 0 || stats.runners > 0 || stats.landers > 0 || !chunks.isEmpty || !dust.isEmpty || stats.maxPile > 0.5
        return busy ? (low ? 1.0 / 30 : 1.0 / 60) : (low ? 1.0 / 15 : 1.0 / 24)
    }

    /// Tile overlays only matter when there is something attached to a card (snow, drips, icicles, beads); otherwise they idle.
    var tileInterval: Double {
        let active = stats.maxPile > 0.15 || stats.hanging > 0 || stats.runners > 0 || cur.snow > 0.02 || cur.rain > 0.02 || cur.cold > 0.01
        return active ? frameInterval : 0.5
    }

    // Statistics for tests/diagnostics
    private(set) var stats = Stats()
    struct Stats { var surfaces = 0, maxPile = 0.0, hanging = 0, falling = 0, runners = 0, flashes = 0, landers = 0, clouds = 0 }

    init() {
        for _ in 0..<150 { stars.append(Star(x: .random(in: 0...1), y: .random(in: 0...0.75), r: .random(in: 0.4...1.5), p: .random(in: 0...6.28), s: .random(in: 0.6...2.2))) }
        for _ in 0..<10 { clouds.append(newCloud(initial: true)) }
        for _ in 0..<6 { fogs.append(Fog(x: .random(in: 0...1), y: .random(in: 0.1...0.95), s: .random(in: 0.55...1.1), v: .random(in: 0.004...0.012) * (Bool.random() ? 1 : -1))) }
    }

    func resetSurfaces() { states.removeAll(); landers.removeAll(); drops.removeAll(); sparks.removeAll() }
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
        e(&cur.wind, tgt.wind); e(&cur.windX, tgt.windX); e(&cur.thunder, tgt.thunder); e(&cur.day, tgt.day); e(&cur.night, tgt.night); e(&cur.cold, tgt.cold)
        guard mode != .off else { return }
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
        if let st = states[s.id], st.cols == cols { st.width = s.rect.width; return st }
        let st = Surf(); let old = states[s.id]
        st.cols = cols; st.width = s.rect.width
        st.snow = Array(repeating: 0, count: cols)
        var n = Double.random(in: 0...6)
        st.noise = (0..<cols).map { _ in n += .random(in: -0.4...0.4); return 0.8 + sin(n) * 0.2 + .random(in: 0...0.1) }
        if let o = old { st.wet = o.wet; for i in 0..<cols { st.snow[i] = o.snow[min(o.cols - 1, Int(Double(i) / Double(cols) * Double(o.cols)))] } }
        if let o = old, !o.icicles.isEmpty { st.icicles = o.icicles }
        else {
            let n = max(2, Int((s.rect.width - s.radius * 2) / 62))
            st.icicles = (0..<n).map { i in
                let target = 3 + pow(Double.random(in: 0...1), 2.2) * 10
                return Surf.Icicle(u: (Double(i) + Double.random(in: 0.1...0.9)) / Double(n), len: target * cur.cold * 0.8, target: target, w: .random(in: 2.2...4.2), lean: .random(in: -0.12...0.12))
            }
        }
        let nd = max(2, Int((s.rect.width - s.radius * 2) / 78))
        st.drips = (0..<nd).map { i in Surf.Drip(u: (Double(i) + 0.25 + .random(in: 0...0.5)) / Double(nd), size: .random(in: 0...0.4), rate: .random(in: 0.5...1.5)) }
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
        let maxH = 5 + 8 * clamp(cur.snow * 1.3)
        for d in -2...2 {
            let i = Int(i0.rounded()) + d
            guard i >= 0, i < st.cols else { continue }
            let g = exp(-Double(d * d) / 2.2)
            let cap = maxH * (0.8 + 0.2 * st.noise[i]) * env(s, s.rect.minX + (Double(i) + 0.5) / Double(st.cols) * s.rect.width)
            st.snow[i] = min(cap, st.snow[i] + amount * g * speed)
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
    private func shedSnow(_ s: FXSurface, _ st: Surf, fraction f: Double, vy: Double, all: Bool) {
        var acc = 0.0, accX = 0.0
        for i in 0..<st.cols {
            let h = st.snow[i]; if h <= 0.05 { continue }
            let take = h * f * (all ? 1 : (0.6 + st.noise[i] * 0.4))
            st.snow[i] = h - take
            let x = Double(s.rect.minX) + (Double(i) + 0.5) / Double(st.cols) * Double(s.rect.width)
            acc += take; accX += take * x
            if acc > 2.2, chunks.count < 240 {
                let cx = accX / acc
                chunks.append(Chunk(x: cx + .random(in: -4...4), y: edgeY(s, cx) - h * 0.5, vx: .random(in: -40...40) + slant * 0.1, vy: vy + .random(in: -40...25), r: min(5.5, 1.5 + acc * 0.7), l: 0, ice: false, from: s.id))
                acc = 0; accX = 0
            }
        }
    }
    private func breakIcicles(_ s: FXSurface, _ st: Surf) {
        let bottom = Double(s.rect.maxY)
        for i in st.icicles.indices where st.icicles[i].len > 3 && chunks.count < 260 {
            let x = Double(s.rect.minX + s.radius) + st.icicles[i].u * Double(s.rect.width - s.radius * 2)
            chunks.append(Chunk(x: x, y: bottom + st.icicles[i].len * 0.5, vx: .random(in: -25...25), vy: .random(in: 0...60), r: st.icicles[i].len, l: 0, ice: true, from: s.id))
            st.icicles[i].len = 0
        }
    }
    private func puff(_ x: Double, _ y: Double, _ r: Double, ice: Bool) {
        guard dust.count < 400 else { return }
        for _ in 0..<(ice ? 3 : 4 + Int(r)) {
            dust.append(Dust(x: x + .random(in: -4...4), y: y - .random(in: 0...3), vx: .random(in: -55...55), vy: -.random(in: 20...85), r: .random(in: 0.8...2.2) * (ice ? 0.7 : 1), l: .random(in: 0.35...0.8), L: 0.8))
        }
    }

    // MARK: Front simulation
    private func simulateFront(_ dt: Double) {
        let S = visibleSurfaces()
        stats.surfaces = S.count
        let byID = Dictionary(S.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rainK = cur.rain * red, snowK = cur.snow * red
        var maxPile = 0.0, hanging = 0, runnersN = 0

        for s in S {
            let st = state(for: s)
            // snow slides off when the tile is moving (scrolling) and everything lets go on a shake
            let dy = st.prevY.map { Double(s.rect.minY) - $0 } ?? 0; st.prevY = Double(s.rect.minY)
            if st.hasOrigin {   // keep running beads attached to the tile as it moves
                let ddx = Double(s.rect.minX) - st.ox, ddy = Double(s.rect.minY) - st.oy
                if ddx != 0 || ddy != 0 { for k in st.runners.indices { st.runners[k].x += ddx; st.runners[k].y += ddy; st.runners[k].trail = st.runners[k].trail.map { CGPoint(x: $0.x + ddx, y: $0.y + ddy) } } }
            }
            st.ox = Double(s.rect.minX); st.oy = Double(s.rect.minY); st.hasOrigin = true
            let sv = dt > 0 ? abs(dy) / dt : 0
            let shed = shakeRequested ? 1.0 : 0.0; _ = sv
            if shed > 0.01 { shedSnow(s, st, fraction: shed, vy: dt > 0 ? dy / dt * 0.15 : 0, all: shakeRequested) }
            if shakeRequested { breakIcicles(s, st); st.wet = 0; st.runners.removeAll(); for k in st.drips.indices { st.drips[k].size = 0 } }
            // icicles grow when it is freezing (faster while there is meltwater), shrink and drip when it thaws
            let bottomY = Double(s.rect.maxY)
            for k in st.icicles.indices {
                let tgt = st.icicles[k].target * cur.cold
                let wetBoost = (st.wet > 0.05 || cur.snow > 0.05 || cur.rain > 0.05) ? 4.0 : 1.0
                let rate = (cur.cold > 0.05 ? 0.02 * wetBoost : 0.6) * speed
                st.icicles[k].len += (tgt - st.icicles[k].len) * min(1, dt * rate)
                if cur.cold < 0.05, st.icicles[k].len > 2, Double.random(in: 0...1) < dt * 0.5 {
                    drops.append(Drop(x: Double(s.rect.minX + s.radius) + st.icicles[k].u * Double(s.rect.width - s.radius * 2) + st.icicles[k].len * st.icicles[k].lean, y: bottomY + st.icicles[k].len, v: 15, r: .random(in: 1.7...2.5), from: s.id))
                }
            }
            if rainK > 0.02 {
                var n = Double(s.rect.width) / 100 * 9 * pow(rainK, 1.15) * dt
                n = n.rounded(.down) + (Double.random(in: 0...1) < n.truncatingRemainder(dividingBy: 1) ? 1 : 0)
                for _ in 0..<Int(n) {
                    let x = Double.random(in: (s.rect.minX + s.radius * 0.6)...(s.rect.maxX - s.radius * 0.6))
                    landers.append(Lander(x: x - slant * 0.12, y: edgeY(s, x) - .random(in: 30...110), v: .random(in: 760...980), rain: true, r: 0, p: 0, id: s.id, tx: x))
                }
            }
            if snowK > 0.02 {
                var n = Double(s.rect.width) / 100 * 5.5 * snowK * dt * max(1, speed * 0.6)
                n = n.rounded(.down) + (Double.random(in: 0...1) < n.truncatingRemainder(dividingBy: 1) ? 1 : 0)
                for _ in 0..<Int(n) {
                    let x = Double.random(in: (s.rect.minX + s.radius * 0.7)...(s.rect.maxX - s.radius * 0.7))
                    let fr = Double.random(in: 1.2...2.8)
                    landers.append(Lander(x: x - slant * 0.15, y: edgeY(s, x) - .random(in: 20...64), v: 36 + fr * 21 + .random(in: 0...14), rain: false, r: fr, p: .random(in: 0...6.3), id: s.id, tx: x))
                }
            }
            // melt: rain, and a slow thaw once snowfall stops
            let melt = (cur.rain * 0.9 + (cur.snow < 0.05 ? 0.12 : 0) + (cur.day > 0.5 && cur.snow < 0.05 ? 0.1 : 0)) * dt * (speed > 1 ? speed * 0.5 : 1) * (1 - cur.cold)
            if melt > 0 {
                var melted = 0.0
                for i in 0..<st.cols where st.snow[i] > 0 { let d = min(st.snow[i], melt * (0.6 + st.noise[i] * 0.4)); st.snow[i] -= d; melted += d }
                st.wet = min(1, st.wet + melted / Double(st.cols) * 0.08)
            }
            relax(st)
            st.wet = max(0, st.wet - dt * (cur.rain > 0.05 ? 0.004 : 0.035))
            // hanging drips detach and fall
            let bottom = Double(s.rect.maxY)
            for i in 0..<st.drips.count {
                if st.wet > 0.06, cur.cold < 0.5 {
                    st.drips[i].size += dt * st.wet * st.drips[i].rate * 0.33
                    if st.drips[i].size >= 1 {
                        st.drips[i].size = .random(in: 0.05...0.2)
                        drops.append(Drop(x: Double(s.rect.minX + s.radius) + st.drips[i].u * Double(s.rect.width - s.radius * 2), y: bottom + 5, v: 20, r: .random(in: 1.9...3.1), from: s.id))
                        st.wet = max(0, st.wet - 0.012)
                    }
                } else { st.drips[i].size = max(0, st.drips[i].size - dt * 0.12) }
            }
            // beads of water running down the face
            if st.wet > 0.2, st.runners.count < 7, Double.random(in: 0...1) < dt * st.wet * Double(s.rect.width) / 140 {
                st.runners.append(.init(x: .random(in: Double(s.rect.minX + s.radius)...Double(s.rect.maxX - s.radius)), y: Double(s.rect.minY) + .random(in: 2...Double(s.rect.height) * 0.45), r: .random(in: 1.1...2.4), pause: .random(in: 0...0.6), runFor: .random(in: 0.25...0.7)))
            }
            var i = 0
            while i < st.runners.count {
                var q = st.runners[i]
                if q.pause > 0 { q.pause -= dt; q.v *= 0.9 }
                else { q.v = min(40 + q.r * 45, q.v + 320 * dt); q.run += dt; if q.run > q.runFor { q.pause = .random(in: 0.3...1.4); q.run = 0; q.runFor = .random(in: 0.25...0.7) } }
                q.y += q.v * dt; q.x += sin(q.y * 0.08) * dt * 6
                q.trail.append(CGPoint(x: q.x, y: q.y)); if q.trail.count > 24 { q.trail.removeFirst() }
                if q.y >= bottom - 1 {
                    var best = 0, bd = Double.infinity
                    for (j, d) in st.drips.enumerated() { let dx = abs(Double(s.rect.minX + s.radius) + d.u * Double(s.rect.width - s.radius * 2) - q.x); if dx < bd { bd = dx; best = j } }
                    if !st.drips.isEmpty { st.drips[best].size += 0.45 * q.r / 2 }
                    st.runners.remove(at: i); continue
                }
                st.runners[i] = q; i += 1
            }
            var ra = 0
            while ra < st.runners.count {   // beads that meet merge into one bigger, faster bead
                var rb = ra + 1
                while rb < st.runners.count {
                    let A = st.runners[ra], B = st.runners[rb]
                    if abs(A.x - B.x) < 2.8, abs(A.y - B.y) < 6 {
                        var m = A.r >= B.r ? A : B; m.r = min(3.4, (A.r * A.r + B.r * B.r).squareRoot()); m.v = max(A.v, B.v); m.pause = 0
                        st.runners[ra] = m; st.runners.remove(at: rb)
                    } else { rb += 1 }
                }
                ra += 1
            }
            runnersN += st.runners.count
            for j in 0..<st.cols { maxPile = max(maxPile, st.snow[j]) }
            hanging += st.drips.filter { $0.size >= 0.08 }.count
        }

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
                    splash(p.x, ty, 1)
                    let st = state(for: s); st.wet = min(1, st.wet + 0.004 + cur.rain * 0.004)
                    landers.remove(at: i); continue
                }
            } else {
                p.y += p.v * dt; p.p += dt * (1.2 + 2.4 / p.r); p.x += (sin(p.p) * (15 - p.r * 2.4) + slant * 0.25 + gust * 14) * dt
                if p.y >= ty {
                    if cur.rain < 0.3 || Double.random(in: 0...1) < 0.3 { addSnow(s, state(for: s), x: min(max(p.x, Double(s.rect.minX + s.radius * 0.7)), Double(s.rect.maxX - s.radius * 0.7)), amount: p.r * 0.5 + 0.2) }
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
            d.v += 1900 * dt; d.y += d.v * dt
            var hit: FXSurface?
            for s in S where s.id != d.from {
                let ty = edgeY(s, d.x)
                if d.x > Double(s.rect.minX + s.radius * 0.5), d.x < Double(s.rect.maxX - s.radius * 0.5), py < ty, d.y >= ty { hit = s; break }
            }
            if let h = hit { splash(d.x, edgeY(h, d.x), 1.4); let st = state(for: h); st.wet = min(1, st.wet + 0.03); drops.remove(at: i); continue }
            if d.y > Double(size.height) + 20 { drops.remove(at: i); continue }
            drops[i] = d; i += 1
        }
        // chunks of snow (and broken icicles) falling off tiles: they land on whatever tile is below
        i = 0
        while i < chunks.count {
            var c = chunks[i]; let py = c.y
            c.vy += 1500 * dt; c.vx *= pow(0.45, dt); c.x += c.vx * dt; c.y += c.vy * dt; c.l += dt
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
            if !c.ice, dust.count < 400, Double.random(in: 0...1) < dt * 8 { dust.append(Dust(x: c.x, y: c.y, vx: .random(in: -25...25), vy: .random(in: -10...30), r: .random(in: 0.8...1.8), l: .random(in: 0.3...0.6), L: 0.6)) }
            chunks[i] = c; i += 1
        }
        i = 0
        while i < dust.count { dust[i].l -= dt; if dust[i].l <= 0 { dust.remove(at: i); continue }; dust[i].vy += 140 * dt; dust[i].vx *= pow(0.3, dt); dust[i].x += dust[i].vx * dt; dust[i].y += dust[i].vy * dt; i += 1 }
        shakeRequested = false
        // sparks & ripples
        i = 0
        while i < sparks.count { sparks[i].l -= dt; if sparks[i].l <= 0 { sparks.remove(at: i); continue }; sparks[i].vy += 900 * dt; sparks[i].x += sparks[i].vx * dt; sparks[i].y += sparks[i].vy * dt; i += 1 }
        i = 0
        while i < ripples.count { ripples[i].l -= dt; if ripples[i].l <= 0 { ripples.remove(at: i) } else { i += 1 } }

        // lightning scheduling
        if cur.thunder > 0.3, red == 1 {
            nextBolt -= dt
            if nextBolt < 0 { nextBolt = .random(in: 5...13); strike() }
        }
        if flash > 0.01 { flash *= pow(0.0009, dt) }
        if var b = bolt { b.age += dt; bolt = b.age > 0.55 ? nil : b }

        stats.maxPile = maxPile; stats.hanging = hanging; stats.falling = drops.count + chunks.count; stats.runners = runnersN; stats.landers = landers.count
    }

    private func splash(_ x: Double, _ y: Double, _ k: Double) {
        if sparks.count > 500 { return }
        for _ in 0..<(2 + Int(Double.random(in: 0...2) * k)) {
            sparks.append(Spark(x: x, y: y, vx: .random(in: -70...70), vy: -.random(in: 70...170) * k, r: .random(in: 0.6...1.3), l: .random(in: 0.22...0.4), L: 0.4))
        }
        if ripples.count < 120 { ripples.append(Ripple(x: x, y: y + 1, l: 0.35)) }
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
                let w = Color.white.opacity(0.95 * a)
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - c.r, y: c.y - c.r * 0.8, width: c.r * 2, height: c.r * 1.6)), with: .color(w))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - c.r * 1.2, y: c.y - c.r * 0.2, width: c.r * 1.1, height: c.r)), with: .color(w))
                ctx.fill(Path(ellipseIn: CGRect(x: c.x + c.r * 0.2, y: c.y - c.r * 0.9, width: c.r * 1.1, height: c.r)), with: .color(w))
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

    /// Draws everything attached to one card (snow pile, running beads, hanging drips, icicles) in the card's own local
    /// space. It is called from a canvas that is part of the scrolling content, so it moves with the card exactly.
    func drawTile(_ ctx: inout GraphicsContext, id: String, pad: CGFloat, size: CGSize) {
        guard mode != .off, let st = states[id], let base = surfaces[id] else { return }
        let s = FXSurface(id: id, rect: CGRect(x: pad, y: pad, width: base.rect.width, height: base.rect.height), radius: base.radius, pinned: base.pinned)
        var any = false; for i in stride(from: 0, to: st.cols, by: 2) where st.snow[i] > 0.15 { any = true; break }
        if any { drawPile(&ctx, s, st) }
        let ox = Double(pad) - st.ox, oy = Double(pad) - st.oy
        for q in st.runners {
            if q.trail.count > 1 {
                var tp = Path(); tp.addLines(q.trail.map { CGPoint(x: $0.x + ox, y: $0.y + oy) })
                ctx.stroke(tp, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: max(0.8, q.r * 0.55), lineCap: .round, lineJoin: .round))
            }
            bead(&ctx, q.x + ox, q.y + oy, q.r)
        }
        let bottom = Double(s.rect.maxY)
        // hanging drips
        for d in st.drips where d.size >= 0.08 {
            let x = Double(s.rect.minX + s.radius) + d.u * Double(s.rect.width - s.radius * 2), r = 1.2 + d.size * 2.6 * (1 - max(0, d.size - 0.7) * 0.5), cy = bottom + r * 0.5 + d.size * 3 + max(0, d.size - 0.55) * r * 3.2
            var p = Path()
            p.move(to: CGPoint(x: x - r * 0.55, y: bottom - 0.5))
            p.addQuadCurve(to: CGPoint(x: x - r, y: cy), control: CGPoint(x: x - r * 0.3, y: bottom + r * 0.5))
            p.addArc(center: CGPoint(x: x, y: cy), radius: r, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
            p.addQuadCurve(to: CGPoint(x: x + r * 0.55, y: bottom - 0.5), control: CGPoint(x: x + r * 0.3, y: bottom + r * 0.5))
            p.closeSubpath()
            ctx.fill(p, with: .linearGradient(Gradient(colors: [Color(red: 0.82, green: 0.91, blue: 1).opacity(0.55), Color(red: 0.92, green: 0.96, blue: 1).opacity(0.28), Color(red: 0.7, green: 0.82, blue: 0.98).opacity(0.5)]), startPoint: CGPoint(x: x - r, y: cy), endPoint: CGPoint(x: x + r, y: cy)))
            ctx.stroke(p, with: .color(.white.opacity(0.7)), lineWidth: 0.8)
            let hr = max(0.6, r * 0.22)
            ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.35 - hr, y: cy - r * 0.3 - hr, width: hr * 2, height: hr * 2)), with: .color(.white.opacity(0.9)))
        }

        for ic in st.icicles where ic.len > 1.2 && cur.cold > 0.01 {
            let x = Double(s.rect.minX + s.radius) + ic.u * Double(s.rect.width - s.radius * 2), len = ic.len, w = ic.w * min(1, len / 7 + 0.35)
            let tipX = x + len * ic.lean
            var p = Path()
            p.move(to: CGPoint(x: x - w / 2, y: bottom - 0.5))
            p.addQuadCurve(to: CGPoint(x: tipX, y: bottom + len), control: CGPoint(x: x - w * 0.3 + len * ic.lean * 0.3, y: bottom + len * 0.55))
            p.addQuadCurve(to: CGPoint(x: x + w / 2, y: bottom - 0.5), control: CGPoint(x: x + w * 0.3 + len * ic.lean * 0.3, y: bottom + len * 0.55))
            p.closeSubpath()
            ctx.fill(p, with: .linearGradient(Gradient(colors: [Color.white.opacity(0.8), Color(red: 0.8, green: 0.92, blue: 1).opacity(0.5), Color(red: 0.7, green: 0.86, blue: 1).opacity(0.25)]),
                                              startPoint: CGPoint(x: x, y: bottom), endPoint: CGPoint(x: tipX, y: bottom + len)))
            ctx.stroke(p, with: .color(.white.opacity(0.5)), lineWidth: 0.6)
            var hl = Path(); hl.move(to: CGPoint(x: x - w * 0.12, y: bottom + 1)); hl.addLine(to: CGPoint(x: x - w * 0.05 + len * ic.lean * 0.6, y: bottom + len * 0.72))
            ctx.stroke(hl, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
        }
    }

    func drawFront(_ ctx: inout GraphicsContext, size: CGSize, date: Date) {
        step(date, size: size)
        guard mode != .off else { return }
        let S = visibleSurfaces(); let byID = Dictionary(S.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })


        // falling drips
        for d in drops {
            let len = min(26, 4 + d.v * 0.012)
            let body = CGRect(x: d.x - d.r * 0.75, y: d.y - len * 0.35 - (len * 0.75 + d.r), width: d.r * 1.5, height: (len * 0.75 + d.r) * 2)
            ctx.fill(Path(ellipseIn: body), with: .linearGradient(Gradient(colors: [Color(red: 0.86, green: 0.92, blue: 1).opacity(0), Color(red: 0.92, green: 0.96, blue: 1).opacity(0.75)]), startPoint: CGPoint(x: d.x, y: d.y - len), endPoint: CGPoint(x: d.x, y: d.y + d.r)))
            ctx.fill(Path(ellipseIn: CGRect(x: d.x - d.r * 0.8, y: d.y - d.r * 0.8, width: d.r * 1.6, height: d.r * 1.6)), with: .color(.white.opacity(0.95)))
        }
        for s in sparks {
            ctx.fill(Path(ellipseIn: CGRect(x: s.x - s.r, y: s.y - s.r, width: s.r * 2, height: s.r * 2)), with: .color(Color(red: 0.86, green: 0.93, blue: 1).opacity(clamp(s.l / s.L) * 0.85)))
        }
        for r in ripples {
            let k = 1 - r.l / 0.35
            ctx.stroke(Path(ellipseIn: CGRect(x: r.x - (2 + k * 9), y: r.y - (0.8 + k * 2.2), width: (2 + k * 9) * 2, height: (0.8 + k * 2.2) * 2)), with: .color(.white.opacity((1 - k) * 0.5)), lineWidth: 1)
        }
        if flash > 0.01 {
            let f = flash * (0.5 + 0.5 * sin(t * 90))
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.88, green: 0.91, blue: 1).opacity(clamp(f) * 0.42)))
        }
    }

    private func bead(_ ctx: inout GraphicsContext, _ x: Double, _ y: Double, _ r: Double) {
        let p = Path(ellipseIn: CGRect(x: x - r * 0.85, y: y - r * 1.15, width: r * 1.7, height: r * 2.3))
        ctx.fill(p, with: .color(Color(red: 0.78, green: 0.88, blue: 1).opacity(0.28)))
        ctx.stroke(p, with: .color(.white.opacity(0.65)), lineWidth: 0.7)
        ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.3 - r * 0.25, y: y - r * 0.4 - r * 0.25, width: r * 0.5, height: r * 0.5)), with: .color(.white.opacity(0.9)))
    }

    private func drawPile(_ ctx: inout GraphicsContext, _ s: FXSurface, _ st: Surf) {
        let n = st.cols
        var top: [CGPoint] = [], base: [CGPoint] = []
        top.reserveCapacity(n); base.reserveCapacity(n)
        for i in 0..<n {
            let x = Double(s.rect.minX) + (Double(i) + 0.5) / Double(n) * Double(s.rect.width)
            let ey = edgeY(s, x)
            top.append(CGPoint(x: x, y: ey - st.snow[i] * env(s, x))); base.append(CGPoint(x: x, y: ey + 3))
        }
        var fill = Path()
        fill.move(to: base[0]); fill.addLines(top); fill.addLine(to: base[n - 1])
        for p in base.reversed() { fill.addLine(to: p) }
        fill.closeSubpath()
        let y0 = Double(s.rect.minY)
        ctx.drawLayer { l in
            l.addFilter(.shadow(color: Color(red: 0.08, green: 0.16, blue: 0.35).opacity(0.28), radius: 4, x: 0, y: 1.5))
            let wetK = min(1, st.wet * 1.6) * 0.55
            func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Color { Color(red: a.0 + (b.0 - a.0) * wetK, green: a.1 + (b.1 - a.1) * wetK, blue: a.2 + (b.2 - a.2) * wetK) }
            l.fill(fill, with: .linearGradient(Gradient(colors: [mix((1, 1, 1), (0.82, 0.89, 0.97)), mix((0.93, 0.96, 1), (0.74, 0.84, 0.95)), mix((0.8, 0.87, 0.96), (0.6, 0.72, 0.88))]),
                                               startPoint: CGPoint(x: 0, y: y0 - 18), endPoint: CGPoint(x: 0, y: y0 + 3)))
        }
        var line = Path(); line.addLines(top)
        ctx.stroke(line, with: .color(.white.opacity(0.95)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
    }
}

@inline(__always) func clamp(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { max(a, min(b, v)) }
@inline(__always) func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }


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
