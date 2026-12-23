import Foundation
import Observation

@MainActor @Observable
public final class ControlHistory {
    public struct Entry: Codable, Identifiable {
        public let id: UUID
        public let date: Date
        public let title: String
        public var outcome: String
    }

    public private(set) var entries: [Entry] = []
    public private(set) var storageError: String?
    private let file: URL
    private var pendingID: UUID?

    public init(file: URL = URL.cachesDirectory.appending(path: "ControlHistory.json")) {
        self.file = file
        do {
            entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            // No commands recorded yet.
        } catch {
            storageError = "Couldn’t read control history."
        }
    }

    public func record(_ command: Command, state: CommandState, demo: Bool) {
        if state == .requested {
            let id = UUID()
            pendingID = id
            entries.insert(Entry(id: id, date: .now, title: command.title, outcome: state.title), at: 0)
            entries = Array(entries.prefix(50))
        } else if let pendingID, let index = entries.firstIndex(where: { $0.id == pendingID }) {
            entries[index].outcome = state.title
        } else { return }
        guard !demo else { return }
        do {
            var saved = entries
            // A process exit leaves no poll in flight. Never persist the request reference.
            if state == .requested || state == .accepted { saved[0].outcome = CommandState.unconfirmed.title }
            try JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtection])
            storageError = nil
        } catch { storageError = "Couldn’t save control history." }
    }

    public func clear() {
        pendingID = nil
        entries = []
        storageError = nil
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile { return }
        catch { storageError = "Couldn’t clear control history." }
    }
}
