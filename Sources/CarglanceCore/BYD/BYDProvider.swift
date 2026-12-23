import Foundation

/// A BYD car through BYD's overseas cloud, the same service the BYD app and Home Assistant's BYD Vehicle
/// integration use. It isn't a public API: BYD hasn't documented it, and it can change or stop working.
///
/// The email and password are the only things saved, by the app, in this device's Keychain. Session tokens
/// stay in memory. The control PIN is checked by BYD before each command; the app keeps it behind Face ID if
/// you choose to save it.
public struct BYDProvider: VehicleProvider {
    public let id: String
    public var requiresPIN: Bool { controls }
    /// False for the read-only connection: no command is offered or sent.
    let controls: Bool
    let client: BYDClient
    private let state = BYDProviderState()

    init(client: BYDClient, username: String, region: BYDRegion, controls: Bool) {
        self.client = client
        self.controls = controls
        // The account scopes saved PINs and dashboards. Hash the email so it isn't used as a key.
        id = "byd:\(region.id):" + BYDCrypto.md5Hex(username.lowercased())
    }

    public init(username: String, password: String, region: BYDRegion, controls: Bool) throws {
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty, !password.isEmpty else { throw VehicleError.invalid("Enter your BYD app email and password.") }
        let transport = BYDHTTPTransport(baseURL: region.baseURL, codec: try BangcleCodec.bundled())
        self.init(client: BYDClient(username: user, password: password, region: region, transport: transport),
                  username: user, region: region, controls: controls)
    }

    // MARK: Reading

