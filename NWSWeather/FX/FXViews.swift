import SwiftUI

struct FXBackLayer: View {
    let engine: FXEngine
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas(rendersAsynchronously: false) { ctx, size in
                var c = ctx
                engine.drawBack(&c, size: size, date: tl.date)
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct FXFrontLayer: View {
    let engine: FXEngine
    var body: some View {
        TimelineView(.animation) { tl in
            Canvas(rendersAsynchronously: false) { ctx, size in
                var c = ctx
                engine.drawFront(&c, size: size, date: tl.date)
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct SkyBackground: View {
    let palette: SkyPalette
    var body: some View {
        LinearGradient(colors: [palette.top, palette.mid, palette.bottom], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 2.0), value: palette)
    }
}
