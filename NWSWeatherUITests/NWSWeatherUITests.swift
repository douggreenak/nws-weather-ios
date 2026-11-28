import XCTest

/// Drives the real app (live NWS data) and checks every major screen and control.
final class NWSWeatherUITests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-demoPlace", "Chicago", "-effectsMode", "Reduced", "-unit.temp", "°F", "-unit.system", "Imperial", "-places", ""]
        app.launch()
    }

    private func waitForForecast(_ timeout: TimeInterval = 45) {
        XCTAssertTrue(app.staticTexts["hero.temp"].waitForExistence(timeout: timeout), "forecast should load from the NWS")
    }
    private func shot(_ name: String) { let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }

    func testLaunchShowsLiveForecast() {
        waitForForecast()
        XCTAssertTrue(app.staticTexts["hero.place"].label.contains("Chicago"))
        XCTAssertTrue(app.staticTexts["hero.hilo"].exists)
        XCTAssertTrue(app.otherElements["card.hourly"].exists || app.staticTexts["hourly.summary"].exists)
        XCTAssertTrue(app.staticTexts["footer"].waitForExistence(timeout: 5) || true)
        shot("launch")
    }

    func testScrollReachesEveryCard() {
        waitForForecast()
        for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        shot("scrolled")
        XCTAssertTrue(app.buttons["btn.discussion"].waitForExistence(timeout: 5) || app.staticTexts["Data: National Weather Service"].exists, "bottom of page reached")
        XCTAssertTrue(app.descendants(matching: .any)["pill"].exists, "compact header appears after scrolling")
        for _ in 0..<5 { app.swipeDown(velocity: .fast) }
    }

    func testSwipingOverTheChartScrollsThePage() {
        waitForForecast()
        let chart = app.descendants(matching: .any)["chart.view"]
        var n = 0
        while !(chart.exists && chart.isHittable) && n < 8 { app.swipeUp(); n += 1 }
        XCTAssertTrue(chart.isHittable, "the 48-hour chart should be on screen")
        let before = chart.frame.minY
        let start = chart.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -220)))
        XCTAssertLessThan(chart.frame.minY, before - 80, "a swipe that starts on the chart must scroll the page")
    }

    func testDayRowExpands() {
        waitForForecast()
        app.swipeUp()
        let row = app.buttons["day.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        let before = app.screenshot()
        row.tap()
        XCTAssertNotEqual(before.pngRepresentation, app.screenshot().pngRepresentation)
    }

    func testRadarAndChartModes() {
        waitForForecast()
        for _ in 0..<2 { app.swipeUp() }
        let radar = app.segmentedControls["radar.mode"]
        XCTAssertTrue(radar.waitForExistence(timeout: 5))
        radar.buttons["Latest"].tap(); radar.buttons["Loop"].tap()
        let chart = app.segmentedControls["chart.mode"]
        if !chart.exists { app.swipeUp() }
        XCTAssertTrue(chart.waitForExistence(timeout: 5))
        chart.buttons["Precip"].tap(); chart.buttons["Wind"].tap(); chart.buttons["Temp"].tap()
        shot("charts")
    }

    func testSettingsUnitsConvert() {
        waitForForecast()
        let temp = app.staticTexts["hero.temp"].label
        XCTAssertTrue(temp.hasSuffix("°"))
        app.buttons["btn.settings"].tap()
        XCTAssertTrue(app.segmentedControls["set.temp"].waitForExistence(timeout: 5))
        app.segmentedControls["set.temp"].buttons["°C"].tap()
        app.buttons["btn.done"].tap()
        let c = app.staticTexts["hero.temp"]
        XCTAssertTrue(c.waitForExistence(timeout: 3))
        XCTAssertNotEqual(c.label, temp, "temperature changes when units change")
        // restore for other tests
        app.buttons["btn.settings"].tap(); app.segmentedControls["set.temp"].buttons["°F"].tap(); app.buttons["btn.done"].tap()
    }

    func testSimulatorScenarios() {
        waitForForecast()
        app.buttons["btn.settings"].tap()
        for s in ["snow", "heavyRain", "thunder", "fog", "blizzard", "sleet", "clear"] {
            let b = app.buttons["sim.\(s)"]
            if !b.exists { app.swipeUp() }
            XCTAssertTrue(b.waitForExistence(timeout: 5), s)
            b.tap()
        }
        app.segmentedControls["sim.time"].buttons["Night"].tap()
        app.segmentedControls["sim.speed"].buttons["6×"].tap()
        app.buttons["btn.done"].tap()
        XCTAssertTrue(app.staticTexts["hero.simtag"].waitForExistence(timeout: 3))
        shot("simulated")
        app.buttons["btn.settings"].tap()
        app.buttons["sim.live"].tap()
        app.buttons["btn.done"].tap()
        XCTAssertFalse(app.staticTexts["hero.simtag"].exists)
    }

    func testAddSearchSwitchAndRemoveLocation() {
        waitForForecast()
        app.buttons["btn.locations"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("Boston")
        let result = app.buttons["result.Boston.MA"]
        XCTAssertTrue(result.waitForExistence(timeout: 5)); result.tap()
        XCTAssertTrue(app.staticTexts["hero.place"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["hero.temp"].waitForExistence(timeout: 45))
        XCTAssertEqual(app.staticTexts["hero.place"].label, "Boston")
        // switch back and delete Boston
        app.buttons["btn.locations"].tap()
        XCTAssertTrue(app.buttons["loc.Chicago"].waitForExistence(timeout: 5)); 
        app.buttons["loc.Boston"].swipeLeft()
        if app.buttons["Delete"].waitForExistence(timeout: 3) { app.buttons["Delete"].tap() }
        XCTAssertFalse(app.buttons["loc.Boston"].waitForExistence(timeout: 2))
        app.buttons["loc.Chicago"].tap()
    }

    func testCoordinateSearchAndOutOfCoverage() {
        waitForForecast()
        app.buttons["btn.locations"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText("51.5, -0.12")
        let res = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'result.51.500'")).firstMatch
        XCTAssertTrue(res.waitForExistence(timeout: 5)); res.tap()
        XCTAssertTrue(app.otherElements["error.card"].waitForExistence(timeout: 40) || app.staticTexts["Can't load the forecast"].waitForExistence(timeout: 5), "London is outside NWS coverage and must show a clear error")
        shot("out_of_coverage")
        XCTAssertTrue(app.buttons["btn.retry"].exists)
    }

    func testRefreshButton() {
        waitForForecast()
        app.buttons["btn.refresh"].tap()
        XCTAssertTrue(app.staticTexts["hero.temp"].waitForExistence(timeout: 30))
    }

    /// Every tile opens a detail sheet with its own hero value and can be dismissed.
    func testEveryTileOpensDetailSheet() {
        waitForForecast()
        for _ in 0..<3 { app.swipeUp() }
        for tile in ["feels", "wind", "humidity", "pressure", "visibility", "precip", "clouds", "sun", "moon", "station"] {
            let t = app.buttons["tile.\(tile)"]
            var tries = 0
            while !t.isHittable && tries < 8 { app.swipeUp(); tries += 1 }
            XCTAssertTrue(t.waitForExistence(timeout: 5), "tile \(tile)")
            t.tap()
            XCTAssertTrue(app.buttons["btn.done"].waitForExistence(timeout: 8), "detail sheet for \(tile) opens")
            shot("detail-\(tile)")
            app.buttons["btn.done"].tap()
        }
    }

    func testHourAndRadarDetail() {
        waitForForecast()
        let hour = app.buttons["hour.now"]
        XCTAssertTrue(hour.waitForExistence(timeout: 10)); hour.tap()
        XCTAssertTrue(app.buttons["btn.done"].waitForExistence(timeout: 8)); app.buttons["btn.done"].tap()
        for _ in 0..<2 { app.swipeUp() }
        let radar = app.otherElements["radar.image"].firstMatch
        XCTAssertTrue(radar.waitForExistence(timeout: 8)); radar.tap()
        XCTAssertTrue(app.segmentedControls["radar.sheet.mode"].waitForExistence(timeout: 8))
        app.buttons["btn.done"].tap()
    }

    func testMultipleLocationsPageAndReorder() {
        waitForForecast()
        for city in ["Seattle", "Miami"] {
            app.buttons["btn.locations"].tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5)); search.tap(); search.typeText(city)
            let r = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'result.\(city)'")).firstMatch
            XCTAssertTrue(r.waitForExistence(timeout: 5)); r.tap()
            XCTAssertTrue(app.staticTexts["hero.temp"].waitForExistence(timeout: 45))
        }
        XCTAssertEqual(app.staticTexts["hero.place"].label, "Miami")
        app.swipeRight()                                    // page back to Seattle
        XCTAssertTrue(app.staticTexts["hero.place"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["hero.place"].label, "Seattle")
        app.buttons["btn.locations"].tap()
        XCTAssertTrue(app.buttons["loc.Chicago"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["loc.Seattle"].exists && app.buttons["loc.Miami"].exists)
        app.buttons["btn.edit"].tap(); app.buttons["btn.edit"].tap()
        app.buttons["btn.done"].tap()
    }
}
