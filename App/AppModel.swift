import ActivityKit
import BackgroundTasks
import CarglanceCore
import Foundation
import LocalAuthentication
import SwiftUI
import UIKit
import WidgetKit

enum MainTab: Hashable { case car, history, settings }

@MainActor final class AppModel: ObservableObject {
    let history = ControlHistory()
    @Published var preference = Preference()
    @Published private var provider: (any VehicleProvider)?
    var needsConnection: Bool { provider == nil }
    var demo: Bool { provider?.connection == .demo }
    private var connection: Connection { provider?.connection ?? .live }

    @Published private(set) var vehicles: [Vehicle] = []
    @Published private(set) var selected = Vehicle(id: "", name: "Loading vehicles", model: "")
    @Published private var liveSnapshot: VehicleSnapshot?
    @Published private var cachedSnapshot: VehicleSnapshot?
    var snapshot: VehicleSnapshot? { liveSnapshot ?? cachedSnapshot }
    var showingCache: Bool { cachedSnapshot != nil && liveSnapshot == nil }
    private let dashboardCache = DashboardCache()
    @Published private(set) var cacheError: String?
    @Published private var lastControls = ControlReadings()
    @Published private var targets: [VehicleControl: ControlTarget] = [:]
    @Published private(set) var capabilities: [Feature: Capability] = [:]
    @Published private(set) var supported: Set<Feature> = []

    /// The provider's picture of the selected car. The built-in saloon doesn't use one.
    @Published private(set) var picture: UIImage?
    private let pictureStore = VehiclePicture()
    private var pictureTask: Task<Void, Never>?
    @Published private(set) var paint = SnapshotStore.paint

    @Published var climate = ClimateDraft.initial
    @Published private var reportedTemperatures: ClosedRange<Int>?
    var temperatures: ClosedRange<Int> { reportedTemperatures ?? ClimateDraft.temperatures }

    @Published private(set) var schedule: ChargingWindow?
    @Published private(set) var scheduleLoading = false
    @Published private(set) var scheduleError: String?
    @Published private(set) var scheduleUnsupported = false

    @Published var tab: MainTab = .car
    @Published var detail: Detail?
    @Published var showLayouts = false
    @Published var showConnect = false
    @Published var showPIN = false
    @Published var widgetReview: WidgetControl?
    private var reviewedAction: (context: UUID, vehicle: Vehicle, action: Command)?
    private var pendingURL: URL?
    private var pendingDoorShortcut: (action: Command, scope: VehicleScope?, expires: Date)?

    @Published var confirmation: Command?
    @Published private(set) var command: Command?
    @Published private(set) var result: CommandState? {
        didSet {
            if let result, let command, result == .requested || oldValue != nil {
                history.record(command, state: result, demo: demo)
            }
        }
    }
    private var reference: String?
    private var gate = CommandGate()
    @Published private(set) var busy = false
    @Published private(set) var refreshBusy = false
    @Published private(set) var resuming = false
    var refreshing: Bool { refreshBusy || resuming }
    @Published var message = ""

    @Published var pin = ""
    @Published private(set) var pinError: String?
    @Published private(set) var pinMode = ControlPINMode.manual
    @Published private(set) var hasSavedPIN = false
    @Published private(set) var pinSettingsError: String?
    private var pinTask: Task<Void, Never>?
    var requiresPIN: Bool { provider?.requiresPIN == true }

    private let positionStore = LastPositionStore()
    @Published private(set) var location: VehiclePosition?
    @Published private(set) var locationError: String?
    @Published private(set) var positionStorageError: String?
    @Published private var locationTask: Task<Void, Never>?
    var locating: Bool { locationTask != nil }

    @Published private var foreground = false
    @Published private var privateStatus = false
    @Published private(set) var backgroundError: String?
    private var refreshTask: Task<Void, Never>?
    private var lastRefresh: Date?
    /// Changes with the car or connection, so late replies for the previous one are ignored.
    private var contextID = UUID()

    private let preferenceKey = "preference"
    private let selectionKey = "selectedVehicle"
    static let refreshIdentifier = (Bundle.main.bundleIdentifier ?? "Carglance") + ".refresh"

    init() {
        if let data = UserDefaults.standard.data(forKey: preferenceKey),
           let saved = try? JSONDecoder().decode(Preference.self, from: data) {
            preference = saved
            climate = saved.climate
        }
        SnapshotStore.distance = preference.distance
        do {
            if let saved = try ConnectionStore.read(), let kind = Providers.available.first(where: { $0.id == saved.kind }) {
                provider = try kind.restore(saved.values)
                resuming = true
                restoreDashboard()
            }
        } catch { message = error.localizedDescription }
        if needsConnection { removeVehicleData() }
        RefreshStatusIntent.refreshInApp = { [weak self] in await self?.refreshFromSystem() ?? false }
    }

