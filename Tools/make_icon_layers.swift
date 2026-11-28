import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation

// Layer art for the iOS 26 Icon Composer icon (NWSWeather/AppIcon.icon). The layers are flat, opaque shapes: the system
// itself adds the Liquid Glass (specular edges, translucency, depth, dark and tinted looks).
let N = 1024, S = Double(N)
let cs = CGColorSpaceCreateDeviceRGB()
func col(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor]) -> CGGradient { CGGradient(colorsSpace: cs, colors: cols as CFArray, locations: nil)! }
func save(_ ctx: CGContext, _ path: String) {
    let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
}
func newCtx() -> CGContext { CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)! }

let out = CommandLine.arguments[1]

// Sun
do {
    let ctx = newCtx(), c = CGPoint(x: 400, y: 640), R = 215.0
    ctx.addEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)); ctx.clip()
    ctx.drawRadialGradient(grad([col(1.0, 0.95, 0.55), col(1.0, 0.70, 0.12)]), startCenter: CGPoint(x: c.x - R * 0.25, y: c.y + R * 0.35), startRadius: 0, endCenter: c, endRadius: R * 1.25, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    save(ctx, out + "/sun.png")
}
// Cloud
do {
    let ctx = newCtx()
    ctx.setFillColor(col(1, 1, 1))
    func e(_ x: Double, _ y: Double, _ r: Double) { ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
    ctx.addPath(CGPath(roundedRect: CGRect(x: 215, y: 215, width: 650, height: 255), cornerWidth: 127, cornerHeight: 127, transform: nil)); ctx.fillPath()
    e(345, 395, 122); e(540, 480, 190); e(735, 400, 125)
    save(ctx, out + "/cloud.png")
}
