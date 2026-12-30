import AppIntents
import SwiftUI
import WidgetKit

@main
struct SkiHomeWidgets: WidgetBundle {
    var body: some Widget {
        FavoritesWidget()
        ScenesWidget()
        DeviceWidget()
        DeviceControl()
        SceneControl()
    }
}

private let sampleDevices = [
    WidgetDevice(id: "a", name: "Sofa lamp", room: "Living room", icon: "lightbulb.fill", status: "64%", active: true, canToggle: true, rgb: [1, 0.75, 0.42]),
    WidgetDevice(id: "b", name: "Christmas tree", room: "Living room", icon: "powerplug.fill", status: "On · 18 W", active: true, canToggle: true, rgb: [0.49, 0.91, 0.69]),
    WidgetDevice(id: "c", name: "Air purifier", room: "Bedroom", icon: "air.purifier", status: "Off", active: false, canToggle: true, rgb: [0.55, 0.84, 1]),
    WidgetDevice(id: "d", name: "Front door", room: "Entry", icon: "lock.fill", status: "Locked", active: false, canToggle: true, rgb: [1, 0.69, 0.3])
]

private let sampleScenes = [
    WidgetScene(id: "1", name: "Movie night", icon: "popcorn.fill", rgb: [0.72, 0.6, 1]),
    WidgetScene(id: "2", name: "Bedtime", icon: "moon.stars.fill", rgb: [0.43, 0.66, 1]),
    WidgetScene(id: "3", name: "Good morning", icon: "sun.horizon.fill", rgb: [1, 0.77, 0.4]),
    WidgetScene(id: "4", name: "Leaving", icon: "figure.walk", rgb: [1, 0.56, 0.68])
]

private struct NightBackground: View {
    var body: some View {
        LinearGradient(colors: [WidgetPalette.dusk, WidgetPalette.night], startPoint: .top, endPoint: .bottom)
    }
}

private struct EmptyMessage: View {
    let text: String
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "house.fill").font(.title2).foregroundStyle(WidgetPalette.lamp)
            Text(text).font(.caption).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Device tiles

private struct DeviceTileView: View {
    let device: WidgetDevice
    var compact = false

