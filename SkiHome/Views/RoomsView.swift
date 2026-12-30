import SwiftUI

struct RoomsView: View {
    @EnvironmentObject private var hub: DeviceHub

    private let columns = [GridItem(.adaptive(minimum: 280), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(hub.rooms) { room in
                        NavigationLink(value: room.id) { RoomCard(room: room) }
                            .buttonStyle(PressStyle())
                    }
                }
                .padding(18)
            }
            .overlay {
                if hub.rooms.isEmpty {
                    ContentUnavailableView("No rooms yet", systemImage: "square.split.bottomrightquarter", description: Text("Rooms come from Apple Home. You can also set a room on any device."))
                }
            }
            .background { AmbientBackground(colors: []) }
            .navigationTitle("Rooms")
            .navigationDestination(for: String.self) { RoomView(roomID: $0) }
            .refreshable { await hub.refreshFromPull() }
        }
    }
}

private struct RoomCard: View {
    let room: RoomGroup

    var body: some View {
        let active = room.devices.filter(\.isActive)
        let temperature = room.devices.compactMap(\.currentTemp).first
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(room.name).font(.title2.weight(.bold)).foregroundStyle(.white)
                Spacer()
                if let temperature {
                    Text(Format.temp(temperature)).font(.title3.weight(.medium)).foregroundStyle(Theme.quiet)
                }
            }
            HStack(spacing: 8) {
                ForEach(room.devices.prefix(6)) { device in
                    Image(systemName: device.icon)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(device.isActive ? Theme.night : .white.opacity(0.7))
                        .frame(width: 36, height: 36)
                        .background(device.isActive ? AnyShapeStyle(device.glow) : AnyShapeStyle(Theme.panelStrong), in: Circle())
                }
                if room.devices.count > 6 {
                    Text("+\(room.devices.count - 6)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
                }
            }
            Text(active.isEmpty ? "Everything off" : "\(active.count) of \(room.devices.count) active")
                .font(.footnote)
                .foregroundStyle(Theme.quiet)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let color = active.first { $0.kind == .light }?.glow
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(LinearGradient(colors: [(color ?? .white).opacity(color == nil ? 0.07 : 0.28), Color.white.opacity(0.06)], startPoint: .topTrailing, endPoint: .bottomLeading))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(room.name), \(active.count) of \(room.devices.count) devices active")
        .accessibilityAddTraits(.isButton)
    }
}

struct RoomView: View {
    let roomID: String
    @EnvironmentObject private var hub: DeviceHub

    var body: some View {
        let room = hub.rooms.first { $0.id == roomID }
        let devices = room?.devices ?? []
        ScrollView {
            VStack(spacing: 18) {
                if devices.contains(where: { $0.power == true }) {
                    Button { hub.turnOff(devices) } label: {
                        Label("Turn everything off", systemImage: "power")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .panel(20)
                    }
                    .buttonStyle(PressStyle())
                }
                TileGrid(devices: devices)
            }
            .padding(18)
        }
        .background { AmbientBackground(colors: devices.filter { $0.isActive && $0.kind == .light }.prefix(5).map(\.glow)) }
        .navigationTitle(room?.name ?? "Room")
        .refreshable { await hub.refreshFromPull() }
    }
}
