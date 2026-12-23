import ActivityKit
import AppIntents
import CarglanceCore
import SwiftUI
import WidgetKit

@main
struct CarglanceWidgets: WidgetBundle {
    var body: some Widget {
        BatteryWidget()
        ClimateWidget()
        ChargingActivity()
    }
}

struct SnapshotEntry: TimelineEntry {
    var date = Date()
    var data: WidgetData?
    var paint = SnapshotStore.paint
    var controls: [WidgetControl] = [.climate, .lock, .flash]

    var isStale: Bool {
        data.map { date >= $0.expires } ?? false
    }
}

struct SupportedWidgetControls: DynamicOptionsProvider {
    func results() async throws -> [WidgetControl] {
        guard let data = SnapshotStore.read() else { return WidgetControl.allCases }
        return WidgetControl.allCases.filter { data.supports($0.feature) }
    }
}

struct WidgetControlsConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Widget buttons"
    static let description = IntentDescription("Choose the buttons for medium and large widgets. Confirm actions in the app.")

    @Parameter(title: "Left button", default: .climate, optionsProvider: SupportedWidgetControls())
    var left: WidgetControl
    @Parameter(title: "Middle button", default: .lock, optionsProvider: SupportedWidgetControls())
    var middle: WidgetControl
    @Parameter(title: "Right button", default: .flash, optionsProvider: SupportedWidgetControls())
    var right: WidgetControl

    var controls: [WidgetControl] { [left, middle, right] }
}

struct SnapshotProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(data: .demo) }

    func snapshot(for configuration: WidgetControlsConfiguration, in context: Context) async -> SnapshotEntry {
        SnapshotEntry(data: context.isPreview ? .demo : SnapshotStore.read(), controls: configuration.controls)
    }

    func timeline(for configuration: WidgetControlsConfiguration, in context: Context) async -> Timeline<SnapshotEntry> {
        let data = context.isPreview ? WidgetData.demo : SnapshotStore.read()
        let entry = SnapshotEntry(data: data, controls: configuration.controls)
        var entries = [entry]
        if let data, data.expires > entry.date {
            // Advance the estimate locally. Crossing the estimate isn't proof of completion.
            if data.charging == true, data.fullMinutes != nil {
                var next = entry.date.addingTimeInterval(300)
                while next < data.expires {
                    entries.append(SnapshotEntry(date: next, data: data, controls: entry.controls))
                    next = next.addingTimeInterval(300)
                }
            }
            entries.append(SnapshotEntry(date: data.expires, data: data, controls: entry.controls))
        }
        // The app reloads the timeline whenever it saves a reading.
        return Timeline(entries: entries, policy: .never)
    }
}

struct BatteryWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Battery", intent: WidgetControlsConfiguration.self, provider: SnapshotProvider()) { entry in
            VehicleWidgetView(entry: entry, kind: .battery)
        }
        .configurationDisplayName("Battery")
        .description("Battery, range and charging progress when reported.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
    }
}

struct ClimateWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "Climate", intent: WidgetControlsConfiguration.self, provider: SnapshotProvider()) { entry in
            VehicleWidgetView(entry: entry, kind: entry.data?.supports(.climate) == false ? .battery : .climate)
        }
        .configurationDisplayName("Climate")
        .description("Last climate reading and target.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

enum WidgetKind {
    case battery, climate
    var url: URL? { URL(string: self == .battery ? "carglance://home" : "carglance://climate") }
}

private struct WidgetCar: View {
    let artwork: VehicleArtwork
    let paint: VehiclePaint
    var compact = false
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let picture = artwork == .saloon ? paint.image(widget: true, compact: compact) :
            VehiclePicture().image(compact ? .compact : .widget).map(Image.init(uiImage:))
        let image = (picture ?? Image(systemName: "car.side.fill")).resizable()
        Group {
            if picture == nil {
                image
            } else if #available(iOS 18.0, *), renderingMode == .accented {
                // Keep just the car in color; the system still renders the glass and labels.
                image.widgetAccentedRenderingMode(.fullColor)
            } else {
                image
            }
        }
        .scaledToFit()
        .accessibilityHidden(true)
    }
}

