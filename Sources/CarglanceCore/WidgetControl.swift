import Foundation
import AppIntents

public enum WidgetControl: String, AppEnum, Identifiable {
    case climate, lock, flash, find, closeWindows, charging

    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Vehicle control"
    public static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .climate: "Climate", .lock: "Lock", .flash: "Flash", .find: "Find car",
        .closeWindows: "Close windows", .charging: "Charging"
    ]

    public var id: String { rawValue }
    public var feature: Feature {
        switch self {
        case .climate: .climate
        case .lock: .lock
        case .flash: .flash
        case .find: .find
        case .closeWindows: .windows
        case .charging: .charging
        }
    }
    public var title: String {
        switch self {
        case .climate: "Climate"
        case .lock: "Lock"
        case .flash: "Flash"
        case .find: "Find car"
        case .closeWindows: "Windows"
        case .charging: "Charging"
        }
    }

    public var icon: String {
        switch self {
        case .climate: "fan.fill"
        case .lock: "lock.fill"
        case .flash: "headlight.high.beam.fill"
        case .find: "light.beacon.max"
        case .closeWindows: "car.window.left"
        case .charging: "bolt.fill"
        }
    }

    public var url: URL { URL(string: "carglance://review")!.appending(path: rawValue) }

    public init?(url: URL) {
        guard url.scheme == "carglance", url.host == "review",
              let control = Self(rawValue: url.lastPathComponent), url == control.url else { return nil }
        self = control
    }

    public func actions(for snapshot: VehicleSnapshot?, draft: ClimateDraft) -> [Command] {
        switch self {
        case .climate:
            return snapshot?.climate.map { [$0 ? .stopClimate : .climate(draft)] } ?? [.climate(draft), .stopClimate]
        case .charging:
            return snapshot?.charging.map { [$0 ? .stopCharge : .startCharge] } ?? [.startCharge, .stopCharge]
        case .lock: return [.lock]
        case .flash: return [.flash]
        case .find: return [.find]
        case .closeWindows: return [.closeWindows]
        }
    }
}
