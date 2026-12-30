import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var hub: DeviceHub
    @State private var filter: StatusFilter?

    var body: some View {
        NavigationStack {
            Group {
                if hub.isEmpty {
                    WelcomeView()
                } else {
                    content
                }
            }
            .background { AmbientBackground(colors: glowColors) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { AddDeviceButton() }
            }
            .navigationDestination(item: $filter) { FilteredView(filter: $0) }
        }
    }

    /// Up to five different light colors, brightest first.
    private var glowColors: [Color] {
        hub.visible
            .filter { $0.kind == .light && $0.isActive }
            .sorted { ($0.brightness ?? 1) > ($1.brightness ?? 1) }
            .prefix(5)
            .map(\.glow)
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                ProblemBanners()
                if !hub.scenes.isEmpty || !hub.nativeScenes.isEmpty { SceneStrip() }
                if !hub.favorites.isEmpty {
                    VStack(spacing: 12) {
                        SectionTitle(text: "Favorites")
                        TileGrid(devices: hub.favorites, showRoom: true)
                    }
                }
                if hub.visible.isEmpty { waiting }
                ForEach(hub.rooms) { room in
                    VStack(spacing: 12) {
                        RoomHeader(room: room)
                        TileGrid(devices: room.devices)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 32)
        }
        .refreshable { await hub.refreshFromPull() }
    }

    private var waiting: some View {
        VStack(spacing: 10) {
            if hub.links.values.contains(.connecting) {
                ProgressView()
                Text("Finding your devices…")
            } else {
                Text("No devices yet. Add one with the + button, or connect another service in Settings.")
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(Theme.quiet)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(hub.homeKit?.current?.name ?? "Home")
                .font(.system(.largeTitle, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            let summaries = StatusFilter.allCases.compactMap { item in item.summary(hub.visible).map { (item, $0) } }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(summaries, id: \.0) { item, text in
                        Button { filter = item } label: { StatusPill(item: item, text: text, devices: hub.visible) }
                            .buttonStyle(PressStyle())
                    }
                }
            }
            .scrollClipDisabled()
        }
        .padding(.top, 4)
    }
}

// MARK: - Status at the top

enum StatusFilter: String, CaseIterable, Identifiable, Hashable {
    case lights, climate, doors, power, air

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lights: return "Lights"
        case .climate: return "Climate"
        case .doors: return "Locks & doors"
        case .power: return "Plugs & switches"
        case .air: return "Air"
        }
    }

    var icon: String {
        switch self {
        case .lights: return "lightbulb.fill"
        case .climate: return "thermometer.medium"
        case .doors: return "lock.fill"
        case .power: return "powerplug.fill"
        case .air: return "wind"
        }
    }

    var tint: Color {
        switch self {
        case .lights: return Theme.lamp
        case .climate: return Theme.heat
        case .doors: return Theme.mint
        case .power: return Theme.mint
        case .air: return Theme.air
        }
    }

    func matches(_ device: Device) -> Bool {
        switch self {
        case .lights: return device.kind == .light
        case .climate: return device.kind == .thermostat || (device.kind == .sensor && device.currentTemp != nil)
        case .doors: return [.lock, .garage, .security].contains(device.kind)
        case .power: return [.plug, .wallSwitch].contains(device.kind)
        case .air: return [.purifier, .humidifier, .fan].contains(device.kind)
        }
    }

    /// nil hides the pill when the home has nothing of that type.
    func summary(_ devices: [Device]) -> String? {
        let list = devices.filter(matches)
        guard !list.isEmpty else { return nil }
        let on = list.filter(\.isActive).count
        switch self {
        case .lights: return on == 0 ? "All off" : "\(on) on"
        case .climate:
            let temps = list.compactMap(\.currentTemp)
            guard !temps.isEmpty else { return on == 0 ? "Off" : "On" }
            return Format.temp(temps.reduce(0, +) / Double(temps.count))
        case .doors: return on == 0 ? "Secure" : "\(on) open"
        case .power:
            let metered = list.compactMap(\.watts)
            if !metered.isEmpty { return Format.watts(metered.reduce(0, +)) }
            return on == 0 ? "All off" : "\(on) on"
        case .air:
            if let quality = list.compactMap(\.airQuality).first { return quality }
            return on == 0 ? "All off" : "\(on) on"
        }
    }
}

