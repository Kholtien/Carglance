import Foundation

public enum HomeLayout: String, CaseIterable, Codable, Identifiable, Sendable {
    case car, range, controls
    public var id: String { rawValue }
    public var title: String {
        switch self { case .car: "Car first"; case .range: "Range first"; case .controls: "Controls first" }
    }
    public var icon: String {
        switch self { case .car: "car.fill"; case .range: "gauge.with.dots.needle.67percent"; case .controls: "square.grid.2x2.fill" }
    }
}

public enum Connection: String, Codable, Sendable { case demo, live }

/// How the app draws a car.
public enum VehicleArtwork: String, Codable, Sendable {
    /// The built-in saloon, with selectable colors and the camera animation.
    case saloon
    /// `Vehicle.picture` when the provider has one, otherwise a car symbol.
    case generic
}

public struct Vehicle: Codable, Identifiable, Equatable, Sendable {
    /// The provider's identifier. The app hashes it before saving anything and never shows it.
    public var id: String
    public var name: String
    public var model: String
    public var artwork: VehicleArtwork
    /// A front three-quarter view on a transparent background, with the car facing left.
    public var picture: URL?
    public var steeringOnRight: Bool

    public init(id: String, name: String, model: String, artwork: VehicleArtwork = .generic,
                picture: URL? = nil, steeringOnRight: Bool = false) {
        self.id = id
        self.name = name
        self.model = model
        self.artwork = artwork
        self.picture = picture
        self.steeringOnRight = steeringOnRight
    }

    public static let demo = Vehicle(id: "demo", name: "Demo car", model: "Electric saloon", artwork: .saloon)
}

public enum Feature: String, CaseIterable, Codable, Sendable {
    case lock, unlock, climate, flash, find, windows, boot, seats, charging, location

    /// Seat commands depend on the other seats' levels, and charging changes depend on the current session.
    /// The others name an explicit outcome, so they need verified access but not a fresh reading.
    public var needsReading: Bool { self == .seats || self == .charging }
}

public struct Capability: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case unverified, unsupported, verified }
    public var status: Status
    public var reason: String
    /// `Command.id`s this car doesn't accept, although it has the feature. Some cars can only close their windows.
    public var blocked: Set<String>

    public init(_ status: Status = .unverified, reason: String = "Not available for this vehicle.", blocked: Set<String> = []) {
        self.status = status
        self.reason = reason
        self.blocked = blocked
    }
}

public enum VehiclePower: String, Codable, Sendable {
    case off, starting, on
    public var title: String { rawValue.capitalized }
}

public enum ChargeSchedule: Codable, Equatable, Sendable {
    case disabled
    case scheduled(hour: Int, minute: Int)

    public var title: String {
        switch self {
        case .disabled: "Not scheduled"
        case let .scheduled(hour, minute): String(format: "%02d:%02d", hour, minute)
        }
    }
}

/// One reading of a car. Leave a value nil when the car doesn't report it. Never substitute zero or "locked".
public struct VehicleSnapshot: Codable, Equatable, Sendable {
    public var vehicle: Vehicle
    /// When the car took the reading, not when the app received it.
    public var updated: Date
    public var battery: Double?
    /// Kilometres. Includes fuel on a plug-in hybrid.
    public var range: Double?
    public var electricRange: Double?
    public var locked: Bool?
    public var doors: Bool?
    public var bootOpen: Bool?
    public var windows: Bool?
    public var sunroofOpen: Bool?
    public var seats: CabinSeats?
    /// Degrees Celsius.
    public var cabin: Double?
    public var target: Double?
    /// Whole degrees Celsius the climate control accepts.
    public var temperatures: ClosedRange<Int>?
    public var climate: Bool?
    public var charging: Bool?
    /// Charging power in kW.
    public var power: Double?
    public var fullMinutes: Int?
    public var chargeSchedule: ChargeSchedule?
    public var vehiclePower: VehiclePower?
    /// kWh per 100 km.
    public var consumptionPer100Km: Double?
    /// Kilometres.
    public var mileage: Double?
    /// Pressure in bar, in TyrePosition order.
    public var tyres: [Double?]
    public var tyreWarnings: Set<TyrePosition>?
    public var warningLights: [VehicleIndicator: Bool]?
    public var parkingBrake: Bool?
    public var fuelPercent: Double?
    public var fuelRange: Double?
    public var coolantTemperature: Double?