    public func vehicles() async throws -> [Vehicle] {
        let region = await client.region
        let cars = try await mapped { try await client.vehicleList() }
        var result: [Vehicle] = []
        for car in cars {
            guard let vin = BYDValue.string(car["vin"]) else { continue }
            let model = BYDValue.string(car["modelName"]) ?? "BYD"
            let name = BYDValue.string(car["autoAlias"]) ?? model
            let picture = BYDValue.string(car["picMainUrl"]).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil }
            let vehicle = Vehicle(id: vin, name: name, model: model, artwork: .generic, picture: picture,
                                  steeringOnRight: region.steeringOnRight)
            await state.remember(vin: vin, car: car)
            result.append(vehicle)
        }
        return result
    }

    public func access(to vehicle: Vehicle) async throws -> [Feature: Capability] {
        guard let car = try await self.car(for: vehicle) else { throw VehicleError.denied }
        var access: [Feature: Capability] = [.location: Capability(.verified, reason: "Reported by BYD.")]
        guard controls else { return access }
        let functions: Set<String>
        do { functions = try await mapped { try await client.functions(of: vehicle.id) } }
        catch let error as VehicleError where error == .offline || error == .busy {
            for feature in [Feature.lock, .unlock, .climate, .flash, .find, .windows, .boot] {
                access[feature] = Capability(.unverified, reason: "BYD didn’t say whether this car accepts it.")
            }
            return access
        }
        func declared(_ numbers: String...) -> Bool { numbers.contains { functions.contains($0) } }
        let learned = car["vehicleFunLearnInfo"] as? [String: Any] ?? [:]
        let verified = Capability(.verified, reason: "Listed by BYD for this car.")
        if declared("1005") { access[.lock] = verified }
        if declared("1006") { access[.unlock] = verified }
        if declared("1001", "10300001", "1015") { access[.climate] = verified }
        if declared("1008") { access[.flash] = verified }
        if declared("1007") { access[.find] = verified }
        if declared("1026") {
            // Most cars can only close their windows remotely. Opening also needs this learnt flag (pyBYD #47).
            let opens = BYDValue.int(learned["openWindowLearnInfo"]) == 1
            access[.windows] = Capability(.verified, reason: verified.reason, blocked: opens ? [] : [Command.openWindows.id])
        }
        let trunkLearnt = BYDValue.int(learned["trunkLearnInfo"]) == 1 && declared("10020003")
        let opensBoot = declared("1020") || trunkLearnt, closesBoot = declared("1021") || trunkLearnt
        if opensBoot || closesBoot {
            var blocked: Set<String> = []
            if !opensBoot { blocked.insert(Command.openBoot.id) }
            if !closesBoot { blocked.insert(Command.closeBoot.id) }
            access[.boot] = Capability(.verified, reason: verified.reason, blocked: blocked)
        }
        return access
    }

    public func reading(of vehicle: Vehicle) async throws -> VehicleSnapshot {
        guard let car = try await self.car(for: vehicle) else { throw VehicleError.denied }
        let energy = BYDValue.string(car["energyType"]) ?? "0"
        async let climate = try? mapped { try await client.climate(vin: vehicle.id) }
        let payload = try await mapped { try await client.realtime(vin: vehicle.id, energyType: energy) }
        // Without the car's own timestamp a reading could be old, so it isn't shown as current.
        guard let snapshot = BYDReading.snapshot(payload, climate: await climate, vehicle: vehicle) else { throw VehicleError.offline }
        return snapshot
    }

    public func location(of vehicle: Vehicle) async throws -> Coordinates {
        guard try await self.car(for: vehicle) != nil else { throw VehicleError.denied }
        let payload = try await mapped { try await client.gps(vin: vehicle.id) }
        guard let point = BYDLocation.coordinates(payload) else { throw VehicleError.offline }
        return point
    }

    // MARK: Commands

    public func verify(pin: String, for vehicle: Vehicle) async throws {
        guard controls else { throw VehicleError.unsupported }
        guard pin.count == 6, pin.allSatisfy(\.isASCII), pin.allSatisfy(\.isNumber) else {
            throw VehicleError.invalid("Enter the 6-digit control PIN you set in the BYD app.")
        }
        let hash = BYDCrypto.md5Hex(pin)
        // BYD counts wrong PINs, so a PIN it already accepted in this session isn't checked again.
        if await state.verified(vehicle.id) == hash { return }
        try await mapped { try await client.verifyPIN(vin: vehicle.id, pinHash: hash) }
        await state.setVerified(vehicle.id, hash)
    }

    public func send(_ command: Command, to vehicle: Vehicle, pin: String?, reading: VehicleSnapshot?) async throws -> CommandReceipt {
        guard controls, let type = Self.commandType(command) else { throw VehicleError.unsupported }
        guard let pin else { throw VehicleError.invalid("Enter your BYD control PIN.") }
        guard try await self.car(for: vehicle) != nil else { throw VehicleError.denied }
        var parameters: String?
        if case .climate(let draft) = command {
            switch Self.climateParameters(draft, range: reading?.temperatures) {
            case .success(let text): parameters = text
            case .failure(let reason): return CommandReceipt(.rejected(reason.message))
            }
        }
        let hash = BYDCrypto.md5Hex(pin), sent = parameters
        let result: BYDPayload
        do { result = try await mapped { try await client.remoteControl(vin: vehicle.id, commandType: type, parameters: sent, pinHash: hash) } }
        catch VehicleError.wrongPIN {
            await state.setVerified(vehicle.id, nil)
            throw VehicleError.wrongPIN
        }
        let outcome = Self.outcome(result)
        if outcome != .accepted { return CommandReceipt(outcome, reference: BYDValue.string(result["requestSerial"])) }
        // Without a serial there's no way to ask how it went.
        guard let serial = BYDValue.string(result["requestSerial"]) else { return CommandReceipt(.unconfirmed) }
        return CommandReceipt(.accepted, reference: serial)
    }

    public func status(of receipt: String, command: Command, vehicle: Vehicle) async throws -> CommandState {
        guard let type = Self.commandType(command) else { return .unconfirmed }
        let result = try await mapped { try await client.remoteControlResult(vin: vehicle.id, commandType: type, serial: receipt) }
        return Self.outcome(result)
    }

    static func commandType(_ command: Command) -> String? {
        switch command {
        case .lock: "LOCKDOOR"
        case .unlock: "OPENDOOR"
        case .climate: "OPENAIR"
        case .stopClimate: "CLOSEAIR"
        case .flash: "FLASHLIGHTNOWHISTLE"
        case .find: "FINDCAR"
        case .closeWindows: "CLOSEWINDOW"
        case .openWindows: "OPENWINDOW"
        case .openBoot: "OPENTRUNK"
        case .closeBoot: "CLOSETRUNK"
        case .startCharge, .stopCharge, .seat, .saveSchedule: nil
        }
    }

    /// pyBYD's `_is_remote_control_ready` and `RemoteControlResult`: controlState 1 done, 2 refused, 0 pending;
    /// or res 1 pending, 2 or 4 done, anything else refused.
    static func outcome(_ result: BYDPayload) -> CommandState {
        if let state = BYDValue.int(result["controlState"]), state != 0 {
            return state == 1 ? .confirmed : .rejected(refusal(result))
        }
        if let res = BYDValue.int(result["res"]) {
            if res == 1 { return .accepted }
            return res == 2 || res == 4 ? .confirmed : .rejected(refusal(result))
        }
        return .accepted
    }

    private static func refusal(_ result: BYDPayload) -> String {
        let detail = BYDValue.string(result["message"]) ?? BYDValue.string(result["msg"])
        return detail.map { "The car refused the command: \($0)" } ?? "The car refused the command."
    }

    struct ClimateRefusal: Error, Equatable { let message: String }

    /// The `controlParamsMap` the BYD app sends to start the climate now in automatic mode.
    /// BYD takes the temperature as a step from 1 to 17 above the car's lowest setting (15 °C on most cars).
    static func climateParameters(_ draft: ClimateDraft, range: ClosedRange<Int>?) -> Result<String, ClimateRefusal> {
        let lowest = range.flatMap { $0.count > 1 && $0.count <= 17 ? $0.lowerBound : nil } ?? 15
        let step = draft.temperature - (lowest - 1)
        guard (1...17).contains(step) else { return .failure(ClimateRefusal(message: "That temperature is outside the car’s range.")) }
        let spans = [10: 1, 15: 2, 20: 3, 25: 4, 30: 5]
        guard let span = spans[draft.duration] else { return .failure(ClimateRefusal(message: "Choose 10, 15, 20, 25 or 30 minutes.")) }
        // Keys sorted, as pyBYD sends them.
        return .success("{\"airAccuracy\":1,\"airConditioningMode\":1,\"airSet\":null,\"copilotSettingTemp\":\(step),"
            + "\"cycleMode\":2,\"mainSettingTemp\":\(step),\"remoteMode\":4,\"timeSpan\":\(span)}")
    }

    // MARK: Helpers

    private func car(for vehicle: Vehicle) async throws -> BYDPayload? {
        if let car = await state.car(vehicle.id) { return car }
        _ = try await vehicles()
        return await state.car(vehicle.id)
    }

    /// Turns BYD's codes into the errors the app knows how to handle.
    private func mapped<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        do { return try await work() }
        catch let error as BYDAPIError { throw Self.translate(error) }
    }

    /// `.denied` makes the app delete everything about the car, so it's only used when the car leaves the account.
    static func translate(_ error: BYDAPIError) -> VehicleError {
        switch error.code {
        case "5005", "5006", "5011": .wrongPIN
        case "1008", "6024": .busy
        case "6002", "6051": .offline
        // 1001: not offered for this car, or a refused command. 8002: a shared account without that permission.
        case "1001", "8002": .unsupported
        default: .invalid("BYD refused the request (code \(error.code)).")
        }
    }
}

