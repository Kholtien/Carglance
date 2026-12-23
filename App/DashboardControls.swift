import CarglanceCore
import AppIntents
import MapKit
import SwiftUI

extension View {
    @ViewBuilder
    func dashboardGlass(interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

extension VehicleSnapshot {
    var consumptionText: String {
        guard let consumptionPer100Km else { return "Unavailable" }
        let unit = SnapshotStore.distance
        return unit.consumption(per100Km: consumptionPer100Km).formatted(.number.precision(.fractionLength(1))) + " " + unit.consumptionSymbol
    }
}

struct CompanionShortcuts: View {
    var body: some View {
        ShortcutsLink().shortcutsLinkStyle(.automaticOutline)
    }
}

private struct SiriPhrases: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    private let appName = "Carglance"

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if model.snapshot?.range != nil {
                        Label("Check range in \(appName)", systemImage: "gauge.with.dots.needle.67percent")
                    }
                    if model.showsCharging {
                        Label("Check charging in \(appName)", systemImage: "bolt.fill")
                    }
                    if model.supports(.lock) || model.supports(.unlock) {
                        Label("Check lock in \(appName)", systemImage: "lock.fill")
                    }
                    if model.supports(.lock) {
                        Label("Lock my car with \(appName)", systemImage: "lock.fill")
                    }
                    if model.supports(.unlock) {
                        Label("Unlock my car with \(appName)", systemImage: "lock.open.fill")
                    }
                    if model.showsClimate {
                        Label("Open climate in \(appName)", systemImage: "snowflake")
                    }
                } header: {
                    Text("Say to Siri")
                } footer: {
                    Text("Siri requires device authentication for door controls and saved readings. Lock and unlock use your Control confirmations and PIN settings. Opening Climate doesn’t start it.")
                }
                Section { CompanionShortcuts() }
            }
            .navigationTitle("Siri Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.height(580), .large])
    }
}

private struct EnergyWidget: View {
    @ObservedObject var model: AppModel
    @State private var showingDetails = false
    private var charging: Bool { model.snapshot?.charging == true }
    private var historical: Bool { model.showingCache || (!model.demo && model.snapshot?.stale == true) }

