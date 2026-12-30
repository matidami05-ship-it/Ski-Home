import SwiftUI

struct DeviceDetailView: View {
    let deviceID: String
    @EnvironmentObject private var hub: DeviceHub
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var width
    @State private var renaming = false
    @State private var movingRoom = false
    @State private var choosingIcon = false
    @State private var newName = ""
    @State private var newRoom = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                if let device = hub.device(deviceID) {
                    Group {
                        if width == .regular {
                            wide(device)
                        } else {
                            narrow(device)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 32)
                } else {
                    ContentUnavailableView("Device not found", systemImage: "questionmark.circle")
                        .padding(.top, 80)
                }
            }
            .background {
                let device = hub.device(deviceID)
                AmbientBackground(colors: device.map { $0.isActive ? [$0.glow, $0.glow] : [] } ?? [])
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { optionsMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { hub.rename(deviceID, to: newName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only changes the name in Ski Home.")
        }
        .alert("New room", isPresented: $movingRoom) {
            TextField("Room name", text: $newRoom)
            Button("Save") { hub.move(deviceID, to: newRoom) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $choosingIcon) {
            IconPickerView(deviceID: deviceID)
                .environmentObject(hub)
        }
        .presentationDragIndicator(.visible)
    }

    /// Closed phone: everything in one column.
    private func narrow(_ device: Device) -> some View {
        VStack(spacing: 26) {
            title(device)
            if device.online {
                MainControl(device: device)
                SecondaryControls(device: device)
            } else {
                offline
            }
            Readings(device: device)
        }
        .frame(maxWidth: 520)
    }

    /// Open iPhone Duo: the big control on the left, settings and readings on the right.
    private func wide(_ device: Device) -> some View {
        HStack(alignment: .top, spacing: 36) {
            VStack(spacing: 26) {
                title(device)
                if device.online { MainControl(device: device) } else { offline }
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 22) {
                if device.online { SecondaryControls(device: device) }
                Readings(device: device)
            }
            .frame(maxWidth: 460)
            .padding(.top, 8)
        }
        .frame(maxWidth: 1000)
    }

    private var offline: some View {
        Text("This device isn't responding. Check that it has power and Wi-Fi.")
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.quiet)
            .padding(.vertical, 30)
    }

    private func title(_ device: Device) -> some View {
        VStack(spacing: 4) {
            Text(device.name)
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text([device.room, device.statusText].compactMap { $0 }.joined(separator: " · "))
                .foregroundStyle(device.isActive ? device.glow : Theme.quiet)
                .contentTransition(.numericText())
        }
        .padding(.top, 6)
    }

    private var optionsMenu: some View {
        Menu {
            Button(hub.isFavorite(deviceID) ? "Remove from favorites" : "Add to favorites",
                   systemImage: hub.isFavorite(deviceID) ? "star.slash" : "star") { hub.toggleFavorite(deviceID) }
            Button("Rename", systemImage: "pencil") {
                newName = hub.device(deviceID)?.name ?? ""
                renaming = true
            }
            Button("Change icon", systemImage: "square.grid.3x3") { choosingIcon = true }
            Menu("Room", systemImage: "square.split.bottomrightquarter") {
                ForEach(hub.roomNames, id: \.self) { name in
                    Button { hub.move(deviceID, to: name) } label: {
                        if hub.device(deviceID)?.room == name { Label(name, systemImage: "checkmark") } else { Text(name) }
                    }
                }
                Button("New room…", systemImage: "plus") {
                    newRoom = ""
                    movingRoom = true
                }
            }
            Button("Hide", systemImage: "eye.slash") {
                hub.setHidden(deviceID, true)
                dismiss()
            }
        } label: {
            Image(systemName: hub.isFavorite(deviceID) ? "star.fill" : "ellipsis")
        }
        .accessibilityLabel("Options")
    }
}

// MARK: - The big control

private struct MainControl: View {
    let device: Device
    @EnvironmentObject private var hub: DeviceHub

    private func send(_ command: Command) { hub.send(command, to: device) }

    var body: some View {
        switch device.kind {
        case .light where device.brightness != nil:
            LevelBar(value: device.power == true ? (device.brightness ?? 1) : 0, tint: device.glow, icon: device.icon, label: "Brightness") { send(.brightness($0)) }
            PowerButton(device: device)

        case .fan, .purifier, .humidifier:
            if device.speed != nil {
                LevelBar(value: device.power == true ? (device.speed ?? 0) : 0, tint: device.glow, icon: device.icon,
                         label: device.kind == .humidifier ? "Mist level" : "Speed", steps: device.speedSteps) { send(.speed($0)) }
            }
            PowerButton(device: device)

        case .shade:
            LevelBar(value: device.position ?? 0, tint: device.glow, icon: device.icon, label: "Opening") { send(.position($0)) }
            HStack(spacing: 12) {
                WideButton(title: "Close", icon: "blinds.vertical.closed", tint: nil) { send(.position(0)) }
                WideButton(title: "Open", icon: "blinds.vertical.open", tint: nil) { send(.position(1)) }
            }

        case .thermostat:
            if device.lowTemp != nil && device.highTemp != nil && device.isActive {
                TemperatureRange(device: device) { low, high in send(.tempRange(low: low, high: high)) }
            } else {
                TemperatureDial(device: device) { send(.targetTemp($0)) }
            }
            if device.power != nil { PowerButton(device: device) }

        case .lock, .garage:
            BigToggle(device: device) { hub.toggle(device) }

        case .camera:
            CameraPlayerShell(device: device)
            if device.source == .homekit { OpenHomeAppButton() }

        case .sensor, .security:
            StatusBadge(device: device)

        default:
            if device.power != nil {
                BigToggle(device: device) { hub.toggle(device) }
            } else {
                StatusBadge(device: device)
                Text("Ski Home can show this device but can't control it yet.")
                    .font(.footnote)
                    .foregroundStyle(Theme.quiet)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

private struct PowerButton: View {
    let device: Device
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        if let power = device.power {
            WideButton(title: power ? "Turn off" : "Turn on", icon: "power", tint: power ? nil : device.glow) {
                hub.send(.power(!power), to: device)
            }
        }
    }
}

private struct WideButton: View {
    let title: String
    let icon: String
    let tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(tint == nil ? .white : Theme.night)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(Theme.panelStrong), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }
}

private struct BigToggle: View {
    let device: Device
    let action: () -> Void

    private var words: String {
        switch device.kind {
        case .lock: return device.lock == .locked ? "Tap to unlock" : "Tap to lock"
        case .garage:
            if device.door == .opening || device.door == .closing { return device.door?.label ?? "" }
            return device.door == .closed ? "Tap to open" : "Tap to close"
        default: return device.power == true ? "Tap to turn off" : "Tap to turn on"
        }
    }

    var body: some View {
        let on = device.isActive
        Button(action: action) {
            VStack(spacing: 18) {
                Image(systemName: device.icon)
                    .font(.system(size: 64, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(on ? Theme.night : .white)
                    .frame(width: 190, height: 190)
                    .background(on ? AnyShapeStyle(device.glow) : AnyShapeStyle(Theme.panelStrong), in: Circle())
                    .shadow(color: on ? device.glow.opacity(0.5) : .clear, radius: 40)
                Text(words).font(.headline).foregroundStyle(Theme.quiet)
            }
            .padding(.vertical, 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.impact, trigger: on)
        .accessibilityLabel(words)
    }
}

private struct StatusBadge: View {
    let device: Device

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: device.icon)
                .font(.system(size: 52, weight: .medium))
                .foregroundStyle(device.isActive ? device.glow : .white)
                .frame(width: 150, height: 150)
                .background(Theme.panelStrong, in: Circle())
            Text(device.statusText).font(.title2.weight(.semibold)).foregroundStyle(.white)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// Auto mode: keep the home between two temperatures.
private struct TemperatureRange: View {
    let device: Device
    let commit: (Double, Double) -> Void

    private var step: Double { Format.usesFahrenheit ? 5.0 / 9 : 0.5 }

    private func change(low: Double = 0, high: Double = 0) {
        let limits = device.tempLimits
        // Heating and cooling need a gap, or they fight each other.
        let gap = 1.7
        var newLow = min(max((device.lowTemp ?? 20) + low * step, limits.lowerBound), limits.upperBound - gap)
        var newHigh = min(max((device.highTemp ?? 24) + high * step, limits.lowerBound + gap), limits.upperBound)
        if newHigh - newLow < gap {
            if low != 0 { newHigh = newLow + gap } else { newLow = newHigh - gap }
        }
        commit(newLow, newHigh)
    }

    var body: some View {
        VStack(spacing: 14) {
            if let now = device.currentTemp {
                Text(Format.temp(now)).font(.system(size: 72, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            }
            StepperRow(title: "Heat to", value: Format.temp(device.lowTemp ?? 20), minus: { change(low: -1) }, plus: { change(low: 1) })
            StepperRow(title: "Cool to", value: Format.temp(device.highTemp ?? 24), minus: { change(high: -1) }, plus: { change(high: 1) })
        }
    }
}

// MARK: - Everything below the big control

private struct SecondaryControls: View {
    let device: Device
    @EnvironmentObject private var hub: DeviceHub

    private func send(_ command: Command) { hub.send(command, to: device) }

    var body: some View {
        VStack(spacing: 22) {
            if device.kind == .light { lightColors }
            if device.kind == .camera && device.source == .unifi { ProtectEventsView(device: device) }
            if device.modes.count > 1 {
                VStack(spacing: 10) {
                    SectionTitle(text: "Mode")
                    ModePicker(modes: device.modes, selected: device.mode, tint: device.glow) { send(.mode($0)) }
                }
            }
            if let target = device.targetHumidity {
                StepperRow(title: "Target humidity", value: "\(target)%",
                           minus: { send(.targetHumidity(max(target - 5, 30))) },
                           plus: { send(.targetHumidity(min(target + 5, 80))) })
            }
            let extras = Extra.allCases.filter { device.extras[$0] != nil }
            if !extras.isEmpty {
                VStack(spacing: 0) {
                    ForEach(extras) { extra in
                        Toggle(isOn: Binding(get: { device.extras[extra] ?? false }, set: { send(.extra(extra, $0)) })) {
                            Label(extra.title, systemImage: extra.icon).foregroundStyle(.white)
                        }
                        .tint(Theme.mint)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                }
                .panel(20)
            }
        }
    }

    @ViewBuilder private var lightColors: some View {
        if let range = device.kelvinRange {
            let span = Double(range.upperBound - range.lowerBound)
            let now = Double((device.kelvin ?? 3000) - range.lowerBound) / span
            VStack(spacing: 10) {
                SectionTitle(text: "Warmth")
                GradientSlider(value: now, colors: stride(from: 0.0, through: 1.0, by: 0.25).map { Color.kelvin(range.lowerBound + Int(span * $0)) }, label: "Warmth") {
                    send(.kelvin(range.lowerBound + Int(span * $0)))
                }
            }
        }
        if device.supportsColor {
            let hue = device.hue ?? 30
            let saturation = device.saturation ?? 0
            VStack(spacing: 10) {
                SectionTitle(text: "Color")
                GradientSlider(value: hue / 360, colors: stride(from: 0.0, through: 1.0, by: 1.0 / 12).map { Color(hue: $0, saturation: 0.8, brightness: 1) }, label: "Color") {
                    send(.color(hue: min($0 * 360, 359), saturation: saturation < 0.2 ? 0.9 : saturation))
                }
                GradientSlider(value: saturation, colors: [.white, Color(hue: hue / 360, saturation: 0.9, brightness: 1)], label: "Color strength") {
                    send(.color(hue: hue, saturation: $0))
                }
            }
        }
    }
}

private struct Readings: View {
    let device: Device

    private var rows: [(String, String)] {
        var list: [(String, String)] = []
        if device.waterEmpty { list.append(("Water tank", "Needs water")) }
        if let watts = device.watts { list.append(("Using now", Format.watts(watts))) }
        if let energy = device.kwhToday { list.append(("Used today", String(format: "%.2f kWh", energy))) }
        if let quality = device.airQuality { list.append(("Air quality", quality)) }
        if let dust = device.pm25 { list.append(("Fine dust (PM2.5)", "\(Int(dust)) µg/m³")) }
        if let humidity = device.humidity { list.append(("Humidity", "\(Int(humidity))%")) }
        if let life = device.filterLife { list.append(("Filter life", "\(life)%")) }
        if let battery = device.battery { list.append(("Battery", "\(battery)%")) }
        if let model = device.model { list.append(("Model", model)) }
        list.append(("Connected through", device.source.shortTitle))
        return list
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.0) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.0).foregroundStyle(Theme.quiet)
                    Spacer(minLength: 16)
                    Text(row.1).foregroundStyle(.white).multilineTextAlignment(.trailing)
                }
                .font(.subheadline)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .accessibilityElement(children: .combine)
            }
        }
        .panel(20)
    }
}