/// What the provider learns as it goes. Lives in memory only.
actor BYDProviderState {
    private var cars: [String: BYDPayload] = [:]
    private var pins: [String: String] = [:]

    func remember(vin: String, car: BYDPayload) { cars[vin] = car }
    func car(_ vin: String) -> BYDPayload? { cars[vin] }
    func verified(_ vin: String) -> String? { pins[vin] }
    func setVerified(_ vin: String, _ hash: String?) { pins[vin] = hash }
}

extension ProviderKind {
    /// Offered twice so the connection can be tried read-only before any command is possible.
    static func byd(region: BYDRegion, controls: Bool) -> ProviderKind {
        let fields = [ProviderKind.Field(id: "email", title: "BYD app email"),
                      ProviderKind.Field(id: "password", title: "BYD app password", secure: true)]
        let make: @Sendable ([String: String]) throws -> BYDProvider = { values in
            try BYDProvider(username: values["email"] ?? "", password: values["password"] ?? "", region: region, controls: controls)
        }
        return ProviderKind(
            id: "byd-\(region.id)" + (controls ? "" : "-readonly"),
            name: "BYD (\(region.name))" + (controls ? "" : " · read only"),
            help: "Signing in here can sign the BYD app out on your phone. A second BYD account that your car is shared with avoids that."
                + (controls ? " Commands need the control PIN you set in the BYD app." : " No command can be sent."),
            fields: fields,
            connect: { values in
                let provider = try make(values)
                do {
                    try await provider.client.signIn()
                    let cars = try await provider.vehicles()
                    guard !cars.isEmpty else { throw VehicleError.invalid("No car is linked to this BYD account.") }
                } catch VehicleError.signedOut {
                    throw VehicleError.invalid("BYD didn’t accept that email and password. Check them in the BYD app, since repeated attempts can lock the account.")
                }
                return provider
            },
            restore: { values in try make(values) }
        )
    }
}
