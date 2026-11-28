import SwiftUI
import WidgetKit

/// Debug screen (`-widgetGallery`): draws the widget layouts at their real sizes so they can be checked in the simulator.
struct WidgetGallery: View {
    var body: some View {
        let e = WeatherEntry(date: .now, weather: WidgetWeather(sampleOf: .now), placeID: nil)
        ScrollView {
            VStack(spacing: 16) {
                ForEach([(WidgetFamily.systemSmall, CGSize(width: 170, height: 170)), (.systemMedium, CGSize(width: 364, height: 170)), (.systemLarge, CGSize(width: 364, height: 382))], id: \.0.rawValue) { f, size in
                    let v = WeatherWidgetView(entry: e, familyOverride: f)
                    v.padding(16).frame(width: size.width, height: size.height).background(v.skyBackground).clipShape(RoundedRectangle(cornerRadius: 24))
                }
                HStack(spacing: 14) {
                    WeatherWidgetView(entry: e, familyOverride: .accessoryCircular).frame(width: 72, height: 72)
                    WeatherWidgetView(entry: e, familyOverride: .accessoryRectangular).frame(width: 160, height: 72)
                }.padding(10).background(.black.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 16))
                WeatherWidgetView(entry: e, familyOverride: .accessoryInline).padding(10).background(.black.opacity(0.6)).clipShape(RoundedRectangle(cornerRadius: 16))
            }.padding(.top, 60)
        }.background(Color(white: 0.15)).ignoresSafeArea()
    }
}
