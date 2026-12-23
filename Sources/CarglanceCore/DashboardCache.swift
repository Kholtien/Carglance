import CryptoKit
import Foundation

/// Identifies a car within one connection without revealing either. Keys saved PINs, the dashboard and the last position.
public struct VehicleScope: Codable, Hashable, Sendable {
    public let value: String

    public init(provider: String, vehicle: Vehicle) {
        // Length prefixes keep ("a", "bc") and ("ab", "c") apart.
        let fields = [provider, vehicle.id].map { "\($0.utf8.count):\($0)" }.joined()
        value = Data(SHA256.hash(data: Data(fields.utf8))).base64EncodedString()
    }
}

/// The last dashboard, shown at launch until a new reading arrives. It can't authorize a command.
public struct DashboardCache {
    public struct Entry: Codable {
        public let scope: VehicleScope
        public let reading: VehicleSnapshot
        public let features: Set<Feature>
    }

    private let file: URL

    public init(file: URL = URL.cachesDirectory.appending(path: "Dashboard.json")) {
        self.file = file
    }

    public func save(_ reading: VehicleSnapshot, features: Set<Feature>, scope: VehicleScope) throws {
        var display = reading
        display.vehicle.id = ""
        display.vehicle.picture = nil
        display.locked = nil
        try JSONEncoder().encode(Entry(scope: scope, reading: display, features: features))
            .write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    public func load() throws -> Entry? {
        do {
            let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file))
            return entry.reading.updated <= .now ? entry : nil
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    public func clear() throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { return }
    }
}

public struct VehiclePosition: Codable, Equatable, Sendable {
    public let point: Coordinates
    public let received: Date

    public init(point: Coordinates, received: Date = .now) {
        self.point = point
        self.received = received
    }
}

/// Positions never go into the dashboard cache or the App Group. Only this app, on an unlocked iPhone,
/// can read the most recent one.
public struct LastPositionStore {
    private struct Entry: Codable {
        let scope: VehicleScope
        let position: VehiclePosition
    }

    private let file: URL

    public init(file: URL = URL.cachesDirectory.appending(path: "LastPosition.json")) {
        self.file = file
    }

    public func save(_ position: VehiclePosition, scope: VehicleScope) throws {
        guard position.point.isValid, position.received <= .now else { throw VehicleError.invalid("The position isn’t valid.") }
        try JSONEncoder().encode(Entry(scope: scope, position: position)).write(to: file, options: [.atomic, .completeFileProtection])
    }

    public func load(scope: VehicleScope) throws -> VehiclePosition? {
        do {
            let entry = try JSONDecoder().decode(Entry.self, from: Data(contentsOf: file))
            guard entry.scope == scope, entry.position.point.isValid, entry.position.received <= .now else { return nil }
            return entry.position
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    public func clear() throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { return }
    }
}
