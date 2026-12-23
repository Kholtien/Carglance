import CarglanceCore
import SwiftUI

struct HistoryView: View {
    @ObservedObject var model: AppModel
    @State private var confirmingClear = false

    var body: some View {
        List {
            if let error = model.history.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
            }
            if model.history.entries.isEmpty {
                ContentUnavailableView("No recent actions", systemImage: "clock.arrow.circlepath",
                    description: Text("Controls used on this iPhone will appear here."))
            } else {
                Section(model.demo ? "Demo actions" : model.selected.name) {
                    ForEach(model.history.entries) { entry in
                        VStack(alignment: .leading, spacing: 5) {
                            LabeledContent(entry.title, value: entry.outcome)
                            Text(entry.date.formatted(date: .abbreviated, time: .standard))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(entry.title), \(entry.outcome), \(entry.date.formatted())")
                    }
                }
                Button("Clear actions", role: .destructive) { confirmingClear = true }
            }
        }
        .alert("Clear action history?", isPresented: $confirmingClear) {
            Button("Clear actions", role: .destructive) { model.history.clear() }
            Button("Cancel", role: .cancel) {}
        }
        .navigationTitle("History")
    }
}
