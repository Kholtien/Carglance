import Foundation

/// A simulated car. It uses the same interface as a real connection, so it's also the reference provider.
public actor DemoProvider: VehicleProvider {
    public nonisolated let id = "demo"
    public nonisolated let connection = Connection.demo
    private var car = DemoProvider.sample
    private var window = ChargingWindow()

    public init() {}

    public func vehicles() -> [Vehicle] { [car.vehicle] }

    public func access(to vehicle: Vehicle) throws -> [Feature: Capability] {
        guard vehicle.id == car.vehicle.id else { throw VehicleError.denied }
        return Dictionary(uniqueKeysWithValues: Feature.allCases.map { ($0, Capability(.verified, reason: "Simulated in demo mode.")) })
    }

    public func reading(of vehicle: Vehicle) throws -> VehicleSnapshot {
        guard vehicle.id == car.vehicle.id else { throw VehicleError.denied }
        car.updated = .now
        return car
    }

    public func location(of vehicle: Vehicle) -> Coordinates { Coordinates(51.5033, -0.1196) }

    public func schedule(of vehicle: Vehicle) -> ChargingWindow { window }

    public func send(_ command: Command, to vehicle: Vehicle, pin: String?, reading: VehicleSnapshot?) throws -> CommandReceipt {
        guard vehicle.id == car.vehicle.id else { throw VehicleError.denied }
        switch command {
        case .lock, .unlock: car.locked = command == .lock
        case .climate(let draft):
            guard car.temperatures?.contains(draft.temperature) == true else {
                return CommandReceipt(.rejected("That temperature is outside the car’s range."))
            }
            car.climate = true
            car.target = Double(draft.temperature)
        case .stopClimate: car.climate = false
        case .openWindows, .closeWindows: car.windows = command == .openWindows
        case .openBoot, .closeBoot:
            car.bootOpen = command == .openBoot
            car.doors = car.bootOpen
        case .startCharge:
            car.charging = true
            car.power = 7
            car.fullMinutes = 26
        case .stopCharge:
            car.charging = false
            car.power = nil
            car.fullMinutes = nil
        case .saveSchedule(let changed):
            if let error = changed.validationError { return CommandReceipt(.rejected(error)) }
            window = changed
            car.chargeSchedule = changed.enabled ? .scheduled(hour: changed.start / 60, minute: changed.start % 60) : .disabled
        case let .seat(seat, function, on): car.seats?[seat].set(function, on: on)
        case .flash, .find: break
        }
        return CommandReceipt(.confirmed, reference: UUID().uuidString)
    }

    /// Also used for widget previews.
    public static let sample: VehicleSnapshot = {
        var car = VehicleSnapshot(vehicle: .demo, battery: 72, range: 365, locked: true, doors: false, windows: false, cabin: 30,
                                  target: 21, climate: false, charging: false, mileage: 18420, tyres: [2.5, 2.48, 2.6, 2.58])
        car.temperatures = ClimateDraft.temperatures
        car.vehiclePower = .off
        car.bootOpen = false
        car.sunroofOpen = false
        car.parkingBrake = true
        car.warningLights = [.tyreMonitor: false, .brakes: false, .abs: false, .power: false, .charging: false, .service: false]
        var seats = CabinSeats()
        for seat in SeatPosition.allCases { seats[seat] = SeatClimate(heating: .off, cooling: .off) }
        car.seats = seats
        car.consumptionPer100Km = 17.6
        car.chargeSchedule = .disabled
        return car
    }()
}
