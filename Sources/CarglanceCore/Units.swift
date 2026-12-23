import Foundation

public enum DistanceUnit: String, CaseIterable, Codable, Sendable {
    case kilometres, miles

    static let kilometresPerMile = 1.609344
    static var local: DistanceUnit { Locale.current.measurementSystem == .metric ? .kilometres : .miles }
    public var symbol: String { self == .miles ? "mi" : "km" }
    public var title: String { self == .miles ? "Miles" : "Kilometres" }

    public func value(kilometres: Double) -> Double {
        self == .miles ? kilometres / Self.kilometresPerMile : kilometres
    }

    public var consumptionSymbol: String { self == .miles ? "mi/kWh" : "kWh/100 km" }
    public func consumption(per100Km: Double) -> Double {
        self == .miles && per100Km > 0 ? 100 / per100Km / Self.kilometresPerMile : per100Km
    }
}
