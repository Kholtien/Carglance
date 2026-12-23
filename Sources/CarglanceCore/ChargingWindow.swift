import Foundation

/// Times are minutes after midnight on the vehicle's clock, not the phone's.
public struct ChargingWindow: Equatable, Sendable {
    public enum Frequency: String, CaseIterable, Sendable {
        case once = "Once", daily = "Every day", custom = "Selected days"
    }

    public var enabled = false
    public var start = 22 * 60
    /// Nil charges until full.
    public var end: Int?
    public var frequency = Frequency.daily
    /// For selected days. Monday is 0.
    public var days: Set<Int> = []

    public init() {}

    public var summary: String {
        guard enabled else { return "Not scheduled" }
        return "\(Self.time(start)) – \(end.map(Self.time) ?? "Full")"
    }

    public func matches(_ other: Self) -> Bool {
        if !enabled || !other.enabled { return enabled == other.enabled }
        return start == other.start && end == other.end && frequency == other.frequency &&
            (frequency != .custom || days == other.days)
    }

    public var validationError: String? {
        if !(0..<1440).contains(start) || end.map({ !(0..<1440).contains($0) }) == true {
            return "Choose a valid vehicle time."
        }
        if end == start { return "Choose different start and end times." }
        if frequency == .custom && (days.isEmpty || !days.isSubset(of: 0...6)) {
            return "Choose at least one day."
        }
        return nil
    }

    private static func time(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }
}
