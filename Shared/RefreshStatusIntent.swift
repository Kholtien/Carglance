import AppIntents
import CarglanceCore

/// Runs in the app's process, so one tap updates the widgets and the charging Live Activity.
struct RefreshStatusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Refresh vehicle status"
    static let isDiscoverable = false
    static let openAppWhenRun = false

    @MainActor static var refreshInApp: (@MainActor () async -> Bool)?

    func perform() async throws -> some IntentResult {
        _ = await Self.refreshInApp?()
        return .result()
    }
}