    // MARK: Connection

    func exploreDemo() {
        guard needsConnection, !busy else { return }
        use(DemoProvider())
    }

    func connect(_ kind: ProviderKind, values: [String: String]) async {
        guard !busy, !refreshBusy else { return }
        busy = true
        defer { busy = false }
        do {
            let provider = try await kind.connect(values)
            try ConnectionStore.write(SavedConnection(kind: kind.id, values: values))
            use(provider)
        } catch { message = error.localizedDescription }
    }

    private func use(_ provider: any VehicleProvider) {
        let route = needsConnection ? pendingURL : nil
        clearVehicle()
        vehicles = []
        history.clear()
        message = ""
        pendingURL = route
        self.provider = provider
        selected = Vehicle(id: "", name: "Loading vehicles", model: "")
        showConnect = false
        tab = .car
        if foreground { startForeground() } else { resuming = true }
    }

    func disconnect() {
        do {
            try ConnectionStore.clear()
            try ControlPINStore.removeAll()
        } catch { message = error.localizedDescription; return }
        endConnection()
        history.clear()
        preference.resetConfirmations()
        save()
        UserDefaults.standard.removeObject(forKey: selectionKey)
    }

    private func endConnection() {
        refreshTask?.cancel()
        refreshTask = nil
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshIdentifier)
        clearVehicle()
        provider = nil
        vehicles = []
        selected = Vehicle(id: "", name: "Loading vehicles", model: "")
        showConnect = false
        showLayouts = false
        tab = .car
    }

    // MARK: Vehicle

    private func scope(of vehicle: Vehicle) -> VehicleScope? {
        guard let provider, !demo, vehicles.contains(vehicle) else { return nil }
        return VehicleScope(provider: provider.id, vehicle: vehicle)
    }

    private func restoreDashboard() {
        do {
            guard let entry = try dashboardCache.load(),
                  entry.scope.value == UserDefaults.standard.string(forKey: selectionKey) else { return }
            selected = entry.reading.vehicle
            cachedSnapshot = entry.reading
            supported = entry.features
            adopt(entry.reading.temperatures)
            if selected.artwork == .generic { picture = pictureStore.image(.full) }
        } catch { cacheError = "Couldn’t read the saved dashboard. Refresh to replace it." }
    }

    private func clearVehicle() {
        contextID = UUID()
        cancel()
        pendingURL = nil
        pendingDoorShortcut = nil
        reviewedAction = nil
        widgetReview = nil
        detail = nil
        resuming = false
        reference = nil
        lastRefresh = nil
        liveSnapshot = nil
        targets = [:]
        lastControls = ControlReadings()
        capabilities = [:]
        supported = []
        schedule = nil
        scheduleError = nil
        scheduleUnsupported = false
        privateStatus = false
        pinMode = .manual
        hasSavedPIN = false
        pinSettingsError = nil
        removeVehicleData()
    }

    private func removeVehicleData() {
        cachedSnapshot = nil
        do { try dashboardCache.clear(); cacheError = nil }
        catch { cacheError = "Couldn’t remove the saved dashboard." }
        pictureTask?.cancel()
        picture = nil
        pictureStore.clear()
        reportedTemperatures = nil
        forgetLocation()
        endActivities(except: nil)
        SnapshotStore.clear()
        PrivateReadingStore.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func select(_ vehicle: Vehicle) async {
        guard vehicle.id != selected.id, vehicles.contains(vehicle), !busy, !refreshBusy else { return }
        clearVehicle()
        history.clear()
        choose(vehicle)
        await refresh()
    }

    private func choose(_ vehicle: Vehicle) {
        selected = vehicle
        adopt(nil)
        loadPicture(for: vehicle)
        guard let scope = scope(of: vehicle) else { return }
        UserDefaults.standard.set(scope.value, forKey: selectionKey)
        guard requiresPIN else { return }
        do {
            pinMode = try ControlPINStore(scope: scope).savedMode()
            hasSavedPIN = pinMode != .manual
        } catch { pinSettingsError = error.localizedDescription }
    }

    private func loadPicture(for vehicle: Vehicle) {
        pictureTask?.cancel()
        guard vehicle.artwork == .generic, let link = vehicle.picture else { return }
        if pictureStore.holds(link) {
            if picture == nil { picture = pictureStore.image(.full) }
            return
        }
        let context = contextID
        pictureTask = Task {
            do { try await pictureStore.download(link) } catch { return }
            // Disconnecting or switching cars removes the picture. A late download must not bring it back.
            guard context == contextID, selected == vehicle else { pictureStore.clear(); return }
            picture = pictureStore.image(.full)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: Preferences

    func save() {
        preference.climate = climate
        if let data = try? JSONEncoder().encode(preference) { UserDefaults.standard.set(data, forKey: preferenceKey) }
    }

    func choose(_ layout: HomeLayout) {
        preference.layout = layout
        save()
        showLayouts = false
    }

    func chooseDistance(_ unit: DistanceUnit) {
        preference.distance = unit
        save()
        SnapshotStore.distance = unit
        WidgetCenter.shared.reloadAllTimelines()
    }

    func choosePaint(_ value: VehiclePaint) {
        guard paint != value else { return }
        paint = value
        SnapshotStore.paint = value
        WidgetCenter.shared.reloadAllTimelines()
        if let liveSnapshot { updateActivities(liveSnapshot) }
    }

    func setLiveActivities(_ enabled: Bool) {
        preference.liveActivities = enabled
        save()
        if let liveSnapshot, enabled { updateActivities(liveSnapshot) } else { endActivities(except: nil) }
    }

    private func adopt(_ range: ClosedRange<Int>?) {
        if let range { reportedTemperatures = range }
        let nearest = min(max(climate.temperature, temperatures.lowerBound), temperatures.upperBound)
        if climate.temperature != nearest { climate.temperature = nearest }
    }

    // MARK: What the car offers

    func supports(_ feature: Feature) -> Bool { supported.contains(feature) }
    var hasSeatControls: Bool {
        supports(.seats) && SeatPosition.allCases.contains { seat in
            SeatFunction.allCases.contains { snapshot?.seats?.supports($0, at: seat) == true }
        }
    }
    var showsClimate: Bool { supports(.climate) || hasSeatControls }
    var showsCharging: Bool { supports(.charging) || snapshot?.charging != nil }

    func offers(_ widget: HomeWidget) -> Bool {
        switch widget {
        case .climate: showsClimate
        case .location: supports(.location)
        case .shortcuts: true
        case .energy: snapshot?.charging == true || snapshot?.consumptionPer100Km != nil || snapshot?.battery != nil || snapshot?.range != nil
        case .schedule: supports(.charging) && !scheduleUnsupported
        }
    }
    func shows(_ widget: HomeWidget) -> Bool { offers(widget) && !preference.hiddenWidgets.contains(widget) }

    func swapWidgets(_ first: HomeWidget, _ second: HomeWidget) {
        guard first != second, shows(first), shows(second) else { return }
        preference.swapWidgets(first, second)
        save()
    }

    func setVisible(_ visible: Bool, for widget: HomeWidget) {
        if visible { preference.hiddenWidgets.remove(widget) } else { preference.hiddenWidgets.insert(widget) }
        if !visible && widget == .location { forgetLocation() }
        save()
    }

    /// The live reading for the selected car, while it's recent enough to describe the car's state.
    var currentReading: VehicleSnapshot? {
        guard let liveSnapshot, liveSnapshot.vehicle == selected, demo || !liveSnapshot.stale else { return nil }
        return liveSnapshot
    }
    func available(_ feature: Feature) -> Bool {
        guard capabilities[feature]?.status == .verified, vehicles.contains(selected) else { return false }
        return !feature.needsReading || currentReading != nil
    }
    func accepts(_ command: Command) -> Bool { capabilities[command.feature]?.blocked.contains(command.id) != true }
    func canSend(_ command: Command) -> Bool { available(command.feature) && accepts(command) }

    func explanation(_ feature: Feature) -> String {
        guard let capability = capabilities[feature] else {
            return refreshBusy ? "Checking vehicle controls…" : "Refresh to check which controls are available."
        }
        if capability.status == .verified && !available(feature) { return "Refresh vehicle status before using this control." }
        return capability.reason
    }

    var lockState: ReportedState { state(for: .locks) }
    var climateState: ReportedState { state(for: .climate) }
    func state(for control: VehicleControl) -> ReportedState {
        lastControls.state(for: control, in: snapshot, canViewLocks: canViewLockStatus, demo: demo, cached: showingCache)
    }
    func target(for control: VehicleControl) -> ControlTarget? { targets[control] }

    var canViewLockStatus: Bool { demo || (foreground && (privateStatus || (pinMode == .quick && hasSavedPIN))) }
    func showPrivateStatus() async {
        do { privateStatus = try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "View your car’s lock status") }
        catch { privateStatus = false }
    }

    // MARK: Reading

    func refresh() async {
        guard !refreshBusy, let provider else { return }
        let context = contextID
        refreshBusy = true
        defer {
            refreshBusy = false
            if context == contextID, !Task.isCancelled {
                resuming = false
                if let pendingURL, foreground { open(pendingURL) }
                dispatchDoorShortcut()
            }
        }
        do {
            try await load(from: provider, context: context)
        } catch {
            // A slow or failed reading doesn't revoke access that was already verified.
            guard context == contextID, !Task.isCancelled else { return }
            switch error as? VehicleError {
            case .signedOut:
                endConnection()
                do { try ConnectionStore.clear() } catch { message = error.localizedDescription; return }
            case .denied:
                clearVehicle()
                vehicles = []
            default: break
            }
            if vehicles.isEmpty && !showingCache { selected = Vehicle(id: "", name: "No vehicle", model: "") }
            message = error.localizedDescription
        }
    }

    private func load(from provider: any VehicleProvider, context: UUID) async throws {
        if vehicles.isEmpty {
            let linked = try await provider.vehicles()
            guard context == contextID, !Task.isCancelled else { return }
            guard let first = linked.first else { throw VehicleError.invalid("No vehicle is linked to this connection.") }
            vehicles = linked
            let saved = UserDefaults.standard.string(forKey: selectionKey)
            let previous = linked.first { scope(of: $0)?.value == saved && saved != nil }
            if previous == nil { removeVehicleData(); supported = [] }
            choose(previous ?? first)
            // The saved display omits the identifier. Its scope matched this car, so earlier lock readings apply to it.
            if previous != nil {
                cachedSnapshot?.vehicle = selected
                if let lock = PrivateReadingStore.read(), !lock.demo {
                    lastControls.remember(VehicleSnapshot(vehicle: selected, updated: lock.date, locked: lock.locked))
                }
            }
        }
        let vehicle = selected
        // A sleeping car can take much longer to report its status than the service takes to list permissions.
        async let access = provider.access(to: vehicle)
        async let reading = provider.reading(of: vehicle)
        var warning = ""
        do {
            let features = try await access
            guard context == contextID, !Task.isCancelled else { return }
            capabilities = features
            supported = Set(features.compactMap { $1.status == .unsupported ? nil : $0 })
            if foreground {
                if let pendingURL { open(pendingURL) }
                dispatchDoorShortcut()
            }
        } catch let error as VehicleError where error != .signedOut && error != .denied {
            warning = error.localizedDescription
        }
        let current = try await reading
        guard context == contextID, !Task.isCancelled else { return }
        message = warning
        lastRefresh = .now
        publish(current)
        if let widgetReview, !supports(widgetReview.feature) { self.widgetReview = nil }
        if detail == .location && !supports(.location) || detail == .climate && !showsClimate || detail == .charging && !showsCharging {
            detail = nil
        }
        if supports(.location) { restoreLocation() } else if !supported.isEmpty { forgetLocation() }
    }

    func refreshClimate(onEntry: Bool = false) async {
        if onEntry, demo || currentReading.map({ Date.now.timeIntervalSince($0.updated) < 15 }) == true { return }
        await refresh()
    }

    private func publish(_ reading: VehicleSnapshot) {
        lastControls.remember(reading)
        adopt(reading.temperatures)
        liveSnapshot = reading
        cachedSnapshot = nil
        if let scope = scope(of: reading.vehicle) {
            var display = reading
            display.temperatures = reading.temperatures ?? reportedTemperatures
            do { try dashboardCache.save(display, features: supported, scope: scope); cacheError = nil }
            catch { cacheError = "Couldn’t save this dashboard for next time." }
        }
        SnapshotStore.write(reading, connection: connection, features: supported)
        WidgetCenter.shared.reloadAllTimelines()
        if reading.locked != nil { PrivateReadingStore.write(reading, demo: demo) }
        updateActivities(reading)
    }

    @discardableResult
    func loadSchedule() async -> ChargingWindow? {
        guard !scheduleLoading, let provider, vehicles.contains(selected), available(.charging), !scheduleUnsupported else { return nil }
        let context = contextID
        scheduleLoading = true
        defer { scheduleLoading = false }
        do {
            let window = try await provider.schedule(of: selected)
            guard context == contextID, !Task.isCancelled else { return nil }
            schedule = window
            scheduleError = nil
            return window
        } catch {
            guard context == contextID, !Task.isCancelled else { return nil }
            schedule = nil
            scheduleUnsupported = error as? VehicleError == .unsupported
            scheduleError = error.localizedDescription
            return nil
        }
    }

    // MARK: Location

    func cancelLocationRefresh() {
        locationTask?.cancel()
        locationTask = nil
    }

    func forgetLocation() {
        cancelLocationRefresh()
        location = nil
        locationError = nil
        do { try positionStore.clear(); positionStorageError = nil }
        catch { positionStorageError = "Couldn’t remove the saved location. Unlock your iPhone and try again." }
    }

    private func restoreLocation() {
        guard foreground, shows(.location), !locating, location == nil, let scope = scope(of: selected) else { return }
        do { location = try positionStore.load(scope: scope) }
        catch { positionStorageError = "Couldn’t read the saved location. Refresh to replace it." }
    }

    func loadLocation() {
        guard foreground, !locating, let provider else { return }
        guard available(.location) else { locationError = explanation(.location); return }
        locationError = nil
        let vehicle = selected
        let context = contextID
        locationTask = Task {
            defer { if !Task.isCancelled { locationTask = nil } }
            do {
                if !demo { try await authenticate("Show the location of \(vehicle.name)") }
                guard contextID == context, foreground, available(.location) else { return }
                let position = VehiclePosition(point: try await provider.location(of: vehicle))
                try Task.checkCancellation()
                guard contextID == context, foreground else { return }
                location = position
                if shows(.location), let scope = scope(of: vehicle) {
                    do { try positionStore.save(position, scope: scope); positionStorageError = nil }
                    catch { positionStorageError = "Couldn’t save this location for next time." }
                }
            } catch {
                guard !Task.isCancelled, contextID == context else { return }
                if error as? VehicleError == .denied || error as? VehicleError == .unsupported { forgetLocation() }
                locationError = (error as? VehicleError)?.errorDescription ?? "Couldn’t verify access to the vehicle’s location."
            }
        }
    }

    // MARK: Commands

    func request(_ action: Command) { request(action, reviewed: false) }

    private func request(_ action: Command, reviewed: Bool) {
        guard foreground, !busy, !showPIN, confirmation == nil else { return }
        pendingDoorShortcut = nil
        guard canSend(action) else {
            message = available(action.feature) ? "\(selected.name) doesn’t accept this command remotely." : explanation(action.feature)
            return
        }
        if let control = ControlTarget(action)?.control, targets[control] != nil { return }
        if case .saveSchedule(let window) = action {
            guard schedule != nil, !scheduleLoading else { message = "Load the current schedule first."; return }
            if let error = window.validationError { message = error; return }
        }
        if !reviewed && preference.needsConfirmation(action) { confirmation = action } else { authorize(action) }
    }

    func cancel() {
        pinTask?.cancel()
        pinTask = nil
        confirmation = nil
        showPIN = false
        command = nil
        result = nil
        pin = ""
        pinError = nil
        message = ""
    }

    func approve(_ action: Command) {
        guard confirmation == action, !busy else { return }
        confirmation = nil
        guard foreground, canSend(action) else { message = "Refresh vehicle status before sending this command."; return }
        authorize(action)
    }

    private func authorize(_ action: Command) {
        let requirement = requiresPIN ? pinMode.requirement(for: action, hasSavedPIN: hasSavedPIN) : nil
        let authenticates = !demo && (requirement == .authenticateAndEnterPIN || (requirement == nil && action.sensitive))
        guard authenticates else { begin(action, requirement: requirement); return }
        let context = contextID
        busy = true
        pinTask = Task {
            defer { busy = false; pinTask = nil }
            do {
                try await authenticate("Confirm \(action.title.lowercased()) for \(selected.name)")
                guard context == contextID, foreground, canSend(action) else { return }
                busy = false
                begin(action, requirement: requirement)
            } catch { if !Task.isCancelled { message = "Authentication cancelled. No command was sent." } }
        }
    }

    private func authenticate(_ reason: String) async throws {
        guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { throw CancellationError() }
        // The system sheet can briefly make the scene inactive.
        if !foreground { for await active in $foreground.values where active { break } }
        try Task.checkCancellation()
    }

    private func begin(_ action: Command, requirement: ControlPINMode.Requirement?) {
        command = action
        result = nil
        reference = nil
        message = ""
        pin = ""
        pinError = nil
        switch requirement {
        case nil: execute(action, pin: nil)
        case .enterPIN, .authenticateAndEnterPIN: showPIN = true
        case .authenticateSavedPIN, .useSavedPIN: checkPIN(for: action, entered: nil)
        }
    }

    func verifyPIN() {
        guard showPIN, !busy, let command else { return }
        let entered = pin
        pin = ""
        checkPIN(for: command, entered: entered)
    }

    private func checkPIN(for action: Command, entered: String?) {
        guard !busy, foreground, let provider, let scope = scope(of: selected), canSend(action) else {
            pinFailed("Refresh the selected vehicle before using this control.")
            return
        }
        let store = ControlPINStore(scope: scope)
        let context = contextID
        let vehicle = selected
        let mode = pinMode
        pinError = nil
        busy = true
        pinTask = Task {
            defer { pinTask = nil }
            do {
                let value: String
                if let entered { value = entered } else { value = try await store.read(for: action, mode: mode) }
                if !foreground { for await active in $foreground.values where active { break } }
                try Task.checkCancellation()
                guard context == contextID, command == action, canSend(action) else {
                    throw VehicleError.invalid("The app or vehicle state changed.")
                }
                try await provider.verify(pin: value, for: vehicle)
                try Task.checkCancellation()
                guard context == contextID, foreground, command == action else {
                    throw VehicleError.invalid("The app or vehicle state changed.")
                }
                if entered != nil, mode != .manual, !hasSavedPIN {
                    try store.save(value, mode: mode)
                    hasSavedPIN = true
                }
                busy = false
                showPIN = false
                message = ""
                execute(action, pin: value)
            } catch {
                busy = false
                guard !Task.isCancelled, context == contextID, command == action else { return }
                if entered == nil, error as? VehicleError == .wrongPIN { discardPIN() }
                if error as? ControlPINStore.Failure == .missing { hasSavedPIN = false }
                pinFailed(error.localizedDescription)
            }
        }
    }

    private func pinFailed(_ reason: String) {
        if showPIN {
            command = nil
            pinError = reason
        } else {
            result = .rejected("\(reason) No command was sent.")
        }
    }

    private func discardPIN() {
        guard hasSavedPIN, let scope = scope(of: selected) else { return }
        hasSavedPIN = false
        pinMode = .manual
        do { try ControlPINStore(scope: scope).remove() }
        catch { pinSettingsError = error.localizedDescription }
    }

    func setPINMode(_ mode: ControlPINMode) {
        guard !busy, requiresPIN, let scope = scope(of: selected), mode != pinMode else { return }
        do {
            // Never convert a protected secret into an unlocked one. Enroll again instead.
            if hasSavedPIN { try ControlPINStore(scope: scope).remove() }
            hasSavedPIN = false
            pinMode = mode
            pinSettingsError = nil
        } catch { pinSettingsError = error.localizedDescription }
    }

    private func execute(_ action: Command, pin: String?) {
        guard !busy, canSend(action), let provider else {
            message = "Vehicle controls are unavailable. Refresh and try again."
            return
        }
        let vehicle = selected
        let context = contextID
        busy = true
        result = .requested
        let target = ControlTarget(action)
        if let target { targets[target.control] = target }
        Task {
            if await gate.acquire(vehicle.id, action) {
                await submit(action, to: vehicle, through: provider, context: context, pin: pin)
                await gate.release(vehicle.id)
            } else {
                result = .rejected("A command is already pending.")
            }
            busy = false
            guard context == contextID else { return }
            if case .saveSchedule = action { return }
            // Other controls are free while this one waits for a reading that reflects the change.
            if result == .confirmed, command == action { await refreshAfterCommand(action, context: context) }
            if let target, context == contextID { await settle(target, context: context) }
        }
    }

    private func submit(_ action: Command, to vehicle: Vehicle, through provider: any VehicleProvider, context: UUID, pin: String?) async {
        guard context == contextID, foreground, command == action, canSend(action) else {
            if context == contextID { result = .rejected("The app or vehicle state changed. No command was sent.") }
            return
        }
        var accepted = false
        do {
            let receipt = try await provider.send(action, to: vehicle, pin: pin, reading: liveSnapshot)
            guard context == contextID else { return }
            reference = receipt.reference
            await handle(receipt.state, for: action, context: context)
            guard receipt.state == .accepted else { return }
            accepted = true
            guard let reference else { result = .unconfirmed; return }
            for delay in [1.0, 2, 3, 5, 5] {
                try await Task.sleep(for: .seconds(delay))
                guard context == contextID else { return }
                let state = try await provider.status(of: reference, command: action, vehicle: vehicle)
                guard context == contextID else { return }
                await handle(state, for: action, context: context)
                if state != .accepted { return }
            }
            result = .unconfirmed
        } catch {
            guard context == contextID else { return }
            let failure = error as? VehicleError
            if failure == .wrongPIN { discardPIN() }
            // These mean the command was refused. After any other failure, the car may still have acted on it.
            if !accepted, failure == .wrongPIN || failure == .unsupported || failure == .denied {
                result = .rejected(error.localizedDescription)
            } else {
                result = .unconfirmed
                message = error.localizedDescription
            }
        }
    }

    private func handle(_ state: CommandState, for action: Command, context: UUID) async {
        guard state == .confirmed else { result = state; return }
        if case .saveSchedule = action {
            // A schedule counts as saved only after the car returns the same one.
            result = .accepted
            await refreshAfterCommand(action, context: context)
            return
        }
        result = .confirmed
        if let control = ControlTarget(action)?.control { targets[control]?.confirmed = true }
    }

    // Icons follow the command until a reading replaces it. If the car still reports the
    // earlier state just after confirming, check once more before showing that reading.
    private func settle(_ target: ControlTarget, context: UUID) async {
        if targets[target.control]?.confirmed == true, foreground, target.control.state(in: snapshot) != target.on {
            try? await Task.sleep(for: .seconds(4))
            if context == contextID, foreground, !refreshBusy { await refresh() }
        }
        if context == contextID { targets[target.control] = nil }
    }

    private func refreshAfterCommand(_ action: Command, context: UUID) async {
        if action == .stopCharge { endActivities(except: nil) }
        // A reading started before the command can still describe the previous state.
        if refreshBusy {
            refreshTask?.cancel()
            refreshTask = nil
            for await refreshing in $refreshBusy.values where !refreshing { break }
        }
        guard context == contextID, foreground else { return }
        defer { if foreground, refreshTask == nil { poll(after: 60) } }
        if case .saveSchedule(let window) = action {
            let recorded = await loadSchedule()
            guard context == contextID else { return }
            if recorded?.matches(window) == true {
                result = .confirmed
            } else {
                result = .unconfirmed
                message = "The change was acknowledged, but the recorded schedule hasn’t been confirmed."
            }
            return
        }
        await refresh()
    }

    func checkStatus() async {
        guard !busy, let provider, let command else { return }
        guard let reference else { await refresh(); return }
        let context = contextID
        busy = true
        defer { busy = false }
        do {
            let state = try await provider.status(of: reference, command: command, vehicle: selected)
            guard context == contextID else { return }
            if state == .accepted { result = .unconfirmed; return }
            await handle(state, for: command, context: context)
            if state == .confirmed, result == .confirmed { await refreshAfterCommand(command, context: context) }
            if let control = ControlTarget(command)?.control { targets[control] = nil }
        } catch {
            guard context == contextID else { return }
            message = error.localizedDescription
        }
    }

    // MARK: Links and Siri

    func open(_ url: URL) {
        guard url.scheme == "carglance", let host = url.host else { return }
        if needsConnection || (host != "home" && host != "settings" && capabilities.isEmpty && refreshing) {
            pendingURL = url
            return
        }
        pendingURL = nil
        if let review = WidgetControl(url: url) {
            guard supports(review.feature), !busy, !showPIN, !showConnect, !showLayouts, confirmation == nil, widgetReview == nil,
                  reviewedAction == nil else { return }
            detail = review == .charging ? .charging : nil
            tab = .car
            widgetReview = review
        } else if host == "home" {
            detail = nil
            tab = .car
        } else if let destination = Detail(rawValue: host) {
            navigate(to: destination)
        }
    }

    func navigate(to destination: Detail) {
        switch destination {
        case .settings: tab = .settings
        case .climate where !showsClimate, .charging where !showsCharging, .location where !supports(.location): return
        default:
            detail = destination
            tab = .car
        }
    }

    func confirmWidgetAction(_ action: Command) {
        guard foreground, !busy, canSend(action), let widgetReview,
              widgetReview.actions(for: currentReading, draft: climate).contains(action) else { return }
        reviewedAction = (contextID, selected, action)
        self.widgetReview = nil
    }

    func finishWidgetReview() {
        defer { reviewedAction = nil }
        guard let reviewed = reviewedAction, reviewed.context == contextID, foreground, selected == reviewed.vehicle else { return }
        request(reviewed.action, reviewed: true)
    }

    func consumeShortcut() {
        guard foreground, let route = ShortcutRoute.consume() else { return }
        guard let action = route.doorCommand else {
            if let url = URL(string: "carglance://climate") { open(url) }
            return
        }
        guard !needsConnection else { message = "Connect a car, then run the shortcut again."; return }
        guard !busy, !showPIN, !showConnect, !showLayouts, confirmation == nil,
              widgetReview == nil, reviewedAction == nil, pendingDoorShortcut == nil else {
            message = "Finish the current action before using a door shortcut."
            return
        }
        detail = nil
        tab = .car
        pendingDoorShortcut = (action, scope(of: selected), .now.addingTimeInterval(60))
        if canSend(action) { dispatchDoorShortcut() } else if !refreshing { Task { await refresh() } }
    }

    private func dispatchDoorShortcut() {
        guard let pending = pendingDoorShortcut else { return }
        pendingDoorShortcut = nil
        guard foreground, !busy, !showPIN, !showConnect, !showLayouts,
              widgetReview == nil, reviewedAction == nil, confirmation == nil else { return }
        // Discovery can fall back to another car while a cold launch is refreshing.
        let saved = UserDefaults.standard.string(forKey: selectionKey)
        guard pending.expires > .now, demo || scope(of: selected)?.value == (pending.scope?.value ?? saved) else {
            message = "Check the selected vehicle and run the shortcut again. No command was sent."
            return
        }
        request(pending.action)
    }

    // MARK: App state

    func startForeground() {
        foreground = true
        // Face ID and system alerts briefly deactivate the app. Keep a reading that's running or just finished.
        let current = refreshTask != nil && (refreshBusy || lastRefresh.map { Date.now.timeIntervalSince($0) < 15 } == true)
        if !needsConnection && !current && !(demo && liveSnapshot != nil) { resuming = true }
        consumeShortcut()
        guard !needsConnection else { return }
        restoreLocation()
        if !current { poll(after: 0) }
    }

    private func poll(after delay: Double) {
        refreshTask?.cancel()
        // The demo car only changes when the app changes it.
        if demo, liveSnapshot != nil { refreshTask = nil; return }
        refreshTask = Task {
            var delay = delay
            repeat {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = 60
                // A cancelled reading can still be unwinding when iOS reactivates the scene.
                if refreshBusy { for await refreshing in $refreshBusy.values where !refreshing { break } }
                if foreground, !Task.isCancelled { await refresh() }
            } while foreground && !Task.isCancelled && !demo
            if !Task.isCancelled { refreshTask = nil }
        }
    }

    func suspend() {
        foreground = false
        privateStatus = false
    }

    func enterBackground() {
        refreshTask?.cancel()
        refreshTask = nil
        scheduleRefresh()
        pendingDoorShortcut = nil
        _ = ShortcutRoute.consume()
        reviewedAction = nil
        widgetReview = nil
        cancelLocationRefresh()
        location = nil
        locationError = nil
        if showPIN || confirmation != nil || pinTask != nil { cancel() }
    }

    private func scheduleRefresh() {
        guard !needsConnection, !demo else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshIdentifier)
        let soonest = Date.now.addingTimeInterval(300)
        request.earliestBeginDate = liveSnapshot?.charging == true ? soonest : max(soonest, SnapshotStore.read()?.expires ?? soonest)
        do { try BGTaskScheduler.shared.submit(request); backgroundError = nil }
        catch { backgroundError = "Background updates are unavailable. Check Background App Refresh in iPhone Settings." }
    }

    func backgroundRefresh() async {
        guard !needsConnection, !demo, !foreground else { return }
        defer { scheduleRefresh() }
        guard !busy, !refreshBusy else { return }
        await refresh()
        await activityUpdate?.value
    }

    private func refreshFromSystem() async -> Bool {
        guard !needsConnection else { return false }
        let started = Date.now
        if refreshBusy {
            for await refreshing in $refreshBusy.values where !refreshing { break }
        } else {
            await refresh()
        }
        await activityUpdate?.value
        return lastRefresh.map { $0 >= started } == true
    }

    // MARK: Live Activity

    private var endingActivities: Set<String> = []
    private var activityUpdate: Task<Void, Never>?

    private func updateActivities(_ snapshot: VehicleSnapshot) {
        // No report isn't proof that charging stopped.
        if preference.liveActivities, snapshot.charging == nil { return }
        guard preference.liveActivities, snapshot.isActivelyCharging, ActivityAuthorizationInfo().areActivitiesEnabled else {
            endActivities(except: nil)
            return
        }
        let attributes = VehicleActivityAttributes(vehicle: snapshot.vehicle, connection: connection)
        let existing = Activity<VehicleActivityAttributes>.activities.first {
            !endingActivities.contains($0.id) && $0.attributes == attributes
        }
        endActivities(except: existing?.id)
        let reading = WidgetData(snapshot: snapshot, connection: connection)
        let content = ActivityContent(state: VehicleActivityAttributes.ContentState(charging: reading), staleDate: reading.chargingExpiry)
        if let id = existing?.id {
            activityUpdate = Task.detached { [activityUpdate] in
                await activityUpdate?.value
                if let activity = Activity<VehicleActivityAttributes>.activities.first(where: { $0.id == id }) {
                    await activity.update(content)
                }
            }
        } else if foreground {
            do { _ = try Activity.request(attributes: attributes, content: content, pushType: nil) }
            catch { message = "Live Activity could not start." }
        }
    }

    private func endActivities(except retained: String?) {
        for activity in Activity<VehicleActivityAttributes>.activities where activity.id != retained {
            let id = activity.id
            guard endingActivities.insert(id).inserted else { continue }
            Task {
                await Task.detached {
                    if let activity = Activity<VehicleActivityAttributes>.activities.first(where: { $0.id == id }) {
                        await activity.end(nil, dismissalPolicy: .immediate)
                    }
                }.value
                endingActivities.remove(id)
            }
        }
    }
}
