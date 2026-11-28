# Weather

A native iOS weather app (SwiftUI, iOS 26+ Liquid Glass) that uses **only National Weather Service data**:
forecasts, hourly forecasts, gridpoint data, observations, alerts, Area Forecast Discussions and radar all come
from `api.weather.gov` and `radar.weather.gov`. Sun/moon positions are computed locally.

## Features
- Liquid Glass cards (`glassEffect`), SF Symbols, adaptive sky gradients driven by sun altitude and conditions
- Hourly forecast with sunrise/sunset markers, 7-day forecast with temperature range bars and expandable day/night text
- NWS alerts (severity tinted, detail sheets), Forecast Discussion, animated NWS radar loop
- Feels like, wind compass, humidity/dew point, pressure, visibility, 24-hour precipitation/snowfall, cloud cover,
  sunrise/sunset arc, moon phase, nearest observation station
- 48-hour temperature / precipitation / wind chart (Swift Charts)
- Multiple locations (swipe between pages), search over a bundled US place list or `lat, lon`, "Use My Location"
- °F/°C and Imperial/Metric
- **Weather effects**: snow settles into piles on the glass cards and thaws; rain splashes on card tops, runs down the
  glass and drips off card bottoms onto the cards below; lightning, fog, haze, clouds, stars and sun glow
- **Simulator** (Settings): preview any condition, time of day and a time-lapse accumulation speed

## Build
```sh
brew install xcodegen
xcodegen generate
open NWSWeather.xcodeproj
```
Requires Xcode 26+. Run the `NWSWeather` scheme on an iOS 26+ simulator or device.

## Tests
```sh
xcodebuild test -project NWSWeather.xcodeproj -scheme NWSWeather \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```
- `NWSWeatherTests`: parsing of real captured NWS responses (`Fixtures/`), a full offline client pipeline, condition
  classification, astronomy, units, search, and a headless simulation of the effects engine (snow accumulation/melt, rain
  drips and cascade, lightning, reduced/off modes).
- `NWSWeatherUITests`: drives the app against the live NWS API (launch, scrolling, day expansion, radar/chart modes,
  units, simulator, add/search/remove locations, out-of-coverage error, refresh).

Launch arguments for demos: `-demoPlace Anchorage -sim snow -simTime night -timelapse 20 -scrollTo daily -sheet settings`.

## Data & coverage
National Weather Service data covers the United States and its territories. Locations elsewhere show a clear
out-of-coverage message.