    var body: some View {
        Button { showingDetails = true } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: charging ? "bolt.fill" : "chart.line.uptrend.xyaxis")
                        .foregroundStyle(.tint)
                    Text(charging ? (historical ? "Last: Charging" : "Charging") : "Energy")
                }
                    .font(.footnote.weight(.semibold))
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if charging, let reading = model.snapshot {
                        if historical {
                            Text("\(reading.updated, style: .relative) ago").font(.subheadline)
                        } else if let details = VehicleFormat.chargingDetails(power: reading.power, minutes: reading.fullMinutes) {
                            Text(details).font(.subheadline.weight(.semibold)).minimumScaleFactor(0.85)
                        } else if let battery = reading.battery {
                            Text(VehicleFormat.percent(battery))
                        } else {
                            Text("In progress").font(.subheadline)
                        }
                    } else if let consumption = model.snapshot?.consumptionPer100Km {
                        let unit = model.preference.distance
                        Text(unit.consumption(per100Km: consumption), format: .number.precision(.fractionLength(1)))
                        Text(unit.consumptionSymbol).font(.caption2).foregroundStyle(.secondary)
                    } else if let battery = model.snapshot?.battery {
                        Text(VehicleFormat.percent(battery))
                        Text("battery").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(VehicleFormat.range(model.snapshot?.range))
                    }
                }
                .font(.title3.bold().monospacedDigit())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 70, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .dashboardGlass(interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("car.energy")
        .sheet(isPresented: $showingDetails) {
            NavigationStack {
                List {
                    if let reading = model.snapshot {
                        if let battery = reading.battery {
                            LabeledContent("Battery", value: VehicleFormat.percent(battery))
                            ProgressView(value: battery, total: 100).tint(.green)
                        }
                        if let range = reading.range { LabeledContent("Estimated range", value: VehicleFormat.range(range)) }
                        if reading.consumptionPer100Km != nil {
                            LabeledContent("Recent consumption", value: reading.consumptionText)
                        }
                        if let state = reading.charging {
                            LabeledContent(historical ? "Last charging state" : "Charging status",
                                           value: state ? "Charging" : "Not charging")
                        }
                        if charging {
                            if let power = reading.power { LabeledContent("Charging power", value: VehicleFormat.power(power)) }
                            if let minutes = reading.fullMinutes { LabeledContent("Time to full", value: VehicleFormat.time(minutes)) }
                        }
                        Text("Last reading \(reading.updated, style: .relative) ago").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("Energy")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingDetails = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }
}

extension VehicleControl {
    var title: String {
        switch self {
        case .locks: "Door locks"
        case .windows: "Windows"
        case .boot: "Boot"
        case .charging: "Charging"
        case .climate: "Climate"
        case .seat(_, let function): function.rawValue.capitalized
        }
    }

    func symbol(_ active: Bool?) -> String {
        switch self {
        case .locks: active == nil ? "lock.slash" : (active == true ? "lock.fill" : "lock.open.fill")
        case .windows: "car.window.left"
        case .boot: active == false ? "car.side.fill" : "car.side.rear.open.fill"
        case .charging: active == true ? "bolt.fill" : "bolt"
        case .climate: active == true ? "wind" : "fan.fill"
        case .seat(_, .heating): active == true ? "flame.fill" : "flame"
        case .seat(_, .cooling): "snowflake"
        }
    }

    func status(_ state: ReportedState, in snapshot: VehicleSnapshot?) -> String {
        switch state {
        case .hidden: return "Hidden"
        case .missing: return "Not reported"
        case .lastKnown(let value, _): return "Last: \(statusText(value, in: snapshot))"
        case .current(let active):
            return statusText(active, in: snapshot)
        }
    }

    private func statusText(_ active: Bool, in snapshot: VehicleSnapshot?) -> String {
        switch self {
        case .locks: return active ? "Locked" : "Unlocked"
        case .windows, .boot: return active ? "Open" : "Closed"
        case .charging: return active ? "Charging" : "Not charging"
        case .climate: return active ? "Running" : "Off"
        case let .seat(seat, function): return snapshot?.seats?[seat][function]?.title ?? "Unknown"
        }
    }
}

extension AppModel {
    func statusText(for control: VehicleControl) -> String {
        guard let target = target(for: control) else { return control.status(state(for: control), in: snapshot) }
        if !target.confirmed { return target.progress }
        if case .seat = control { return target.on ? "On" : "Off" }
        return control.status(.current(target.on), in: nil)
    }

    func isPending(_ control: VehicleControl) -> Bool { target(for: control)?.confirmed == false }

    func actions(for control: VehicleControl) -> [Command] {
        control.actions(state: state(for: control).currentValue, draft: climate, supported: supported).filter(accepts)
    }
}

/// Moves to the requested state as soon as a command starts, and back if the car doesn't confirm it.
struct ControlIcon: View {
    let control: VehicleControl
    let active: Bool?
    var pending = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let bounces = control != .windows && control.symbol(true) == control.symbol(false)
        Image(systemName: control.symbol(active))
            .overlay {
                if control == .windows {
                    WindowGlass(lowered: active.map { $0 ? 1 : 0 } ?? 0.5).opacity(0.4)
                }
            }
            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            .symbolEffect(.bounce, value: bounces && !reduceMotion ? active : nil)
            .symbolEffect(.pulse, options: .repeating, isActive: pending && !reduceMotion)
            .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: active)
    }
}

// Fills the opening in the car window symbol. The pane slides down into the door.
private struct WindowGlass: Shape {
    var lowered: CGFloat
    var animatableData: CGFloat {
        get { lowered }
        set { lowered = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let opening = Path { path in
            path.addLines([CGPoint(x: 0.14, y: 0.13), CGPoint(x: 0.5, y: 0.13), CGPoint(x: 0.86, y: 0.5), CGPoint(x: 0.14, y: 0.5)]
                .map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) })
            path.closeSubpath()
        }
        let pane = opening.offsetBy(dx: 0, dy: rect.height * 0.38 * lowered)
        return opening.intersection(pane)
    }
}

