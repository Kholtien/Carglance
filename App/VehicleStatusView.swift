import CarglanceCore
import SwiftUI

struct VehicleStatusView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let reading = model.snapshot {
                    header(reading)
                    if !model.refreshing, !model.message.isEmpty {
                        Label(model.message, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                    }
                    ForEach(VehicleIndicator.allCases.filter { reading.warningLights?[$0] == true }, id: \.self) { light in
                        Label {
                            Text("\(light.title) warning").font(.headline)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                    TyreDiagram(model: model, reading: reading)
                    vehicleDetails(reading)
                    if let lights = reading.warningLights {
                        let inactive = VehicleIndicator.allCases.filter { lights[$0] == false }
                        if !inactive.isEmpty {
                            heading("Warning lights")
                            ForEach(inactive, id: \.self) { light in
                                LabeledContent(light.title, value: "Off")
                            }
                        }
                    }
                    if model.supports(.location) {
                        Button("Vehicle location", systemImage: "location") { model.navigate(to: .location) }
                            .frame(minHeight: 44)
                    }
                    LabeledContent("Last reading", value: reading.updated.formatted())
                        .font(.footnote).foregroundStyle(.secondary)
                } else if model.refreshing {
                    ProgressView("Reading vehicle status…").frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView("No vehicle reading", systemImage: "car",
                                           description: Text(model.message.isEmpty ? "Refresh to check vehicle status." : model.message))
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .background {
            LinearGradient(colors: [.blue.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
                .background(Color(uiColor: .systemGroupedBackground))
                .ignoresSafeArea()
        }
        .navigationTitle(Detail.status.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !model.demo {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                    .disabled(model.refreshBusy || model.busy)
            }
        }
        .refreshable { await model.refresh() }
    }

    private func header(_ reading: VehicleSnapshot) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text(model.selected.name).font(.headline)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if model.demo {
                Text("Demo mode").foregroundStyle(.secondary)
            } else {
                TimelineView(.explicit([reading.updated, reading.staleAt])) { frame in
                    if model.showingCache || frame.date >= reading.staleAt {
                        Text("Saved \(reading.updated, style: .relative) ago")
                    } else {
                        Text("Updated \(reading.updated, style: .time)")
                    }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func vehicleDetails(_ reading: VehicleSnapshot) -> some View {
        let hasLocks = model.supports(.lock) || model.supports(.unlock) || reading.locked != nil
        if hasLocks || reading.doors != nil || reading.bootOpen != nil || reading.windows != nil || reading.sunroofOpen != nil {
            heading("Doors and windows")
        }
        if hasLocks {
            if case .hidden = model.lockState {
                Button("Authenticate to view lock status", systemImage: "lock") {
                    Task { await model.showPrivateStatus() }
                }
                .frame(minHeight: 44)
            } else {
                row("Locks", VehicleControl.locks.symbol(model.lockState.currentValue), model.statusText(for: .locks))
                if case .lastKnown(_, let date) = model.lockState {
                    LabeledContent("Last lock reading", value: date.formatted()).font(.footnote)
                }
            }
        }
        if let doors = reading.doors { row("Doors", "car.side", doors ? "Open" : "Closed") }
        if let boot = reading.bootOpen { row("Boot", "car.side.rear.open", boot ? "Open" : "Closed") }
        if let windows = reading.windows { row("Windows", "car.window.left", windows ? "Open" : "Closed") }
        if let roof = reading.sunroofOpen { row("Sunroof", "sun.max", roof ? "Open" : "Closed") }
        if reading.mileage != nil || reading.parkingBrake != nil || reading.fuelPercent != nil || reading.fuelRange != nil ||
            reading.coolantTemperature != nil || reading.consumptionPer100Km != nil || reading.vehiclePower != nil {
            heading("Vehicle details")
        }
        if let power = reading.vehiclePower { row("Vehicle power", "power", power.title) }
        if let mileage = reading.mileage { row("Odometer", "gauge.with.dots.needle.67percent", VehicleFormat.range(mileage)) }
        if let brake = reading.parkingBrake { row("Parking brake", "parkingsign.circle", brake ? "Engaged" : "Released") }
        if let fuel = reading.fuelPercent { row("Fuel level", "fuelpump", VehicleFormat.percent(fuel)) }
        if let range = reading.electricRange { row("Electric range", "bolt.car", VehicleFormat.range(range)) }
        if let range = reading.fuelRange { row("Fuel range", "road.lanes", VehicleFormat.range(range)) }
        if let temperature = reading.coolantTemperature {
            row("Engine coolant", "thermometer.medium", "\(VehicleFormat.integer(temperature))°C")
        }
        if reading.consumptionPer100Km != nil { row("Recent consumption", "bolt", reading.consumptionText) }
    }

    private func heading(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }

    private func row(_ title: String, _ icon: String, _ value: String) -> some View {
        LabeledContent {
            Text(value)
        } label: {
            Label(title, systemImage: icon)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(value)")
    }
}

private struct TyreDiagram: View {
    @ObservedObject var model: AppModel
    let reading: VehicleSnapshot
    @Environment(\.dynamicTypeSize) private var typeSize
    private var unit: TyrePressureUnit { model.preference.pressureUnit }

    var body: some View {
        VStack(spacing: 10) {
            Text("Tyre pressure").font(.subheadline.weight(.medium)).accessibilityAddTraits(.isHeader)
            Group {
                OverheadCar(model: model, detail: .status) { size, length in
                    if !typeSize.isAccessibilitySize {
                        ForEach(TyrePosition.allCases, id: \.self) { position in
                            marker(position, size: size, length: length)
                        }
                    }
                }
                .padding(.horizontal, -16)
            }
            if typeSize.isAccessibilitySize {
                ForEach(TyrePosition.allCases, id: \.self) { position in
                    LabeledContent(position.title, value: description(position))
                }
            }
            if !typeSize.isAccessibilitySize && TyrePosition.allCases.contains(where: { reading.pressure(at: $0) == nil }) {
                Text("A dash means the car didn’t report a pressure.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func description(_ position: TyrePosition) -> String {
        let text = reading.pressure(at: position).map { "\(unit.formattedValue(bars: $0)) \(unit.rawValue)" } ?? "Not reported"
        return reading.tyreWarnings?.contains(position) == true ? "\(text), warning" : text
    }

    private func marker(_ position: TyrePosition, size: CGSize, length: CGFloat) -> some View {
        let left = position == .frontLeft || position == .rearLeft
        let front = position == .frontLeft || position == .frontRight
        let side: CGFloat = left ? -1 : 1
        let y = size.height / 2 + length * (front ? -0.30 : 0.29)
        let wheelX = size.width / 2 + side * length * 0.206
        let gutter = size.width / 2 - length * 0.24
        let warning = reading.tyreWarnings?.contains(position) == true
        let pressure = reading.pressure(at: position)
        let tint: Color = warning ? .orange : (pressure == nil ? .secondary : .accentColor)
        return ZStack {
            RoundedRectangle(cornerRadius: length * 0.012)
                .fill(Color(white: 0.16).gradient)
                .overlay { Capsule().fill(tint).padding(.vertical, 4).frame(width: 3) }
                .frame(width: length * 0.032, height: length * 0.125)
                .position(x: wheelX, y: y)
            Rectangle().fill(tint)
                .frame(width: length * 0.034 + 6, height: 1)
                .position(x: wheelX + side * (length * 0.017 + 3), y: y)
            VStack(spacing: 1) {
                if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                Text(pressure.map { unit.formattedValue(bars: $0) } ?? "—")
                    .font(.title2.weight(.semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                Text(unit.rawValue).font(.subheadline).foregroundStyle(.primary.opacity(0.72))
            }
            .frame(width: max(0, gutter - 12))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(position.title)
            .accessibilityValue(description(position))
            .accessibilityIdentifier("status.tyre.\(position)")
            .position(x: size.width / 2 + side * (size.width - gutter) / 2, y: y)
        }
    }
}