private struct StatusPill: View {
    let item: StatusFilter
    let text: String
    let devices: [Device]

    private var alert: Bool { item == .doors && text != "Secure" }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: alert ? "lock.open.fill" : item.icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(alert ? Theme.warning : item.tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(item.title).font(.caption).foregroundStyle(Theme.quiet)
                Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.white).contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.panel, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.white.opacity(0.07), lineWidth: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// Everything of one type, with one button to switch it all off.
struct FilteredView: View {
    let filter: StatusFilter
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        let devices = hub.visible.filter(filter.matches)
        ScrollView {
            VStack(spacing: 18) {
                if devices.contains(where: { $0.power == true }) {
                    Button { hub.turnOff(devices) } label: {
                        Label("Turn all off", systemImage: "power")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .panel(20)
                    }
                    .buttonStyle(PressStyle())
                }
                TileGrid(devices: devices.sorted { $0.isActive && !$1.isActive }, showRoom: true)
            }
            .padding(18)
        }
        .background { AmbientBackground(colors: devices.filter(\.isActive).prefix(5).map(\.glow)) }
        .navigationTitle(filter.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Pieces

struct RoomHeader: View {
    let room: RoomGroup
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        HStack {
            SectionTitle(text: room.name)
            let lights = room.devices.filter { $0.kind == .light && $0.power == true }
            if !lights.isEmpty {
                Button { hub.turnOff(lights) } label: {
                    Text("Lights off")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.lamp)
                        .padding(.vertical, 8)
                        .padding(.leading, 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Turn off the lights in \(room.name)")
            }
        }
    }
}

struct SceneStrip: View {
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(hub.scenes) { scene in
                    SceneChip(name: scene.name, icon: scene.icon, tint: Theme.sceneTint(scene.tint), running: hub.runningScene == scene.id.uuidString) { hub.run(scene) }
                }
                ForEach(hub.nativeScenes) { scene in
                    SceneChip(name: scene.name, icon: scene.icon, tint: Theme.air, running: hub.runningScene == scene.id) { hub.run(scene) }
                }
            }
        }
        .scrollClipDisabled()
    }
}

struct SceneChip: View {
    let name: String
    let icon: String
    let tint: Color
    let running: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    if running {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: icon).foregroundStyle(tint)
                    }
                }
                .frame(width: 22)
                Text(name).foregroundStyle(.white).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 1) }
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.success, trigger: running) { old, new in old && !new }
        .accessibilityLabel("Run \(name)")
    }
}

/// Shows which service has stopped working and why.
struct ProblemBanners: View {
    @EnvironmentObject private var hub: DeviceHub
    @EnvironmentObject private var router: Router

    var body: some View {
        ForEach(hub.prefs.connected) { source in
            if case .failed(let message)? = hub.links[source] {
                Button { router.tab = .settings } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(message).font(.footnote).foregroundStyle(Theme.quiet).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .panel(20)
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

struct AddDeviceButton: View {
    @EnvironmentObject private var hub: DeviceHub
    @State private var showServices = false
    @State private var busy = false

    var body: some View {
        Menu {
            Button("HomeKit or Matter device", systemImage: "qrcode.viewfinder") { addAccessory() }
            Button("Another service", systemImage: "square.stack.3d.up") { showServices = true }
        } label: {
            Image(systemName: "plus")
        }
        .disabled(busy)
        .accessibilityLabel("Add a device")
        .sheet(isPresented: $showServices) { ServicesSheet() }
    }

    private func addAccessory() {
        busy = true
        Task {
            if hub.homeKit == nil { await hub.connect(.homekit) }
            do {
                try await hub.homeKit?.addAccessory()
            } catch {
                // Closing Apple's screen also counts as an error, so only report real ones.
                if hub.homeKit?.current == nil { hub.toast = "Set up a home in the Apple Home app first." }
            }
            busy = false
        }
    }
}

/// First launch.
struct WelcomeView: View {
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Your whole home,\none app.")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Connect the services you use. Their devices show up together, sorted by room.")
                        .foregroundStyle(Theme.quiet)
                }
                .padding(.top, 24)
                ServiceList()
            }
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
    }
}
