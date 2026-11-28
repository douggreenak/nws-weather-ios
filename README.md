# NWS Weather

A native **iOS 26 / SwiftUI** weather app in the **Liquid Glass** design language that uses **only National Weather
Service data**. Snow piles up on the glass cards, icicles grow from them when it freezes, and rain beads, runs and drips
off them — all simulated live.

<p align="center">
  <img src="docs/screenshots/s01.png" width="230" alt="Clear day">
  <img src="docs/screenshots/s03.png" width="230" alt="Blizzard with snow piles and icicles">
  <img src="docs/screenshots/s02.png" width="230" alt="Rain dripping off tiles">
</p>

## Screenshots

| | | |
|---|---|---|
| ![Clear day](docs/screenshots/s01.png) **Clear day** | ![Blizzard](docs/screenshots/s03.png) **Snow piles + icicles** | ![Rain](docs/screenshots/s02.png) **Rain on glass** |
| ![Thunderstorm](docs/screenshots/s04.png) **Thunderstorm** | ![Dusk](docs/screenshots/s05.png) **Dusk** | ![Tiles](docs/screenshots/s13.png) **Detail tiles** |
| ![Radar](docs/screenshots/s06.png) **Radar on Apple Maps** | ![Temperature](docs/screenshots/s07.png) **Temperature detail** | ![Moon](docs/screenshots/s08.png) **Moon phases** |
| ![Locations](docs/screenshots/s09.png) **Multiple locations** | ![Wind](docs/screenshots/s10.png) **Wind detail** | ![Discussion](docs/screenshots/s11.png) **Forecast discussion** |
| ![Daily](docs/screenshots/s12.png) **8-day forecast** | | |

The app icon is an iOS 26 Icon Composer icon (`NWSWeather/AppIcon.icon`): flat sun and cloud layers that the system renders as Liquid Glass, including its dark and tinted looks.

## Features

- **Liquid Glass** cards (`glassEffect`, `GlassEffectContainer`), SF Symbols, sky gradients driven by sun altitude and conditions, procedural clouds, stars, sun glow and moon.
- **Forecasts:** current conditions, hourly forecast with sunrise/sunset markers, 8-day forecast with temperature range bars, expandable day/night text, plus a full-day detail sheet.
- **Everything is tappable** and opens a polished detail sheet with charts and stats: feels-like, wind (compass, gusts, 48 h chart), humidity/dew point, pressure, visibility, precipitation, cloud cover, sun, moon, observation station, temperature, each hour, each day.
- **Drag to inspect** any graph: touch and drag across a chart to read the exact value and time at that point (press-and-hold on the 48-hour card so the page still scrolls).
- **Radar:** NWS/NOAA base-reflectivity mosaics (CONUS, Alaska, Hawaii) animated over an Apple Maps base map, with a play/pause scrubber; falls back to the RIDGE station loop. Failed loads retry with back-off and offer a *Try again* button.
- **Alerts** (severity tinted, detail sheets) and the Area Forecast Discussion.
- **Multiple locations:** swipe between pages, search ~32,000 US places (bundled Census Gazetteer, sorted by distance from you, with a MapKit name fallback), `lat, lon` entry, *My Location*, reorder and delete.
- **Settings:** °F/°C, imperial/metric, effects mode (full/reduced/off), and a **simulator** to preview any condition at any time of day.
- **Moon:** a rendered moon with maria and craters, correct phase and terminator, earthshine, and an 8-night outlook.
- **Refresh** shows a small system spinner while loading.
- **Fast start:** NWS responses are cached on disk, so the last forecast appears instantly on launch and refreshes in the background; nearby observation stations are queried in parallel, and idle effect layers stop ticking.

### Weather effects

All effects are drawn by a custom engine (`NWSWeather/FX`) on two `Canvas` layers, one behind and one in front of the cards, that treat every card as a physical surface.

| Condition | What happens |
|---|---|
| Snow | Flakes wobble down (small ones drift more) and settle exactly where they land, building a per-column height-map pile that slumps, smooths and is capped. Piles are anchored under the card's top edge and follow it while scrolling. |
| Rain | Drops splash on card tops, bead on the glass, merge into bigger faster runners, run down with trails and drip off the bottom onto the next card. |
| Cold | When it is near or below freezing, icicles grow from card bottoms (faster when wet), and break/drip when it thaws. Wet snow turns to slush. |
| **Shake the phone** | Clears snow, rain and icicles from every card, with falling chunks. Precipitation keeps collecting afterwards. |
| Other | Lightning flashes, fog, haze, wind-slanted precipitation with gusts, and adaptive frame rate (lower in calm weather, paused behind sheets, reduced in Low Power Mode). |

