import CarglanceCore
import SwiftUI

struct ClimateTemperature: View {
    @ObservedObject var model: AppModel
    var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var targetSize = 58

    var body: some View {
        HStack(spacing: 0) {
            adjust(-1)
            Text("\(model.climate.temperature)°C")
                .font(expanded ? .system(size: targetSize, weight: .medium, design: .rounded) : .system(.headline, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(model.climate.temperature)))
                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: model.climate.temperature)
                .frame(maxWidth: expanded ? .infinity : nil)
                .accessibilityIdentifier(expanded ? "climate.target" : "home.target")
            adjust(1)
        }
        .fixedSize(horizontal: !expanded, vertical: true)
        .background(expanded ? .clear : Color(uiColor: .tertiarySystemFill), in: Capsule())
    }

    private func adjust(_ delta: Int) -> some View {
        let next = model.climate.temperature + delta
        return Button {
            model.climate.temperature = next
        } label: {
            Image(systemName: delta < 0 ? "minus" : "plus")
                .font(expanded ? .title2.weight(.medium) : .body)
                .frame(width: expanded ? 54 : 44, height: expanded ? 54 : 44)
                .background(expanded ? Color(uiColor: .tertiarySystemFill) : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .disabled(!model.temperatures.contains(next))
        .accessibilityLabel(delta < 0 ? "Decrease temperature" : "Increase temperature")
        .sensoryFeedback(.selection, trigger: model.climate.temperature) { before, after in
            after - before == delta
        }
    }
}

struct ClimateView: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var edited = false
    private var running: Bool { model.climateState.currentValue == true }
    private var enabled: Bool { model.available(.climate) && !model.busy && !model.showPIN }
    private var warmth: Double {
        let range = model.temperatures
        return Double(model.climate.temperature - range.lowerBound) / Double(max(1, range.count - 1))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    Text(model.selected.name).font(.headline)
                    Spacer()
                    if model.demo { Text("Demo mode").foregroundStyle(.secondary) }
                }
                ClimateCabin(model: model).padding(.horizontal, -16)
                if model.supports(.climate) {
                    cabin
                    if !model.refreshing, model.climateState.currentValue == nil, !model.demo {
                        Button("Check live status", systemImage: "arrow.clockwise") {
                            Task { await model.refreshClimate() }
                        }
                        .frame(minHeight: 44)
                        .disabled(model.busy)
                    }
                    if !model.refreshing && !model.available(.climate) {
                        Text(model.explanation(.climate)).font(.footnote).foregroundStyle(.secondary)
                    }
                    VStack(spacing: 10) {
                        Text("Target temperature").font(.subheadline).foregroundStyle(.secondary)
                        ClimateTemperature(model: model, expanded: true)
                            .disabled(model.busy)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Duration").font(.headline)
                        Picker("Duration", selection: $model.climate.duration) {
                            ForEach(ClimateDraft.durations, id: \.self) { Text("\($0) min").tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .disabled(model.busy)
                    }
                }
                if model.hasSeatControls && typeSize.isAccessibilitySize {
                    SeatControls(model: model)
                } else if model.hasSeatControls && !model.refreshing && !model.available(.seats) {
                    Text(model.explanation(.seats)).font(.footnote).foregroundStyle(.secondary)
                }
                if !model.refreshing, !model.message.isEmpty {
                    Label(model.message, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
                if let state = model.result, model.command?.feature == .climate || model.command?.feature == .seats {
                    CommandStatus(model: model, state: state)
                }
                if model.supports(.climate) {
                    Toggle("Use as cooling shortcut preset", isOn: $model.climate.preset)
                        .font(.subheadline)
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .background {
            LinearGradient(colors: [
                Color.cyan.opacity(0.30 * (1 - warmth)), .clear
            ], startPoint: .top, endPoint: .center)
            .background(LinearGradient(colors: [.orange.opacity(0.25 * warmth), .clear], startPoint: .top, endPoint: .center))
            .background(Color(uiColor: .systemGroupedBackground))
            .ignoresSafeArea()
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: warmth)
        }
        .navigationTitle("Climate")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.selected.id) { await model.refreshClimate(onEntry: true) }
        .refreshable { await model.refreshClimate() }
        .toolbar {
            if !model.demo {
                Button { Task { await model.refreshClimate() } } label: {
                    Label("Refresh climate", systemImage: "arrow.clockwise")
                }
                .disabled(model.refreshBusy || model.busy)
            }
            if model.supports(.climate) && running && edited {
                Button("Apply") { model.request(.climate(model.climate)) }
                    .disabled(!enabled)
                    .accessibilityLabel("Apply climate settings")
            }
        }
        .onChange(of: model.climate) { before, after in
            if running, before.temperature != after.temperature || before.duration != after.duration { edited = true }
            model.save()
        }
        .onChange(of: running) { edited = false }
        .onChange(of: model.result) {
            if model.result == .confirmed, model.command == .climate(model.climate) { edited = false }
        }
    }

    private var cabin: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Label {
                    Text(model.refreshing && model.climateState == .missing ? "Checking…" : model.statusText(for: .climate))
                } icon: {
                    Image(systemName: running ? "wind" : "fan")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                    .font(.headline)
                    .foregroundStyle(running ? Color.accentColor : .primary)
                if case .lastKnown(_, let date) = model.climateState {
                    Text("Last reported \(date, style: .relative) ago").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if let cabin = model.snapshot?.cabin {
                        Text("\(cabin, specifier: "%.0f")°C inside")
                    }
                    if running, let target = model.snapshot?.target {
                        Text("Set to \(target, specifier: "%.0f")°C")
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            ClimatePowerButton(model: model)
        }
        .frame(minHeight: 54)
    }
}

private struct ClimateCabin: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var seats: CabinSeats { model.snapshot?.seats ?? CabinSeats() }

    var body: some View {
        OverheadCar(model: model, detail: .climate) { size, length in
            ForEach(model.hasSeatControls ? SeatPosition.allCases : [], id: \.self) { seat in
                let rear = seat == .rearLeft || seat == .rearRight
                let left = rear ? seat == .rearLeft : seat == (model.selected.steeringOnRight ? .passenger : .driver)
                let x = size.width / 2 + (left ? -1 : 1) * length * 0.087
                let y = size.height / 2 + length * (rear ? 0.152 : -0.039)
                let functions = SeatFunction.allCases.filter { seats.supports($0, at: seat) }
                if !functions.isEmpty {
                    seatMarker(seat, functions: functions, length: length)
                        .position(x: x, y: y)
                    if !typeSize.isAccessibilitySize {
                        seatPanel(seat, functions: functions)
                            .position(x: size.width / 2 + (left ? -1 : 1) * (length * 0.24 + 44),
                                      y: size.height / 2 + length * 0.056 + (rear ? 44 : -44))
                    }
                }
            }
        }
    }

    private func seatMarker(_ seat: SeatPosition, functions: [SeatFunction], length: CGFloat) -> some View {
        let active = functions.first { seats[seat][$0].map { $0 != .off } == true }
        let tint: Color = active == .heating ? .orange : .cyan
        return Menu {
            ForEach(functions, id: \.self) { function in
                let control = VehicleControl.seat(seat, function)
                VehicleControlButton(model: model, control: control) { _, action in
                    Label(action?.title ?? control.title, systemImage: control.symbol(nil))
                }
            }
        } label: {
            RoundedRectangle(cornerRadius: length * 0.024)
                .fill(tint.opacity(active == nil ? 0 : 0.55))
                .overlay {
                    if let active {
                        Image(systemName: active == .heating ? "flame.fill" : "snowflake")
                            .font(.headline).foregroundStyle(.white)
                    }
                }
                .frame(width: length * 0.117, height: length * 0.142)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .disabled(functions.isEmpty || !model.available(.seats) || model.busy)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: active)
        .accessibilityHidden(true)
    }

    private func seatPanel(_ seat: SeatPosition, functions: [SeatFunction]) -> some View {
        VStack(spacing: 4) {
            Text(seat.title).font(.caption.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(spacing: 0) {
                ForEach(functions, id: \.self) { function in
                    let control = VehicleControl.seat(seat, function)
                    let tint: Color = function == .heating ? .orange : .blue
                    VehicleControlButton(model: model, control: control) { active, _ in
                        VStack(spacing: 2) {
                            ControlIcon(control: control, active: active, pending: model.isPending(control))
                                .font(.body.weight(.medium))
                                .foregroundStyle(active == true ? tint : Color.primary)
                            Text(model.statusText(for: control))
                                .font(.caption2).lineLimit(1).minimumScaleFactor(0.75)
                        }
                        .frame(width: 44, height: 44)
                        .background(active == true ? tint.opacity(0.18) : .clear, in: Circle())
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("seat.\(seat.rawValue).\(function.rawValue)")
                }
            }
            .dashboardGlass()
        }
        .frame(width: 88)
    }
}

struct CabinAirflow: View {
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animated)) { timeline in
            Canvas { context, size in
                let w = size.width, h = size.height
                let phase = animated ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6 : 0
                for vent in [-1.0, 1.0] {
                    let x = w * (0.5 + 0.18 * vent)
                    var path = Path()
                    path.move(to: CGPoint(x: w * 0.5, y: h * 0.34))
                    path.addCurve(to: CGPoint(x: x, y: h * 0.69),
                                  control1: CGPoint(x: x, y: h * 0.4),
                                  control2: CGPoint(x: w * 0.5, y: h * 0.57))
                    context.stroke(path, with: .linearGradient(
                        Gradient(colors: [.clear, .cyan, .white, .cyan, .clear]),
                        startPoint: CGPoint(x: x, y: h * 0.34), endPoint: CGPoint(x: x, y: h * 0.69)),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [w * 0.11, w * 0.05],
                                           dashPhase: -w * 0.16 * phase))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
