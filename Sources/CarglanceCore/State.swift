import Foundation
import Security

public enum Detail: String, CaseIterable, Hashable, Sendable {
    case climate, charging, status, settings, location
    public var title: String { switch self { case .climate: "Climate"; case .charging: "Charging"; case .status: "Vehicle status"; case .settings: "Settings"; case .location: "Location" } }
    public var icon: String { switch self { case .climate: "snowflake"; case .charging: "bolt.fill"; case .status: "car.fill"; case .settings: "gearshape"; case .location: "location.fill" } }
}

public enum ControlPINMode: String, CaseIterable, Sendable {
    case manual, authenticated, quick

    public enum Requirement: Equatable, Sendable {
        case enterPIN, authenticateAndEnterPIN, authenticateSavedPIN, useSavedPIN
    }

    public func requirement(for command: Command, hasSavedPIN: Bool) -> Requirement {
        if self == .manual || !hasSavedPIN {
            return command.sensitive ? .authenticateAndEnterPIN : .enterPIN
        }
        return self == .authenticated ? .authenticateSavedPIN : .useSavedPIN
    }
}

/// Shares the latest reading with the widgets. It never contains credentials, identifiers, locks or positions.
public enum SnapshotStore {
    /// Set by APP_GROUP in Config/Carglance.xcconfig. The app and widgets need the same one.
    public static let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String
    private static let key = "vehicle.snapshot"
    private static var defaults: UserDefaults? { group.flatMap(UserDefaults.init(suiteName:)) }

    public static var paint: VehiclePaint {
        get { defaults?.string(forKey: "vehicle.paint").flatMap(VehiclePaint.init) ?? .silver }
        set { defaults?.set(newValue.rawValue, forKey: "vehicle.paint") }
    }
    public static var distance: DistanceUnit {
        get { defaults?.string(forKey: "distance.unit").flatMap(DistanceUnit.init) ?? .local }
        set { defaults?.set(newValue.rawValue, forKey: "distance.unit") }
    }

    public static func write(_ snapshot: VehicleSnapshot, connection: Connection, features: Set<Feature>) {
        var data = WidgetData(snapshot: snapshot, connection: connection)
        data.features = features
        if let encoded = try? JSONEncoder().encode(data) { defaults?.set(encoded, forKey: key) }
    }

    public static func read() -> WidgetData? {
        defaults?.data(forKey: key).flatMap { try? JSONDecoder().decode(WidgetData.self, from: $0) }
    }

    public static func clear() { defaults?.removeObject(forKey: key) }
}

public struct WidgetData: Codable, Sendable {
    public static let refreshInterval: TimeInterval = 30 * 60
    public var vehicle: String
    public var artwork: VehicleArtwork
    public var features: Set<Feature>?
    public var battery: Double?
    public var range: Double?
    public var climate: Bool?
    public var target: Double?
    public var charging: Bool?
    public var power: Double?
    public var fullMinutes: Int?
    public var updated: Date
    public var connection: Connection

    public init(snapshot: VehicleSnapshot, connection: Connection) {
        vehicle = snapshot.vehicle.name
        artwork = snapshot.vehicle.artwork
        battery = snapshot.battery
        range = snapshot.range
        climate = snapshot.climate
        target = snapshot.target
        charging = snapshot.charging
        power = snapshot.charging == true ? snapshot.power : nil
        fullMinutes = snapshot.charging == true ? snapshot.fullMinutes : nil
        updated = snapshot.updated
        self.connection = connection
    }

    public func supports(_ feature: Feature) -> Bool { features?.contains(feature) ?? (connection == .demo) }
    public var expires: Date { chargingExpiry ?? updated.addingTimeInterval(Self.refreshInterval) }
    public var stale: Bool { .now >= expires }

    public var chargingExpiry: Date? {
        guard charging == true else { return nil }
        let estimate = fullMinutes.flatMap { $0 > 0 ? Double($0) * 60 : nil }
        return updated.addingTimeInterval(min(Self.refreshInterval, estimate ?? Self.refreshInterval))
    }

    public func chargingDetails(at date: Date) -> String? {
        guard let expiry = chargingExpiry, date < expiry else { return nil }
        let elapsed = Int(max(0, date.timeIntervalSince(updated)) / 60)
        return VehicleFormat.chargingDetails(power: power, minutes: fullMinutes.map { max(0, $0 - elapsed) })
    }

    public static let demo = WidgetData(snapshot: DemoProvider.sample, connection: .demo)
}

public enum HomeWidget: String, CaseIterable, Codable, Sendable {
    case climate, energy, location, shortcuts, schedule

    public var title: String {
        switch self {
        case .climate: "Climate"
        case .location: "Location"
        case .shortcuts: "Siri Shortcuts"
        case .energy: "Energy"
        case .schedule: "Charge schedule"
        }
    }
}

