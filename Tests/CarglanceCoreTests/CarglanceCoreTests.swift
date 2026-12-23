import ImageIO
import XCTest
@testable import CarglanceCore

final class CarglanceCoreTests: XCTestCase {
    func testCarPictureIsTrimmedForWidgetsAndTiedToItsLink() throws {
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 1050, height: 570, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        canvas.fill(CGRect(x: 150, y: 100, width: 700, height: 350))
        let source = try XCTUnwrap(canvas.makeImage()), data = NSMutableData()
        let writer = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(writer, source, nil)
        XCTAssertTrue(CGImageDestinationFinalize(writer))
        let store = VehiclePicture(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        defer { store.clear() }
        let link = try XCTUnwrap(URL(string: "https://images.example.invalid/front"))
        try store.save(data as Data, from: link)
        XCTAssertTrue(store.holds(link))
        XCTAssertFalse(store.holds(try XCTUnwrap(URL(string: "https://images.example.invalid/other"))))
        for (size, width) in [(VehiclePicture.Size.full, 752), (.widget, 480), (.compact, 96)] {
            let file = try XCTUnwrap(store.file(size))
            let image = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertEqual(image.width, width)
            XCTAssertEqual(Double(image.width) / Double(image.height), 2.0, accuracy: 0.06)
        }
        XCTAssertThrowsError(try store.save(Data("not an image".utf8), from: link))
        store.clear()
        XCTAssertFalse(store.holds(link))
    }

    func testControlConfirmationsPersistPerActionWithoutChangingAuthorization() throws {
        var settings = try JSONDecoder().decode(Preference.self, from: JSONEncoder().encode(Preference()))
        XCTAssertTrue(settings.needsConfirmation(.unlock))
        XCTAssertFalse(settings.needsConfirmation(.lock))
        settings.setConfirmation(false, for: .unlock)
        settings.setConfirmation(true, for: .lock)
        settings.setConfirmation(true, for: .climate(.initial))
        settings = try JSONDecoder().decode(Preference.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(settings.needsConfirmation(.unlock))
        XCTAssertTrue(settings.needsConfirmation(.lock))
        XCTAssertTrue(settings.needsConfirmation(.climate(ClimateDraft(temperature: 24))))
        XCTAssertFalse(settings.needsConfirmation(.stopClimate))
        XCTAssertEqual(ControlPINMode.manual.requirement(for: .unlock, hasSavedPIN: false), .authenticateAndEnterPIN)
        settings.resetConfirmations()
        XCTAssertTrue(settings.needsConfirmation(.unlock))
    }

    func testWidgetPlacementSurvivesHidingAndReordering() throws {
        var preferences = Preference()
        preferences.hiddenWidgets = [.schedule]
        let old = try JSONEncoder().encode(preferences)
        var restored = try JSONDecoder().decode(Preference.self, from: old)
        let original = restored.widgetOrder
        restored.swapWidgets(.energy, .location)
        restored.swapWidgets(.climate, .shortcuts)
        let saved = try JSONDecoder().decode(Preference.self, from: JSONEncoder().encode(restored))
        XCTAssertEqual(saved.widgetOrder.firstIndex(of: .energy), original.firstIndex(of: .location))
        XCTAssertEqual(saved.widgetOrder.firstIndex(of: .climate), original.firstIndex(of: .shortcuts))
        XCTAssertEqual(saved.hiddenWidgets, [.schedule])
        XCTAssertEqual(saved.widgetOrder.count, Set(saved.widgetOrder).count)
        XCTAssertEqual(Set(saved.widgetOrder), Set(HomeWidget.allCases))
    }

    func testOnlyFreshPositiveChargingSupportsALiveActivity() {
        var reading = VehicleSnapshot(vehicle: .demo, climate: true)
        XCTAssertFalse(reading.isActivelyCharging)
        reading.charging = true
        XCTAssertTrue(reading.isActivelyCharging)
        reading.updated = .now.addingTimeInterval(-180)
        XCTAssertFalse(reading.isActivelyCharging)
        XCTAssertFalse(WidgetData(snapshot: reading, connection: .live).stale)
        reading.updated = .now.addingTimeInterval(-1801)
        XCTAssertTrue(WidgetData(snapshot: reading, connection: .live).stale)
        reading.updated = .now
        reading.charging = false
        XCTAssertFalse(reading.isActivelyCharging)
    }

    func testControlVisibilityRespectsOneWayPermissionsAndReportedSeatFunctions() throws {
        let vehicle = Vehicle(id: "private", name: "Car", model: "Saloon")
        var reading = VehicleSnapshot(vehicle: vehicle)
        XCTAssertEqual(VehicleControl.locks.actions(in: reading, draft: .initial, supported: [.lock]), [.lock])
        reading.locked = true
        XCTAssertTrue(VehicleControl.locks.actions(in: reading, draft: .initial, supported: [.lock]).isEmpty)
        XCTAssertEqual(VehicleControl.locks.actions(in: reading, draft: .initial, supported: [.unlock]), [.unlock])
        XCTAssertFalse(CabinSeats().supports(.cooling, at: .driver))
        var data = WidgetData(snapshot: reading, connection: .live)
        data.features = [.windows, .lock]
        let shared = try JSONDecoder().decode(WidgetData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(WidgetControl.allCases.filter { shared.supports($0.feature) }, [.lock, .closeWindows])
    }

    @MainActor func testControlHistoryUpdatesOneEntryWithoutSavingFreeTextOrReplayingClearedActions() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let history = ControlHistory(file: file)
        defer { history.clear() }
        history.record(.lock, state: .requested, demo: false)
        history.record(.lock, state: .accepted, demo: false)
        XCTAssertEqual(ControlHistory(file: file).entries.first?.outcome, CommandState.unconfirmed.title)
        history.record(.lock, state: .rejected("sensitive reply"), demo: false)
        let saved = ControlHistory(file: file)
        XCTAssertEqual(saved.entries.map(\.outcome), ["Rejected"])
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("sensitive reply"))
        history.clear()
        history.record(.lock, state: .confirmed, demo: false)
        history.record(.flash, state: .requested, demo: true)
        XCTAssertTrue(ControlHistory(file: file).entries.isEmpty)
    }

    func testSavedPINAppliesToConfirmedOpeningActionsAndRoutineControlsAlike() {
        for action in [Command.unlock, .openWindows, .openBoot] {
            XCTAssertTrue(action.sensitive)
            XCTAssertEqual(ControlPINMode.quick.requirement(for: action, hasSavedPIN: true), .useSavedPIN)
            XCTAssertEqual(ControlPINMode.quick.requirement(for: action, hasSavedPIN: false), .authenticateAndEnterPIN)
            XCTAssertEqual(ControlPINMode.authenticated.requirement(for: action, hasSavedPIN: true), .authenticateSavedPIN)
            XCTAssertEqual(ControlPINMode.manual.requirement(for: action, hasSavedPIN: false), .authenticateAndEnterPIN)
        }
    }

    func testRoutineControlsNeedEnrollmentBeforeUsingASavedPIN() {
        for action in [Command.climate(.initial), .stopClimate, .lock, .flash, .startCharge] {
            for mode in ControlPINMode.allCases {
                XCTAssertEqual(mode.requirement(for: action, hasSavedPIN: false), .enterPIN)
            }
            XCTAssertEqual(ControlPINMode.quick.requirement(for: action, hasSavedPIN: true), .useSavedPIN)
            XCTAssertEqual(ControlPINMode.authenticated.requirement(for: action, hasSavedPIN: true), .authenticateSavedPIN)
            XCTAssertEqual(ControlPINMode.manual.requirement(for: action, hasSavedPIN: true), .enterPIN)
        }
    }

    func testCommandGate() async {
        let gate = CommandGate()
        let first = await gate.acquire("one",.unlock)
        let second = await gate.acquire("one",.lock)
        XCTAssertTrue(first); XCTAssertFalse(second)
        await gate.release("one")
        let next = await gate.acquire("one",.lock); XCTAssertTrue(next)
    }

    func testMissingDataIsNotZeroOrLocked() {
        XCTAssertEqual(VehicleFormat.percent(nil),"—")
        XCTAssertEqual(VehicleFormat.status(nil,yes:"Locked",no:"Unlocked"),"Unknown")
        XCTAssertEqual(VehicleFormat.range(0),"0 km")
    }

    func testPartialControlsRetainOnlyDatedDisplayValuesForTheSameVehicle() {
        let car = Vehicle(id: "first", name: "Car", model: "Saloon")
        var memory = ControlReadings()
        let time = Date.now.addingTimeInterval(-30)
        let first = VehicleSnapshot(vehicle: car, updated: time, locked: true, climate: false)
        memory.remember(first)
        let partial = VehicleSnapshot(vehicle: car, battery: 50)
        memory.remember(partial)
        let locks = memory.state(for: .locks, in: partial, canViewLocks: true, demo: false)
        XCTAssertEqual(locks, .lastKnown(true, time))
        XCTAssertEqual(memory.state(for: .locks, in: partial, canViewLocks: false, demo: false), .hidden)
        XCTAssertEqual(memory.state(for: .climate, in: partial, canViewLocks: true, demo: false), .lastKnown(false, time))
        XCTAssertEqual(VehicleControl.locks.actions(state: locks.currentValue, draft: .initial, supported: [.lock, .unlock]),
                       [.lock, .unlock])
        XCTAssertNil(partial.locked)
        XCTAssertNil(partial.climate)
        let next = VehicleSnapshot(vehicle: car, locked: false, climate: true)
        memory.remember(next)
        XCTAssertEqual(memory.state(for: .locks, in: next, canViewLocks: true, demo: false), .current(false))
        XCTAssertEqual(memory.state(for: .climate, in: next, canViewLocks: false, demo: false), .current(true))
        let stale = VehicleSnapshot(vehicle: car, updated: .now.addingTimeInterval(-125), locked: true)
        XCTAssertNil(memory.state(for: .locks, in: stale, canViewLocks: true, demo: false).currentValue)
        let other = VehicleSnapshot(vehicle: Vehicle(id: "second", name: "Car", model: "Saloon"))
        memory.remember(other)
        XCTAssertEqual(memory.state(for: .locks, in: other, canViewLocks: true, demo: false), .missing)
        XCTAssertEqual(memory.state(for: .climate, in: other, canViewLocks: true, demo: false), .missing)
    }

    @MainActor func testDoorShortcutsAreExplicitOneShotRequestsAndExpire() {
        ShortcutRoute.request(.lock)
        XCTAssertEqual(ShortcutRoute.consume()?.doorCommand, .lock)
        XCTAssertNil(ShortcutRoute.consume())
        ShortcutRoute.request(.unlock)
        XCTAssertEqual(ShortcutRoute.consume()?.doorCommand, .unlock)
        XCTAssertNil(ShortcutRoute.consume())
        ShortcutRoute.request(.unlock)
        XCTAssertNil(ShortcutRoute.consume(now: .now.addingTimeInterval(61)))
        XCTAssertNil(ShortcutRoute.consume())
        ShortcutRoute.request(.climate)
        XCTAssertNil(ShortcutRoute.consume()?.doorCommand)
    }

    func testWidgetActionsOfferAReviewRatherThanAnImplicitUnlock() throws {
        for option in WidgetControl.allCases {
            XCTAssertEqual(WidgetControl(url: option.url), option)
        }
        for text in ["carglance://review/unlock", "carglance://review/lock?send=1", "carglance://review/other/flash", "carglance://climate"] {
            XCTAssertNil(WidgetControl(url: try XCTUnwrap(URL(string: text))))
        }
        XCTAssertEqual(WidgetControl.lock.actions(for: DemoProvider.sample, draft: .initial), [.lock])
        var reading = DemoProvider.sample
        reading.climate = true
        XCTAssertEqual(WidgetControl.climate.actions(for: reading, draft: .initial), [.stopClimate])
        reading.climate = nil
        XCTAssertEqual(WidgetControl.climate.actions(for: reading, draft: .initial), [.climate(.initial), .stopClimate])
    }

    func testWidgetChargingProgressExpiresWithoutImplyingFullAndClearsOnStop() throws {
        let start = Date.now
        var reading = VehicleSnapshot(vehicle: .demo, updated: start, charging: true, power: 7.2, fullMinutes: 26)
        let data = try JSONEncoder().encode(WidgetData(snapshot: reading, connection: .live))
        let widget = try JSONDecoder().decode(WidgetData.self, from: data)
        XCTAssertEqual(widget.power, 7.2)
        XCTAssertEqual(widget.chargingDetails(at: start), "\(VehicleFormat.power(7.2)) · 26 min left")
        XCTAssertEqual(widget.chargingDetails(at: start.addingTimeInterval(600)), "\(VehicleFormat.power(7.2)) · 16 min left")
        XCTAssertNil(widget.chargingDetails(at: start.addingTimeInterval(26 * 60)))
        XCTAssertEqual(widget.charging, true)
        reading.fullMinutes = 90
        reading.power = nil
        let longer = WidgetData(snapshot: reading, connection: .live)
        XCTAssertEqual(longer.chargingDetails(at: start), "1h 30m left")
        XCTAssertNil(longer.chargingDetails(at: start.addingTimeInterval(1800)))
        reading.power = 23
        reading.charging = false
        let stopped = WidgetData(snapshot: reading, connection: .live)
        XCTAssertNil(stopped.power)
        XCTAssertNil(stopped.fullMinutes)
        XCTAssertNil(stopped.chargingDetails(at: start))
    }

    func testCommandsShowTheirDirectionOnlyOnTheMatchingControl() throws {
        let unlock = try XCTUnwrap(ControlTarget(.unlock))
        XCTAssertEqual(unlock.control, .locks)
        XCTAssertFalse(unlock.on)
        XCTAssertEqual(unlock.progress, "Unlocking…")
        let seat = try XCTUnwrap(ControlTarget(.seat(.rearLeft, .cooling, true)))
        XCTAssertEqual(seat.control, .seat(.rearLeft, .cooling))
        XCTAssertTrue(seat.on)
        XCTAssertEqual(ControlTarget(.climate(.initial))?.on, true)
        XCTAssertEqual(ControlTarget(.stopClimate)?.on, false)
        XCTAssertNil(ControlTarget(.flash))
        XCTAssertNil(ControlTarget(.saveSchedule(ChargingWindow())))
        for command in [Command.lock, .unlock, .openWindows, .closeWindows, .openBoot, .closeBoot,
                        .startCharge, .stopCharge, .climate(.initial), .stopClimate] {
            let target = try XCTUnwrap(ControlTarget(command))
            XCTAssertEqual(target.control.command(turnOn: target.on, draft: .initial), command)
        }
    }

    func testDashboardCacheNeverIdentifiesTheCarOrRestoresLiveState() throws {
        let cache = DashboardCache(file: .temporaryDirectory.appending(path: UUID().uuidString))
        defer { try? cache.clear() }
        let car = Vehicle(id: "private-id", name: "My car", model: "Saloon", picture: URL(string: "https://example.invalid/private-id.png"))
        let reading = VehicleSnapshot(vehicle: car, battery: 73, range: 318, locked: true, climate: false)
        let scope = VehicleScope(provider: "private-account", vehicle: car)
        try cache.save(reading, features: [.climate, .charging], scope: scope)
        let entry = try XCTUnwrap(cache.load())
        XCTAssertEqual(entry.scope, scope)
        XCTAssertEqual(entry.reading.range, 318)
        XCTAssertEqual(entry.features, [.climate, .charging])
        XCTAssertNil(entry.reading.locked)
        let state = ControlReadings().state(for: .climate, in: entry.reading, canViewLocks: true, demo: false, cached: true)
        XCTAssertEqual(state, .lastKnown(false, reading.updated))
        let contents = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        for text in ["private-id", "private-account"] { XCTAssertFalse(contents.contains(text)) }
        try cache.clear()
        XCTAssertNil(try cache.load())
    }

    func testLastPositionIsReadableOnlyForTheSameCarAndAccount() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let store = LastPositionStore(file: file)
        defer { try? store.clear() }
        let car = Vehicle(id: "bc", name: "Car", model: "Saloon")
        let scope = VehicleScope(provider: "a", vehicle: car)
        for invalid in [VehiclePosition(point: Coordinates(0, 0)), VehiclePosition(point: Coordinates(91, 55)),
                        VehiclePosition(point: Coordinates(51.5, -0.1), received: .now.addingTimeInterval(600))] {
            XCTAssertThrowsError(try store.save(invalid, scope: scope))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let position = VehiclePosition(point: Coordinates(51.5, -0.1), received: .now.addingTimeInterval(-30))
        try store.save(position, scope: scope)
        XCTAssertEqual(try store.load(scope: scope), position)
        XCTAssertNil(try store.load(scope: VehicleScope(provider: "other", vehicle: car)))
        XCTAssertNil(try store.load(scope: VehicleScope(provider: "ab", vehicle: Vehicle(id: "c", name: "Car", model: "Saloon"))))
    }

    func testTyreUnitsPersistAndKeepUnreportedWheelsEmpty() throws {
        var settings = Preference()
        let reading = VehicleSnapshot(vehicle: .demo, tyres: [2.45, nil, 2.6])
        let front = try XCTUnwrap(reading.pressure(at: .frontLeft))
        XCTAssertEqual(settings.pressureUnit.formattedValue(bars: front), 2.45.formatted())
        settings.pressureUnit = .psi
        settings = try JSONDecoder().decode(Preference.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(settings.pressureUnit.formattedValue(bars: front), 35.5.formatted())
        XCTAssertNil(reading.pressure(at: .frontRight))
        XCTAssertNil(reading.pressure(at: .rearRight))
        XCTAssertEqual(TyrePressureUnit.kPa.formattedValue(bars: 2.6), "260")
    }

    func testDemoCarReportsWhatItWasTold() async throws {
        let demo: any VehicleProvider = DemoProvider()
        let vehicles = try await demo.vehicles()
        let car = try XCTUnwrap(vehicles.first)
        let access = try await demo.access(to: car)
        XCTAssertEqual(Set(access.filter { $1.status == .verified }.keys), Set(Feature.allCases))
        for command in [Command.unlock, .openWindows, .openBoot, .startCharge, .climate(ClimateDraft(temperature: 24)),
                        .seat(.rearLeft, .cooling, true), .lock, .closeWindows, .closeBoot, .stopCharge, .stopClimate] {
            let receipt = try await demo.send(command, to: car, pin: nil, reading: nil)
            XCTAssertEqual(receipt.state, .confirmed)
            let target = try XCTUnwrap(ControlTarget(command))
            let reading = try await demo.reading(of: car)
            XCTAssertEqual(target.control.state(in: reading), target.on, command.title)
        }
        var window = ChargingWindow()
        window.enabled = true
        window.start = 60
        window.end = 360
        _ = try await demo.send(.saveSchedule(window), to: car, pin: nil, reading: nil)
        let saved = try await demo.schedule(of: car)
        XCTAssertTrue(saved.matches(window))
    }

    func testDemoCarRejectsWhatItCannotDo() async throws {
        let demo: any VehicleProvider = DemoProvider()
        let hot = try await demo.send(.climate(ClimateDraft(temperature: 40)), to: .demo, pin: nil, reading: nil)
        guard case .rejected = hot.state else { return XCTFail("Expected a rejection") }
        let reading = try await demo.reading(of: .demo)
        XCTAssertEqual(reading.climate, false)
        do {
            _ = try await demo.send(.unlock, to: Vehicle(id: "other", name: "Car", model: "Saloon"), pin: nil, reading: nil)
            XCTFail("Another car’s command must fail")
        } catch { XCTAssertEqual(error as? VehicleError, .denied) }
    }
}
