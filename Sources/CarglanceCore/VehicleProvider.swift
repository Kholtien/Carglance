import Foundation

/// Connects the app to a car. See docs/PROVIDERS.md.
///
/// The app calls these methods and handles everything else: confirmation, PIN storage, Face ID, freshness,
/// caching, widgets and Live Activities. A provider only translates between a service and these types.
public protocol VehicleProvider: Sendable {
    /// Stable and unique to the account. Scopes saved PINs, positions and the offline dashboard.
    var id: String { get }
    var connection: Connection { get }
    /// True when the service checks a control PIN before each command.
    var requiresPIN: Bool { get }

    func vehicles() async throws -> [Vehicle]
    /// What this account may do with this car. Leave out a feature, or mark it unsupported, to hide its controls.
    func access(to vehicle: Vehicle) async throws -> [Feature: Capability]
    /// A current reading. Throw instead of returning an old reading with a new date.
    func reading(of vehicle: Vehicle) async throws -> VehicleSnapshot
    func location(of vehicle: Vehicle) async throws -> Coordinates
    func schedule(of vehicle: Vehicle) async throws -> ChargingWindow

    func verify(pin: String, for vehicle: Vehicle) async throws
    /// Sends a command once. Never retry here: the car may already have acted on it.
    /// `reading` is current for features that need one, and otherwise the latest available.
    func send(_ command: Command, to vehicle: Vehicle, pin: String?, reading: VehicleSnapshot?) async throws -> CommandReceipt
    /// Checks on an accepted command. Must not send it again.
    func status(of receipt: String, command: Command, vehicle: Vehicle) async throws -> CommandState
}

extension VehicleProvider {
    public var connection: Connection { .live }
    public var requiresPIN: Bool { false }
    public func location(of vehicle: Vehicle) async throws -> Coordinates { throw VehicleError.unsupported }
    public func schedule(of vehicle: Vehicle) async throws -> ChargingWindow { throw VehicleError.unsupported }
    public func verify(pin: String, for vehicle: Vehicle) async throws {}
    public func status(of receipt: String, command: Command, vehicle: Vehicle) async throws -> CommandState { .unconfirmed }
}

public struct CommandReceipt: Equatable, Sendable {
    public var state: CommandState
    /// Lets the app ask about an accepted command later.
    public var reference: String?
    public init(_ state: CommandState, reference: String? = nil) {
        self.state = state
        self.reference = reference
    }
}

public enum VehicleError: Error, LocalizedError, Equatable, Sendable {
    /// Temporary. The app keeps the last reading and the access it already verified.
    case offline, busy
    /// The saved connection no longer works, so the app asks the user to connect again.
    case signedOut
    /// The account can no longer see this car. The app removes everything it saved about it.
    case denied
    case unsupported
    case wrongPIN
    case invalid(String)

    public var errorDescription: String? {
        switch self {
        case .offline: "The service is unreachable. Your last reading is kept."
        case .busy: "The service is busy. Try again later. No command was repeated."
        case .signedOut: "Connect again to continue."
        case .denied: "This account can’t access the vehicle."
        case .unsupported: "This vehicle doesn’t support that feature."
        case .wrongPIN: "The control PIN was refused. Check for attempt limits before trying again."
        case .invalid(let message): message
        }
    }
}

/// Describes a provider so the app can offer it and build its connection form.
public struct ProviderKind: Identifiable, Sendable {
    public struct Field: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let secure: Bool
        public init(id: String, title: String, secure: Bool = false) {
            self.id = id
            self.title = title
            self.secure = secure
        }
    }

    public let id: String
    public let name: String
    /// One sentence shown under the form, such as where to find an access token.
    public let help: String
    public let fields: [Field]
    /// Checks the entered values and returns a working provider. The app saves the values in the Keychain.
    public let connect: @Sendable (_ values: [String: String]) async throws -> any VehicleProvider
    /// Rebuilds the provider from saved values at launch, without a network request.
    public let restore: @Sendable (_ values: [String: String]) throws -> any VehicleProvider

    public init(id: String, name: String, help: String, fields: [Field],
                connect: @escaping @Sendable ([String: String]) async throws -> any VehicleProvider,
                restore: @escaping @Sendable ([String: String]) throws -> any VehicleProvider) {
        self.id = id
        self.name = name
        self.help = help
        self.fields = fields
        self.connect = connect
        self.restore = restore
    }
}

public enum Providers {
    /// Add a provider here to offer it on the Connect screen.
    /// The read-only BYD connection comes first, so it can be tried before commands are possible.
    public static let available: [ProviderKind] = [
        .byd(region: .australia, controls: false),
        .byd(region: .australia, controls: true),
    ]
}

/// Saved connection values.
public struct SavedConnection: Codable, Sendable {
    public let kind: String
    public let values: [String: String]
    public init(kind: String, values: [String: String]) {
        self.kind = kind
        self.values = values
    }
}