struct VehicleControlButton<Content: View>: View {
    @ObservedObject var model: AppModel
    let control: VehicleControl
    @ViewBuilder var label: (Bool?, Command?) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let report = model.state(for: control)
        let state = report.currentValue
        let target = model.target(for: control)
        let shown = target?.on ?? state
        let actions = model.actions(for: control)
        let ready = actions.contains(where: model.canSend)
        // Branch on the reading, not the target, so the icon keeps its identity and can animate.
        Group {
            if actions.isEmpty {
                // One-way control, such as windows this car can only close remotely.
                if state != nil, control == .windows || control == .boot {
                    Button {} label: { label(shown, nil) }
                        .disabled(true)
                        .accessibilityLabel(control.title)
                        .accessibilityHint("This car doesn’t accept the next step remotely.")
                }
            } else if state != nil, let action = actions.first {
                Button { model.request(action) } label: { label(shown, target == nil ? action : nil) }
                    .disabled(!ready)
                    .accessibilityLabel(target == nil ? action.title : control.title)
            } else if model.refreshing, report == .missing, target == nil, !ready {
                ProgressView().frame(minHeight: 44)
                    .accessibilityLabel("Refreshing \(control.title.lowercased())")
            } else {
                Menu {
                    if report == .hidden {
                        Button("View lock status", systemImage: "lock.shield") {
                            Task { await model.showPrivateStatus() }
                        }
                    }
                    if case .lastKnown(_, let date) = report {
                        Text("Last reported \(date.formatted())")
                    }
                    Button("Refresh status", systemImage: "arrow.clockwise") {
                        Task { await model.refresh() }
                    }
                    .disabled(model.refreshing)
                    Divider()
                    ForEach(actions, id: \.title) { action in
                        Button(action.title) { model.request(action) }
                            .disabled(!model.canSend(action))
                    }
                } label: { label(shown, nil) }
                .accessibilityLabel("\(control.title) actions")
            }
        }
        .accessibilityValue(model.statusText(for: control))
        .disabled(target == nil && (model.busy || model.showPIN || model.confirmation != nil))
        .allowsHitTesting(target == nil)
        .animation(reduceMotion ? nil : .smooth(duration: 0.24), value: shown)
    }
}

struct VehicleControlRow: View {
    @ObservedObject var model: AppModel
    let control: VehicleControl

    var body: some View {
        VehicleControlButton(model: model, control: control) { state, action in
            LabeledContent {
                Text(model.statusText(for: control)).foregroundStyle(.secondary)
            } label: {
                Label { Text(action?.title ?? control.title) } icon: {
                    ControlIcon(control: control, active: state, pending: model.isPending(control))
                }
                .foregroundStyle(.tint)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SeatControls: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(SeatPosition.allCases, id: \.self) { seat in
                let functions = SeatFunction.allCases.filter {
                    model.snapshot?.seats?.supports($0, at: seat) == true
                }
                if !functions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(seat.title) seat").font(.headline)
                        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 10))
                        layout {
                            ForEach(functions, id: \.self) { function in
                                let control = VehicleControl.seat(seat, function)
                                VehicleControlButton(model: model, control: control) { active, _ in
                                    let tint: Color = function == .heating ? .orange : .blue
                                    HStack(spacing: 8) {
                                        ControlIcon(control: control, active: active, pending: model.isPending(control))
                                            .font(.title3).foregroundStyle(active == true ? tint : .secondary)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(control.title).font(.subheadline.weight(.medium))
                                            Text(model.statusText(for: control)).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 56)
                                    .background(active == true ? tint.opacity(0.16) : Color(uiColor: .tertiarySystemFill),
                                                in: RoundedRectangle(cornerRadius: 16))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("seat.\(seat.rawValue).\(function.rawValue)")
                            }
                        }
                    }
                }
            }
            if !model.available(.seats) && !model.refreshing {
                Text(model.explanation(.seats)).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CarWidgetLayout: Layout {
    let climateIndex: Int?
    let minimumWidth: CGFloat
    let singleColumn: Bool
    private let gap: CGFloat = 12

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        let wide = !singleColumn && width >= minimumWidth * 2 + gap && subviews.count > 1
        let column = wide ? (width - gap) / 2 : width
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: column, height: nil)) }
        // Climate spans two rows. Fill the next free column, growing rows for Dynamic Type.
        var row: CGFloat = 72
        for (index, size) in sizes.enumerated() {
            row = max(row, index == climateIndex ? (size.height - gap) / 2 : size.height)
        }
        var left: CGFloat = 0, right: CGFloat = 0
        return sizes.enumerated().map { index, size in
            let full = !wide || (index == sizes.count - 1 && left == right)
            let onLeft = full || left <= right
            let y = onLeft ? left : right
            let height = full ? size.height : (index == climateIndex ? 2 * row + gap : row)
            let frame = CGRect(x: onLeft ? 0 : column + gap, y: y, width: full ? width : column, height: height)
            if onLeft { left = frame.maxY + gap } else { right = frame.maxY + gap }
            return frame
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? minimumWidth
        let rows = frames(width: width, subviews: subviews)
        return CGSize(width: width, height: rows.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       proposal: ProposedViewSize(frame.size))
        }
    }
}

