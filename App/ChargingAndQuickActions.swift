import CarglanceCore
import SwiftUI

struct WidgetReview: View {
    @ObservedObject var model: AppModel
    let control: WidgetControl
    let confirm: (Command) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: control.icon).font(.largeTitle).foregroundStyle(.tint)
                    Text(model.selected.name).font(.title2.bold())
                    if model.demo {
                        Text("Demo mode · No command will be sent to a car.").font(.footnote)
                    }
                    let actions = control.actions(for: model.currentReading, draft: model.climate)
                    // With two possible directions, wait for the reading so the buttons don't change under a tap.
                    if model.supports(control.feature), !(model.refreshing && actions.count > 1) {
                        if actions.contains(.climate(model.climate)) {
                            Text("\(model.climate.temperature)°C for \(model.climate.duration) minutes")
                        }
                        ForEach(actions, id: \.title) { action in
                            Button { confirm(action) } label: {
                                Text(action.title).fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .accessibilityIdentifier("review.\(action.id)")
                            .disabled(!model.canSend(action) || model.busy)
                        }
                        if let action = actions.first, !model.refreshing, !model.canSend(action) {
                            Text(model.explanation(action.feature)).font(.footnote)
                        }
                    } else if !model.refreshing {
                        Text("Refresh your vehicle before sending a command.")
                    }
                    if model.refreshing { ProgressView("Refreshing vehicle…") }
                }
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
                .padding(24)
            }
            .navigationTitle("Confirm \(control.title.lowercased())")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct ChargeScheduleSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Section("Charge schedule") {
            if let window = model.schedule {
                NavigationLink {
                    ScheduleEditor(model: model, initial: window)
                        .id(model.selected.id)
                } label: {
                    LabeledContent("Edit schedule", value: window.summary)
                        .frame(minHeight: 44)
                }
                .disabled(!model.available(.charging) || model.busy || model.scheduleLoading)
            } else if model.scheduleLoading || model.refreshing {
                ProgressView("Loading schedule…")
            } else {
                if let start = model.snapshot?.chargeSchedule {
                    LabeledContent("Scheduled start", value: start.title)
                }
                if let error = model.scheduleError {
                    Text(error).font(.footnote)
                    Button("Reload schedule") { Task { await model.loadSchedule() } }
                } else {
                    Text(model.explanation(.charging)).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: model.available(.charging) && !model.busy ? model.selected.id : nil) {
            if model.available(.charging), !model.busy { await model.loadSchedule() }
        }
    }
}

private struct ScheduleEditor: View {
    @ObservedObject var model: AppModel
    @State private var draft: ChargingWindow
    @State private var end: Int
    @State private var submitted: ChargingWindow?
    private let vehicle: Vehicle

    init(model: AppModel, initial: ChargingWindow) {
        self.model = model
        vehicle = model.selected
        _draft = State(initialValue: initial)
        _end = State(initialValue: initial.end ?? (initial.start + 480) % 1440)
    }

    private var canSave: Bool {
        model.selected == vehicle && model.available(.charging) && model.schedule != nil &&
            !model.busy && !model.scheduleLoading && draft.validationError == nil &&
            model.schedule?.matches(draft) == false && (draft.enabled || model.schedule?.enabled == true)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Scheduled charging", isOn: $draft.enabled)
                if draft.enabled {
                    timePicker("Start", minutes: $draft.start)
                    Toggle("Charge until full", isOn: Binding(
                        get: { draft.end == nil }, set: { draft.end = $0 ? nil : end }
                    ))
                    if let stop = draft.end {
                        timePicker("End", minutes: Binding(
                            get: { end }, set: { end = $0; draft.end = $0 }
                        ))
                        if stop < draft.start { Text("Ends the following day.").font(.footnote) }
                    }
                }
            } footer: {
                Text(model.demo ? "Demo schedule only. No changes are sent to a car." :
                        "Times use the vehicle’s local clock. Saving changes the schedule in the car.")
            }
            .disabled(model.busy)
            if draft.enabled {
                Section("Repeat") {
                    Picker("Repeat", selection: $draft.frequency) {
                        ForEach(ChargingWindow.Frequency.allCases, id: \.self) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    if draft.frequency == .custom {
                        ForEach(0..<7, id: \.self) { day in
                            Button {
                                if !draft.days.insert(day).inserted { draft.days.remove(day) }
                            } label: {
                                HStack {
                                    Text(Calendar.current.weekdaySymbols[(day + 1) % 7])
                                    Spacer()
                                    if draft.days.contains(day) { Image(systemName: "checkmark") }
                                }
                            }
                            .accessibilityAddTraits(draft.days.contains(day) ? .isSelected : [])
                        }
                    }
                }
                .disabled(model.busy)
            }
            if let error = draft.validationError {
                Text(error).foregroundStyle(.orange)
            }
            if let error = model.scheduleError {
                Text(error).foregroundStyle(.orange)
            }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.orange) }
            if let submitted, model.command == .saveSchedule(submitted), let result = model.result {
                CommandStatus(model: model, state: result)
            }
        }
        .navigationTitle("Charge schedule")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var changes = draft
                    if changes.frequency != .custom { changes.days = [] }
                    submitted = changes
                    model.request(.saveSchedule(changes))
                }.disabled(!canSave)
            }
        }
    }

    private func timePicker(_ title: String, minutes: Binding<Int>) -> some View {
        // A fixed UTC day keeps wall-clock times independent of the phone's DST.
        DatePicker(title, selection: Binding(
            get: { Date(timeIntervalSinceReferenceDate: Double(minutes.wrappedValue * 60)) },
            set: {
                var clock = Calendar(identifier: .gregorian)
                clock.timeZone = .gmt
                minutes.wrappedValue = clock.component(.hour, from: $0) * 60 + clock.component(.minute, from: $0)
            }
        ), displayedComponents: .hourAndMinute)
        .environment(\.timeZone, .gmt)
    }
}
