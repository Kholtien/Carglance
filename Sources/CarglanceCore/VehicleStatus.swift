import Foundation

public enum TyrePressureUnit: String, CaseIterable, Codable, Sendable {
    case bar, psi, kPa

    private var unit: UnitPressure {
        switch self {
        case .bar: .bars
        case .psi: .poundsForcePerSquareInch
        case .kPa: .kilopascals
        }
    }

    /// Converts a reading in this unit to bar, which `VehicleSnapshot.tyres` uses.
    public func bars(from value: Double) -> Double {
        Measurement(value: value, unit: unit).converted(to: .bars).value
    }

    public func formattedValue(bars: Double) -> String {
        let value = Measurement(value: bars, unit: UnitPressure.bars).converted(to: unit).value
        let digits = switch self {
        case .bar: 1...2
        case .psi: 1...1
        case .kPa: 0...0
        }
        return value.formatted(.number.precision(.fractionLength(digits)))
    }
}

// The raw values index VehicleSnapshot.tyres, whichever side the steering wheel is on.
public enum TyrePosition: Int, CaseIterable, Codable, Sendable {
    case frontLeft, frontRight, rearLeft, rearRight

    public var title: String {
        switch self {
        case .frontLeft: "Front left"
        case .frontRight: "Front right"
        case .rearLeft: "Rear left"
        case .rearRight: "Rear right"
        }
    }
}

public enum VehicleIndicator: String, Codable, CaseIterable, Sendable {
    case rapidLeak, tyreMonitor, brakes, abs, airbags, steering, powerSteering, stability
    case power, charging, service, oilPressure, coolant

    public var title: String {
        switch self {
        case .rapidLeak: "Rapid tyre leak"
        case .tyreMonitor: "Tyre pressure monitor"
        case .brakes: "Braking system"
        case .abs: "ABS"
        case .airbags: "Airbags"
        case .steering: "Steering"
        case .powerSteering: "Power steering"
        case .stability: "Stability control"
        case .power: "Power system"
        case .charging: "Charging system"
        case .service: "Service vehicle soon"
        case .oilPressure: "Engine oil pressure"
        case .coolant: "Engine coolant temperature"
        }
    }
}

extension VehicleSnapshot {
    public func pressure(at position: TyrePosition) -> Double? {
        tyres.indices.contains(position.rawValue) ? tyres[position.rawValue] : nil
    }
}
