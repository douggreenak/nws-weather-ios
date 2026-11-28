import SwiftUI

/// Frame schedule whose rate follows the engine: smooth while it's raining or snowing, slow when the sky is calm, near-idle while a sheet covers it.
struct FXSchedule: TimelineSchedule, @unchecked Sendable {
    let engine: FXEngine
    var tile = false
    func entries(from start: Date, mode: TimelineScheduleMode) -> Entries { Entries(engine: engine, tile: tile, cursor: start) }
    struct Entries: Sequence, IteratorProtocol {
        let engine: FXEngine
        let tile: Bool
        var cursor: Date
        mutating func next() -> Date? { let d = cursor; cursor = d.addingTimeInterval(tile ? engine.tileInterval : engine.frameInterval); return d }
    }
}

struct FXBackLayer: View {
    let engine: FXEngine
    var body: some View {
        TimelineView(FXSchedule(engine: engine)) { tl in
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
        TimelineView(FXSchedule(engine: engine)) { tl in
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
