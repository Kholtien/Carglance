import AppIntents
import CarglanceCore

struct CheckRangeIntent: AppIntent {
    static let title: LocalizedStringResource = "Check range"
    static let description = IntentDescription("Read the last cached vehicle range and its age.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let data = SnapshotStore.read() else { return .result(dialog:"No vehicle reading is available. Open Carglance to refresh.") }
        return .result(dialog:"\(data.vehicle): \(VehicleFormat.range(data.range)); last reading \(data.updated.formatted(.relative(presentation:.named))).")
    }
}
struct CheckChargingIntent: AppIntent {
    static let title: LocalizedStringResource = "Check charging"
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let data = SnapshotStore.read() else { return .result(dialog:"No charging reading is available.") }
        return .result(dialog:"\(VehicleFormat.status(data.charging,yes:"Charging",no:"Not charging")); last reading \(data.updated.formatted(.relative(presentation:.named))).")
    }
}
struct CheckLockIntent: AppIntent {
    static let title: LocalizedStringResource = "Check lock status"
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let reading = PrivateReadingStore.read(), let locked = reading.locked else { return .result(dialog:"No confirmed lock reading is available. Open Carglance to refresh.") }
        return .result(dialog:"\(reading.demo ? "Demo: " : "")\(locked ? "Locked" : "Unlocked"); last confirmed \(reading.date.formatted(.relative(presentation:.named))).")
    }
}
struct OpenClimateIntent: AppIntent {
    static let title: LocalizedStringResource = "Open climate"
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog { ShortcutRoute.request(.climate); return .result(dialog:"Opening climate. This does not start cooling.") }
}

struct LockDoorsIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock doors"
    static let description = IntentDescription("Lock the selected vehicle using your control settings.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        ShortcutRoute.request(.lock)
        return .result(dialog: "Opening Carglance to lock the doors.")
    }
}

struct UnlockDoorsIntent: AppIntent {
    static let title: LocalizedStringResource = "Unlock doors"
    static let description = IntentDescription("Unlock the selected vehicle using your control settings.")
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        ShortcutRoute.request(.unlock)
        return .result(dialog: "Opening Carglance to unlock the doors.")
    }
}
struct CarglanceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent:CheckRangeIntent(),phrases:["Check range in \(.applicationName)"],shortTitle:"Range",systemImageName:"gauge.with.dots.needle.67percent")
        AppShortcut(intent:CheckChargingIntent(),phrases:["Check charging in \(.applicationName)"],shortTitle:"Charging",systemImageName:"bolt.fill")
        AppShortcut(intent:CheckLockIntent(),phrases:["Check lock in \(.applicationName)"],shortTitle:"Lock status",systemImageName:"lock.fill")
        AppShortcut(intent: LockDoorsIntent(), phrases: ["Lock my car with \(.applicationName)", "Lock doors in \(.applicationName)"],
                    shortTitle: "Lock doors", systemImageName: "lock.fill")
        AppShortcut(intent: UnlockDoorsIntent(), phrases: ["Unlock my car with \(.applicationName)", "Unlock doors in \(.applicationName)"],
                    shortTitle: "Unlock doors", systemImageName: "lock.open.fill")
        AppShortcut(intent:OpenClimateIntent(),phrases:["Open climate in \(.applicationName)"],shortTitle:"Climate",systemImageName:"snowflake")
    }
}
