import Foundation

/// Where an account's cars are served from. BYD keeps a separate cloud per market.
public struct BYDRegion: Sendable, Hashable {
    public let id: String
    public let name: String
    public let baseURL: URL
    public let countryCode: String
    public let language: String
    /// The market drives on the left, so its cars have the wheel on the right.
    public let steeringOnRight: Bool

    public static let australia = BYDRegion(id: "au", name: "Australia", baseURL: URL(string: "https://dilinkappoversea-au.byd.auto")!,
                                            countryCode: "AU", language: "en", steeringOnRight: true)
    public static let newZealand = BYDRegion(id: "nz", name: "New Zealand", baseURL: URL(string: "https://dilinkappoversea-au.byd.auto")!,
                                             countryCode: "NZ", language: "en", steeringOnRight: true)
}

/// A refusal from BYD's cloud. `code` is BYD's own, kept as text.
struct BYDAPIError: Error, Equatable {
    let code: String
    let message: String
    let endpoint: String
}

/// Carries one outer request to BYD and brings back the decoded outer response.
protocol BYDTransport: Sendable {
    func send(_ endpoint: String, outer: String) async throws -> (body: String, serverDate: Date?)
}

/// HTTPS to BYD's regional server, inside the Bangcle envelope. Nothing is written to disk:
/// the session is ephemeral, so cookies and responses only live in memory.
struct BYDHTTPTransport: BYDTransport {
    let baseURL: URL
    let codec: BangcleCodec
    let session: URLSession

    init(baseURL: URL, codec: BangcleCodec) {
        self.baseURL = baseURL
        self.codec = codec
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.httpAdditionalHeaders = [
            "accept-encoding": "identity",
            "content-type": "application/json; charset=UTF-8",
            "user-agent": "okhttp/4.12.0",
        ]
        session = URLSession(configuration: configuration)
    }

    func send(_ endpoint: String, outer: String) async throws -> (body: String, serverDate: Date?) {
        guard baseURL.scheme == "https", let url = URL(string: baseURL.absoluteString + endpoint) else {
            throw VehicleError.invalid("The BYD server address isn’t valid.")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = Data(OrderedJSON([("request", codec.encode(outer))]).encoded().utf8)
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch { throw VehicleError.offline }
        guard let http = response as? HTTPURLResponse else { throw VehicleError.offline }
        guard http.statusCode == 200 else { throw http.statusCode >= 500 ? VehicleError.busy : VehicleError.offline }
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let wrapped = body["response"] as? String, !wrapped.isEmpty,
              var text = String(data: try codec.decode(wrapped), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) else {
            throw VehicleError.invalid("BYD sent a reply this app can’t read.")
        }
        if text.hasPrefix("F{") || text.hasPrefix("F[") { text.removeFirst() }
        let date = (http.value(forHTTPHeaderField: "Date")).flatMap(Self.httpDate)
        return (text, date)
    }

    private static func httpDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: text)
    }
}