struct CarSummaryWidgets: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var minimumWidth = 160
    @State private var showingShortcuts = false
    @State private var dragScope = UUID().uuidString
    @State private var target: HomeWidget?

    var body: some View {
        let widgets = model.preference.widgetOrder.filter(model.shows)
        CarWidgetLayout(climateIndex: widgets.firstIndex(of: .climate), minimumWidth: minimumWidth,
                        singleColumn: typeSize.isAccessibilitySize) {
            ForEach(widgets, id: \.self) { item in
                widget(item)
                    .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 22))
                    .draggable(dragScope + item.rawValue) {
                        Label(item.title, systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                            .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .dropDestination(for: String.self) { values, _ in
                        target = nil
                        guard values.count == 1, let source = widgets.first(where: { dragScope + $0.rawValue == values[0] }),
                              source != item else { return false }
                        model.swapWidgets(source, item)
                        return true
                    } isTargeted: { active in
                        if active { target = item }
                        else if target == item { target = nil }
                    }
                    .overlay {
                        if target == item {
                            RoundedRectangle(cornerRadius: 22).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false)
                        }
                    }
                    .accessibilityActions {
                        ForEach(widgets.filter { $0 != item }, id: \.self) { other in
                            Button("Swap with \(other.title)") { model.swapWidgets(item, other) }
                        }
                    }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: widgets)
        .sheet(isPresented: $showingShortcuts) { SiriPhrases(model: model) }
    }

    @ViewBuilder private func widget(_ item: HomeWidget) -> some View {
        switch item {
        case .climate: HomeClimate(model: model)
        case .energy: EnergyWidget(model: model)
        case .location: LocationWidget(model: model)
        case .schedule:
            Button { model.navigate(to: .charging) } label: {
                SummaryLabel(title: item.title, icon: "clock",
                             subtitle: model.schedule?.summary ?? model.snapshot?.chargeSchedule?.title ?? "View schedule")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("car.schedule")
        case .shortcuts:
            Button { showingShortcuts = true } label: {
                SummaryLabel(title: "Siri Shortcuts", icon: "waveform", subtitle: "View phrases")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("car.shortcuts")
        }
    }
}

private struct SummaryLabel: View {
    let title: String
    let icon: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(.tint)
                Text(title)
            }
            .font(.footnote.weight(.semibold))
            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 70, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .dashboardGlass(interactive: true)
    }
}

