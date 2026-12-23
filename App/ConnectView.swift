import CarglanceCore
import SwiftUI

struct ConnectView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 10) {
                        VehiclePaint.silver.image().resizable().scaledToFit()
                            .frame(maxWidth: 300)
                            .accessibilityHidden(true)
                        Text("Your car at a glance").font(.title2.bold())
                        Text(Providers.available.isEmpty ? "Try every control with a simulated car." : "Connect your car, or try a simulated one.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
                if !Providers.available.isEmpty {
                    Section("Connect") {
                        ForEach(Providers.available) { kind in
                            NavigationLink(kind.name) { ConnectionForm(model: model, kind: kind) }
                        }
                    }
                }
                if model.needsConnection {
                    Section {
                        Button("Explore demo") { model.exploreDemo() }.disabled(model.busy)
                    } footer: {
                        if Providers.available.isEmpty { Text("This build doesn’t include a connection to a real car.") }
                    }
                }
                if !model.message.isEmpty { Text(model.message).foregroundStyle(.red) }
            }
            .navigationTitle("Carglance")
            .toolbar {
                if !model.needsConnection {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
    }
}

private struct ConnectionForm: View {
    @ObservedObject var model: AppModel
    let kind: ProviderKind
    @State private var values: [String: String] = [:]

    var body: some View {
        Form {
            Section {
                ForEach(kind.fields) { field in
                    let value = Binding(get: { values[field.id] ?? "" }, set: { values[field.id] = $0 })
                    if field.secure {
                        SecureField(field.title, text: value)
                    } else {
                        TextField(field.title, text: value).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
            } footer: {
                Text(kind.help)
            }
            Section {
                Button("Connect") { Task { await model.connect(kind, values: values) } }
                    .disabled(kind.fields.contains { values[$0.id]?.isEmpty != false })
                if model.busy { ProgressView("Connecting…") }
            }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.red) }
        }
        .disabled(model.busy)
        .navigationTitle(kind.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