## Widgets and Shortcuts

- **Widgets:** small, medium and large Home Screen widgets plus Lock Screen circular, rectangular and inline widgets. Long-press
  a widget → *Edit Widget* to pick any saved location (default: the one selected in the app). Widgets refresh about every 30
  minutes and step through the hourly forecast in between. Tapping one opens that location. U.S. places load from the NWS only.
- **Shortcuts / Siri:** *Get Current Weather*, *Get Temperature* (a number for automations), *Get Forecast* (1–7 days),
  *Will It Rain or Snow?* (true/false) and *Open Location*, each for any saved location. Try "What's the weather in Weather".
- Widgets and Shortcuts read the saved locations through the App Group `group.app.nwsweather.NWSWeather`. Change the group
  and bundle identifiers in `project.yml` to your own team's before running on a device.

## Data sources

**United States and territories (US, PR, GU, VI, AS, MP): National Weather Service only.** Places elsewhere use Open-Meteo (see below).

| Data | Source |
|---|---|
| Forecast, hourly, gridpoint data, observations, alerts, discussions | `api.weather.gov` |
| Station radar loops | `radar.weather.gov` (RIDGE) |
| Radar mosaics | NOAA/NCEP GeoServer WMS (`opengeo.ncep.noaa.gov`) |
| Sunrise, sunset, sun altitude, moon phase | computed on-device |

Apple MapKit is used only for the base map under the radar and to look up U.S. place names; no weather data comes from Apple.

### International cities

The NWS covers only the U.S. and its territories. For cities in other countries (search any city worldwide) the app uses
[Open-Meteo](https://open-meteo.com), a free key-less service that blends the national weather models (ECMWF, DWD ICON, GFS,
Météo-France, JMA and others), for forecasts and for city search. Only the city's coordinates are sent. Current conditions,
hourly and 8-day forecasts, charts, sun and moon all work; alerts, forecast discussions and radar are U.S.-only. U.S. places
never touch Open-Meteo.

## Architecture

```
NWSWeather/
  Core/    NWS client, models, AppModel (@Observable), places search, radar region/frame store, astronomy, units
  FX/      FXEngine (physics), FXViews (Canvas layers, schedule), cloud sprites
  UI/      RootView (pager, top bar, pill), LocationPage, Cards, Tiles, Details (sheets + charts), Radar, Sheets, Shake
  Resources/places.csv   bundled US places
Fixtures/  captured real NWS responses used by tests
Tools/     make_icon_layers.swift (generates the icon's sun and cloud layers)
```

Cards register their frames with the engine through a SwiftUI preference (`fxSurface`). The engine extrapolates by
scroll velocity so effects stay glued to cards between layout updates.

## Build & run

Requires Xcode 26+ and an iOS 26+ simulator or device.

```sh
brew install xcodegen
xcodegen generate
open NWSWeather.xcodeproj
```

The NWS asks API clients to identify themselves; adjust the User-Agent in `NWSWeather/Core/NWSClient.swift` if you fork.

## Tests

```sh
xcodebuild build-for-testing -project NWSWeather.xcodeproj -scheme NWSWeather \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' CODE_SIGNING_ALLOWED=NO
```

`NWSWeatherTests` (27 tests) cover parsing of real NWS responses, the offline client pipeline, condition classification,
astronomy, units, place search, radar regions, and a headless simulation of the effects engine (snow build-up and thaw,
rain cascade, lightning, shake-to-clear, off/reduced modes). `NWSWeatherUITests` drives the app against the live API.

## Demo launch arguments

```
-demoPlace Anchorage          start at a place          -sim snow|rain|blizzard|thunder|clear
-demoPlaces "A,B,C"           several places            -simTime Day|Dusk|Night
-sheet detail-moon            open a sheet              -scrollTo hourly|daily|radar|tiles
-prefillSnow 8                pre-built snow piles      -shakeAt 12   shake after 12 s
```

## License

MIT. Weather data © U.S. National Weather Service (public domain).
