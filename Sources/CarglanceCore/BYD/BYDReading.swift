import Foundation

/// Turns BYD's realtime payload into a `VehicleSnapshot`. Field names and values follow pyBYD's
/// `models/realtime.py`. Anything missing, "--", or a known "no data" value stays nil.
enum BYDReading {
    /// pyBYD's `is_ready_raw`: the car answered with something more than an empty placeholder.
    static func isReady(_ info: [String: Any]) -> Bool {
        if info.isEmpty { return false }
        if BYDValue.int(info["onlineState"]) == 0 { return false }
        let tyres = ["leftFrontTirepressure", "rightFrontTirepressure", "leftRearTirepressure", "rightRearTirepressure"]
        if tyres.contains(where: { (BYDValue.double(info[$0]) ?? 0) > 0 }) { return true }
        if (BYDValue.double(info["time"]) ?? 0) > 0 { return true }
        return (BYDValue.double(info["enduranceMileage"]) ?? 0) > 0
    }

    /// Nil when the payload carries no time of its own: the app must not show cloud data as new.
    static func snapshot(_ payload: BYDPayload, climate: BYDPayload?, vehicle: Vehicle) -> VehicleSnapshot? {
        let info = payload.values
        guard let updated = BYDValue.date(info["time"]) else { return nil }
        func value(_ key: String) -> Double? { BYDValue.double(info[key]) }
        func nonNegative(_ key: String) -> Double? { value(key).flatMap { $0 < 0 ? nil : $0 } }

        var car = VehicleSnapshot(vehicle: vehicle, updated: updated)
        car.battery = nonNegative("elecPercent") ?? nonNegative("powerBattery")
        let electric = nonNegative("enduranceMileage") ?? nonNegative("evEndurance")
        let fuel = nonNegative("oilEndurance")
        car.electricRange = electric
        car.fuelRange = fuel
        car.fuelPercent = nonNegative("oilPercent")
        // A plug-in hybrid's range includes fuel. pyBYD documents enduranceMileage as the electric range.
        car.range = switch (electric, fuel) {
        case let (e?, f?): e + f
        case let (e?, nil): e
        case let (nil, f?): f
        case (nil, nil): nil
        }
        car.mileage = nonNegative("totalMileage")

        // Locks: 2 locked, 1 unlocked, 0 or -1 unknown.
        let locks = ["leftFrontDoorLock", "rightFrontDoorLock", "leftRearDoorLock", "rightRearDoorLock"]
            .compactMap { BYDValue.int(info[$0]) }.filter { $0 == 1 || $0 == 2 }
        car.locked = locks.isEmpty ? nil : locks.allSatisfy { $0 == 2 }

        // Doors: 1 open, 0 closed.
        func anyOpen(_ keys: [String], openValue: Int, closedValue: Int) -> Bool? {
            let known = keys.compactMap { BYDValue.int(info[$0]) }.filter { $0 == openValue || $0 == closedValue }
            return known.isEmpty ? nil : known.contains(openValue)
        }
        car.bootOpen = anyOpen(["trunkLid", "backCover"], openValue: 1, closedValue: 0)
        car.doors = anyOpen(["leftFrontDoor", "rightFrontDoor", "leftRearDoor", "rightRearDoor", "trunkLid", "backCover",
                          "slidingDoor", "forehold"], openValue: 1, closedValue: 0)
        // Windows: 2 open, 1 closed.
        car.windows = anyOpen(["leftFrontWindow", "rightFrontWindow", "leftRearWindow", "rightRearWindow"], openValue: 2, closedValue: 1)
        car.sunroofOpen = anyOpen(["skylight"], openValue: 2, closedValue: 1)

        // -129 means the sensor has no reading.
        car.cabin = value("tempInCar").flatMap { $0 == -129 ? nil : $0 }
        let hvac = climate?.values ?? [:]
        if let status = BYDValue.int(hvac["status"]), status == 1 || status == 2 {
            car.climate = status == 1
        } else if let running = BYDValue.int(info["airRunState"]), running == 1 || running == 2 {
            car.climate = running == 1
        }
        car.target = (BYDValue.double(hvac["mainSettingTempNew"]) ?? value("mainSettingTempNew")).flatMap { $0 > 0 ? $0 : nil }
        if let low = BYDValue.double(hvac["vdeTempRangeMin"]), let high = BYDValue.double(hvac["vdeTempRangeMax"]),
           high > low, high - low <= 16 {
            car.temperatures = Int(low.rounded(.up))...Int(high.rounded(.down))
        }

        // Charging: chargeState 1 charging, 0, 9 (waiting for a schedule) and 15 (idle) not charging.
        let charge = BYDValue.int(info["chargeState"]) ?? BYDValue.int(info["chargingState"])
        if let charge, [0, 1, 9, 15].contains(charge) { car.charging = charge == 1 }
        if car.charging == true {
            let unit = BYDValue.string(info["chargePowerUnit"])?.lowercased()
            if unit == nil || unit == "kw" { car.power = nonNegative("chargePower") }
            if let hours = value("fullHour"), let minutes = value("fullMinute"), hours >= 0, minutes >= 0 {
                car.fullMinutes = Int(hours) * 60 + Int(minutes)
            }
        }
        car.vehiclePower = switch BYDValue.int(info["powerGear"]) {
        case 1?: .off
        case 2?: .starting
        case 3?: .on
        default: nil
        }

        // Tyres in TyrePosition order. tirePressUnit: 1 bar, 2 psi, 3 kPa.
        let unit: TyrePressureUnit? = switch BYDValue.int(info["tirePressUnit"]) {
        case 1?: .bar
        case 2?: .psi
        case 3?: .kPa
        default: nil
        }
        car.tyres = ["leftFrontTirepressure", "rightFrontTirepressure", "leftRearTirepressure", "rightRearTirepressure"].map { key in
            guard let unit, let pressure = value(key) ?? value(key.replacingOccurrences(of: "Tirepressure", with: "TirePressure")),
                  pressure > 0 else { return nil }
            return unit.bars(from: pressure)
        }
        if let leak = BYDValue.int(info["rapidTireLeak"]), leak >= 0 {
            car.warningLights = [.rapidLeak: leak > 0]
        }
        return car
    }
}

enum BYDLocation {
    static func isReady(_ info: [String: Any]) -> Bool {
        !info.isEmpty && Set(info.keys) != ["requestSerial"] && BYDValue.string(info["res"]) != "1"
    }

    static func coordinates(_ payload: BYDPayload) -> Coordinates? {
        var info = payload.values
        if let nested = info["data"] as? [String: Any] { info.merge(nested) { _, new in new } }
        guard isReady(payload.values), let latitude = BYDValue.double(info["latitude"]),
              let longitude = BYDValue.double(info["longitude"]) else { return nil }
        let point = Coordinates(latitude, longitude)
        return point.isValid ? point : nil
    }
}
