import SwiftUI

@main
struct NWSWeatherApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            if UserDefaults.standard.bool(forKey: "widgetGallery") { WidgetGallery() } else { RootView().environment(model) }
        }
    }
}
