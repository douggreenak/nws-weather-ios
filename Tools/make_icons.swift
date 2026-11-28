import CoreGraphics
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Foundation

// App icon: three stacked panes of frosted glass over soft colour. Each pane really blurs whatever is behind it
// (Core Image Gaussian blur of the canvas so far), then adds a faint tint, fine grain and light-catching edges.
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

func render(_ name: String, _ mode: String) {
    let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let dark = mode == "dark", tint = mode == "tinted"
    // ---- backdrop: deep sky gradient with a few soft colour pools for the glass to pick up
    let bg: [CGColor] = tint ? [col(0.20,0.20,0.21), col(0.04,0.04,0.05)]
        : dark ? [col(0.10,0.13,0.34), col(0.02,0.03,0.12)]
        : [col(0.36,0.70,1.0), col(0.07,0.30,0.86)]
    ctx.drawLinearGradient(grad(bg), start: CGPoint(x: 200, y: S), end: CGPoint(x: 800, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    func pool(_ x: Double, _ y: Double, _ r: Double, _ c: CGColor) {
        let c0 = c.copy(alpha: 0)!
        ctx.drawRadialGradient(grad([c, c0]), startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
    }
    if tint { pool(720, 730, 330, col(1,1,1,0.55)); pool(300, 290, 300, col(0.8,0.8,0.8,0.3)) }
    else if dark { pool(800, 800, 320, col(0.6,0.68,1.0,0.9)); pool(240, 250, 300, col(0.6,0.25,0.9,0.7)); pool(840, 260, 240, col(0.2,0.5,1.0,0.4)) }
    else { pool(800, 800, 300, col(1.0,0.80,0.30,1.0)); pool(240, 250, 300, col(0.1,0.95,0.9,0.85)); pool(860, 230, 260, col(0.95,0.45,0.85,0.6)); pool(150, 800, 220, col(0.3,0.5,1.0,0.5)) }

    // ---- three panes, back to front
    let size = 540.0, r: CGFloat = 150
    let panes: [CGRect] = (0..<3).map { i in CGRect(x: 130 + Double(i) * 110, y: 118 + Double(i) * 110, width: size, height: size) }
    let noise = grain(alpha: dark ? 0.012 : 0.028)
    for (i, rect) in panes.enumerated() {
        let path = rr(rect, r)
        let behind = ctx.makeImage()!
        let frosted = blurred(behind, radius: 38)
        // shadow cast by the pane onto what's behind
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -26), blur: 48, color: col(0, 0.03, 0.25, dark ? 0.6 : 0.34))
        ctx.addPath(path); ctx.setFillColor(col(0.5, 0.6, 0.9, 1)); ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        ctx.draw(frosted, in: CGRect(x: 0, y: 0, width: S, height: S))
        // frost: milky tint, brighter toward the top-left, plus grain
        let a0 = dark ? 0.10 : 0.22, a1 = dark ? 0.02 : 0.04
        ctx.drawLinearGradient(grad([col(1,1,1,a0), col(1,1,1,a1)]), start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
        ctx.draw(noise, in: CGRect(x: 0, y: 0, width: S, height: S))
        // soft inner glow hugging the edge
        ctx.addPath(path); ctx.setLineWidth(20); ctx.setStrokeColor(col(1,1,1,dark ? 0.10 : 0.16)); ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.drawLinearGradient(grad([col(1,1,1,1), col(1,1,1,0.0)]), start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
        ctx.restoreGState()
        // edge: bright where light hits (top-left), fading to a faint line (bottom-right)
        ctx.saveGState()
        ctx.addPath(path); ctx.setLineWidth(4); ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.drawLinearGradient(grad([col(1,1,1,0.9), col(1,1,1,0.3), col(1,1,1,0.15), col(1,1,1,0.45)], [0, 0.45, 0.75, 1]), start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
        ctx.restoreGState()
        _ = i
    }

    let url = URL(fileURLWithPath: name) as CFURL
    let d = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
}
let out = CommandLine.arguments[1]
render(out + "/icon-light.png", "light"); render(out + "/icon-dark.png", "dark"); render(out + "/icon-tinted.png", "tinted")