    public init(vehicle: Vehicle, updated: Date = .now, battery: Double? = nil, range: Double? = nil, locked: Bool? = nil,
                doors: Bool? = nil, windows: Bool? = nil, cabin: Double? = nil, target: Double? = nil, climate: Bool? = nil,
                charging: Bool? = nil, power: Double? = nil, fullMinutes: Int? = nil, mileage: Double? = nil, tyres: [Double?] = []) {
        self.vehicle = vehicle
        self.updated = updated
        self.battery = battery
        self.range = range
        self.locked = locked
        self.doors = doors
        self.windows = windows
        self.cabin = cabin
        self.target = target
        self.climate = climate
        self.charging = charging
        self.power = power
        self.fullMinutes = fullMinutes
        self.mileage = mileage
        self.tyres = tyres
    }

    public var staleAt: Date { updated.addingTimeInterval(120) }
    public var stale: Bool { Date.now >= staleAt }
    public var isActivelyCharging: Bool { charging == true && !stale }
}

public struct ClimateDraft: Codable, Equatable, Sendable {
    public var temperature: Int
    public var duration: Int
    public var preset: Bool
    public static let initial = ClimateDraft()
    /// Used until the car reports its own range.
    public static let temperatures = 16...30
    public static let durations = [10, 15, 20, 25, 30]

    public init(temperature: Int = 21, duration: Int = 20, preset: Bool = false) {
        self.temperature = temperature
        self.duration = duration
        self.preset = preset
    }
}

public enum Command: Equatable, Sendable {
    case lock, unlock, climate(ClimateDraft), stopClimate, flash, find
    case openWindows, closeWindows, openBoot, closeBoot, startCharge, stopCharge
    case seat(SeatPosition, SeatFunction, Bool)
    case saveSchedule(ChargingWindow)

    public var feature: Feature {
        switch self {
        case .lock: .lock
        case .unlock: .unlock
        case .climate, .stopClimate: .climate
        case .flash: .flash
        case .find: .find
        case .openWindows, .closeWindows: .windows
        case .openBoot, .closeBoot: .boot
        case .startCharge, .stopCharge, .saveSchedule: .charging
        case .seat: .seats
        }
    }

    /// A stable name for saved preferences and `Capability.blocked`.
    public var id: String {
        switch self {
        case .lock: "lock"
        case .unlock: "unlock"
        case .climate: "climate.start"
        case .stopClimate: "climate.stop"
        case .flash: "flash"
        case .find: "find"
        case .openWindows: "windows.open"
        case .closeWindows: "windows.close"
        case .openBoot: "boot.open"
        case .closeBoot: "boot.close"
        case .startCharge: "charging.start"
        case .stopCharge: "charging.stop"
        case .saveSchedule: "charging.schedule"
        case .seat: "seats"
        }
    }

    public var title: String {
        switch self {
        case .lock: "Lock doors"
        case .unlock: "Unlock doors"
        case .climate: "Start climate"
        case .stopClimate: "Stop climate"
        case .flash: "Flash lights"
        case .find: "Find car"
        case .openWindows: "Open windows"
        case .closeWindows: "Close windows"
        case .openBoot: "Open boot"
        case .closeBoot: "Close boot"
        case .startCharge: "Start charging"
        case .stopCharge: "Stop charging"
        case .saveSchedule(let window): window.enabled ? "Save charging schedule" : "Disable charging schedule"
        case let .seat(seat, function, on): "Turn \(on ? "on" : "off") \(seat.title.lowercased()) seat \(function.rawValue)"
        }
    }

    /// These leave the car open, so the app asks before sending them unless the user turns that off.
    public var sensitive: Bool { self == .unlock || self == .openWindows || self == .openBoot }
}

public enum CommandState: Equatable, Sendable {
    case requested, accepted, confirmed, rejected(String), unconfirmed
    public var title: String {
        switch self {
        case .requested: "Requested"
        case .accepted: "Accepted · waiting for vehicle"
        case .confirmed: "Confirmed"
        case .rejected: "Rejected"
        case .unconfirmed: "Unknown"
        }
    }
}

public struct Coordinates: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public init(_ latitude: Double, _ longitude: Double) { self.latitude = latitude; self.longitude = longitude }
    var isValid: Bool {
        (-90...90).contains(latitude) && (-180...180).contains(longitude) && (latitude != 0 || longitude != 0)
    }
}