    var body: some View {
        let on = device.active
        VStack(alignment: .leading, spacing: 1) {
            Image(systemName: device.icon)
                .font(.system(size: compact ? 13 : 14, weight: .semibold))
                .foregroundStyle(on ? WidgetPalette.night : .white)
                .frame(width: compact ? 26 : 28, height: compact ? 26 : 28)
                .background(Circle().fill(on ? device.glow : Color.white.opacity(0.14)))
                .widgetAccentable()
            Spacer(minLength: 2)
            Text(device.name)
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(compact ? 1 : 2)
                .minimumScaleFactor(0.85)
            if !compact {
                Text(device.status)
                    .font(.system(size: 11))
                    .foregroundStyle(on ? device.glow : .white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .padding(compact ? 7 : 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: compact ? 14 : 16, style: .continuous)
                .fill(on ? device.glow.opacity(0.24) : Color.white.opacity(0.08))
        )
        .opacity(device.canToggle || on ? 1 : 0.75)
    }
}

/// Taps switch the device. Things that can't be switched from a widget open the app instead.
private struct DeviceButton: View {
    let device: WidgetDevice
    var compact = false

    var body: some View {
        if device.canToggle {
            Button(intent: ToggleDeviceIntent(deviceID: device.id, turnOn: !device.active)) {
                DeviceTileView(device: device, compact: compact)
            }
            .buttonStyle(.plain)
        } else {
            Link(destination: device.link) { DeviceTileView(device: device, compact: compact) }
        }
    }
}

// MARK: - Favorites widget

struct DevicesEntry: TimelineEntry {
    let date: Date
    let devices: [WidgetDevice]
}

struct DevicesProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DevicesEntry { DevicesEntry(date: .now, devices: sampleDevices) }

    func snapshot(for configuration: ChooseDevicesIntent, in context: Context) async -> DevicesEntry {
        let devices = pick(configuration)
        return DevicesEntry(date: .now, devices: devices.isEmpty && context.isPreview ? sampleDevices : devices)
    }

    func timeline(for configuration: ChooseDevicesIntent, in context: Context) async -> Timeline<DevicesEntry> {
        // The app refreshes the widget whenever something changes.
        Timeline(entries: [DevicesEntry(date: .now, devices: pick(configuration))], policy: .after(.now.addingTimeInterval(1800)))
    }

    private func pick(_ configuration: ChooseDevicesIntent) -> [WidgetDevice] {
        let snapshot = WidgetStore.load()
        if let chosen = configuration.devices, !chosen.isEmpty {
            return chosen.compactMap { snapshot.device($0.id) }
        }
        return snapshot.suggested
    }
}

struct FavoritesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "com.skistudio.home.favorites", intent: ChooseDevicesIntent.self, provider: DevicesProvider()) { entry in
            FavoritesView(entry: entry)
                .containerBackground(for: .widget) { NightBackground() }
        }
        .configurationDisplayName("Devices")
        .description("Your favorite devices. Tap one to switch it.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct FavoritesView: View {
    let entry: DevicesEntry
    @Environment(\.widgetFamily) private var family

    private var count: Int {
        switch family {
        case .systemLarge: return 8
        default: return 4
        }
    }

    var body: some View {
        let list = Array(entry.devices.prefix(count))
        if list.isEmpty {
            EmptyMessage(text: "Open Ski Home to load your devices.")
        } else {
            let rows = family == .systemLarge ? 4 : 2
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(0..<rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<2, id: \.self) { column in
                            let index = row * 2 + column
                            if index < list.count {
                                DeviceButton(device: list[index], compact: family == .systemSmall)
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - One device (Home Screen and Lock Screen)

struct DeviceEntry: TimelineEntry {
    let date: Date
    let device: WidgetDevice?
}

struct DeviceProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DeviceEntry { DeviceEntry(date: .now, device: sampleDevices[0]) }

    func snapshot(for configuration: ChooseDeviceIntent, in context: Context) async -> DeviceEntry {
        DeviceEntry(date: .now, device: pick(configuration) ?? (context.isPreview ? sampleDevices[0] : nil))
    }

    func timeline(for configuration: ChooseDeviceIntent, in context: Context) async -> Timeline<DeviceEntry> {
        Timeline(entries: [DeviceEntry(date: .now, device: pick(configuration))], policy: .after(.now.addingTimeInterval(1800)))
    }

    private func pick(_ configuration: ChooseDeviceIntent) -> WidgetDevice? {
        let snapshot = WidgetStore.load()
        if let id = configuration.device?.id { return snapshot.device(id) }
        return snapshot.suggested.first
    }
}

struct DeviceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "com.skistudio.home.device", intent: ChooseDeviceIntent.self, provider: DeviceProvider()) { entry in
            DeviceWidgetView(entry: entry)
                .containerBackground(for: .widget) { NightBackground() }
        }
        .configurationDisplayName("One device")
        .description("A single light, plug or lock. Works on the Lock Screen too.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

private struct DeviceWidgetView: View {
    let entry: DeviceEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let device = entry.device {
            switch family {
            case .accessoryCircular:
                action(device) {
                    ZStack {
                        AccessoryWidgetBackground()
                        Image(systemName: device.icon)
                            .font(.title2.weight(.semibold))
                            .widgetAccentable()
                    }
                }
            case .accessoryRectangular:
                action(device) {
                    HStack(spacing: 8) {
                        Image(systemName: device.icon).font(.title2).widgetAccentable()
                        VStack(alignment: .leading, spacing: 0) {
                            Text(device.name).font(.headline).lineLimit(1)
                            Text(device.status).font(.caption).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
            default:
                DeviceButton(device: device)
            }
        } else {
            switch family {
            case .accessoryCircular, .accessoryRectangular:
                Image(systemName: "house.fill")
            default:
                EmptyMessage(text: "Hold to choose a device.")
            }
        }
    }

    @ViewBuilder
    private func action<Content: View>(_ device: WidgetDevice, @ViewBuilder _ content: () -> Content) -> some View {
        if device.canToggle {
            Button(intent: ToggleDeviceIntent(deviceID: device.id, turnOn: !device.active)) { content() }
                .buttonStyle(.plain)
        } else {
            content().widgetURL(device.link)
        }
    }
}

// MARK: - Scenes widget

struct ScenesEntry: TimelineEntry {
    let date: Date
    let scenes: [WidgetScene]
}

struct ScenesProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScenesEntry { ScenesEntry(date: .now, scenes: sampleScenes) }

    func getSnapshot(in context: Context, completion: @escaping (ScenesEntry) -> Void) {
        let scenes = WidgetStore.load().scenes
        completion(ScenesEntry(date: .now, scenes: scenes.isEmpty && context.isPreview ? sampleScenes : scenes))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScenesEntry>) -> Void) {
        completion(Timeline(entries: [ScenesEntry(date: .now, scenes: WidgetStore.load().scenes)], policy: .never))
    }
}

struct ScenesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.skistudio.home.scenes", provider: ScenesProvider()) { entry in
            ScenesView(entry: entry)
                .containerBackground(for: .widget) { NightBackground() }
        }
        .configurationDisplayName("Scenes")
        .description("Run a scene with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ScenesView: View {
    let entry: ScenesEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let list = Array(entry.scenes.prefix(4))
        if list.isEmpty {
            EmptyMessage(text: "Make a scene in Ski Home.")
        } else {
            let small = family == .systemSmall
            VStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<2, id: \.self) { column in
                            let index = row * 2 + column
                            if index < list.count {
                                sceneButton(list[index], small: small)
                            } else {
                                Color.clear
                            }
                        }
                    }
                }
            }
        }
    }

    private func sceneButton(_ scene: WidgetScene, small: Bool) -> some View {
        Button(intent: RunSceneIntent(sceneID: scene.id)) {
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: scene.icon)
                    .font(.system(size: small ? 15 : 16, weight: .semibold))
                    .foregroundStyle(scene.tint)
                    .widgetAccentable()
                Spacer(minLength: 2)
                Text(scene.name)
                    .font(.system(size: small ? 11 : 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(small ? 1 : 2)
                    .minimumScaleFactor(0.85)
            }
            .padding(small ? 7 : 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(scene.tint.opacity(0.2)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Control Center

struct DeviceControlValue {
    let id: String
    let name: String
    let icon: String
    let on: Bool
}

struct DeviceControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: ChooseDeviceControl) -> DeviceControlValue {
        DeviceControlValue(id: configuration.device?.id ?? "", name: configuration.device?.name ?? "Device",
                           icon: configuration.device?.icon ?? "lightbulb.fill", on: false)
    }

    func currentValue(configuration: ChooseDeviceControl) async throws -> DeviceControlValue {
        guard let id = configuration.device?.id, let device = WidgetStore.load().device(id) else {
            return previewValue(configuration: configuration)
        }
        return DeviceControlValue(id: id, name: device.name, icon: device.icon, on: device.active)
    }
}

struct DeviceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "com.skistudio.home.control.device", provider: DeviceControlProvider()) { value in
            ControlWidgetToggle(LocalizedStringKey(value.name), isOn: value.on, action: SetDeviceIntent(deviceID: value.id)) { on in
                Label(on ? "On" : "Off", systemImage: value.icon)
            }
            .tint(.orange)
        }
        .displayName("Ski Home device")
        .description("Switch a light, plug or other device.")
        .promptsForUserConfiguration()
    }
}

struct SceneControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "com.skistudio.home.control.scene", intent: ChooseSceneControl.self) { configuration in
            ControlWidgetButton(action: RunSceneIntent(sceneID: configuration.scene?.id ?? "")) {
                Label(configuration.scene?.name ?? "Scene", systemImage: configuration.scene?.icon ?? "wand.and.stars")
            }
        }
        .displayName("Ski Home scene")
        .description("Run a scene.")
        .promptsForUserConfiguration()
    }
}
