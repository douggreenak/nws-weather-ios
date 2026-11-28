import SwiftUI

@inline(__always) func clamp(_ v: Double, _ a: Double = 0, _ b: Double = 1) -> Double { max(a, min(b, v)) }
@inline(__always) func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }

// MARK: - Sky palette

private typealias RGB = (r: Double, g: Double, b: Double)
private func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB { (a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t) }
private func rgb(_ r: Double, _ g: Double, _ b: Double) -> RGB { (r / 255, g / 255, b / 255) }
private func color(_ c: RGB) -> Color { Color(red: c.r, green: c.g, blue: c.b) }

struct SkyPalette: Equatable {
    var top: Color, mid: Color, bottom: Color
    var luminance: Double
}

enum SkyTheme {
    /// Gradient for a given sun altitude (degrees) and weather. Blends night -> twilight -> day, then greys it by cloud/precip.
    static func palette(altitude alt: Double, wx: WX) -> SkyPalette {
        // keyframes: (altitude, top, bottom)
        let keys: [(Double, RGB, RGB)] = [
            (-14, rgb(5, 9, 30), rgb(22, 38, 86)),
            (-4, rgb(28, 38, 96), rgb(140, 96, 140)),
            (2, rgb(66, 92, 170), rgb(250, 160, 110)),
            (11, rgb(36, 104, 214), rgb(122, 180, 242)),
        ]
        var top = keys[0].1, bot = keys[0].2
        if alt >= keys[3].0 { top = keys[3].1; bot = keys[3].2 }
        else if alt > keys[0].0 {
            for i in 0..<3 where alt >= keys[i].0 && alt <= keys[i + 1].0 {
                let t = (alt - keys[i].0) / (keys[i + 1].0 - keys[i].0)
                top = mix(keys[i].1, keys[i + 1].1, t); bot = mix(keys[i].2, keys[i + 1].2, t)
            }
        }
        let nightW = 1 - smooth(clamp((alt + 8) / 16))
        // grey targets
        var gTopD = rgb(104, 118, 136), gBotD = rgb(170, 182, 196)
        var gTopN = rgb(18, 24, 38), gBotN = rgb(52, 62, 80)
        if wx.thunder { gTopD = rgb(46, 54, 70); gBotD = rgb(96, 106, 124); gTopN = rgb(10, 14, 24); gBotN = rgb(36, 44, 58) }
        else if wx.snow > wx.rain { gTopD = rgb(122, 138, 160); gBotD = rgb(200, 210, 224); gTopN = rgb(30, 38, 56); gBotN = rgb(74, 88, 112) }
        else if wx.rain > 0.5 { gTopD = rgb(70, 84, 102); gBotD = rgb(128, 142, 160) }
        else if wx.fog > 0 { gTopD = rgb(140, 150, 162); gBotD = rgb(198, 205, 212) }
        let gTop = mix(gTopD, gTopN, nightW), gBot = mix(gBotD, gBotN, nightW)
        let m = clamp(wx.sky * 0.85 + (wx.rain + wx.snow) * 0.2 + (wx.thunder ? 0.3 : 0) + wx.fog * 0.5 + wx.haze * 0.2)
        let t = mix(top, gTop, m), b = mix(bot, gBot, m)
        let mid = mix(t, b, 0.5)
        let lum = 0.2126 * mid.r + 0.7152 * mid.g + 0.0722 * mid.b
        return SkyPalette(top: color(t), mid: color(mid), bottom: color(b), luminance: lum)
    }
}

