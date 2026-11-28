import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation

let S = 1024.0
let cs = CGColorSpaceCreateDeviceRGB()
func col(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient { CGGradient(colorsSpace: cs, colors: cols as CFArray, locations: locs ?? (0..<cols.count).map { CGFloat($0) / CGFloat(max(1, cols.count - 1)) })! }

func cloudPath(dx: Double = 0, dy: Double = 0, scale k: Double = 1) -> CGPath {
    func e(_ x: Double, _ y: Double, _ r: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: (x - 512) * k + 512 + dx - r * k, y: (y - 512) * k + 512 + dy - r * k, width: r * 2 * k, height: r * 2 * k), transform: nil) }
    let base = CGPath(roundedRect: CGRect(x: (200 - 512) * k + 512 + dx, y: (262 - 512) * k + 512 + dy, width: 640 * k, height: 262 * k), cornerWidth: 131 * k, cornerHeight: 131 * k, transform: nil)
    return base.union(e(340, 400, 128)).union(e(530, 468, 178)).union(e(712, 408, 124))
}

func render(_ name: String, _ mode: String) {
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let dark = mode == "dark", tint = mode == "tinted"
    // ---- background
    let bg: [CGColor] = tint ? [col(0.16,0.16,0.17), col(0.03,0.03,0.04)]
        : dark ? [col(0.13,0.17,0.40), col(0.03,0.05,0.18)]
        : [col(0.45,0.78,1.0), col(0.10,0.45,0.95)]
    ctx.drawLinearGradient(grad(bg), start: CGPoint(x: 300, y: S), end: CGPoint(x: 700, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // soft light pooling from the top-left, like light entering a glass slab
    ctx.drawRadialGradient(grad([col(1,1,1, dark ? 0.16 : 0.38), col(1,1,1,0)]), startCenter: CGPoint(x: 220, y: 900), startRadius: 0, endCenter: CGPoint(x: 220, y: 900), endRadius: 760, options: [])

    // ---- sun / moon orb
    let c = CGPoint(x: 690, y: 690), R = 150.0
    let halo: [CGColor] = tint ? [col(1,1,1,0.35), col(1,1,1,0)] : dark ? [col(0.7,0.8,1.0,0.5), col(0.7,0.8,1.0,0)] : [col(1.0,0.92,0.55,0.95), col(1.0,0.78,0.25,0)]
    ctx.drawRadialGradient(grad(halo), startCenter: c, startRadius: R * 0.6, endCenter: c, endRadius: 430, options: [.drawsBeforeStartLocation])
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)); ctx.clip()
    if dark { ctx.addRect(CGRect(x: 0, y: 0, width: S, height: S)); ctx.addEllipse(in: CGRect(x: c.x - 62, y: c.y - 92, width: 270, height: 270)); ctx.clip(using: .evenOdd) }
    let orb: [CGColor] = tint ? [col(1,1,1), col(0.7,0.7,0.7)] : dark ? [col(1.0,0.99,0.93), col(0.78,0.82,0.95)] : [col(1.0,0.98,0.72), col(1.0,0.66,0.12)]
    ctx.drawRadialGradient(grad(orb), startCenter: CGPoint(x: c.x - R * 0.35, y: c.y + R * 0.4), startRadius: 0, endCenter: c, endRadius: R * 1.25, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
    if dark {
        ctx.setFillColor(col(1,1,1,0.9))
        for (x,y,r) in [(160.0,840.0,7.0),(330,910,5),(470,800,4),(110,640,5),(900,440,6),(560,950,4),(920,890,5),(240,720,3.5)] { ctx.fillEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2)) }
    }

    // ---- glass cloud
    let cloud = cloudPath()
    // soft shadow cast onto the background
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -34), blur: 60, color: col(0.0, 0.05, 0.35, dark ? 0.75 : 0.42))
    ctx.addPath(cloud); ctx.setFillColor(col(1,1,1,0.5)); ctx.fillPath()
    ctx.restoreGState()
    // body: translucent gradient so the sky/orb shows slightly through
    ctx.saveGState()
    ctx.addPath(cloud); ctx.clip()
    let body: [CGColor] = tint ? [col(1,1,1,0.95), col(0.8,0.8,0.8,0.9)]
        : dark ? [col(0.86,0.92,1.0,0.92), col(0.52,0.62,0.95,0.82)]
        : [col(1,1,1,0.97), col(0.80,0.90,1.0,0.88)]
    ctx.drawLinearGradient(grad(body), start: CGPoint(x: 0, y: 650), end: CGPoint(x: 0, y: 240), options: [])
    // inner light: broad bloom at upper left
    ctx.drawRadialGradient(grad([col(1,1,1,0.85), col(1,1,1,0)]), startCenter: CGPoint(x: 400, y: 600), startRadius: 0, endCenter: CGPoint(x: 400, y: 600), endRadius: 280, options: [])
    // refracted colour along the bottom edge
    ctx.drawLinearGradient(grad([col(tint ? 0.6 : 0.25, tint ? 0.6 : 0.55, tint ? 0.6 : 1.0, 0.0), col(tint ? 0.6 : 0.25, tint ? 0.6 : 0.55, tint ? 0.6 : 1.0, dark ? 0.55 : 0.4)]), start: CGPoint(x: 0, y: 380), end: CGPoint(x: 0, y: 250), options: [])
    // curved specular streak across the top lobe
    ctx.saveGState()
    ctx.setBlendMode(.plusLighter)
    ctx.addEllipse(in: CGRect(x: 395, y: 575, width: 270, height: 110)); ctx.clip()
    ctx.drawLinearGradient(grad([col(1,1,1,0.0), col(1,1,1,0.5)]), start: CGPoint(x: 0, y: 575), end: CGPoint(x: 0, y: 685), options: [])
    ctx.restoreGState()
    ctx.restoreGState()
    // rim light: bright on top, fading toward the base
    ctx.saveGState()
    ctx.addPath(cloud); ctx.setLineWidth(9); ctx.replacePathWithStrokedPath(); ctx.clip()
    ctx.drawLinearGradient(grad([col(1,1,1,0.95), col(1,1,1,0.55), col(1,1,1,0.18)], [0, 0.55, 1]), start: CGPoint(x: 0, y: 650), end: CGPoint(x: 0, y: 250), options: [])
    ctx.restoreGState()
    // thin inner edge for depth
    ctx.saveGState()
    ctx.addPath(cloudPath(dx: 0, dy: 0, scale: 0.975)); ctx.setLineWidth(2.5); ctx.setStrokeColor(col(1,1,1,0.28)); ctx.strokePath()
    ctx.restoreGState()

    let url = URL(fileURLWithPath: name) as CFURL
    let d = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
}
let out = CommandLine.arguments[1]
render(out + "/icon-light.png", "light"); render(out + "/icon-dark.png", "dark"); render(out + "/icon-tinted.png", "tinted")