/// BYD's overseas app protocol, ported from pyBYD (MIT, github.com/jkaberg/pyBYD) at commit f13972c.
///
/// The session tokens stay in this actor's memory and are never saved: after a relaunch the client signs in again
/// with the email and password the app keeps in the Keychain.
actor BYDClient {
    struct Session: Equatable {
        let userID: String
        let signKey: String
        let contentKey: String
        let started: Date
    }

    /// The Android device pyBYD presents itself as. BYD's cloud expects an app install to identify itself.
    struct Device: Sendable {
        var ostype = "and", imei = "BANGCLE01234", mac = "00:00:00:00:00:00", model = "POCO F1", sdk = "35", mod = "Xiaomi"
        var mobileBrand = "XIAOMI", mobileModel = "POCO F1", deviceType = "0", networkType = "wifi", osType = "15", osVersion = "35"
        var appVersion = "3.6.0", appInnerVersion = "363", softType = "0", tboxVersion = "3"
    }

    static let sessionExpired: Set<String> = ["1002", "1011", "3001", "3003", "1030"]
    static let serverTime: Set<String> = ["1003"]
    static let sessionLifetime: TimeInterval = 12 * 3600

    let username: String
    private let password: String
    let region: BYDRegion
    let device: Device
    let imeiMD5: String
    private let transport: any BYDTransport
    private let timeZone: String
    private let clock: @Sendable () -> Date
    private let random: @Sendable () -> String
    let pause: @Sendable (Double) async throws -> Void

    private(set) var session: Session?
    private var signingIn: Task<Void, Error>?
    private var clockOffset: TimeInterval = 0
    /// VIN → whether this account reaches the car as a guest ("Family and friends").
    private var guests: [String: Bool] = [:]
    /// (VIN, endpoint) pairs that the other userType didn't fix either, so they aren't asked twice.
    private var settled: Set<String> = []

    init(username: String, password: String, region: BYDRegion, transport: any BYDTransport, device: Device = Device(),
         timeZone: String = TimeZone.current.identifier,
         clock: @escaping @Sendable () -> Date = { Date() },
         random: @escaping @Sendable () -> String = { BYDCrypto.randomHex() },
         pause: @escaping @Sendable (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.username = username
        self.password = password
        self.region = region
        self.transport = transport
        self.device = device
        self.imeiMD5 = BYDCrypto.md5Hex(username)
        self.timeZone = timeZone
        self.clock = clock
        self.random = random
        self.pause = pause
    }

    private var timestamp: String { String(Int64(((clock().timeIntervalSince1970 + clockOffset) * 1000).rounded())) }
    private var localTimestamp: String { String(Int64((clock().timeIntervalSince1970 * 1000).rounded())) }

    func markGuest(_ vin: String, _ guest: Bool) { guests[vin] = guest }

    // MARK: Sign-in

    func signIn() async throws {
        session = nil
        _ = try await currentSession()
    }

    private func login(retryOnClock: Bool) async throws {
        let now = timestamp
        let inner = OrderedJSON([
            ("agreeStatus", "0"), ("agreementType", "[1,2]"),
            ("appInnerVersion", device.appInnerVersion), ("appVersion", device.appVersion),
            ("deviceName", device.mobileBrand + device.mobileModel), ("deviceType", device.deviceType),
            ("imeiMD5", imeiMD5), ("isAuto", "1"), ("mobileBrand", device.mobileBrand), ("mobileModel", device.mobileModel),
            ("networkType", device.networkType), ("osType", device.osType), ("osVersion", device.osVersion),
            ("random", random()), ("softType", device.softType), ("timeStamp", now), ("timeZone", timeZone),
        ])
        let loginKey = BYDCrypto.loginKey(password: password)
        let encrypted = try BYDCrypto.encryptHex(inner.encoded(), keyHex: loginKey)
        var signed = inner.dictionary
        for (key, value) in [("countryCode", region.countryCode), ("functionType", "pwdLogin"), ("identifier", username),
                             ("identifierType", "0"), ("language", region.language), ("reqTimestamp", now)] {
            signed[key] = value
        }
        var outer = OrderedJSON([
            ("countryCode", region.countryCode), ("encryData", encrypted), ("functionType", "pwdLogin"),
            ("identifier", username), ("identifierType", "0"), ("imeiMD5", imeiMD5), ("isAuto", "1"),
            ("language", region.language), ("reqTimestamp", now),
            ("sign", BYDCrypto.sha1Mixed(BYDCrypto.signString(signed, key: BYDCrypto.md5Hex(password)))),
            // The official app sends the password here too, inside the Bangcle envelope and TLS.
            ("signKey", password),
        ]).merging(deviceFields)
        outer["serviceTime"] = localTimestamp
        outer["checkcode"] = BYDCrypto.checkcode(json: outer.encoded(asciiOnly: false))

        let response = try await exchange("/app/account/login", outer: outer)
        let code = Self.code(response)
        if Self.serverTime.contains(code), retryOnClock { return try await login(retryOnClock: false) }
        guard code == "0" else {
            if code == "1008" { throw VehicleError.busy }
            throw VehicleError.signedOut
        }
        guard let data = response["respondData"] as? String, !data.isEmpty,
              let inner = try? JSONSerialization.jsonObject(with: Data(BYDCrypto.decryptHex(data, keyHex: loginKey).utf8)) as? [String: Any],
              let token = inner["token"] as? [String: Any],
              let user = token["userId"].map({ "\($0)" }), let sign = token["signToken"] as? String,
              let encryption = token["encryToken"] as? String, !user.isEmpty, !sign.isEmpty, !encryption.isEmpty else {
            throw VehicleError.invalid("BYD accepted the sign-in but sent no session.")
        }
        session = Session(userID: user, signKey: BYDCrypto.md5Hex(sign), contentKey: BYDCrypto.md5Hex(encryption), started: clock())
    }

    private var deviceFields: OrderedJSON {
        OrderedJSON([("ostype", device.ostype), ("imei", device.imei), ("mac", device.mac),
                     ("model", device.model), ("sdk", device.sdk), ("mod", device.mod)])
    }

    private func currentSession() async throws -> Session {
        if let session, clock().timeIntervalSince(session.started) < Self.sessionLifetime { return session }
        // Requests that start together share one sign-in: each sign-in can sign other devices out.
        if let signingIn { try await signingIn.value } else {
            let task = Task { try await self.login(retryOnClock: true) }
            signingIn = task
            defer { signingIn = nil }
            try await task.value
        }
        guard let session else { throw VehicleError.signedOut }
        return session
    }

    // MARK: Requests

    /// The fields most requests start with.
    func base(vin: String? = nil, serial: String? = nil) -> OrderedJSON {
        var inner = OrderedJSON([("deviceType", device.deviceType), ("imeiMD5", imeiMD5), ("networkType", device.networkType),
                                 ("random", random()), ("timeStamp", timestamp), ("version", device.appInnerVersion)])
        if let vin { inner["vin"] = vin }
        if let serial { inner["requestSerial"] = serial }
        return inner
    }

    /// The signed outer envelope for a signed-in request. Internal so the tests can compare it with pyBYD's.
    func envelope(_ inner: OrderedJSON, session: Session, userType: String?) throws -> OrderedJSON {
        let now = timestamp
        var signed = inner.dictionary
        for (key, value) in [("countryCode", region.countryCode), ("identifier", session.userID), ("imeiMD5", imeiMD5),
                             ("language", region.language), ("reqTimestamp", now)] {
            signed[key] = value
        }
        if let userType { signed["userType"] = userType }
        var outer = OrderedJSON([
            ("countryCode", region.countryCode),
            ("encryData", try BYDCrypto.encryptHex(inner.encoded(), keyHex: session.contentKey)),
            ("identifier", session.userID), ("imeiMD5", imeiMD5), ("language", region.language), ("reqTimestamp", now),
            ("sign", BYDCrypto.sha1Mixed(BYDCrypto.signString(signed, key: session.signKey))),
        ]).merging(deviceFields)
        outer["serviceTime"] = localTimestamp
        if let userType { outer["userType"] = userType }
        outer["checkcode"] = BYDCrypto.checkcode(json: outer.encoded(asciiOnly: false))
        return outer
    }

    private func exchange(_ endpoint: String, outer: OrderedJSON) async throws -> [String: Any] {
        let (body, date) = try await transport.send(endpoint, outer: outer.encoded())
        if let date {
            let drift = date.timeIntervalSince(clock())
            clockOffset = abs(drift) > 30 ? drift : 0
        }
        guard let object = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else {
            throw VehicleError.invalid("BYD sent a reply this app can’t read.")
        }
        return object
    }

    private static func code(_ response: [String: Any]) -> String { response["code"].map { "\($0)" } ?? "" }

    /// Sends a signed-in request and returns its decrypted `respondData` (a dictionary, an array or `[:]`).
    ///
    /// Signs in again once when BYD says the session has ended, and corrects the clock once. Both are refusals
    /// that come before the request is acted on, so even a command can be sent again after them.
    func post(_ endpoint: String, _ inner: OrderedJSON, userType: String? = nil) async throws -> Any {
        var inner = inner
        for attempt in 0..<2 {
            let session = try await currentSession()
            let response = try await exchange(endpoint, outer: try envelope(inner, session: session, userType: userType))
            let code = Self.code(response)
            if code == "0" {
                guard let data = response["respondData"] as? String, !data.isEmpty else { return [String: Any]() }
                let text = try BYDCrypto.decryptHex(data, keyHex: session.contentKey)
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [String: Any]() }
                guard let decoded = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) else {
                    throw VehicleError.invalid("BYD sent data this app can’t read.")
                }
                return decoded
            }
            let retry = attempt == 0 && (Self.sessionExpired.contains(code) || Self.serverTime.contains(code))
            if Self.sessionExpired.contains(code) { self.session = nil }
            guard retry else {
                if Self.sessionExpired.contains(code) { throw VehicleError.signedOut }
                throw BYDAPIError(code: code, message: response["message"].map { "\($0)" } ?? "", endpoint: endpoint)
            }
            // A request's random and timestamp can be used once.
            inner["random"] = random()
            if inner["timeStamp"] != nil { inner["timeStamp"] = timestamp }
        }
        throw VehicleError.busy
    }

    /// A request about one car, sent with this account's role on it.
    ///
    /// Since November 2026 BYD refuses realtime, climate, GPS and commands to a guest that doesn't say it's one
    /// (code 1001), and refuses an owner that says it is (8003). When `correctRole` is set, the request goes once
    /// more the other way on that code, as pyBYD does. It's never set for a command.
    func postVehicle(_ endpoint: String, _ inner: OrderedJSON, vin: String, correctRole: Bool = true) async throws -> Any {
        let guest = guests[vin] ?? false
        do {
            return try await post(endpoint, inner, userType: guest ? "1" : "0")
        } catch let first as BYDAPIError {
            let wrongRole = guest ? "8003" : "1001"
            let key = vin + endpoint
            guard correctRole, first.code == wrongRole, !settled.contains(key) else { throw first }
            var again = inner
            again["random"] = random()
            again["timeStamp"] = timestamp
            do {
                let decoded = try await post(endpoint, again, userType: guest ? "0" : "1")
                guests[vin] = !guest
                return decoded
            } catch let second as BYDAPIError {
                if second.code == (guest ? "1001" : "8003") {
                    settled.insert(key)
                    throw first
                }
                guests[vin] = !guest
                throw second
            }
        }
    }

    // MARK: Endpoints

    func vehicleList() async throws -> [BYDPayload] {
        let list = try await post("/app/account/getAllListByUserId", base()) as? [[String: Any]] ?? []
        for car in list {
            if let vin = car["vin"] as? String, !vin.isEmpty {
                guests[vin] = (BYDValue.int(car["empowerType"]) ?? 0) < 0
            }
        }
        return list.map(BYDPayload.init)
    }

    /// The `functionNo` values the car declares, nested lists included.
    func functions(of vin: String) async throws -> Set<String> {
        var inner = base()
        inner["appConfigVersion"] = "2"
        inner["terminalType"] = "0"
        inner["vinList"] = "[" + OrderedJSON.quote(vin, asciiOnly: false) + "]"
        let payload = try await post("/vehicle/vehicleswitch/getLatestConfig", inner) as? [String: Any]
        var found: Set<String> = []
        func walk(_ nodes: Any?) {
            for node in nodes as? [[String: Any]] ?? [] {
                if let number = node["functionNo"].map({ "\($0)" }), !number.isEmpty { found.insert(number) }
                walk(node["cfFixedSecondLevelList"])
            }
        }
        walk((payload?[vin] as? [String: Any])?["cfFixedList"])
        return found
    }

    /// Asks the car for a fresh reading, then polls for it.
    /// Returns the latest payload, ready or not; the caller decides whether it can be used.
    func realtime(vin: String, energyType: String) async throws -> BYDPayload {
        func request(_ endpoint: String, serial: String?) async throws -> [String: Any] {
            var inner = base(vin: vin, serial: serial)
            inner["energyType"] = energyType
            inner["tboxVersion"] = device.tboxVersion
            return try await postVehicle(endpoint, inner, vin: vin) as? [String: Any] ?? [:]
        }
        return BYDPayload(try await triggerAndPoll(trigger: { try await request("/vehicleInfo/vehicle/vehicleRealTimeRequest", serial: nil) },
                                                   poll: { try await request("/vehicleInfo/vehicle/vehicleRealTimeResult", serial: $0) },
                                                   ready: BYDReading.isReady))
    }

    func gps(vin: String) async throws -> BYDPayload {
        func request(_ endpoint: String, serial: String?) async throws -> [String: Any] {
            try await postVehicle(endpoint, base(vin: vin, serial: serial), vin: vin) as? [String: Any] ?? [:]
        }
        return BYDPayload(try await triggerAndPoll(trigger: { try await request("/control/getGpsInfo", serial: nil) },
                                                   poll: { try await request("/control/getGpsInfoResult", serial: $0) },
                                                   ready: BYDLocation.isReady))
    }

    func climate(vin: String) async throws -> BYDPayload {
        let decoded = try await postVehicle("/control/getStatusNow", base(vin: vin), vin: vin) as? [String: Any] ?? [:]
        return BYDPayload(decoded["statusNow"] as? [String: Any] ?? decoded)
    }

    private func triggerAndPoll(trigger: () async throws -> [String: Any], poll: (String) async throws -> [String: Any],
                                ready: ([String: Any]) -> Bool) async throws -> [String: Any] {
        var latest = try await trigger()
        if ready(latest) { return latest }
        guard var serial = latest["requestSerial"] as? String, !serial.isEmpty else { return latest }
        var unreachable = 0
        for _ in 0..<10 {
            try await pause(1.5)
            do {
                let next = try await poll(serial)
                unreachable = 0
                if !next.isEmpty { latest = next }
                if let newer = next["requestSerial"] as? String, !newer.isEmpty { serial = newer }
                if ready(next) { break }
            } catch let error as BYDAPIError where error.code == "6002" || error.code == "6051" {
                unreachable += 1
                if unreachable >= 2 { break }
            }
        }
        return latest
    }

    /// Checks the control PIN. `pinHash` is the upper-case MD5 of the six digits.
    func verifyPIN(vin: String, pinHash: String) async throws {
        var inner = base(vin: vin)
        inner["commandPwd"] = pinHash
        inner["functionType"] = "remoteControl"
        _ = try await post("/vehicle/vehicleswitch/verifyControlPassword", inner)
    }

    /// Sends a command once. The role correction is off, so the command is never sent a second time.
    func remoteControl(vin: String, commandType: String, parameters: String?, pinHash: String) async throws -> BYDPayload {
        var inner = base(vin: vin)
        inner["commandPwd"] = pinHash
        inner["commandType"] = commandType
        if let parameters { inner["controlParamsMap"] = parameters }
        return BYDPayload(try await postVehicle("/control/remoteControl", inner, vin: vin, correctRole: false) as? [String: Any] ?? [:])
    }

    /// Asks once how a command went. It doesn't send the command again.
    func remoteControlResult(vin: String, commandType: String, serial: String) async throws -> BYDPayload {
        var inner = base(vin: vin, serial: serial)
        inner["commandPwd"] = ""
        inner["commandType"] = commandType
        return BYDPayload(try await postVehicle("/control/remoteControlResult", inner, vin: vin) as? [String: Any] ?? [:])
    }
}

/// A decoded JSON object from BYD. JSONSerialization's output is immutable, so it's safe to hand between tasks.
struct BYDPayload: @unchecked Sendable {
    let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values }
    subscript(key: String) -> Any? { values[key] }
}

/// Reads loosely typed values out of BYD's JSON, where numbers often arrive as text and "--" means missing.
enum BYDValue {
    static func double(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            let double = number.doubleValue
            return double.isNaN ? nil : double
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            return ["", "--", "NaN", "nan"].contains(trimmed) ? nil : Double(trimmed)
        default: return nil
        }
    }

    static func int(_ value: Any?) -> Int? { double(value).map { Int($0) } }

    static func string(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        let text = "\(value)".trimmingCharacters(in: .whitespaces)
        return ["", "--"].contains(text) ? nil : text
    }

    /// Epoch seconds or milliseconds. Zero and negative values mean "no reading".
    static func date(_ value: Any?) -> Date? {
        guard let raw = double(value), raw > 0 else { return nil }
        return Date(timeIntervalSince1970: raw >= 1_000_000_000_000 ? raw / 1000 : raw)
    }
}
