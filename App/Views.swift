import SwiftUI
import CarglanceCore

private struct TabArtwork: Equatable {
    let vehicle: VehicleArtwork
    let paint: VehiclePaint
    let picture: UIImage?
}

struct RootView: View {
    @ObservedObject var model: AppModel
    @Environment(\.scenePhase) private var phase
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.colorScheme) private var scheme
    @State private var showingConfirmation = false
    @State private var tabCar: UIImage?
    var body: some View {
        Group {
            if model.needsConnection { ConnectView(model: model) }
            else { tabs }
        }
        .onChange(of: phase, initial: true) { _, new in
            if new == .active { model.startForeground() } else { model.suspend() }
            if new == .background { model.enterBackground() }
        }
        .onReceive(NotificationCenter.default.publisher(for:ShortcutRoute.notification)) { _ in model.consumeShortcut() }
    }

    private var tabs: some View {
        TabView(selection: $model.tab) {
            home
                .tabItem { Label { Text("Car") } icon: { carTabIcon } }
                .tag(MainTab.car)
            NavigationStack {
                HistoryView(model: model)
            }
            .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
            .tag(MainTab.history)
            NavigationStack {
                DetailView(model: model, detail: .settings)
            }
            .tabItem { Label("Settings", systemImage: "gearshape") }
            .tag(MainTab.settings)
        }
        .onChange(of: TabArtwork(vehicle: model.selected.artwork, paint: model.paint, picture: model.picture), initial: true) { _, art in
            guard let image = art.vehicle == .saloon ? art.paint.exterior : art.picture else { tabCar = nil; return }
            let size = CGSize(width: 36, height: 36 * image.size.height / image.size.width)
            tabCar = UIGraphicsImageRenderer(size: size).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        .sheet(isPresented:$model.showLayouts) { LayoutSheet(model:model) }
        .sheet(isPresented:$model.showConnect) { ConnectView(model:model) }
        .sheet(isPresented:$model.showPIN) { PINView(model:model) }
        .sheet(item: $model.widgetReview, onDismiss: model.finishWidgetReview) { control in
            WidgetReview(model: model, control: control, confirm: model.confirmWidgetAction)
        }
        .onChange(of: model.confirmation) { _, command in showingConfirmation = command != nil }
        .alert("\(model.confirmation?.title ?? "Confirm") for \(model.selected.name)?",
               isPresented: $showingConfirmation, presenting: model.confirmation) { action in
            Button("Cancel", role: .cancel) {
                Task { @MainActor in
                    if model.confirmation == action { model.confirmation = nil }
                }
            }
            Button(action.title,role:action.sensitive ? .destructive : nil) { model.approve(action) }
        } message: { Text(confirmationMessage($0)) }
    }

    private func confirmationMessage(_ action: Command) -> String {
        let caution = "Only continue if it’s safe to \(action.title.lowercased())."
        if model.demo { return "This changes only the demo vehicle." }
        if model.hasSavedPIN { return "This will use the saved control PIN. \(caution)" }
        if action.sensitive {
            return model.requiresPIN ? "\(caution) Device authentication and your control PIN are required." :
                "\(caution) Device authentication is required."
        }
        return model.requiresPIN ? "Enter your control PIN after confirming." : "The command is sent once."
    }

    private var carTabIcon: Image {
        if let tabCar {
            return Image(uiImage: tabCar).renderingMode(.original)
        }
        return Image(systemName: "car.side.fill")
    }

    @ViewBuilder private var home: some View {
        if size == .compact {
            NavigationStack(path: Binding(get: { model.detail.map { [$0] } ?? [] }, set: { model.detail = $0.last })) {
                sidebar.navigationDestination(for: Detail.self) { detail in
                    DetailView(model: model, detail: detail, fromHome: true)
                }
            }
        } else {
            NavigationSplitView {
                sidebar
            } detail: {
                DetailView(model: model, detail: model.detail ?? .status, fromHome: true)
            }
            .navigationSplitViewStyle(.balanced)
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                header
                if !model.refreshing, let error = model.message.nilIfEmpty { Label(error,systemImage:"exclamationmark.circle").font(.footnote).foregroundStyle(.orange).accessibilityLabel(error) }
                if model.snapshot == nil && !model.demo && model.capabilities.isEmpty {
                    if !model.vehicles.isEmpty { CarSummaryWidgets(model: model) }
                    if model.refreshing {
                        ProgressView(model.vehicles.isEmpty ? "Loading vehicles…" : "Reading vehicle status…")
                            .frame(maxWidth: .infinity, minHeight: 110)
                    } else {
                        HStack(spacing: 20) {
                            Button("Refresh") { Task { await model.refresh() } }
                            Button("Settings") { model.tab = .settings }
                        }
                        .buttonStyle(.bordered)
                    }
                } else { HomeView(model: model) }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .refreshable { await model.refresh() }
        .background {
            let sky = scheme == .dark ? Color(red: 0.11, green: 0.21, blue: 0.32) : Color(red: 0.68, green: 0.81, blue: 0.94)
            let floor = Color(uiColor: .systemGroupedBackground)
            LinearGradient(stops: [
                .init(color: sky, location: 0),
                .init(color: scheme == .dark ? sky.opacity(0.55) : .white, location: 0.35),
                .init(color: sky.opacity(0.65), location: 0.64),
                .init(color: floor, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .background(floor)
            .ignoresSafeArea()
        }
        .navigationTitle(model.selected.name)
        .toolbar {
            ToolbarItem(placement:.topBarTrailing) { Button { model.showLayouts = true } label: { Label("More",systemImage:"ellipsis.circle") } }
            ToolbarItem(placement:.topBarTrailing) {
                if model.refreshing { ProgressView().accessibilityLabel("Refreshing status") }
                else { Button { Task { await model.refresh() } } label: { Label("Refresh",systemImage:"arrow.clockwise") } }
            }
        }
    }
    private var header: some View {
        HStack(spacing: 8) {
            if model.demo {
                Image(systemName: "info.circle")
                Text("Demo mode").fontWeight(.semibold)
                Text("· Sample data").foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !Providers.available.isEmpty {
                    Button("Connect") { model.showConnect = true }
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                }
            } else {
                if let reading = model.snapshot {
                    if let power = reading.vehiclePower {
                        Text("Power \(power.title.lowercased())")
                        Divider().frame(height: 14)
                    }
                    if model.showingCache || reading.stale {
                        Text("Saved \(reading.updated, style: .relative) ago").foregroundStyle(.secondary)
                    } else {
                        Text("Updated \(reading.updated, style: .time)").foregroundStyle(.secondary)
                    }
                } else if !model.vehicles.isEmpty { Text(model.selected.model) }
                Spacer()
                if model.vehicles.count > 1 {
                    Menu {
                        ForEach(model.vehicles) { car in
                            Button(car.name) { Task { await model.select(car) } }
                        }
                    } label: { Label("Vehicle", systemImage: "chevron.down") }
                    .disabled(model.busy || model.refreshBusy)
                }
            }
        }
        .font(.subheadline)
    }
}

private extension String { var nilIfEmpty: String? { isEmpty ? nil : self } }

struct HomeView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var controlsFirst: Bool { model.preference.layout == .controls }
    @State private var controlPage: Int? = 0

    var body: some View {
        VStack(spacing: 16) {
            switch model.preference.layout {
            case .car:
                vehicle
                actions
            case .range:
                Text("Estimated range").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                energy
                actions
                vehicle
            case .controls:
                if !quickActions.isEmpty { Text("Controls").font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading) }
                actions
                CarSummaryWidgets(model: model)
                vehicle
            }
            if !controlsFirst { CarSummaryWidgets(model: model) }
            if let state = model.result { CommandStatus(model: model, state: state) }
            detailLink(.status, summary: vehicleSummary)
            if model.showsCharging { detailLink(.charging, summary: chargingStatus) }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.preference.layout)
    }

    private func chargingSummary(_ reading: VehicleSnapshot, active: Bool) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        return Button { model.navigate(to: .charging) } label: {
            layout {
                Image(systemName: active ? "bolt.fill" : "clock")
                    .foregroundStyle(active ? Color.green : Color.secondary)
                Text(active ? "Charging" : "Last: Charging").fontWeight(.semibold)
                if !active {
                    Text("\(reading.updated, style: .relative) ago")
                } else {
                    if let minutes = reading.fullMinutes {
                        Text("\(VehicleFormat.time(minutes)) left").monospacedDigit()
                    }
                    if let power = reading.power { Text(VehicleFormat.power(power)).monospacedDigit() }
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("car.chargingSummary")
    }

    private var vehicle: some View {
        VStack(spacing: 6) {
            if model.preference.layout != .range { energy }
            if let reading = model.snapshot, reading.charging == true {
                TimelineView(.explicit([reading.updated, reading.staleAt])) { frame in
                    let active = model.demo || (!model.showingCache && frame.date < reading.staleAt && reading.isActivelyCharging)
                    VStack(spacing: 6) {
                        carImage(charging: active)
                        chargingSummary(reading, active: active)
                    }
                }
            } else {
                carImage(charging: false)
            }
        }
    }

    private func carImage(charging: Bool) -> some View {
        VehicleImage(vehicle: model.selected, paint: model.paint, picture: model.picture, transitionSource: true)
            .background {
                if charging && model.tab == .car && model.detail == nil {
                    ChargingGlow()
                }
            }
            .frame(maxWidth: model.preference.layout == .car ? 376 : 240)
            .padding(.horizontal, model.preference.layout == .car ? 28 : 0)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("dashboard.vehicle")
    }

    private var energy: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) :
            AnyLayout(HStackLayout(spacing: 8))
        return layout {
            DashboardRange(range: model.snapshot?.range, battery: model.snapshot?.battery, fuel: model.snapshot?.fuelPercent,
                           unit: model.preference.distance)
            VStack(alignment: textSize.isAccessibilitySize ? .leading : .trailing, spacing: 4) {
                if let locked = model.lockState.currentValue {
                    Label(locked ? "Locked" : "Unlocked", systemImage: locked ? "lock.fill" : "lock.open.fill")
                        .fontWeight(.medium)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: locked)
                } else if case .lastKnown(_, let date) = model.lockState {
                    Text("\(model.statusText(for: .locks)) · \(date, style: .relative) ago")
                }
                if let open = model.snapshot?.doors {
                    Text(open ? "Door open" : "Doors closed").foregroundStyle(open ? .orange : .secondary)
                }
            }
            .font(.caption)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var actions: some View {
        if !quickActions.isEmpty {
            if #available(iOS 26.0, *) {
                GlassEffectContainer(spacing: 6) { actionStrip }
                    .clipped()
            } else {
                actionStrip
            }
        }
    }

    private enum QuickAction: CaseIterable { case doors, boot, flash, find, windows, climate, location }

    private var quickActions: [QuickAction] {
        QuickAction.allCases.filter { item in
            switch item {
            case .doors: !model.actions(for: .locks).isEmpty
            case .boot: model.supports(.boot)
            case .flash: model.supports(.flash)
            case .find: model.supports(.find)
            case .windows: model.supports(.windows)
            case .climate: model.showsClimate
            case .location: model.supports(.location)
            }
        }
    }

    @ViewBuilder private func quickAction(_ item: QuickAction) -> some View {
        switch item {
        case .doors: quickControl(.locks)
        case .boot: quickControl(.boot)
        case .flash:
            action("Flash", "headlight.high.beam.fill", .flash, enabled: model.available(.flash)) { model.request(.flash) }
        case .find:
            action("Find car", "light.beacon.max", .find, enabled: model.available(.find)) { model.request(.find) }
        case .windows: quickControl(.windows)
        case .climate:
            if model.climate.preset && model.supports(.climate) {
                quickControl(.climate)
            } else {
                action("Climate", "snowflake", .climate, enabled: true) { model.navigate(to: .climate) }
            }
        case .location:
            action("Locate", "location.fill", .location, enabled: model.available(.location)) { model.navigate(to: .location) }
        }
    }

    private var actionStrip: some View {
        let items = quickActions
        let pageCount = (items.count + 3) / 4
        return VStack(spacing: 3) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(0..<pageCount, id: \.self) { page in
                        let group = Array(items.dropFirst(page * 4).prefix(4))
                        let count = min(group.count, textSize.isAccessibilitySize ? 2 : 4)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: count), spacing: 10) {
                            ForEach(group, id: \.self) { quickAction($0) }
                        }
                        .padding(.horizontal, 5)
                        .containerRelativeFrame(.horizontal)
                        .id(page)
                    }
                }
                .scrollTargetLayout()
                .padding(.vertical, 6)
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $controlPage)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("dashboard.controls")
            .onChange(of: items) { controlPage = 0 }
            if pageCount > 1 {
                HStack(spacing: 5) {
                    ForEach(0..<pageCount, id: \.self) { page in
                        Capsule().fill(.secondary.opacity(controlPage == page ? 1 : 0.35))
                            .frame(width: controlPage == page ? 14 : 5, height: 5)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func quickControl(_ control: VehicleControl) -> some View {
        let inert = model.actions(for: control).isEmpty
        return VehicleControlButton(model: model, control: control) { state, command in
            VStack(spacing: 5) {
                ControlIcon(control: control, active: state, pending: model.isPending(control))
                    .font(controlsFirst ? .title : .title2)
                    .foregroundStyle(inert ? Color.secondary : state == true && (control == .boot || control == .windows) ? .accentColor : .primary)
                Text(control == .locks ? "Doors" : control.title).font(.caption.weight(.semibold))
                    .foregroundStyle(inert ? .secondary : .primary)
                Text(model.statusText(for: control)).font(.caption2).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.78)
            .frame(maxWidth: .infinity, minHeight: controlsFirst ? 88 : 72)
            .contentShape(Rectangle())
            .dashboardGlass(interactive: command.map { model.available($0.feature) } ?? true)
        }
        .buttonStyle(.plain)
    }

    private func action(_ title: String, _ icon: String, _ feature: Feature, enabled: Bool,
                        _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 9) {
                Image(systemName: icon).font(controlsFirst ? .title : .title2)
                Text(title).font(.caption.weight(.medium))
            }
            .frame(maxWidth: .infinity, minHeight: controlsFirst ? 88 : 72)
            .contentShape(Rectangle())
            .dashboardGlass(interactive: enabled)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityLabel("\(title), \(enabled ? "available" : model.explanation(feature))")
    }

    private var vehicleSummary: String {
        if model.snapshot?.bootOpen == true { return "Boot open" }
        if model.snapshot?.doors == true { return "Door open" }
        if model.snapshot?.windows == true { return "Window open" }
        return model.snapshot?.doors == false ? "Doors closed" : "View details"
    }

    private func detailLink(_ detail: Detail, summary: String) -> some View {
        Button { model.navigate(to: detail) } label: {
            HStack(spacing: 12) {
                Image(systemName: detail.icon).foregroundStyle(.tint).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(detail.title).fontWeight(.medium)
                    if textSize.isAccessibilitySize { Text(summary).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if !textSize.isAccessibilitySize {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("car.\(detail.rawValue)")
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 22))
    }
    private var chargingStatus: String {
        VehicleFormat.status(model.snapshot?.charging, yes: "Charging", no: "Not charging")
    }
}

struct VehicleImage: View {
    let vehicle: Vehicle
    let paint: VehiclePaint
    var picture: UIImage?
    var transitionSource = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder var body: some View {
        if transitionSource && vehicle.artwork == .saloon && !reduceMotion {
            CarTransitionEndpoint(pose: .exterior, paint: paint) {
                artwork.accessibilityIdentifier("dashboard.vehicle")
            }
                .aspectRatio(1320.0 / 648, contentMode: .fit)
        } else {
            artwork
        }
    }

    private var artwork: some View {
        let image = vehicle.artwork == .saloon ? paint.image() : picture.map(Image.init(uiImage:)) ?? Image(systemName: "car.side.fill")
        return ZStack {
            image.resizable().scaledToFit().id(vehicle.artwork == .saloon ? paint.rawValue : "\(picture != nil)").transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: paint)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: picture)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(vehicle.artwork == .saloon ? "\(paint.title) \(vehicle.model)" : vehicle.model)
    }
}

private struct PaintSelector: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent("Car color", value: model.paint.title)
            HStack(spacing: 4) {
                ForEach(VehiclePaint.allCases, id: \.self) { paint in
                    Button { model.choosePaint(paint) } label: {
                        Circle()
                            .fill(color(paint).gradient)
                            .overlay { Circle().stroke(.primary.opacity(0.22), lineWidth: 1) }
                            .frame(width: 32, height: 32)
                            .overlay {
                                if model.paint == paint {
                                    Image(systemName: "checkmark").bold()
                                        .foregroundStyle(paint == .white || paint == .silver ? .black : .white)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(paint.title)
                    .accessibilityAddTraits(paint == model.paint ? .isSelected : [])
                }
            }
        }
    }

    private func color(_ paint: VehiclePaint) -> Color {
        switch paint {
        case .silver: Color(white: 0.73)
        case .white: .white
        case .black: Color(white: 0.13)
        case .blue: Color(red: 0.06, green: 0.32, blue: 0.6)
        case .red: Color(red: 0.68, green: 0.07, blue: 0.17)
        }
    }
}

private struct DashboardRange: View {
    let range: Double?
    let battery: Double?
    var fuel: Double?
    let unit: DistanceUnit
    @ScaledMetric(relativeTo: .largeTitle) private var rangeSize = 92
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let range {
                Text(VehicleFormat.integer(unit.value(kilometres: range)))
                    .font(.system(size: min(rangeSize, 116), weight: .light))
                    .tracking(-2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.48)
                    .contentTransition(reduceMotion ? .identity : .numericText(value: range))
                    .accessibilityLabel("Estimated range: \(VehicleFormat.range(range, unit: unit))")
                    .accessibilityIdentifier("dashboard.range")
            }
            VStack(alignment: .leading, spacing: 5) {
                if let battery {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "batteryblock").font(.subheadline)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(VehicleFormat.percent(battery))
                                .font(.body.weight(.medium)).monospacedDigit()
                            ProgressView(value: min(100, max(0, battery)), total: 100)
                                .tint(battery <= 15 ? .orange : .green)
                                .frame(width: 46)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Battery: \(VehicleFormat.percent(battery))")
                    .accessibilityIdentifier("dashboard.battery")
                }
                if let fuel {
                    Label(VehicleFormat.percent(fuel), systemImage: "fuelpump")
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                        .accessibilityLabel("Fuel: \(VehicleFormat.percent(fuel))")
                }
                if range != nil {
                    Text(unit.symbol).font(.title2.weight(.light)).accessibilityHidden(true)
                }
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChargingGlow: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isLuminanceReduced) private var dimmed
    @State private var visible = false

    var body: some View {
        let moving = visible && phase == .active && !reduceMotion && !dimmed
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { frame in
            let time = frame.date.timeIntervalSinceReferenceDate
            let pulse = moving ? 0.5 - 0.5 * cos(time * 2 * .pi / 2.8) : 0.5
            GeometryReader { bounds in
                let intensity = (scheme == .dark ? 0.65 : 0.55) + pulse * 0.32
                let green = Color(red: 0.02, green: 0.91, blue: 0.38)
                Ellipse()
                    .fill(EllipticalGradient(stops: [
                        .init(color: green.opacity(intensity), location: 0),
                        .init(color: green.opacity(intensity * 0.65), location: 0.46),
                        .init(color: green.opacity(0), location: 1)
                    ], endRadiusFraction: 0.5))
                    .frame(width: bounds.size.width * (0.84 + 0.16 * pulse),
                           height: bounds.size.height * (0.32 + 0.12 * pulse))
                    .rotationEffect(.degrees(-4))
                    .position(x: bounds.size.width * 0.5, y: bounds.size.height * 0.915)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

struct LayoutSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Home layout") {
                    ForEach(HomeLayout.allCases) { layout in
                        Button { model.choose(layout) } label: { HStack { Label(layout.title,systemImage:layout.icon); Spacer(); if model.preference.layout == layout { Image(systemName:"checkmark").foregroundStyle(.blue) } } }
                    }
                }
                let offered = model.preference.widgetOrder.filter(model.offers)
                if !offered.isEmpty {
                    Section {
                        ForEach(offered, id: \.self) { widget in
                            Toggle(widget.title, isOn: Binding(
                                get: { model.shows(widget) },
                                set: { model.setVisible($0, for: widget) }
                            ))
                        }
                    } header: {
                        Text("Home widgets")
                    } footer: {
                        Text("On Car, touch and hold a widget, then drag it onto another to swap positions. Turning off Location removes the saved pin.")
                    }
                }
                Section { Button("Settings") { model.showLayouts = false; model.tab = .settings } }
            }.navigationTitle("More").toolbar { ToolbarItem(placement:.cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct CommandStatus: View {
    @ObservedObject var model: AppModel
    var state: CommandState
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            let prefix = model.demo ? "Demo · " : ""
            let title = model.command.map { "\($0.title) · " } ?? ""
            Label("\(prefix)\(title)\(state.title)",systemImage:state == .confirmed ? "checkmark.circle" : "exclamationmark.circle").font(.headline)
            if case .rejected(let reason) = state { Text(reason).font(.footnote) }
            if state == .unconfirmed { Text("The vehicle has not confirmed this action. The last reading is unchanged.").font(.footnote); Button("Check status") { Task { await model.checkStatus() } } }
            if let updated = model.snapshot?.updated { Text("Last reading: \(updated.formatted())").font(.caption).foregroundStyle(.secondary) }
        }.padding().frame(maxWidth:.infinity,alignment:.leading)
            .background((state == .confirmed ? Color.green : .orange).opacity(0.10),in:RoundedRectangle(cornerRadius:14))
    }
}

struct DetailView: View {
    @ObservedObject var model: AppModel
    var detail: Detail
    var fromHome = false
    @Environment(\.horizontalSizeClass) private var size

    var body: some View {
        if detail == .climate {
            ClimateView(model: model)
        } else if detail == .status {
            VehicleStatusView(model: model)
        } else {
            form
        }
    }

    private var form: some View {
        Form {
            if detail != .location && (size == .compact || !fromHome) && model.snapshot != nil {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.selected.name).font(.headline)
                        Text(model.demo ? "Demo mode" : model.selected.model)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VehicleImage(vehicle: model.selected, paint: model.paint, picture: model.picture)
                        .frame(maxWidth: 156)
                        .accessibilityHidden(true)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if !model.refreshing, !model.message.isEmpty {
                Label(model.message, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            }
            switch detail {
            case .climate, .status: EmptyView()
            case .charging:
                Section("Charging") {
                    if model.supports(.charging) {
                        VehicleControlRow(model: model, control: .charging)
                    } else {
                        row("Status", VehicleFormat.status(model.snapshot?.charging, yes: "Charging", no: "Not charging"))
                    }
                    if let battery = model.snapshot?.battery { row("Battery", VehicleFormat.percent(battery)) }
                    if let power = model.snapshot?.power { row("Power", VehicleFormat.power(power)) }
                    if let minutes = model.snapshot?.fullMinutes { row("Time to full", VehicleFormat.time(minutes)) }
                }
                if let state = model.result, model.command?.feature == .charging {
                    CommandStatus(model: model, state: state)
                }
                if model.offers(.schedule) { ChargeScheduleSection(model: model) }
            case .location:
                Section(model.selected.name) { VehicleLocation(model: model) }
                Section {
                    Text(model.demo ? "Sample data only. No position is saved." :
                         model.shows(.location) ?
                         "Each refresh requires device authentication. Only the last position is saved on this iPhone and shown on Car when you reopen the app. Forget it here or hide the Location widget to remove it." :
                         "The Location widget is off. The map is cleared when you leave the app. Refreshing locates the car, not your iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            case .settings:
                Section("Connection") {
                    if model.vehicles.count > 1 {
                        ForEach(model.vehicles) { car in
                            Button {
                                Task { await model.select(car) }
                            } label: {
                                HStack {
                                    Text(car.name)
                                    Spacer()
                                    if car.id == model.selected.id { Image(systemName: "checkmark") }
                                }
                            }
                            .disabled(model.busy || model.refreshBusy)
                        }
                    }
                    if !Providers.available.isEmpty {
                        Button(model.demo ? "Connect a car" : "Change connection") { model.showConnect = true }
                            .disabled(model.busy || model.refreshing)
                    }
                    Button(model.demo ? "Leave demo" : "Disconnect", role: .destructive) { model.disconnect() }
                        .disabled(model.busy)
                }
                if model.hasSeatControls || !model.supported.subtracting([.location, .seats]).isEmpty {
                    if model.requiresPIN, model.vehicles.contains(model.selected) { ControlPINSettings(model: model) }
                    Section {
                        NavigationLink("Control confirmations") { ConfirmationSettings(model: model) }
                    }
                }
                Section("Appearance") {
                    if model.selected.artwork == .saloon { PaintSelector(model: model) }
                    Button("Home layout and widgets") { model.showLayouts = true }
                }
                Section("Units") {
                    Picker("Distance", selection: Binding(get: { model.preference.distance }, set: model.chooseDistance)) {
                        ForEach(DistanceUnit.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("settings.distance")
                    Picker("Tyre pressure", selection: $model.preference.pressureUnit) {
                        ForEach(TyrePressureUnit.allCases, id: \.self) { unit in
                            Text(unit.rawValue).tag(unit)
                        }
                    }
                    .accessibilityIdentifier("settings.pressureUnit")
                    .onChange(of: model.preference.pressureUnit) { _, _ in model.save() }
                }
                Section("Updates") {
                    if model.showsCharging {
                        Toggle("Charging Live Activities", isOn: Binding(get: { model.preference.liveActivities }, set: model.setLiveActivities))
                    }
                    Text("The app refreshes every minute while it’s open and updates widgets and Live Activities each time. iOS decides when to refresh in the background.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let error = model.backgroundError { Text(error).font(.footnote).foregroundStyle(.orange) }
                    if let error = model.cacheError { Text(error).font(.footnote).foregroundStyle(.orange) }
                }
                Section("Siri Shortcuts") { CompanionShortcuts() }
                Section("Privacy") {
                    if let error = model.positionStorageError {
                        Text(error).font(.footnote).foregroundStyle(.orange)
                        Button("Forget location", role: .destructive, action: model.forgetLocation)
                    }
                    Text("Connection details stay in this iPhone’s Keychain. Widgets get battery, range, charging and climate readings, never your location or lock status.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }.navigationTitle(detail.title)
    }
    private func row(_ key: String,_ value: String) -> some View { HStack { Text(key); Spacer(); Text(value).foregroundStyle(.secondary) }.accessibilityElement(children:.combine) }
}

private struct ConfirmationSettings: View {
    @ObservedObject var model: AppModel

    private var choices: [Command] {
        let commands: [Command] = [.lock, .unlock, .openWindows, .closeWindows, .openBoot, .closeBoot,
                                   .climate(.initial), .stopClimate, .startCharge, .stopCharge,
                                   .saveSchedule(ChargingWindow()), .seat(.driver, .heating, true), .flash, .find]
        return commands.filter { action in
            switch action {
            case .seat: model.hasSeatControls
            case .saveSchedule: model.offers(.schedule)
            default: model.supports(action.feature) && model.accepts(action)
            }
        }
    }

    private func title(_ action: Command) -> String {
        switch action {
        case .seat: "Seat heating and cooling"
        case .saveSchedule: "Change charging schedule"
        default: action.title
        }
    }

    var body: some View {
        Form {
            Section {
                ForEach(choices, id: \.id) { action in
                    Toggle(title(action), isOn: Binding(
                        get: { model.preference.needsConfirmation(action) },
                        set: { model.preference.setConfirmation($0, for: action); model.save() }
                    ))
                }
            } header: {
                Text("Ask before sending")
            } footer: {
                Text("Lock and unlock settings also apply to Siri and Shortcuts. Turning a prompt off skips only the confirmation alert. PIN and device authentication still apply. Widget actions always open for review.")
            }
        }
        .navigationTitle("Control confirmations")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ControlPINSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Section {
            Toggle("Save PIN on this iPhone", isOn: Binding(
                get: { model.pinMode != .manual },
                set: { model.setPINMode($0 ? .authenticated : .manual) }
            ))
            if model.pinMode != .manual {
                Toggle("Require Face ID or Touch ID", isOn: Binding(
                    get: { model.pinMode == .authenticated },
                    set: { model.setPINMode($0 ? .authenticated : .quick) }
                ))
            }
            if let error = model.pinSettingsError { Text(error).foregroundStyle(.red) }
        } header: {
            Text("Control PIN")
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                switch model.pinMode {
                case .manual: Text("Enter your PIN for each command. It won’t be saved.")
                case .authenticated: Text("Use Face ID, Touch ID or your iPhone passcode for each command.")
                case .quick: Text("Anyone using this unlocked iPhone can control the vehicle. With confirmations off, one tap can unlock it.")
                }
                if model.hasSavedPIN {
                    Text("Changing either setting deletes the saved PIN for this vehicle.")
                } else if model.pinMode != .manual {
                    Text("Your next verified PIN will be saved in Keychain for this vehicle only.")
                }
            }
        }
        .disabled(model.busy)
    }
}

struct PINView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        NavigationStack {
            Form {
                if let command = model.command {
                    Section("Control PIN") {
                        Text("\(command.title) · \(model.selected.name)").font(.headline)
                        SecureField("PIN", text: $model.pin).keyboardType(.numberPad).disabled(model.busy)
                    }
                    if !model.hasSavedPIN { ControlPINSettings(model: model) }
                    Section {
                        Text("Your PIN is checked before the app sends this command once.").font(.footnote)
                        Button("Verify and send") { model.verifyPIN() }
                            .disabled(model.pin.isEmpty || model.busy)
                    }
                }
                if let error = model.pinError {
                    Text("\(error) No vehicle command was sent.").foregroundStyle(.red)
                }
            }
            .navigationTitle(model.command == nil ? "Command not sent" : "Verify control PIN")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.command == nil ? "Done" : "Cancel") { model.cancel() }
                }
            }
            .interactiveDismissDisabled()
        }
    }
}
