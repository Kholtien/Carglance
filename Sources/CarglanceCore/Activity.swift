import Foundation
#if canImport(ActivityKit)
import ActivityKit

/// The charging Live Activity. Only the app can start or update it, because the widget extension can't see it.
public struct VehicleActivityAttributes: ActivityAttributes, Equatable {
    public struct ContentState: Codable, Hashable, Sendable {
        public var battery: Double?
        public var power: Double?
        public var minutes: Int?
        public var updated: Date
        public var paint: VehiclePaint

        public init(charging reading: WidgetData) {
            battery = reading.battery
            power = reading.power
            minutes = reading.fullMinutes
            updated = reading.updated
            paint = SnapshotStore.paint
        }

        public var finish: Date? {
            minutes.flatMap { $0 > 0 ? updated.addingTimeInterval(Double($0) * 60) : nil }
        }
    }

    public let vehicle: String
    public let artwork: VehicleArtwork
    public let connection: Connection

    public init(vehicle: Vehicle, connection: Connection) {
        self.vehicle = vehicle.name
        artwork = vehicle.artwork
        self.connection = connection
    }
}
#endif
