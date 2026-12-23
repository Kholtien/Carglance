import XCTest

final class CarglanceUITests: XCTestCase {
    @MainActor private func launchDemo() throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        guard app.buttons["Explore demo"].waitForExistence(timeout: 4) else {
            throw XCTSkip("Demo UI tests require a signed-out simulator")
        }
        app.buttons["Explore demo"].tap()
        XCTAssertTrue(app.staticTexts["Demo mode"].waitForExistence(timeout: 3))
        return app
    }

    @MainActor private func openCharging(_ app: XCUIApplication) {
        let charging = app.buttons["car.charging"]
        if !charging.isHittable { app.swipeUp() }
        charging.tap()
    }

    @MainActor private func openWidget(_ url: URL, in app: XCUIApplication) {
        // XCUITest can cold-launch the app for an incoming URL.
        app.open(url)
        if app.buttons["Explore demo"].exists { app.buttons["Explore demo"].tap() }
    }

    @MainActor func testHomeLayoutChoicePersists() async throws {
        let app = try launchDemo()
        app.buttons["More"].tap()
        app.buttons["Car first"].tap()
        let car = app.images["dashboard.vehicle"]
        XCTAssertTrue(car.waitForExistence(timeout: 3))
        let heroWidth = car.frame.width
        let range = app.staticTexts["dashboard.range"]
        let battery = app.descendants(matching: .any)["dashboard.battery"].firstMatch
        XCTAssertTrue(range.exists && battery.exists)
        XCTAssertLessThan(range.frame.maxY, car.frame.minY)
        XCTAssertLessThan(battery.frame.maxY, car.frame.minY)
        XCTAssertGreaterThan(battery.frame.minX, range.frame.maxX)
        XCTAssertGreaterThan(range.frame.height, battery.frame.height)
        app.buttons["More"].tap()
        app.buttons["Range first"].tap()
        XCTAssertTrue(app.staticTexts["Estimated range"].exists)
        XCTAssertTrue(car.exists)
        XCTAssertLessThan(car.frame.width, heroWidth)
        app.buttons["More"].tap()
        app.buttons["Controls first"].tap()
        XCTAssertTrue(app.staticTexts["Controls"].exists)
        XCTAssertTrue(car.exists)
        app.terminate(); _ = try launchDemo()
        XCTAssertTrue(app.staticTexts["Controls"].exists)
        app.buttons["More"].tap()
        app.buttons["Car first"].tap()
        XCTAssertEqual(car.frame.width, heroWidth, accuracy: 1)
    }
    @MainActor func testClimateOpensWithoutStarting() async throws {
        let app = try launchDemo()
        let car = app.images["dashboard.vehicle"]
        let originalFrame = car.frame
        app.buttons["home.openClimate"].tap()
        XCTAssertTrue(app.staticTexts["Target temperature"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Start climate"].exists)
        XCTAssertFalse(app.buttons["Stop climate"].exists)
        XCTAssertFalse(app.staticTexts["Running"].exists)
        let target = app.staticTexts["climate.target"]
        let initial = target.label
        let increase = app.buttons["Increase temperature"]
        let decrease = app.buttons["Decrease temperature"]
        let up = increase.isEnabled
        (up ? increase : decrease).tap()
        XCTAssertNotEqual(target.label, initial)
        (up ? decrease : increase).tap()
        XCTAssertEqual(target.label, initial)
        app.buttons["Start climate"].tap()
        XCTAssertTrue(app.buttons["Stop climate"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Start climate"].exists)
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["home.stopClimate"].waitForExistence(timeout: 3))
        XCTAssertEqual(car.frame, originalFrame)
        XCTAssertFalse(app.images["climate.overhead"].exists)
        app.buttons["home.stopClimate"].tap()
        XCTAssertTrue(app.buttons["home.startClimate"].waitForExistence(timeout: 3))
    }

    @MainActor func testClimateInteractiveBackRestoresTheDashboardCar() throws {
        let app = try launchDemo()
        let car = app.images["dashboard.vehicle"]
        let initial = car.frame
        app.buttons["home.openClimate"].tap()
        let cabin = app.images["climate.overhead"]
        XCTAssertTrue(cabin.waitForExistence(timeout: 3))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.006, dy: 0.58))
        let partial = app.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.58))
        edge.press(forDuration: 0.08, thenDragTo: partial, withVelocity: .slow, thenHoldForDuration: 0.4)
        XCTAssertTrue(cabin.isHittable)
        XCTAssertTrue(app.buttons["seat.driver.cooling"].isHittable)
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.58))
        edge.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.15)
        XCTAssertTrue(car.waitForExistence(timeout: 3))
        XCTAssertEqual(car.frame, initial)
        XCTAssertFalse(cabin.exists)
        XCTAssertTrue(app.buttons["home.startClimate"].isHittable)
    }

    @MainActor func testHistoryListsAndClearsActions() throws {
        let app = try launchDemo()
        XCTAssertFalse(app.buttons["Controls"].exists)
        XCTAssertFalse(app.buttons["Account"].exists)
        app.buttons["home.startClimate"].tap()
        app.buttons["History"].tap()
        let start = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'Start climate' AND label CONTAINS 'Confirmed'")
        ).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 3), app.debugDescription)
        app.buttons["Clear actions"].tap()
        app.alerts.buttons["Clear actions"].tap()
        XCTAssertTrue(app.staticTexts["No recent actions"].waitForExistence(timeout: 3))
    }

    @MainActor func testResumePreservesTheSelectedPageAndLastReading() throws {
        let app = try launchDemo()
        app.buttons["home.openClimate"].tap()
        XCTAssertTrue(app.buttons["Start climate"].waitForExistence(timeout: 3))
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["Start climate"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Explore demo"].exists)
        XCTAssertFalse(app.staticTexts["Status unavailable"].exists)
        XCTAssertTrue(app.buttons["seat.driver.heating"].isEnabled)
    }

    @MainActor func testPromptsCanBeChangedIndependentlyFromSettings() throws {
        let app = try launchDemo()
        app.buttons["Settings"].tap()
        app.buttons["Control confirmations"].tap()
        let unlock = app.switches["Unlock doors"].firstMatch
        let lock = app.switches["Lock doors"].firstMatch
        XCTAssertEqual(unlock.value as? String, "1")
        XCTAssertEqual(lock.value as? String, "0")
        for toggle in [unlock, lock] {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
        app.buttons["Car"].tap()
        app.buttons["Unlock doors"].tap()
        XCTAssertTrue(app.buttons["Lock doors"].waitForExistence(timeout: 3))
        app.buttons["Lock doors"].tap()
        XCTAssertTrue(app.alerts.buttons["Lock doors"].waitForExistence(timeout: 3))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Lock doors"].exists)
        app.buttons["Settings"].tap()
        for toggle in [unlock, lock] {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        }
    }

    @MainActor func testWidgetDestinationsClearPreviousNavigationWithoutSendingCommands() throws {
        let app = try launchDemo()
        let home = try XCTUnwrap(URL(string: "carglance://home"))
        openWidget(try XCTUnwrap(URL(string: "carglance://charging")), in: app)
        XCTAssertTrue(app.buttons["Start charging"].waitForExistence(timeout: 3))
        openWidget(home, in: app)
        XCTAssertTrue(app.buttons["home.openClimate"].waitForExistence(timeout: 3))
        openWidget(try XCTUnwrap(URL(string: "carglance://climate")), in: app)
        XCTAssertTrue(app.buttons["seat.rearLeft.heating"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Stop climate"].exists)
        openWidget(home, in: app)
        XCTAssertTrue(app.buttons["home.openClimate"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["seat.rearLeft.heating"].exists)
    }

    @MainActor func testWidgetControlNeedsExplicitConfirmation() throws {
        let app = try launchDemo()
        let quickClimate = try XCTUnwrap(URL(string: "carglance://review/climate"))
        openWidget(quickClimate, in: app)
        XCTAssertTrue(app.navigationBars["Confirm climate"].waitForExistence(timeout: 4))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["home.startClimate"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["home.stopClimate"].exists)
        openWidget(quickClimate, in: app)
        XCTAssertTrue(app.navigationBars["Confirm climate"].waitForExistence(timeout: 4))
        app.buttons["review.climate.start"].tap()
        XCTAssertTrue(app.navigationBars["Confirm climate"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["home.stopClimate"].waitForExistence(timeout: 4))
    }

    @MainActor func testScheduleCanBeSavedAndDisabledWithoutStartingCharging() throws {
        let app = try launchDemo()
        openCharging(app)
        let edit = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Edit schedule'")).firstMatch
        if !edit.isHittable { app.swipeUp() }
        XCTAssertTrue(edit.waitForExistence(timeout: 3))
        edit.tap()
        let enabled = app.switches["Scheduled charging"].firstMatch
        XCTAssertTrue(enabled.waitForExistence(timeout: 3))
        enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.switches["Charge until full"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["Save"].tap()
        let confirmed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Save charging schedule' AND label CONTAINS 'Confirmed'")).firstMatch
        XCTAssertTrue(confirmed.waitForExistence(timeout: 3))
        app.buttons["Back"].tap()
        if !edit.isHittable { app.swipeUp() }
        edit.tap()
        XCTAssertTrue(app.switches["Charge until full"].firstMatch.waitForExistence(timeout: 3))
        enabled.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Disable charging schedule' AND label CONTAINS 'Confirmed'")).firstMatch.waitForExistence(timeout: 3))
        app.buttons["Back"].tap()
        app.swipeDown()
        XCTAssertTrue(app.buttons["Start charging"].exists)
    }

    // A seat shows "On" until the reading after a command reports its level.
    @MainActor private func expect(_ element: XCUIElement, _ value: String, line: UInt = #line) {
        let reported = element.wait(for: \.stringValue, toEqual: value, timeout: 3)
        XCTAssertTrue(reported, "\(element.identifier) is \(element.stringValue)", line: line)
    }

    @MainActor func testSingleVehicleActionsAndSeatModes() throws {
        let app = try launchDemo()
        XCTAssertFalse(app.buttons["Lock doors"].exists)
        XCTAssertEqual(app.buttons["Unlock doors"].value as? String, "Locked")
        app.buttons["Unlock doors"].tap()
        app.alerts.buttons["Cancel"].tap()
        XCTAssertFalse(app.buttons["Lock doors"].exists)
        app.buttons["Unlock doors"].tap()
        app.alerts.buttons["Unlock doors"].tap()
        XCTAssertTrue(app.buttons["Lock doors"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["Lock doors"].value as? String, "Unlocked")
        XCTAssertFalse(app.buttons["Unlock doors"].exists)
        let status = app.buttons["car.status"]
        if !status.isHittable { app.swipeUp() }
        status.tap()
        let locks = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'Locks' AND label CONTAINS 'Unlocked'")
        ).firstMatch
        XCTAssertTrue(locks.waitForExistence(timeout: 3))
        app.buttons["Back"].tap()
        app.swipeDown()
        XCTAssertEqual(app.buttons["Lock doors"].value as? String, "Unlocked")
        app.buttons["Lock doors"].tap()
        XCTAssertTrue(app.buttons["Unlock doors"].waitForExistence(timeout: 3))
        app.buttons["home.openClimate"].tap()
        let heat = app.buttons["seat.driver.heating"]
        let cool = app.buttons["seat.driver.cooling"]
        XCTAssertTrue(heat.waitForExistence(timeout: 4))
        let overhead = app.images["climate.overhead"]
        XCTAssertTrue(overhead.exists)
        XCTAssertGreaterThan(overhead.frame.height, overhead.frame.width * 2)
        let initialFrame = overhead.frame
        let passenger = app.buttons["seat.passenger.heating"]
        overhead.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.46)).tap()
        let passengerHeat = app.collectionViews.buttons["Turn on passenger seat heating"].firstMatch
        XCTAssertTrue(passengerHeat.waitForExistence(timeout: 2))
        passengerHeat.tap()
        expect(passenger, "High")
        expect(heat, "Off")
        heat.tap()
        expect(heat, "High")
        cool.tap()
        expect(cool, "High")
        expect(heat, "Off")
        expect(app.buttons["seat.passenger.cooling"], "Off")
        let rearHeat = app.buttons["seat.rearLeft.heating"]
        let rearCool = app.buttons["seat.rearRight.cooling"]
        rearHeat.tap()
        rearCool.tap()
        expect(rearHeat, "High")
        expect(rearCool, "High")
        expect(cool, "High")
        expect(passenger, "High")
        XCTAssertEqual(overhead.frame, initialFrame)
        rearHeat.tap()
        expect(rearHeat, "Off")
        expect(rearCool, "High")
        cool.tap()
        expect(cool, "Off")
        XCTAssertTrue(app.buttons["Start climate"].exists)
    }

    @MainActor func testPaintSelectionPersistsAcrossRelaunch() throws {
        let app = try launchDemo()
        app.buttons["Settings"].tap()
        app.buttons["Ocean blue"].tap()
        app.terminate()
        _ = try launchDemo()
        XCTAssertTrue(app.images["dashboard.vehicle"].waitForExistence(timeout: 3))
        let car = app.images["dashboard.vehicle"]
        XCTAssertTrue(car.label.contains("Ocean blue"))
        XCTAssertGreaterThan(car.frame.width, car.frame.height * 2)
        XCTAssertGreaterThan(car.frame.height, 50)
        app.buttons["Settings"].tap()
        app.buttons["Silver"].tap()
    }

    @MainActor func testVehicleStatusPlacesSavedPressureUnitsBesideEachWheel() throws {
        let app = try launchDemo()
        func selectUnit(_ unit: String) {
            app.buttons["Settings"].tap()
            let picker = app.buttons["settings.pressureUnit"]
            if !picker.isHittable { app.swipeUp() }
            picker.tap()
            app.buttons[unit].tap()
        }
        selectUnit("kPa")
        app.terminate()
        _ = try launchDemo()
        let status = app.buttons["car.status"]
        if !status.isHittable { app.swipeUp() }
        status.tap()
        let car = app.images["status.overhead"]
        XCTAssertTrue(car.waitForExistence(timeout: 3))
        for (position, value, left, front) in [("frontLeft", "250", true, true), ("frontRight", "248", false, true),
                                               ("rearLeft", "260", true, false), ("rearRight", "258", false, false)] {
            let tyre = app.descendants(matching: .any)["status.tyre.\(position)"].firstMatch
            XCTAssertEqual(tyre.value as? String, "\(value) kPa")
            XCTAssertTrue(left ? tyre.frame.maxX < car.frame.minX : tyre.frame.minX > car.frame.maxX)
            XCTAssertTrue(front ? tyre.frame.midY < car.frame.midY : tyre.frame.midY > car.frame.midY)
        }
        XCTAssertFalse(app.buttons["seat.driver.cooling"].exists)
        app.buttons["Back"].tap()
        XCTAssertTrue(app.images["dashboard.vehicle"].waitForExistence(timeout: 3))
        selectUnit("bar")
    }

    @MainActor func testChargingOpensUnderCarAndPreservesTheDashboard() throws {
        let app = try launchDemo()
        openCharging(app)
        XCTAssertTrue(app.buttons["Start charging"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Stop charging"].exists)
        app.buttons["Start charging"].tap()
        XCTAssertTrue(app.buttons["Stop charging"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Start charging"].exists)
        app.buttons["Back"].tap()
        app.swipeDown()
        let summary = app.buttons["car.chargingSummary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 3))
        XCTAssertTrue(summary.isHittable)
        let car = app.images["dashboard.vehicle"]
        XCTAssertGreaterThanOrEqual(summary.frame.minY, car.frame.maxY)
        XCTAssertLessThanOrEqual(summary.frame.maxY, app.scrollViews["dashboard.controls"].frame.minY)
        for label in ["Charging", "7 kW", "26 min left"] {
            XCTAssertTrue(summary.label.contains(label), summary.label)
            XCTAssertTrue(app.buttons["car.energy"].label.contains(label))
        }
        summary.tap()
        app.buttons["Stop charging"].tap()
        app.buttons["Back"].tap()
        app.swipeDown()
        XCTAssertFalse(summary.exists)
        XCTAssertFalse(app.buttons["car.energy"].label.contains("26 min left"))
        XCTAssertTrue(app.buttons["Unlock doors"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Car"].isSelected)
        XCTAssertTrue(app.images["dashboard.vehicle"].waitForExistence(timeout: 3))
    }

    @MainActor func testCompactWidgetsOpenEnergySiriAndVehicleStatusSeparately() throws {
        let app = try launchDemo()
        let climate = app.buttons["home.openClimate"]
        let energy = app.buttons["car.energy"]
        let location = app.buttons["car.location"]
        let shortcuts = app.buttons["car.shortcuts"]
        let status = app.buttons["car.status"]
        XCTAssertTrue(location.waitForExistence(timeout: 3))
        XCTAssertTrue(climate.isHittable)
        XCTAssertTrue(energy.isHittable)
        XCTAssertTrue(energy.label.contains("17.6"))
        XCTAssertLessThan(climate.frame.midX, location.frame.minX)
        XCTAssertLessThanOrEqual(energy.frame.maxY, location.frame.minY)
        XCTAssertEqual(location.frame.minX, energy.frame.minX, accuracy: 1)
        energy.tap()
        XCTAssertTrue(app.navigationBars["Energy"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Recent consumption"].exists)
        app.buttons["Done"].tap()
        if !shortcuts.isHittable { app.swipeUp() }
        shortcuts.tap()
        XCTAssertTrue(app.navigationBars["Siri Shortcuts"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Check range in Carglance"].exists)
        XCTAssertTrue(app.staticTexts["Lock my car with Carglance"].exists)
        XCTAssertTrue(app.staticTexts["Unlock my car with Carglance"].exists)
        XCTAssertTrue(app.staticTexts["Open climate in Carglance"].exists)
        app.buttons["Done"].tap()
        if !status.isHittable { app.swipeUp() }
        XCTAssertTrue(status.label.contains("Doors closed"))
        status.tap()
        XCTAssertTrue(app.navigationBars["Vehicle status"].waitForExistence(timeout: 3))
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["home.startClimate"].waitForExistence(timeout: 3))
    }

    @MainActor func testDragCarWidgetsPersistsWithoutInvokingTheirActions() throws {
        let app = try launchDemo()
        let energy = app.buttons["car.energy"]
        let location = app.buttons["car.location"]
        let top = energy.frame.minY
        let bottom = location.frame.minY
        XCTAssertLessThan(top, bottom)
        location.press(forDuration: 0.8, thenDragTo: energy, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertEqual(location.frame.minY, top, accuracy: 1)
        XCTAssertEqual(energy.frame.minY, bottom, accuracy: 1)
        XCTAssertTrue(location.label.contains("Show map"))
        XCTAssertFalse(app.navigationBars["Energy"].exists)
        app.terminate()
        _ = try launchDemo()
        XCTAssertEqual(location.frame.minY, top, accuracy: 1)
        energy.press(forDuration: 0.8, thenDragTo: location, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertEqual(energy.frame.minY, top, accuracy: 1)
    }

    @MainActor func testHomeClimateChangesDraftAndRunsWithoutNavigation() throws {
        let app = try launchDemo()
        let target = app.staticTexts["home.target"]
        let original = target.label
        let increase = app.buttons["Increase temperature"]
        let decrease = app.buttons["Decrease temperature"]
        let up = increase.isEnabled
        (up ? increase : decrease).tap()
        XCTAssertNotEqual(target.label, original)
        (up ? decrease : increase).tap()
        XCTAssertEqual(target.label, original)
        XCTAssertFalse(app.staticTexts["Target temperature"].exists)
        app.buttons["home.startClimate"].tap()
        let stop = app.buttons["home.stopClimate"]
        XCTAssertTrue(stop.waitForExistence(timeout: 3))
        stop.tap()
        XCTAssertTrue(app.buttons["home.startClimate"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.images["dashboard.vehicle"].exists)
    }

    @MainActor func testQuickControlsCanPageWithoutSendingACommand() throws {
        let app = try launchDemo()
        let strip = app.scrollViews["dashboard.controls"]
        let start = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.45))
        let end = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.buttons["Open windows"].isHittable)
        XCTAssertTrue(app.buttons["Locate, available"].isHittable)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Confirmed'")).firstMatch.exists)
    }

    @MainActor func testPositionIsOptInAndCanBeForgotten() throws {
        let app = try launchDemo()
        let tile = app.buttons["car.location"]
        XCTAssertTrue(tile.label.contains("Show map"))
        tile.tap()
        XCTAssertTrue(tile.label.contains("Last known location"))
        tile.tap()
        XCTAssertTrue(app.navigationBars["Location"].waitForExistence(timeout: 4))
        let forget = app.buttons["Forget location"]
        if !forget.isHittable { app.swipeUp() }
        forget.tap()
        XCTAssertTrue(app.buttons["Show map"].waitForExistence(timeout: 3))
        app.buttons["Back"].tap()
        XCTAssertTrue(tile.label.contains("Show map"))
    }

    @MainActor func testLeavingTheDemoReturnsToConnect() throws {
        let app = try launchDemo()
        app.buttons["Settings"].tap()
        app.buttons["Leave demo"].tap()
        XCTAssertTrue(app.buttons["Explore demo"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Car"].exists)
    }
}

private extension XCUIElement {
    var stringValue: String { value as? String ?? "" }
}
