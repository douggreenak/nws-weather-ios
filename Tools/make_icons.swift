import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Foundation

// App icon: a sun behind a liquid-glass cloud. The cloud really blurs the sun and sky behind it (Core Image Gaussian blur),
// then adds a soft tint, a refracted bottom edge and light-catching rims.
let S = 1024.0
let cs = CGColorSpaceCreateDeviceRGB()
let ci = CIContext()
func col(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient { CGGradient(colorsSpace: cs, colors: cols as CFArray, locations: locs ?? (0..<cols.count).map { CGFloat($0) / CGFloat(max(1, cols.count - 1)) })! }
func rr(_ r: CGRect, _ k: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil) }

func blurred(_ img: CGImage, radius: Double) -> CGImage {
    let src = CIImage(cgImage: img).clampedToExtent()
    let f = CIFilter(name: "CIGaussianBlur")!; f.setValue(src, forKey: kCIInputImageKey); f.setValue(radius, forKey: kCIInputRadiusKey)
    return ci.createCGImage(f.outputImage!, from: CGRect(x: 0, y: 0, width: img.width, height: img.height))!
}
func grain(alpha: Double) -> CGImage {
    let n = CIFilter(name: "CIRandomGenerator")!.outputImage!
    let m = CIFilter(name: "CIColorMatrix")!
    m.setValue(n, forKey: kCIInputImageKey)
    m.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputRVector"); m.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputGVector"); m.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBVector")
    m.setValue(CIVector(x: 0.6, y: 0.6, z: 0.6, w: 0), forKey: "inputAVector"); m.setValue(CIVector(x: 1, y: 1, z: 1, w: 0), forKey: "inputBiasVector")
    let g = m.outputImage!.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
    let faded = g.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)])
    return ci.createCGImage(faded, from: CGRect(x: 0, y: 0, width: 1024, height: 1024))!
}


func cloudPath(dx: Double = 0, dy: Double = 0, scale k: Double = 1) -> CGPath {
    func e(_ x: Double, _ y: Double, _ r: Double) -> CGPath { CGPath(ellipseIn: CGRect(x: (x - 512) * k + 512 + dx - r * k, y: (y - 512) * k + 512 + dy - r * k, width: r * 2 * k, height: r * 2 * k), transform: nil) }
    let base = CGPath(roundedRect: CGRect(x: (200 - 512) * k + 512 + dx, y: (262 - 512) * k + 512 + dy, width: 640 * k, height: 262 * k), cornerWidth: 131 * k, cornerHeight: 131 * k, transform: nil)
    return base.union(e(340, 400, 128)).union(e(530, 468, 178)).union(e(712, 408, 124))
}

func render(_ name: String, _ mode: String) {
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let dark = mode == "dark", tint = mode == "tinted"
    // ---- sky
    let bg: [CGColor] = tint ? [col(0.20,0.20,0.21), col(0.04,0.04,0.05)]
        : dark ? [col(0.12,0.16,0.38), col(0.02,0.04,0.16)]
        : [col(0.20,0.52,0.98), col(0.45,0.78,1.0)]
    ctx.drawLinearGradient(grad(bg), start: CGPoint(x: 0, y: S), end: CGPoint(x: 0, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // ---- sun (or moon in dark): upper left, partly behind the cloud
    let c = CGPoint(x: 350, y: 650), R = 180.0
    let halo: [CGColor] = tint ? [col(1,1,1,0.4), col(1,1,1,0)] : dark ? [col(0.7,0.8,1.0,0.55), col(0.7,0.8,1.0,0)] : [col(1.0,0.97,0.85,0.55), col(1.0,0.97,0.85,0)]
    ctx.drawRadialGradient(grad(halo), startCenter: c, startRadius: R * 0.7, endCenter: c, endRadius: 380, options: [.drawsBeforeStartLocation])
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - R, y: c.y - R, width: R * 2, height: R * 2)); ctx.clip()
    let orb: [CGColor] = tint ? [col(1,1,1), col(0.72,0.72,0.72)] : dark ? [col(1.0,0.99,0.93), col(0.74,0.80,0.96)] : [col(1.0,0.97,0.62), col(1.0,0.62,0.10)]
    ctx.drawRadialGradient(grad(orb), startCenter: CGPoint(x: c.x - R * 0.3, y: c.y + R * 0.4), startRadius: 0, endCenter: c, endRadius: R * 1.3, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // ---- liquid-glass cloud
    let cloud = cloudPath(dx: 20, dy: -50)
    let behind = ctx.makeImage()!
    let frosted = blurred(behind, radius: 26)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -30), blur: 56, color: col(0, 0.05, 0.35, dark ? 0.7 : 0.38))
    ctx.addPath(cloud); ctx.setFillColor(col(0.7, 0.8, 1, 1)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(cloud); ctx.clip()
    ctx.draw(frosted, in: CGRect(x: 0, y: 0, width: S, height: S))
    // milky body, lighter on top
    let body: [CGColor] = tint ? [col(1,1,1,0.62), col(0.85,0.85,0.85,0.30)] : dark ? [col(0.85,0.9,1,0.42), col(0.55,0.65,1,0.22)] : [col(1,1,1,0.72), col(0.85,0.93,1,0.36)]
    ctx.drawLinearGradient(grad(body), start: CGPoint(x: 0, y: 600), end: CGPoint(x: 0, y: 212), options: [])
    // light pooling inside the upper-left lobes
    ctx.drawRadialGradient(grad([col(1,1,1,0.6), col(1,1,1,0)]), startCenter: CGPoint(x: 420, y: 580), startRadius: 0, endCenter: CGPoint(x: 420, y: 580), endRadius: 260, options: [])
    // refracted colour gathering along the bottom edge
    ctx.drawLinearGradient(grad([col(0.3,0.6,1,0), col(0.3,0.6,1, dark ? 0.5 : 0.35)]), start: CGPoint(x: 0, y: 330), end: CGPoint(x: 0, y: 212), options: [])
    ctx.restoreGState()
    // soft inner glow just inside the rim
    ctx.saveGState()
    ctx.addPath(cloud); ctx.clip()
    ctx.addPath(cloud); ctx.setLineWidth(34); ctx.setStrokeColor(col(1,1,1,dark ? 0.10 : 0.2)); ctx.replacePathWithStrokedPath(); ctx.clip()
    ctx.drawLinearGradient(grad([col(1,1,1,1), col(1,1,1,0)]), start: CGPoint(x: 0, y: 600), end: CGPoint(x: 0, y: 212), options: [])
    ctx.restoreGState()
    // rim light: bright on top, fading to a thin line underneath
    ctx.saveGState()
    ctx.addPath(cloud); ctx.setLineWidth(6); ctx.replacePathWithStrokedPath(); ctx.clip()
    ctx.drawLinearGradient(grad([col(1,1,1,0.98), col(1,1,1,0.5), col(1,1,1,0.28)], [0, 0.55, 1]), start: CGPoint(x: 0, y: 600), end: CGPoint(x: 0, y: 212), options: [])
    ctx.restoreGState()

    let url = URL(fileURLWithPath: name) as CFURL
    let d = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
}
let out = CommandLine.arguments[1]
render(out + "/icon-light.png", "light"); render(out + "/icon-dark.png", "dark"); render(out + "/icon-tinted.png", "tinted")
