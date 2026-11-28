import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Foundation

// App icon: a sun behind a liquid-glass cloud. The cloud is lit from a height field (soft bevel), refracts and frosts what is
// behind it, and gets a bright upper rim and a cool lower caustic — computed per pixel rather than faked with gradients.
let N = 1024
let S = Double(N)
let cs = CGColorSpaceCreateDeviceRGB()
func col(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient { CGGradient(colorsSpace: cs, colors: cols as CFArray, locations: locs ?? (0..<cols.count).map { CGFloat($0) / CGFloat(max(1, cols.count - 1)) })! }

func boxBlur(_ a: [Float], r: Int, passes: Int = 3) -> [Float] {
    var src = a, dst = a
    let w = N, h = N, d = Float(2 * r + 1)
    for _ in 0..<passes {
        for y in 0..<h {   // horizontal
            var acc: Float = 0
            for x in -r...r { acc += src[y * w + min(max(x, 0), w - 1)] }
            for x in 0..<w { dst[y * w + x] = acc / d; acc += src[y * w + min(x + r + 1, w - 1)] - src[y * w + max(x - r, 0)] }
        }
        for x in 0..<w {   // vertical
            var acc: Float = 0
            for y in -r...r { acc += dst[min(max(y, 0), h - 1) * w + x] }
            for y in 0..<h { src[y * w + x] = acc / d; acc += dst[min(y + r + 1, h - 1) * w + x] - dst[max(y - r, 0) * w + x] }
        }
    }
    return src
}
@inline(__always) func sstep(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }

/// Cloud silhouette as a smooth 0...1 mask (y up, like CoreGraphics).
func cloudMask() -> [Float] {
    let ctx = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.setFillColor(gray: 1, alpha: 1)
    func e(_ x: Double, _ y: Double, _ r: Double) { ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    ctx.addPath(CGPath(roundedRect: CGRect(x: 190, y: 200, width: 690, height: 260), cornerWidth: 130, cornerHeight: 130, transform: nil)); ctx.fillPath()
    e(335, 400, 125); e(540, 500, 205); e(738, 410, 128)
    let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var m = (0..<N * N).map { Float(p[$0]) / 255 }
    m = boxBlur(m, r: 9)
    return m.map { sstep(0.42, 0.58, $0) }
}

func render(_ name: String, _ mode: String) {
    let dark = mode == "dark", tint = mode == "tinted"
    let ctx = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // ---- sky + sun
    let bg: [CGColor] = tint ? [col(0.22,0.22,0.23), col(0.05,0.05,0.06)]
        : dark ? [col(0.10,0.14,0.36), col(0.02,0.04,0.16)]
        : [col(0.16,0.46,0.96), col(0.42,0.76,1.0)]
    ctx.drawLinearGradient(grad(bg), start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let c = CGPoint(x: 345, y: 665), R = 190.0
    let halo: [CGColor] = tint ? [col(1,1,1,0.45), col(1,1,1,0)] : dark ? [col(0.7,0.8,1.0,0.5), col(0.7,0.8,1.0,0)] : [col(1.0,0.95,0.75,0.6), col(1.0,0.95,0.75,0)]
    ctx.drawRadialGradient(grad(halo), startCenter: c, startRadius: R * 0.8, endCenter: c, endRadius: 420, options: [.drawsBeforeStartLocation])
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)); ctx.clip()
    let orb: [CGColor] = tint ? [col(1,1,1), col(0.7,0.7,0.7)] : dark ? [col(1.0,0.99,0.94), col(0.72,0.79,0.96)] : [col(1.0,0.96,0.55), col(1.0,0.58,0.06)]
    ctx.drawRadialGradient(grad(orb), startCenter: CGPoint(x: c.x - R * 0.3, y: c.y + R * 0.45), startRadius: 0, endCenter: c, endRadius: R * 1.3, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // ---- pixels
    let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var bgf = [Float](repeating: 0, count: N * N * 3)
    // CG buffer row 0 is the top of the image; keep everything in buffer coordinates (y down) from here on.
    for i in 0..<N * N { for k in 0..<3 { bgf[i * 3 + k] = Float(px[i * 4 + k]) / 255 } }
    func blurRGB(_ r: Int) -> [Float] {
        var out = bgf
        for k in 0..<3 {
            let ch = boxBlur((0..<N * N).map { bgf[$0 * 3 + k] }, r: r)
            for i in 0..<N * N { out[i * 3 + k] = ch[i] }
        }
        return out
    }
    let frost = blurRGB(9)

    // mask in image coordinates (flip y)
    let mc = cloudMask()
    var m = [Float](repeating: 0, count: N * N)
    for y in 0..<N { for x in 0..<N { m[y * N + x] = mc[y * N + x] } }
    let H = boxBlur(m, r: 16)            // soft dome: gradient gives the surface normal
    let shadow = boxBlur((0..<N * N).map { i -> Float in let y = i / N, x = i % N; return m[min(y + 0, N - 1) * N + x] }.enumerated().map { _, v in v }, r: 0, passes: 1)
    _ = shadow
    // drop shadow: mask shifted down 34px, blurred
    var sh = [Float](repeating: 0, count: N * N)
    for y in 0..<N { for x in 0..<N { let sy = y - 34; if sy >= 0 { sh[y * N + x] = m[sy * N + x] } } }
    sh = boxBlur(sh, r: 22)
    let shadowCol: (Float, Float, Float) = dark ? (0, 0.02, 0.12) : (0.0, 0.10, 0.45)
    let shadowA: Float = dark ? 0.7 : 0.42

    let L: (Float, Float) = (-0.55, -0.83)   // light direction in image coords: from upper-left (y down)
    for y in 0..<N {
        for x in 0..<N {
            let i = y * N + x
            var r = bgf[i * 3], g = bgf[i * 3 + 1], b = bgf[i * 3 + 2]
            // shadow outside the cloud
            let s = sh[i] * shadowA * (1 - m[i])
            r = r * (1 - s) + shadowCol.0 * s; g = g * (1 - s) + shadowCol.1 * s; b = b * (1 - s) + shadowCol.2 * s
            let a = m[i]
            if a > 0.001 {
                // surface normal from the height field
                let dx = H[y * N + min(x + 3, N - 1)] - H[y * N + max(x - 3, 0)]
                let dy = H[min(y + 3, N - 1) * N + x] - H[max(y - 3, 0) * N + x]
                let len = max(sqrt(dx * dx + dy * dy), 1e-6)
                let nx = -dx / len, ny = -dy / len            // points outward from the dome
                let depth = sstep(0.5, 1.0, H[i])             // 0 at the rim, 1 deep inside
                let edge = 1 - sstep(0.0, 0.34, depth)        // 1 at the rim, 0 inside
                // refraction: look through the glass, bending toward the centre near the edge
                let k = 38 * edge * edge
                let sx = min(max(Int(Float(x) - nx * k), 0), N - 1), sy = min(max(Int(Float(y) - ny * k), 0), N - 1)
                let j = sy * N + sx
                var cr = frost[j * 3], cg = frost[j * 3 + 1], cb = frost[j * 3 + 2]
                // frost + milky body: brighter toward the top
                let top = 1 - Float(y) / Float(N)
                let milk: Float = (tint ? 0.40 : dark ? 0.30 : 0.55) + 0.22 * sstep(0.3, 0.8, top)
                let white: (Float, Float, Float) = dark ? (0.80, 0.86, 1.0) : (1, 1, 1)
                cr += (white.0 - cr) * milk; cg += (white.1 - cg) * milk; cb += (white.2 - cb) * milk
                // cool depth: the lower body picks up a deeper blue
                let low = sstep(0.55, 0.30, top)
                let deep: (Float, Float, Float) = tint ? (0.55, 0.55, 0.55) : (0.30, 0.55, 1.0)
                let dk: Float = (dark ? 0.30 : 0.20) * low
                cr += (deep.0 - cr) * dk; cg += (deep.1 - cg) * dk; cb += (deep.2 - cb) * dk
                // specular rim light from the upper left, and a faint opposite caustic
                let facing = nx * L.0 + ny * L.1
                let spec = pow(max(facing, 0), 1.3) * pow(edge, 0.8)
                let spec2 = pow(max(-facing, 0), 2.0) * edge
                let rim = sstep(0.0, 0.10, 1 - depth) * (1 - sstep(0.10, 0.22, 1 - depth)) // thin crisp edge line
                let outer = 1 - sstep(0.0, 0.09, depth)
                let hi = min(spec * 1.0 + outer * 0.38, 1)
                cr += (1 - cr) * hi; cg += (1 - cg) * hi; cb += (1 - cb) * hi
                let ca = spec2 * (dark ? 0.55 : 0.45)
                cr += (0.55 - cr) * ca * 0.5 + 0.0; cg += (0.80 - cg) * ca * 0.5; cb += (1.0 - cb) * ca * 0.6
                // broad soft sheen across the top lobe
                let sheen = sstep(0.62, 0.9, top) * (1 - sstep(0.0, 0.5, edge)) * 0.16
                cr += (1 - cr) * sheen; cg += (1 - cg) * sheen; cb += (1 - cb) * sheen
                r = r * (1 - a) + cr * a; g = g * (1 - a) + cg * a; b = b * (1 - a) + cb * a
            }
            px[i * 4] = UInt8(max(0, min(255, r * 255))); px[i * 4 + 1] = UInt8(max(0, min(255, g * 255))); px[i * 4 + 2] = UInt8(max(0, min(255, b * 255))); px[i * 4 + 3] = 255
        }
    }
    let url = URL(fileURLWithPath: name) as CFURL
    let d = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
}
let out = CommandLine.arguments[1]
render(out + "/icon-light.png", "light"); render(out + "/icon-dark.png", "dark"); render(out + "/icon-tinted.png", "tinted")
