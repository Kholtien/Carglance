import XCTest
@testable import CarglanceCore

/// Expected values were produced with pyBYD's own Python code (commit f13972c) and OpenSSL, from made-up accounts.
final class BYDProtocolTests: XCTestCase {
    func testHashesAndSignaturesMatchPyBYD() throws {
        XCTAssertEqual(BYDCrypto.md5Hex("user@example.invalid"), "50E6044E3138E72BB23FDAFAA213CD68")
        XCTAssertEqual(BYDCrypto.loginKey(password: "Passw0rd!"), "E477DA64012A7C88CA28FFEDC3D5FF17")
        XCTAssertEqual(BYDCrypto.sha1Mixed("abc"), "A9993E36476816aBA3e25717850C26c9Cd0D89d")
        let fields = ["vin": "TESTVIN0000000001", "random": "ABC", "countryCode": "AU", "imeiMD5": "X", "timeStamp": "1700000000000"]
        let signString = BYDCrypto.signString(fields, key: "SIGNKEY")
        XCTAssertEqual(signString, "countryCode=AU&imeiMD5=X&random=ABC&timeStamp=1700000000000&vin=TESTVIN0000000001&password=SIGNKEY")
        XCTAssertEqual(BYDCrypto.sha1Mixed(signString), "9453EB533578CB3d832f46c785f8FE5b70ce2856")
        let outer = OrderedJSON([("countryCode", "AU"), ("encryData", "00FF"), ("identifier", "42"), ("sign", "s"), ("serviceTime", "1700000000001")])
        XCTAssertEqual(outer.encoded(asciiOnly: false), #"{"countryCode":"AU","encryData":"00FF","identifier":"42","sign":"s","serviceTime":"1700000000001"}"#)
        XCTAssertEqual(BYDCrypto.checkcode(json: outer.encoded(asciiOnly: false)), "f3638fb46f88ce8dbd72b601e953f469")
    }

    func testInnerAESMatchesOpenSSL() throws {
        let plain = #"{"vin":"TESTVIN0000000001","random":"ABC"}"#
        let cipher = try BYDCrypto.encryptHex(plain, keyHex: "E477DA64012A7C88CA28FFEDC3D5FF17")
        XCTAssertEqual(cipher, "7D41C732DBAA400B430FD4B777228B92167D6B30DE5338B55255E3BA14F670EB7FD635965436AB6BE637AD4E7F1FAE60")
        XCTAssertEqual(try BYDCrypto.decryptHex(cipher, keyHex: "E477DA64012A7C88CA28FFEDC3D5FF17"), plain)
        XCTAssertThrowsError(try BYDCrypto.encryptHex(plain, keyHex: "ABC"))
    }

    func testJSONTextMatchesPythonEscaping() {
        XCTAssertEqual(OrderedJSON([("k", "a\"b\\c/d\n\u{e9}\u{20ac}\u{1F600}")]).encoded(), #"{"k":"a\"b\\c/d\n\u00e9\u20ac\ud83d\ude00"}"#)
        var json = OrderedJSON([("a", "1"), ("b", "2")])
        json["a"] = "3"
        XCTAssertEqual(json.encoded(), #"{"a":"3","b":"2"}"#)
    }

    func testBangcleEnvelopeMatchesPyBYD() throws {
        let codec = try BangcleCodec.bundled()
        let vectors = [
            (#"{"request":"x"}"#, "FrauC7l0RxgPo8hk3RMN8dA=="),
            (#"{"countryCode":"AU","encryData":"0123456789ABCDEF","identifier":"1"}"#, "FaRsr4XZ+lRY61Cgabp5n1XLcpTVxrIngzDx0dTeuuLOgv1MFTaR0RwpSGYOWyJW1GTT0Rn74gQ5u+LkBhCCADjWMo2cILl7w3FnhibPjLD4="),
        ]
        for (plain, envelope) in vectors {
            XCTAssertEqual(codec.encode(plain), envelope)
            XCTAssertEqual(String(data: try codec.decode(envelope), encoding: .utf8), plain)
        }
        XCTAssertThrowsError(try codec.decode("Xabc"))
        XCTAssertThrowsError(try BangcleCodec(tables: Data("BGTB".utf8)))
    }

    func testClimateParametersMatchPyBYD() throws {
        let text = try BYDProvider.climateParameters(ClimateDraft(temperature: 21, duration: 20), range: 15...31).get()
        XCTAssertEqual(text, #"{"airAccuracy":1,"airConditioningMode":1,"airSet":null,"copilotSettingTemp":7,"cycleMode":2,"mainSettingTemp":7,"remoteMode":4,"timeSpan":3}"#)
        // A car whose range starts at 17 °C counts its steps from there.
        XCTAssertTrue(try BYDProvider.climateParameters(ClimateDraft(temperature: 21, duration: 20), range: 17...33).get()
            .contains(#""mainSettingTemp":5"#))
        XCTAssertThrowsError(try BYDProvider.climateParameters(ClimateDraft(temperature: 40, duration: 20), range: 15...31).get())
        XCTAssertThrowsError(try BYDProvider.climateParameters(ClimateDraft(temperature: 21, duration: 12), range: nil).get())
    }
}

/// Plays BYD's cloud: records each outer request and answers from a script.
actor FakeBYDCloud: BYDTransport {
    struct Call: Sendable { let endpoint: String; let outer: String }
    private(set) var calls: [Call] = []
    private var answer: @Sendable (String, [String: String]) -> String

    static let contentKey = "C4A2275FC3AA3B1551832B3E23903212"

    init(_ answer: @escaping @Sendable (String, [String: String]) -> String) { self.answer = answer }

    func send(_ endpoint: String, outer: String) async throws -> (body: String, serverDate: Date?) {
        calls.append(Call(endpoint: endpoint, outer: outer))
        let fields = (try? JSONSerialization.jsonObject(with: Data(outer.utf8)) as? [String: String]) ?? [:]
        return (answer(endpoint, fields), nil)
    }

    func setAnswer(_ answer: @escaping @Sendable (String, [String: String]) -> String) { self.answer = answer }

    func endpoints() -> [String] { calls.map(\.endpoint) }

    /// The decrypted inner fields of the latest call to `endpoint`.
    func inner(of endpoint: String) throws -> [String: String] {
        guard let call = calls.last(where: { $0.endpoint == endpoint }),
              let outer = try JSONSerialization.jsonObject(with: Data(call.outer.utf8)) as? [String: String],
              let data = outer["encryData"] else { return [:] }
        let text = try BYDCrypto.decryptHex(data, keyHex: Self.contentKey)
        return try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: String] ?? [:]
    }

    static let login = #"{"code":"0","respondData":"B3BD0DB82A296A276AABBDA937AC5CCFEA5B5880C75C896DC5F698B16EBD5A4FA8C2373952540BDF4D4D153EB4AFED1255D8186FA33916225870E6BB15B57B488983F6BCA8AE0E45FA54B83050478CEEBFBE89E133B5170DBD61FFE14625A82F"}"#

    static func ok(_ json: String) -> String {
        let data = try! BYDCrypto.encryptHex(json, keyHex: contentKey)
        return #"{"code":"0","respondData":""# + data + #""}"#
    }

    static func refused(_ code: String) -> String { #"{"code":""# + code + #"","message":"refused"}"# }
}

final class BYDProviderTests: XCTestCase {
    let vin = "TESTVIN0000000001"
    static let cars = #"[{"vin":"TESTVIN0000000001","modelName":"SEALION 6","autoAlias":"Family car","energyType":"2","picMainUrl":"https://images.example.invalid/car.png","empowerType":"1","vehicleFunLearnInfo":{"openWindowLearnInfo":0}}]"#

    func makeClient(_ cloud: FakeBYDCloud) -> BYDClient {
        BYDClient(username: "user@example.invalid", password: "Passw0rd!", region: .australia, transport: cloud,
                  timeZone: "Australia/Sydney", clock: { Date(timeIntervalSince1970: 1_700_000_000) },
                  random: { "0123456789ABCDEF0123456789ABCDEF" }, pause: { _ in })
    }

    func makeProvider(_ cloud: FakeBYDCloud, controls: Bool = true) -> BYDProvider {
        BYDProvider(client: makeClient(cloud), username: "user@example.invalid", region: .australia, controls: controls)
    }

    /// Signs in, lists the car, and answers the rest with `rest`.
    func makeCloud(_ rest: @escaping @Sendable (String, [String: String]) -> String) -> FakeBYDCloud {
        FakeBYDCloud { endpoint, outer in
            switch endpoint {
            case "/app/account/login": FakeBYDCloud.login
            case "/app/account/getAllListByUserId": FakeBYDCloud.ok(BYDProviderTests.cars)
            default: rest(endpoint, outer)
            }
        }
    }

    func testRequestsAreByteForByteWhatPyBYDSends() async throws {
        let cloud = makeCloud { _, _ in FakeBYDCloud.ok("{}") }
        let client = makeClient(cloud)
        try await client.signIn()
        let login = await cloud.calls.first
        XCTAssertEqual(login?.endpoint, "/app/account/login")
        XCTAssertEqual(login?.outer, #"{"countryCode":"AU","encryData":"DF83F884B14F6254E329BA81C5D44E8A2656C92B9B7A75B289F82ACD863B171CCB11E5E319F7FCF9E1F39946888F55413A26F89767F3CB156C89B21061FC457F60195C5E8CF5B43C36A19716B7F6C348925250AD9130480A736A58F419831626C8815ECFF972BF17CDE0E2595C04F797B3EFB56ACC2F0635EA0D58810A1B36244A69E3BB31A277D5B372E84B20E6A60F7F8F503F127A64B0056500165BBEB7A30CFA36724FF70FEA68AA1BF71B26936C72D4C45DF23419D5A7F70B140FA9DC41BA1899F8E5821DF3609AE311DF7AA7FF2BEB4F21769E4093A183E1280125EE1E7852ADE98C8655220E7CAC508E7A0980A098934173D3BB2F37A056843D4C315D8BABA6D36685B7D2041458024048157E84C35994C68BB2DA1FE38232463A5147CA50DA71E7B9F48E7FBB942EA401973B5832CA77DC985E1DF737695E1EDB1881A1F924A1EEB2F321A6070EC723941061A1C9F95F0ADB419BFDE4BF8632A0E40D9FC7A077BF9BD5E83A18971B9CDAD75DFD3A810E496F62695105EBFDFE3EDC3126BF7756AAAEA0E5CF68AA2F4B282AA56B47A66B14D700B10B993DC8EB3ACF86","functionType":"pwdLogin","identifier":"user@example.invalid","identifierType":"0","imeiMD5":"50E6044E3138E72BB23FDAFAA213CD68","isAuto":"1","language":"en","reqTimestamp":"1700000000000","sign":"E4907691BcdB581EF2aCEf46535661578b92af","signKey":"Passw0rd!","ostype":"and","imei":"BANGCLE01234","mac":"00:00:00:00:00:00","model":"POCO F1","sdk":"35","mod":"Xiaomi","serviceTime":"1700000000000","checkcode":"cb1405179fab8e048fbc2d1f65514c24"}"#)
        _ = try await client.climate(vin: vin)
        let request = await cloud.calls.last
        XCTAssertEqual(request?.outer, #"{"countryCode":"AU","encryData":"795065E985AEE0848B303551C175CFBEA0A4678E974AE8827E5CCE7F062E1F27F55563C29E89275318506169E2D9D4965126C663C5246DBE556A8F626333CEFA400BD5F2764A58EA163995ECDDB8FA51433731A656822BB3B18A47604FE117B334F9F114E27C4B4A714E34C66CEAC5D031EA32BA625AC77028336F792240671C22305F3D66FA82AF30BB5771909D1355D339BB78A787F452C3DD128F651554D1CB1D949E89B2BFAAEBA048AC1097A51A5DE3916FDD18520C58538C12C61ED0AFA09E8FF126FDA228A00576A9E8E1300F","identifier":"12345","imeiMD5":"50E6044E3138E72BB23FDAFAA213CD68","language":"en","reqTimestamp":"1700000000000","sign":"781136ccA911FA94D0998B10E2601C786689f7","ostype":"and","imei":"BANGCLE01234","mac":"00:00:00:00:00:00","model":"POCO F1","sdk":"35","mod":"Xiaomi","serviceTime":"1700000000000","userType":"0","checkcode":"b0bd8f258d2233dde20650c88adca41e"}"#)
    }

    func testCarsAreListedWithoutTheirIdentifierShownAndWithTheWheelOnTheRight() async throws {
        let cars = try await makeProvider(makeCloud { _, _ in FakeBYDCloud.ok("{}") }).vehicles()
        XCTAssertEqual(cars.count, 1)
        XCTAssertEqual(cars.first?.name, "Family car")
        XCTAssertEqual(cars.first?.model, "SEALION 6")
        XCTAssertEqual(cars.first?.steeringOnRight, true)
        XCTAssertEqual(cars.first?.picture?.host, "images.example.invalid")
    }

    func testReadingKeepsMissingValuesEmptyAndUsesTheCarsOwnTime() async throws {
        let realtime = #"{"onlineState":1,"time":1699999000,"elecPercent":64,"enduranceMileage":71,"oilEndurance":610,"oilPercent":-1,"totalMileage":"9120","leftFrontDoorLock":2,"rightFrontDoorLock":2,"leftRearDoorLock":0,"rightRearDoorLock":2,"leftFrontDoor":0,"rightFrontDoor":0,"leftRearDoor":0,"rightRearDoor":0,"backCover":1,"leftFrontWindow":1,"rightFrontWindow":1,"leftRearWindow":1,"rightRearWindow":1,"tempInCar":-129,"chargeState":15,"powerGear":1,"tirePressUnit":2,"leftFrontTirepressure":36.3,"rightFrontTirepressure":36.3,"leftRearTirepressure":0,"rightRearTirepressure":"--"}"#
        let climate = #"{"statusNow":{"status":2,"vdeTempRangeMin":15,"vdeTempRangeMax":31,"mainSettingTempNew":21}}"#
        let cloud = makeCloud { endpoint, _ in
            endpoint == "/control/getStatusNow" ? FakeBYDCloud.ok(climate) : FakeBYDCloud.ok(realtime)
        }
        let provider = makeProvider(cloud)
        let car = try await provider.vehicles()[0]
        let snapshot = try await provider.reading(of: car)
        XCTAssertEqual(snapshot.updated, Date(timeIntervalSince1970: 1_699_999_000))
        XCTAssertEqual(snapshot.battery, 64)
        XCTAssertEqual(snapshot.electricRange, 71)
        XCTAssertEqual(snapshot.range, 681)
        XCTAssertNil(snapshot.fuelPercent)
        XCTAssertEqual(snapshot.mileage, 9120)
        XCTAssertEqual(snapshot.locked, true, "An unknown lock doesn't count either way")
        XCTAssertEqual(snapshot.bootOpen, true)
        XCTAssertEqual(snapshot.doors, true)
        XCTAssertEqual(snapshot.windows, false)
        XCTAssertNil(snapshot.cabin, "-129 means no reading")
        XCTAssertEqual(snapshot.climate, false)
        XCTAssertEqual(snapshot.target, 21)
        XCTAssertEqual(snapshot.temperatures, 15...31)
        XCTAssertEqual(snapshot.charging, false)
        XCTAssertEqual(snapshot.vehiclePower, .off)
        XCTAssertEqual(snapshot.tyres.count, 4)
        XCTAssertEqual(snapshot.tyres[0] ?? 0, 2.503, accuracy: 0.001)
        XCTAssertNil(snapshot.tyres[2] ?? nil)
        XCTAssertNil(snapshot.tyres[3] ?? nil)
        let realtimeInner = try await cloud.inner(of: "/vehicleInfo/vehicle/vehicleRealTimeRequest")
        XCTAssertEqual(realtimeInner["energyType"], "2", "A plug-in hybrid asks for both legs")
    }

    func testAReadingWithoutItsOwnTimeIsNotShownAsCurrent() async throws {
        let provider = makeProvider(makeCloud { _, _ in FakeBYDCloud.ok(#"{"onlineState":1,"enduranceMileage":71}"#) })
        let car = try await provider.vehicles()[0]
        do { _ = try await provider.reading(of: car); XCTFail("Expected offline") }
        catch { XCTAssertEqual(error as? VehicleError, .offline) }
    }

    func testASleepingCarIsPolledWithItsSerialThenGivenUp() async throws {
        let cloud = makeCloud { endpoint, _ in
            endpoint.hasSuffix("RealTimeRequest") ? FakeBYDCloud.ok(#"{"requestSerial":"S1"}"#) : FakeBYDCloud.refused("6002")
        }
        let provider = makeProvider(cloud)
        let car = try await provider.vehicles()[0]
        do { _ = try await provider.reading(of: car); XCTFail("Expected offline") }
        catch { XCTAssertEqual(error as? VehicleError, .offline) }
        let polls = await cloud.endpoints().filter { $0.hasSuffix("RealTimeResult") }
        XCTAssertEqual(polls.count, 2, "Two answers of 6002 in a row end the wait")
        let poll = try await cloud.inner(of: "/vehicleInfo/vehicle/vehicleRealTimeResult")
        XCTAssertEqual(poll["requestSerial"], "S1")
    }

    func testAccessFollowsWhatTheCarDeclares() async throws {
        let config = #"{"TESTVIN0000000001":{"cfFixedList":[{"functionNo":"1005"},{"functionNo":"1006"},{"functionNo":"1026"},{"functionNo":"10","cfFixedSecondLevelList":[{"functionNo":"1001"}]}]}}"#
        let cloud = makeCloud { _, _ in FakeBYDCloud.ok(config) }
        let provider = makeProvider(cloud)
        let car = try await provider.vehicles()[0]
        let access = try await provider.access(to: car)
        XCTAssertEqual(access[.lock]?.status, .verified)
        XCTAssertEqual(access[.unlock]?.status, .verified)
        XCTAssertEqual(access[.climate]?.status, .verified, "Nested functions count")
        XCTAssertEqual(access[.windows]?.blocked, [Command.openWindows.id], "Opening needs the learnt flag")
        XCTAssertNil(access[.flash])
        XCTAssertNil(access[.boot])
        XCTAssertNil(access[.charging])
        XCTAssertEqual(access[.location]?.status, .verified)
    }

    func testReadOnlyConnectionOffersAndSendsNoCommand() async throws {
        let cloud = makeCloud { _, _ in FakeBYDCloud.ok("{}") }
        let provider = makeProvider(cloud, controls: false)
        let car = try await provider.vehicles()[0]
        XCTAssertFalse(provider.requiresPIN)
        let access = try await provider.access(to: car)
        XCTAssertEqual(Set(access.keys), [.location])
        do { _ = try await provider.send(.unlock, to: car, pin: "123456", reading: nil); XCTFail("Expected unsupported") }
        catch { XCTAssertEqual(error as? VehicleError, .unsupported) }
        let endpoints = await cloud.endpoints()
        XCTAssertFalse(endpoints.contains("/control/remoteControl"))
    }

    func testCommandIsSentOnceWithThePINHashAndCheckedBySerial() async throws {
        let cloud = makeCloud { endpoint, _ in
            switch endpoint {
            case "/control/remoteControl": FakeBYDCloud.ok(#"{"controlState":0,"requestSerial":"R7"}"#)
            case "/control/remoteControlResult": FakeBYDCloud.ok(#"{"res":2,"requestSerial":"R7"}"#)
            default: FakeBYDCloud.ok("{}")
            }
        }
        let provider = makeProvider(cloud)
        let car = try await provider.vehicles()[0]
        try await provider.verify(pin: "123456", for: car)
        try await provider.verify(pin: "123456", for: car)
        let receipt = try await provider.send(.lock, to: car, pin: "123456", reading: nil)
        XCTAssertEqual(receipt, CommandReceipt(.accepted, reference: "R7"))
        let state = try await provider.status(of: "R7", command: .lock, vehicle: car)
        XCTAssertEqual(state, .confirmed)
        let endpoints = await cloud.endpoints()
        XCTAssertEqual(endpoints.filter { $0 == "/vehicle/vehicleswitch/verifyControlPassword" }.count, 1, "An accepted PIN isn't checked twice")
        XCTAssertEqual(endpoints.filter { $0 == "/control/remoteControl" }.count, 1)
        let command = try await cloud.inner(of: "/control/remoteControl")
        XCTAssertEqual(command["commandType"], "LOCKDOOR")
        XCTAssertEqual(command["commandPwd"], BYDCrypto.md5Hex("123456"))
        let poll = try await cloud.inner(of: "/control/remoteControlResult")
        XCTAssertEqual(poll["requestSerial"], "R7")
        XCTAssertEqual(poll["commandPwd"], "")
    }

    func testRefusalsBecomeTheAppsErrorsAndAreNeverResent() async throws {
        for (code, expected) in [("5005", VehicleError.wrongPIN), ("6024", .busy), ("1001", .unsupported)] {
            let cloud = makeCloud { endpoint, _ in endpoint == "/control/remoteControl" ? FakeBYDCloud.refused(code) : FakeBYDCloud.ok("{}") }
            let provider = makeProvider(cloud)
            let car = try await provider.vehicles()[0]
            do { _ = try await provider.send(.unlock, to: car, pin: "123456", reading: nil); XCTFail("Expected \(expected)") }
            catch { XCTAssertEqual(error as? VehicleError, expected, code) }
            let sends = await cloud.endpoints().filter { $0 == "/control/remoteControl" }
            XCTAssertEqual(sends.count, 1, "Code \(code) must not resend the command")
        }
    }

    func testTheCarCanRefuseACommand() {
        XCTAssertEqual(BYDProvider.outcome(BYDPayload(["controlState": 2])), .rejected("The car refused the command."))
        XCTAssertEqual(BYDProvider.outcome(BYDPayload(["res": 3])), .rejected("The car refused the command."))
        XCTAssertEqual(BYDProvider.outcome(BYDPayload(["res": 1])), .accepted)
        XCTAssertEqual(BYDProvider.outcome(BYDPayload(["res": 4])), .confirmed)
    }

    func testWrongPINIsReportedAsSuch() async throws {
        let cloud = makeCloud { endpoint, _ in
            endpoint == "/vehicle/vehicleswitch/verifyControlPassword" ? FakeBYDCloud.refused("5006") : FakeBYDCloud.ok("{}")
        }
        let provider = makeProvider(cloud)
        let car = try await provider.vehicles()[0]
        do { try await provider.verify(pin: "000000", for: car); XCTFail("Expected wrongPIN") }
        catch { XCTAssertEqual(error as? VehicleError, .wrongPIN) }
        do { try await provider.verify(pin: "12a456", for: car); XCTFail("Expected invalid") }
        catch { XCTAssertNotEqual(error as? VehicleError, .wrongPIN, "A malformed PIN never reaches BYD") }
    }

    func testAnEndedSessionSignsInOnceAndRetries() async throws {
        let cloud = makeCloud { _, _ in FakeBYDCloud.ok("{}") }
        let client = makeClient(cloud)
        try await client.signIn()
        await cloud.setAnswer { endpoint, _ in
            endpoint == "/app/account/login" ? FakeBYDCloud.login : FakeBYDCloud.refused("1002")
        }
        do { _ = try await client.climate(vin: vin); XCTFail("Expected signedOut") }
        catch { XCTAssertEqual(error as? VehicleError, .signedOut) }
        let endpoints = await cloud.endpoints()
        XCTAssertEqual(endpoints.filter { $0 == "/app/account/login" }.count, 2)
        XCTAssertEqual(endpoints.filter { $0 == "/control/getStatusNow" }.count, 2)
    }

    func testWrongPasswordSignsOut() async throws {
        let cloud = FakeBYDCloud { _, _ in FakeBYDCloud.refused("1005") }
        do { try await makeClient(cloud).signIn(); XCTFail("Expected signedOut") }
        catch { XCTAssertEqual(error as? VehicleError, .signedOut) }
        let calls = await cloud.calls
        XCTAssertEqual(calls.count, 1, "A refused password isn't tried again")
    }

    func testASharedCarIsAskedForAsAGuestAndTheRoleIsCorrected() async throws {
        let shared = #"[{"vin":"TESTVIN0000000001","modelName":"SEALION 6","energyType":"2","empowerType":-1}]"#
        let cloud = FakeBYDCloud { endpoint, outer in
            switch endpoint {
            case "/app/account/login": FakeBYDCloud.login
            case "/app/account/getAllListByUserId": FakeBYDCloud.ok(shared)
            // This account turns out to be the owner: a guest request is refused with 8003.
            default: outer["userType"] == "1" ? FakeBYDCloud.refused("8003") : FakeBYDCloud.ok(#"{"status":1}"#)
            }
        }
        let client = makeClient(cloud)
        _ = try await client.vehicleList()
        let climate = try await client.climate(vin: vin)
        XCTAssertEqual(BYDValue.int(climate["status"]), 1)
        _ = try await client.climate(vin: vin)
        let roles = await cloud.calls.filter { $0.endpoint == "/control/getStatusNow" }.compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.outer.utf8)) as? [String: String])?["userType"]
        }
        XCTAssertEqual(roles, ["1", "0", "0"], "Corrected once, then remembered")
    }

    func testErrorCodesMapToTheAppsErrors() {
        func map(_ code: String) -> VehicleError { BYDProvider.translate(BYDAPIError(code: code, message: "", endpoint: "")) }
        XCTAssertEqual(map("5011"), .wrongPIN)
        XCTAssertEqual(map("1008"), .busy)
        XCTAssertEqual(map("6051"), .offline)
        XCTAssertEqual(map("8002"), .unsupported)
        XCTAssertEqual(map("8003"), .invalid("BYD refused the request (code 8003)."))
    }
}
