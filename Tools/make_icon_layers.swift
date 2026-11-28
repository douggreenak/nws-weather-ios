import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation

// Layer art for the iOS 26 Icon Composer icon (NWSWeather/AppIcon.icon): a six-armed snowflake drawn as one flat white shape.
// The system itself adds the Liquid Glass (specular edges, translucency, depth, and the dark and tinted looks).
let N = 1024
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let c = CGPoint(x: 512, y: 512)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.setLineCap(.round); ctx.setLineJoin(.round)

func line(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat) { ctx.setLineWidth(w); ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath() }
func pt(_ origin: CGPoint, _ deg: Double, _ len: Double) -> CGPoint { CGPoint(x: origin.x + len * cos(deg * .pi / 180), y: origin.y + len * sin(deg * .pi / 180)) }

let arm = 395.0
for k in 0..<6 {
    let a = 90.0 + Double(k) * 60
    line(c, pt(c, a, arm), 46)                                   // main arm
    for (t, len, w) in [(0.38, 150.0, 38.0), (0.66, 105.0, 34.0)] { // two pairs of branches
        let o = pt(c, a, arm * t)
        line(o, pt(o, a + 55, len), CGFloat(w)); line(o, pt(o, a - 55, len), CGFloat(w))
    }
}
// centre: a small hexagonal ring joins the arms
ctx.setLineWidth(34)
let hex = (0..<6).map { pt(c, 90 + Double($0) * 60 + 30, 82) }
ctx.move(to: hex[0]); for p in hex.dropFirst() { ctx.addLine(to: p) }; ctx.closePath(); ctx.strokePath()

let out = CommandLine.arguments[1]
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out + "/snowflake.png") as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