public struct Preference: Codable, Equatable, Sendable {
    public var layout = HomeLayout.car
    public var climate = ClimateDraft.initial
    public var hiddenWidgets: Set<HomeWidget> = []
    private var orderedWidgets: [HomeWidget] = []
    public var liveActivities = true
    public var pressureUnit = TyrePressureUnit.bar
    public var distance = DistanceUnit.local
    private var confirmations: [String: Bool] = [:]

    public init() {}

    public var widgetOrder: [HomeWidget] {
        var seen = Set<HomeWidget>()
        return (orderedWidgets + HomeWidget.allCases).filter { seen.insert($0).inserted }
    }

    public mutating func swapWidgets(_ first: HomeWidget, _ second: HomeWidget) {
        var order = widgetOrder
        guard first != second, let a = order.firstIndex(of: first), let b = order.firstIndex(of: second) else { return }
        order.swapAt(a, b)
        orderedWidgets = order
    }

    public func needsConfirmation(_ command: Command) -> Bool {
        confirmations[command.id] ?? command.sensitive
    }

    public mutating func setConfirmation(_ enabled: Bool, for command: Command) {
        confirmations[command.id] = enabled
    }
    public mutating func resetConfirmations() { confirmations = [:] }
}

public actor CommandGate {
    private var pending: [String:Command] = [:]
    public init() {}
    public func acquire(_ vehicle: String, _ command: Command) -> Bool {
        if pending[vehicle] != nil { return false }; pending[vehicle] = command; return true
    }
    public func release(_ vehicle: String) { pending[vehicle] = nil }
}

public enum VehicleFormat {
    public static func power(_ kilowatts: Double) -> String {
        kilowatts.formatted(.number.precision(.fractionLength(0...1))) + " kW"
    }

    public static func chargingDetails(power: Double?, minutes: Int?) -> String? {
        let parts = [power.map(Self.power), minutes.map { "\(time($0)) left" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public static func integer(_ value: Double?) -> String { value.map { String(Int($0.rounded())) } ?? "—" }
    public static func range(_ kilometres: Double?, unit: DistanceUnit = SnapshotStore.distance) -> String {
        kilometres.map { "\(Int(unit.value(kilometres: $0).rounded()).formatted()) \(unit.symbol)" } ?? "Unavailable"
    }
    public static func percent(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))%" } ?? "—" }
    public static func status(_ value: Bool?, yes: String, no: String) -> String { value.map { $0 ? yes : no } ?? "Unknown" }
    public static func time(_ minutes: Int?) -> String { guard let minutes else { return "Unavailable" }; return minutes >= 60 ? "\(minutes/60)h \(minutes%60)m" : "\(minutes) min" }
}

@MainActor public enum ShortcutRoute: Sendable {
    case climate, lock, unlock

    // App intents open the app. Never persist a door request across launches.
    private static var pending: (route: Self, requested: Date)?
    public static let notification = Notification.Name("ShortcutRoute")

    public static func request(_ route: Self) {
        pending = (route, .now)
        NotificationCenter.default.post(name: notification, object: nil)
    }

    public static func consume(now: Date = .now) -> Self? {
        defer { pending = nil }
        guard let pending, (0...60).contains(now.timeIntervalSince(pending.requested)) else { return nil }
        return pending.route
    }

    public var doorCommand: Command? {
        switch self {
        case .climate: nil
        case .lock: .lock
        case .unlock: .unlock
        }
    }
}

/// The last lock reading, for the lock shortcut. It reveals whether the car is open, so it's kept in this
/// device's Keychain rather than in the app's preferences, and never leaves the device.
public enum PrivateReadingStore {
    private static let legacyKey = "private.lock"
    public struct Reading: Codable, Sendable { public var locked: Bool?; public var date: Date; public var demo: Bool }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "Carglance.privateReading",
         kSecAttrAccount as String: "lock"]
    }

    public static func write(_ snapshot: VehicleSnapshot, demo: Bool) {
        UserDefaults.standard.removeObject(forKey: legacyKey)
        guard let data = try? JSONEncoder().encode(Reading(locked: snapshot.locked, date: snapshot.updated, demo: demo)) else { return }
        let values: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        if SecItemUpdate(query as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(values) { _, new in new } as CFDictionary, nil)
        }
    }

    public static func read() -> Reading? {
        // Readings saved by earlier builds in plain preferences are dropped, not moved.
        UserDefaults.standard.removeObject(forKey: legacyKey)
        var lookup = query
        lookup[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Reading.self, from: data)
    }

    public static func clear() {
        UserDefaults.standard.removeObject(forKey: legacyKey)
        SecItemDelete(query as CFDictionary)
    }
}
