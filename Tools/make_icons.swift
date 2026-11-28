import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation
let S = 1024.0
func render(_ name: String, _ mode: String) {
    let cs = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    func col(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
    let dark = mode == "dark", tint = mode == "tinted"
    // background
    let bg: [CGColor] = tint ? [col(0.12,0.12,0.12), col(0.02,0.02,0.02)] : dark ? [col(0.10,0.14,0.34), col(0.02,0.03,0.12)] : [col(0.36,0.68,0.98), col(0.10,0.38,0.85)]
    ctx.drawLinearGradient(CGGradient(colorsSpace: cs, colors: bg as CFArray, locations: [0,1])!, start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [])
    // celestial body (top right)
    let c = CGPoint(x: 700, y: 700)
    let glow: [CGColor] = tint ? [col(1,1,1,0.5), col(1,1,1,0)] : dark ? [col(0.75,0.82,1,0.45), col(0.75,0.82,1,0)] : [col(1,0.9,0.5,0.9), col(1,0.8,0.3,0)]
    ctx.drawRadialGradient(CGGradient(colorsSpace: cs, colors: glow as CFArray, locations: [0,1])!, startCenter: c, startRadius: 40, endCenter: c, endRadius: 380, options: [.drawsBeforeStartLocation])
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x-135, y: c.y-135, width: 270, height: 270))
    ctx.clip()
    if dark { ctx.addRect(CGRect(x: 0, y: 0, width: 1024, height: 1024)); ctx.addEllipse(in: CGRect(x: c.x-60, y: c.y-95, width: 250, height: 250)); ctx.clip(using: .evenOdd) }
    let body: [CGColor] = tint ? [col(1,1,1), col(0.8,0.8,0.8)] : dark ? [col(0.98,0.97,0.9), col(0.8,0.82,0.9)] : [col(1,0.97,0.7), col(1,0.74,0.2)]
    ctx.drawLinearGradient(CGGradient(colorsSpace: cs, colors: body as CFArray, locations: [0,1])!, start: CGPoint(x: c.x-100, y: c.y+135), end: CGPoint(x: c.x+100, y: c.y-135), options: [])
    ctx.restoreGState()
    if dark { // stars
        ctx.setFillColor(col(1,1,1,0.85))
        for (x,y,r) in [(170.0,820.0,7.0),(330,900,5),(480,790,4),(120,610,5),(880,430,6),(560,930,4),(900,880,5)] { ctx.fillEllipse(in: CGRect(x: x-r, y: y-r, width: r*2, height: r*2)) }
    }
    // cloud
    func cloud(_ dx: Double, _ dy: Double, _ a: Double, _ shade: Bool) {
        let p = CGMutablePath()
        let base = 250.0 + dy
        func e(_ x: Double, _ y: Double, _ r: Double) { p.addEllipse(in: CGRect(x: x+dx-r, y: y+dy-r, width: r*2, height: r*2)) }
        e(330, 380, 140); e(520, 450, 190); e(710, 390, 135)
        p.addRoundedRect(in: CGRect(x: 190+dx, y: 240+dy, width: 655, height: 280), cornerWidth: 140, cornerHeight: 140)
        ctx.saveGState(); ctx.addPath(p); ctx.clip()
        let fill: [CGColor] = tint ? [col(1,1,1,a), col(0.85,0.85,0.85,a)] : dark ? [col(0.86,0.9,1,a), col(0.55,0.62,0.85,a)] : [col(1,1,1,a), col(0.86,0.92,1,a)]
        ctx.drawLinearGradient(CGGradient(colorsSpace: cs, colors: fill as CFArray, locations: [0,1])!, start: CGPoint(x: 0, y: 640), end: CGPoint(x: 0, y: 240), options: [])
        ctx.restoreGState()
    }
    ctx.setShadow(offset: CGSize(width: 0, height: -26), blur: 50, color: col(0, 0.05, 0.3, dark ? 0.7 : 0.35))
    cloud(0, 0, 1, false)
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    // glass highlight rim on cloud top
    ctx.setStrokeColor(col(1,1,1,0.55)); ctx.setLineWidth(5)
    ctx.addArc(center: CGPoint(x: 520, y: 450), radius: 188, startAngle: 2.6, endAngle: 0.55, clockwise: true); ctx.strokePath()
    let img = ctx.makeImage()!
    let url = URL(fileURLWithPath: name) as CFURL
    let d = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
}
let out = CommandLine.arguments[1]
render(out + "/icon-light.png", "light"); render(out + "/icon-dark.png", "dark"); render(out + "/icon-tinted.png", "tinted")
