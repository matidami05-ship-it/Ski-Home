import SwiftUI

/// Pick the icon a device shows in Ski Home, its widgets and Control Center.
struct IconPickerView: View {
    let deviceID: String
    @EnvironmentObject private var hub: DeviceHub
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private struct IconGroup: Identifiable {
        let title: String
        let symbols: [String]
        var id: String { title }
    }

    private static let groups: [IconGroup] = [
        IconGroup(title: "Lights", symbols: [
            "lightbulb.fill", "lightbulb.2.fill", "lightbulb.led.fill", "lamp.desk.fill", "lamp.floor.fill",
            "lamp.table.fill", "lamp.ceiling.fill", "chandelier.fill", "light.strip.2", "light.recessed.fill",
            "light.panel.fill", "light.cylindrical.ceiling.fill", "sun.max.fill", "moon.stars.fill", "sparkles"
        ]),
        IconGroup(title: "Plugs and switches", symbols: [
            "powerplug.fill", "poweroutlet.type.b.fill", "poweroutlet.strip.fill", "lightswitch.on.fill",
            "switch.2", "power", "bolt.fill", "ev.charger.fill", "battery.100percent.bolt"
        ]),
        IconGroup(title: "Heating and air", symbols: [
            "fan.fill", "fan.ceiling.fill", "fan.desk.fill", "fan.floor.fill", "air.purifier.fill",
            "humidifier.fill", "dehumidifier.fill", "heater.vertical.fill", "air.conditioner.horizontal.fill",
            "thermometer.medium", "snowflake", "flame.fill", "wind"
        ]),
        IconGroup(title: "Kitchen and laundry", symbols: [
            "refrigerator.fill", "oven.fill", "microwave.fill", "cooktop.fill", "stove.fill", "dishwasher.fill",
            "washer.fill", "dryer.fill", "cup.and.saucer.fill", "mug.fill", "frying.pan.fill", "sink.fill"
        ]),
        IconGroup(title: "Entertainment", symbols: [
            "tv.fill", "appletv.fill", "videoprojector.fill", "hifispeaker.fill", "homepod.fill",
            "gamecontroller.fill", "headphones", "music.note", "radio.fill"
        ]),
        IconGroup(title: "Outside", symbols: [
            "tree.fill", "leaf.fill", "sprinkler.and.droplets.fill", "drop.fill", "door.garage.closed",
            "door.left.hand.closed", "house.fill", "car.fill", "figure.pool.swim", "sun.horizon.fill"
        ]),
        IconGroup(title: "Around the house", symbols: [
            "bed.double.fill", "sofa.fill", "chair.lounge.fill", "shower.fill", "bathtub.fill", "toilet.fill",
            "pawprint.fill", "fish.fill", "teddybear.fill", "printer.fill", "desktopcomputer", "wifi.router.fill",
            "camera.fill", "lock.fill", "bell.fill", "star.fill", "heart.fill"
        ])
    ]

    private var shown: [IconGroup] {
        let words = search.lowercased().trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return Self.groups }
        return Self.groups.compactMap { group in
            if group.title.lowercased().contains(words) { return group }
            let matches = group.symbols.filter { $0.replacingOccurrences(of: ".", with: " ").contains(words) }
            return matches.isEmpty ? nil : IconGroup(title: group.title, symbols: matches)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let device = hub.device(deviceID) {
                    VStack(alignment: .leading, spacing: 24) {
                        automatic(device)
                        ForEach(shown) { group in
                            VStack(alignment: .leading, spacing: 12) {
                                Text(group.title)
                                    .font(.headline)
                                    .foregroundStyle(Theme.quiet)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 12)], spacing: 12) {
                                    ForEach(group.symbols, id: \.self) { symbol in
                                        tile(symbol, picked: device.customIcon == symbol, glow: device.glow) {
                                            hub.setIcon(deviceID, to: symbol)
                                            dismiss()
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .background(Theme.night.ignoresSafeArea())
            .searchable(text: $search, prompt: "Search icons")
            .navigationTitle("Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func automatic(_ device: Device) -> some View {
        Button {
            hub.setIcon(deviceID, to: nil)
            dismiss()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: device.automaticIcon)
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .foregroundStyle(device.customIcon == nil ? device.glow : .white)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Automatic").font(.body.weight(.semibold)).foregroundStyle(.white)
                    Text("Changes with the device, like a bulb that lights up when on")
                        .font(.footnote)
                        .foregroundStyle(Theme.quiet)
                }
                Spacer()
                if device.customIcon == nil {
                    Image(systemName: "checkmark").foregroundStyle(device.glow)
                }
            }
            .padding(14)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func tile(_ symbol: String, picked: Bool, glow: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(maxWidth: .infinity, minHeight: 58)
                .foregroundStyle(picked ? Theme.night : .white)
                .background(picked ? glow : Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(symbol.replacingOccurrences(of: ".", with: " "))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}