private struct LocationWidget: View {
    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Button {
            if model.location != nil || model.locationError != nil || !model.available(.location) {
                model.navigate(to: .location)
            } else if model.locating {
                model.cancelLocationRefresh()
            } else {
                model.loadLocation()
            }
        } label: {
            if let position = model.location, phase == .active {
                VStack(spacing: 0) {
                    PositionMap(position: position, expanded: false)
                        .frame(minHeight: 48)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    HStack(spacing: 4) {
                        Image(systemName: "location.fill").foregroundStyle(.tint)
                        if model.demo { Text("Sample location") }
                        else {
                            ViewThatFits(in: .horizontal) {
                                Text("Location · \(position.received, style: .relative) ago").fixedSize()
                                Text("\(position.received, style: .relative) ago")
                            }
                        }
                    }
                    .font(.caption.weight(.medium))
                    .padding(.vertical, 5)
                }
                .frame(maxWidth: .infinity, minHeight: 70, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .contentShape(Rectangle())
                .dashboardGlass(interactive: true)
                .privacySensitive()
                .accessibilityLabel("Last known location, retrieved \(position.received, style: .relative) ago")
            } else {
                SummaryLabel(title: "Location", icon: "mappin.and.ellipse", subtitle: subtitle)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("car.location")
    }

    private var subtitle: String {
        if model.locating { return "Cancel lookup" }
        if model.locationError != nil { return "View issue" }
        if !model.available(.location) { return model.refreshing ? "Checking…" : "View details" }
        return "Show map"
    }
}

struct HomeClimate: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var running: Bool { model.climateState.currentValue == true }
    private var enabled: Bool { model.available(.climate) && !model.busy && !model.showPIN }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { model.detail = .climate } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Image(systemName: running ? "wind" : "snowflake").foregroundStyle(.tint)
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        Text("Climate").fontWeight(.semibold)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                    HStack(spacing: 4) {
                        if let cabin = model.snapshot?.cabin {
                            Text("\(cabin, specifier: "%.0f")°C inside")
                        }
                        if model.supports(.climate) {
                            if model.snapshot?.cabin != nil { Text("·") }
                            Text(model.refreshing && model.climateState == .missing ? "Checking…" : model.statusText(for: .climate))
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.openClimate")
            if !model.supports(.climate) {
                Text("Seat controls").font(.subheadline).foregroundStyle(.secondary)
            } else if !model.available(.climate) && !model.refreshing {
                Button("Refresh") { Task { await model.refresh() } }
                    .frame(minHeight: 44)
            } else if running {
                if let target = model.snapshot?.target {
                    Text("Set to \(target, specifier: "%.0f")°C").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                climateButton.frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        ClimateTemperature(model: model).disabled(!enabled)
                        Spacer(minLength: 0)
                        duration
                        climateButton
                    }
                    VStack(spacing: 4) {
                        ClimateTemperature(model: model).disabled(!enabled)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 4) { duration; Spacer(minLength: 0); climateButton }
                            VStack(spacing: 4) { duration; climateButton }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .dashboardGlass()
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: running)
        .onChange(of: model.climate) { _, _ in model.save() }
    }

    private var duration: some View {
        Menu {
            Picker("Duration", selection: $model.climate.duration) {
                ForEach(ClimateDraft.durations, id: \.self) { Text("\($0) min").tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(model.climate.duration) min").font(.footnote)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .frame(minHeight: 44)
            .fixedSize()
        }
        .disabled(!enabled)
        .accessibilityIdentifier("home.duration")
    }

    private var climateButton: some View {
        ClimatePowerButton(model: model)
            .accessibilityIdentifier(model.climateState.currentValue.map { $0 ? "home.stopClimate" : "home.startClimate" } ?? "home.chooseClimate")
    }
}

struct ClimatePowerButton: View {
    @ObservedObject var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VehicleControlButton(model: model, control: .climate) { state, _ in
            Image(systemName: state == nil ? "ellipsis" : "power")
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .symbolEffect(.bounce, value: reduceMotion ? nil : state)
                .symbolEffect(.pulse, options: .repeating, isActive: model.isPending(.climate) && !reduceMotion)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(state == true ? Color(uiColor: .systemIndigo) : Color.accentColor, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!model.available(.climate))
    }
}

private struct PositionMap: View {
    let position: VehiclePosition
    let expanded: Bool

    var body: some View {
        let center = CLLocationCoordinate2D(latitude: position.point.latitude, longitude: position.point.longitude)
        let span: CLLocationDistance = expanded ? 700 : 260
        let region = MKCoordinateRegion(center: center, latitudinalMeters: span, longitudinalMeters: span)
        Map(initialPosition: .region(region), interactionModes: expanded ? [.pan, .zoom] : []) {
            if expanded {
                Marker("Last known position", systemImage: "car.fill", coordinate: center)
            } else {
                Annotation("Vehicle", coordinate: center) {
                    Image(systemName: "car.fill").font(.caption.bold()).foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.accentColor, in: Circle())
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                }.annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .id(position.received)
        .privacySensitive()
    }
}

struct VehicleLocation: View {
    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if let position = model.location, phase == .active {
            LabeledContent(model.demo ? "Sample location" : "Retrieved",
                           value: position.received.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline)
        }
        if model.locating {
            ProgressView("Checking vehicle location…")
            Button("Cancel", action: model.cancelLocationRefresh)
        } else {
            if let error = model.locationError { Text(error).font(.footnote).foregroundStyle(.orange) }
            if model.available(.location) {
                Button(model.location == nil ? "Show map" : "Refresh location", action: model.loadLocation)
            } else if model.refreshing {
                ProgressView("Checking vehicle access…")
            } else {
                Text(model.explanation(.location)).font(.footnote).foregroundStyle(.secondary)
                Button("Refresh vehicle access") { Task { await model.refresh() } }
            }
        }
        if let error = model.positionStorageError { Text(error).font(.footnote).foregroundStyle(.orange) }
        if model.location != nil || model.positionStorageError != nil {
            Button("Forget location", role: .destructive, action: model.forgetLocation)
        }
        if let position = model.location, phase == .active {
            PositionMap(position: position, expanded: true)
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            Text("\(position.point.latitude, specifier: "%.5f"), \(position.point.longitude, specifier: "%.5f")")
                .font(.footnote.monospacedDigit()).privacySensitive()
        }
    }
}