struct VehicleWidgetView: View {
    let entry: SnapshotEntry
    let kind: WidgetKind
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetContentMargins) private var margins

    private var data: WidgetData? { entry.data }
    // Every pictured car has the same front three-quarter pose, so it can use the larger layout.
    private var pictured: Bool { artwork == .saloon || VehiclePicture().isAvailable }
    private var artwork: VehicleArtwork { data?.artwork ?? .saloon }
    private var value: String { kind == .battery ? VehicleFormat.percent(data?.battery) : data?.target.map { "\(Int($0.rounded()))°C" } ?? "—" }
    private var range: String { VehicleFormat.range(data?.range) }
    private var charging: Bool { data?.charging == true && !entry.isStale }
    private var symbol: String {
        if kind == .climate { return "snowflake" }
        return charging ? "bolt.fill" : "bolt"
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) {
                    if charging { Image(systemName: "bolt.fill") }
                    else { WidgetCar(artwork: artwork, paint: entry.paint, compact: true).frame(width: 26) }
                    Text(value).font(.caption2.bold())
                }
                .accessibilityLabel(charging ? "Charging: \(value)" : "Battery: \(value)")
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    VStack(alignment: .leading) {
                        Text(charging ? "Charging \(value)" : value).font(.headline)
                        Text(data?.chargingDetails(at: entry.date) ?? range).font(.caption)
                        age
                    }
                    if !charging { WidgetCar(artwork: artwork, paint: entry.paint).frame(maxWidth: 68) }
                }
            default:
                if let data {
                    GeometryReader { bounds in
                        if family == .systemSmall {
                            smallWidget(data, content: bounds.size)
                        } else {
                            controlWidget(data, size: bounds.size)
                        }
                    }
                } else {
                    VStack(spacing: 6) {
                        WidgetCar(artwork: .saloon, paint: entry.paint).frame(maxWidth: 210)
                        Text("Open app to connect").font(.caption)
                    }
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.76)
        .widgetURL(kind.url)
        .containerBackground(for: .widget) {
            if renderingMode == .fullColor {
                let sky = scheme == .dark ? Color(red: 0.12, green: 0.13, blue: 0.17) : Color(red: 0.85, green: 0.91, blue: 0.98)
                LinearGradient(colors: [sky, Color(uiColor: .systemBackground)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private func heading(_ data: WidgetData) -> some View {
        HStack(spacing: 4) {
            Text(data.vehicle.uppercased()).lineLimit(1)
            Spacer(minLength: 4)
            if data.charging == true {
                Label(entry.isStale ? "Last: Charging" : "Charging", systemImage: entry.isStale ? "clock" : "bolt.fill")
                    .font(.caption2.bold())
                    .layoutPriority(1)
                if family == .systemMedium, let details = data.chargingDetails(at: entry.date) {
                    Text(details).font(.caption2.weight(.medium)).monospacedDigit().layoutPriority(1)
                }
            }
        }
    }

    private func timestamp(_ data: WidgetData) -> some View {
        Group {
            if entry.isStale {
                Text("Saved \(data.updated, style: .relative) ago")
            } else {
                Text(data.updated.formatted(date: .numeric, time: .shortened))
                    .accessibilityLabel("Last updated \(data.updated, style: .relative) ago")
            }
        }
        .font(.caption2)
    }

    @ViewBuilder private func refreshAction(_ data: WidgetData) -> some View {
        if data.connection == .live {
            Button(intent: RefreshStatusIntent()) {
                Image(systemName: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 30, height: 30)
                    .background(.primary.opacity(0.09), in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Refresh vehicle status")
        }
    }

    private func smallWidget(_ data: WidgetData, content: CGSize) -> some View {
        // Scale the 158-point reference from the full widget, not WidgetKit's inset content box.
        let width = content.width + margins.leading + margins.trailing
        let height = content.height + margins.top + margins.bottom
        let unit = min(width, height) / 158
        let details = data.chargingDetails(at: entry.date)
        return VStack(alignment: .leading, spacing: 0) {
            heading(data)
                .font(.caption)
                .frame(height: 14 * unit)
            HStack(alignment: .center, spacing: 2 * unit) {
                HStack(spacing: 2 * unit) {
                    if kind == .battery, let distance = data.range {
                        Text(VehicleFormat.integer(SnapshotStore.distance.value(kilometres: distance)))
                            .font(.system(size: 32 * unit, weight: .bold))
                        Text(SnapshotStore.distance.symbol).font(.system(size: 16 * unit, weight: .medium))
                    } else {
                        Text(kind == .battery ? range : value)
                            .font(.system(size: (kind == .battery ? 21 : 32) * unit, weight: .bold))
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(kind == .battery ? "Estimated range: \(range)" : "Climate target: \(value)")
                Spacer(minLength: 0)
                refreshAction(data)
            }
            .frame(height: 39 * unit)
            .padding(.top, unit)
            timestamp(data)
                .fontWeight(.medium)
                .frame(height: 13 * unit)
                .padding(.top, -3 * unit)
            if let details {
                Text(details).font(.caption2.weight(.semibold)).monospacedDigit()
                    .frame(height: 16 * unit)
            }
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 3 * unit) {
                    HStack(spacing: 0) {
                        Image(systemName: symbol).resizable().scaledToFit()
                            .frame(width: 11 * unit, height: 12 * unit)
                            .widgetAccentable()
                        Spacer(minLength: unit)
                        if kind == .battery {
                            HStack(alignment: .firstTextBaseline, spacing: 0) {
                                Text(VehicleFormat.integer(data.battery)).fontWeight(.bold)
                                if data.battery != nil { Text("%").font(.system(size: 7 * unit, weight: .regular)) }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Battery: \(value)")
                        } else {
                            Text(VehicleFormat.status(data.climate, yes: "On", no: "Off"))
                        }
                    }
                    .font(.system(size: 10.5 * unit, weight: .semibold))
                    .frame(height: 13 * unit)
                    if kind == .battery, let battery = data.battery {
                        batteryMeter(battery)
                    }
                }
                .frame(width: (pictured ? 38 : 42) * unit, alignment: .leading)
                if !pictured {
                    WidgetCar(artwork: artwork, paint: entry.paint)
                        .frame(width: 101 * unit)
                        .padding(.leading, 2 * unit)
                        .padding(.trailing, -9 * unit)
                        .padding(.top, 7 * unit)
                }
            }
            .frame(width: 136 * unit, alignment: .leading)
            .overlay(alignment: .topTrailing) {
                if pictured {
                    // The gauge fits in the transparent space above the bonnet.
                    let carWidth = (details == nil ? 136 : 116) * unit
                    WidgetCar(artwork: artwork, paint: entry.paint)
                        .frame(width: carWidth, height: carWidth * 0.49)
                        .padding(.trailing, -2 * unit)
                        .padding(.top, (details == nil ? 8 : 3) * unit)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .padding(.top, (!pictured && details == nil ? 18 : 2) * unit)
        }
        .frame(width: width - 22 * unit, alignment: .leading)
        .padding(.leading, 12 * unit - margins.leading)
        .padding(.top, 10 * unit - margins.top)
    }

    private func controlWidget(_ data: WidgetData, size: CGSize) -> some View {
        let large = family == .systemLarge
        return VStack(alignment: .leading, spacing: large ? 10 : 4) {
            heading(data).font(.caption.weight(.semibold)).tracking(0.6)
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(kind == .battery ? range : value)
                        .font(.system(large ? .largeTitle : .title, design: .rounded, weight: .bold))
                        .monospacedDigit()
                        .accessibilityLabel(kind == .battery ? "Estimated range: \(range)" : "Climate target: \(value)")
                    timestamp(data)
                    if !large { summary(data) }
                }
                .frame(maxWidth: large ? .infinity : size.width * 0.41, alignment: .leading)
                if large {
                    summary(data)
                } else {
                    WidgetCar(artwork: artwork, paint: entry.paint)
                        .padding(.trailing, -min(12, margins.trailing * 0.7))
                }
                refreshAction(data)
            }
            if large {
                WidgetCar(artwork: artwork, paint: entry.paint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let details = data.chargingDetails(at: entry.date) {
                    Text(details).font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                ForEach(Array(entry.controls.filter { data.supports($0.feature) }.enumerated()), id: \.offset) { _, control in
                    Link(destination: control.url) {
                        Label(control.title, systemImage: control.icon)
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: large ? 50 : 44)
                            .background(.primary.opacity(0.09), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .accessibilityHint("Opens the app to confirm")
                }
            }
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, large ? 0 : -min(margins.top * 0.32, 6))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func summary(_ data: WidgetData) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).widgetAccentable()
            Text(kind == .battery ? value : VehicleFormat.status(data.climate, yes: "On", no: "Off"))
                .fixedSize()
            if kind == .battery, let battery = data.battery {
                batteryMeter(battery).frame(maxWidth: 44)
            }
        }
        .font(.caption.weight(.semibold))
    }

    private func batteryMeter(_ battery: Double) -> some View {
        Capsule()
            .fill(.primary.opacity(0.18))
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(renderingMode == .fullColor ? Color.green : .primary)
                    .scaleEffect(x: min(max(battery, 0), 100) / 100, anchor: .leading)
            }
            .frame(height: 4)
            .accessibilityHidden(true)
    }

    private var age: some View {
        Group {
            if let data {
                if entry.isStale {
                    timestamp(data)
                } else {
                    Text("\(data.updated, style: .relative) ago")
                }
            } else {
                Text("Open app")
            }
        }
        .font(.caption2)
        .foregroundStyle(renderingMode == .fullColor ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
    }
}

struct ChargingActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VehicleActivityAttributes.self) { context in
            ActivitySummary(attributes: context.attributes, state: context.state, stale: context.isStale)
                .padding(16)
                .widgetURL(URL(string: "carglance://charging"))
        } dynamicIsland: { context in
            let state = context.state
            let artwork = context.attributes.artwork
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Charging", systemImage: "bolt.fill").font(.headline)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActivitySummary(attributes: context.attributes, state: state, stale: context.isStale, expanded: true)
                        .padding(.horizontal, 8)
                }
            } compactLeading: {
                WidgetCar(artwork: artwork, paint: state.paint, compact: true).frame(width: 28)
            } compactTrailing: {
                if context.isStale {
                    Image(systemName: "arrow.clockwise").accessibilityLabel("Update needed")
                } else {
                    Text(VehicleFormat.percent(state.battery))
                        .font(.caption.bold()).minimumScaleFactor(0.75)
                }
            } minimal: {
                WidgetCar(artwork: artwork, paint: state.paint, compact: true).frame(width: 24)
            }
            .widgetURL(URL(string: "carglance://charging"))
        }
    }
}

struct ActivitySummary: View {
    let attributes: VehicleActivityAttributes
    let state: VehicleActivityAttributes.ContentState
    let stale: Bool
    var expanded = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    if expanded {
                        Text(attributes.vehicle).font(.caption)
                    } else {
                        Label("Charging", systemImage: "bolt.fill").font(.subheadline.weight(.semibold))
                        Text(attributes.vehicle).font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(VehicleFormat.percent(state.battery))
                            .font(.system(.title, design: .rounded))
                            .fontWeight(.bold)
                            .foregroundStyle(stale ? .secondary : .primary)
                        if !stale, let power = state.power {
                            Text(VehicleFormat.power(power))
                                .font(.system(.headline, design: .rounded))
                                .foregroundStyle(.green)
                                .accessibilityLabel("Charging at \(VehicleFormat.power(power))")
                        }
                    }
                    .contentTransition(.numericText())
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
                Spacer(minLength: 0)
                WidgetCar(artwork: attributes.artwork, paint: state.paint)
                    .frame(maxWidth: 140, maxHeight: 60)
            }
            if let battery = state.battery {
                ProgressView(value: min(max(battery, 0), 100), total: 100)
                    .tint(stale ? .gray : .green)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                if stale {
                    Text("Last updated \(state.updated, style: .time)")
                } else if let minutes = state.minutes, let finish = state.finish {
                    // A finish time stays right between readings. A system countdown would count up once it passes.
                    Text("\(VehicleFormat.time(minutes)) left · Full at \(finish, style: .time)")
                } else {
                    Text("Time left not reported")
                }
                Spacer(minLength: 4)
                if !stale {
                    Text("\(state.updated, style: .relative) ago")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                if attributes.connection == .live {
                    Button(intent: RefreshStatusIntent()) {
                        Image(systemName: "arrow.clockwise").font(.caption.bold())
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Refresh")
                }
            }
            .font(.caption)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }
}
