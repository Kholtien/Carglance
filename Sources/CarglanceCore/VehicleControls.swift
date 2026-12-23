import Foundation

public enum SeatPosition: String, Sendable, CaseIterable {
    case driver, passenger, rearLeft, rearRight

    public var title: String {
        switch self {
        case .driver: "Driver"
        case .passenger: "Passenger"
        case .rearLeft: "Rear left"
        case .rearRight: "Rear right"
        }
    }
}

public enum SeatFunction: String, Sendable, CaseIterable {
    case heating, cooling
}

public enum SeatLevel: Int, Codable, Sendable {
    case off, low, high

    public var title: String {
        switch self { case .off: "Off"; case .low: "Low"; case .high: "High" }
    }
}

public struct SeatClimate: Codable, Equatable, Sendable {
    public var heating: SeatLevel?
    public var cooling: SeatLevel?

    public subscript(_ function: SeatFunction) -> SeatLevel? {
        switch function { case .heating: heating; case .cooling: cooling }
    }

    public mutating func set(_ function: SeatFunction, on: Bool) {
        switch function {
        case .heating:
            heating = on ? .high : .off
            if on, cooling != nil { cooling = .off }
        case .cooling:
            cooling = on ? .high : .off
            if on, heating != nil { heating = .off }
        }
    }
}

public struct CabinSeats: Codable, Equatable, Sendable {
    public var driver = SeatClimate()
    public var passenger = SeatClimate()
    public var rearLeft = SeatClimate()
    public var rearRight = SeatClimate()

    public init() {}

    public subscript(_ seat: SeatPosition) -> SeatClimate {
        get {
            switch seat {
            case .driver: driver
            case .passenger: passenger
            case .rearLeft: rearLeft
            case .rearRight: rearRight
            }
        }
        set {
            switch seat {
            case .driver: driver = newValue
            case .passenger: passenger = newValue
            case .rearLeft: rearLeft = newValue
            case .rearRight: rearRight = newValue
            }
        }
    }

    public func supports(_ function: SeatFunction, at seat: SeatPosition) -> Bool {
        self[seat][function] != nil
    }
}

public enum ReportedState: Equatable, Sendable {
    case hidden, missing, current(Bool), lastKnown(Bool, Date)

    public var currentValue: Bool? {
        if case .current(let value) = self { return value }
        return nil
    }
}

// Keep prior observations out of the snapshot used to select and authorize commands.
public struct ControlReadings: Sendable {
    private var vehicle: Vehicle?
    private var lock: (Bool, Date)?
    private var climate: (Bool, Date)?

    public init() {}

    public mutating func remember(_ snapshot: VehicleSnapshot) {
        if vehicle != snapshot.vehicle {
            self = ControlReadings()
            vehicle = snapshot.vehicle
        }
        if let value = snapshot.locked { lock = (value, snapshot.updated) }
        if let value = snapshot.climate { climate = (value, snapshot.updated) }
    }

    public func state(for control: VehicleControl, in snapshot: VehicleSnapshot?,
                      canViewLocks: Bool, demo: Bool, cached: Bool = false) -> ReportedState {
        if control == .locks && !canViewLocks { return .hidden }
        guard let snapshot else { return .missing }
        if let value = control.state(in: snapshot) {
            if cached || (!demo && snapshot.stale) { return .lastKnown(value, snapshot.updated) }
            return .current(value)
        }
        guard snapshot.vehicle == vehicle else { return .missing }
        switch control {
        case .locks: if let lock { return .lastKnown(lock.0, lock.1) }
        case .climate: if let climate { return .lastKnown(climate.0, climate.1) }
        default: break
        }
        return .missing
    }
}

public enum VehicleControl: Hashable, Sendable {
    case locks, windows, boot, charging, climate
    case seat(SeatPosition, SeatFunction)

    public func actions(in snapshot: VehicleSnapshot?, draft: ClimateDraft, supported: Set<Feature>) -> [Command] {
        actions(state: state(in: snapshot), draft: draft, supported: supported)
    }

    public func actions(state: Bool?, draft: ClimateDraft, supported: Set<Feature>) -> [Command] {
        let directions = state.map { [!$0] } ?? [true, false]
        return directions.map { command(turnOn: $0, draft: draft) }.filter { supported.contains($0.feature) }
    }

    public func state(in snapshot: VehicleSnapshot?) -> Bool? {
        switch self {
        case .locks: snapshot?.locked
        case .windows: snapshot?.windows
        case .boot: snapshot?.bootOpen
        case .charging: snapshot?.charging
        case .climate: snapshot?.climate
        case .seat(let seat, let function): snapshot?.seats?[seat][function].map { $0 != .off }
        }
    }

    public func command(turnOn: Bool, draft: ClimateDraft) -> Command {
        switch self {
        case .locks: turnOn ? .lock : .unlock
        case .windows: turnOn ? .openWindows : .closeWindows
        case .boot: turnOn ? .openBoot : .closeBoot
        case .charging: turnOn ? .startCharge : .stopCharge
        case .climate: turnOn ? .climate(draft) : .stopClimate
        case .seat(let seat, let function): .seat(seat, function, turnOn)
        }
    }
}

/// Where a control is heading after a command. It guides the display only and never counts as a reading.
public struct ControlTarget: Equatable, Sendable {
    public let control: VehicleControl
    public let on: Bool
    public var confirmed = false

    public init?(_ command: Command) {
        switch command {
        case .lock, .unlock: (control, on) = (.locks, command == .lock)
        case .openWindows, .closeWindows: (control, on) = (.windows, command == .openWindows)
        case .openBoot, .closeBoot: (control, on) = (.boot, command == .openBoot)
        case .startCharge, .stopCharge: (control, on) = (.charging, command == .startCharge)
        case .climate, .stopClimate: (control, on) = (.climate, command != .stopClimate)
        case let .seat(seat, function, active): (control, on) = (.seat(seat, function), active)
        case .flash, .find, .saveSchedule: return nil
        }
    }

    public var progress: String {
        switch control {
        case .locks: on ? "Locking…" : "Unlocking…"
        case .windows, .boot: on ? "Opening…" : "Closing…"
        case .charging, .climate: on ? "Starting…" : "Stopping…"
        case .seat: on ? "Turning on…" : "Turning off…"
        }
    }
}
