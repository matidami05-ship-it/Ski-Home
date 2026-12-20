import SwiftUI

/// One device. The round button switches it, the rest of the tile opens its controls.
struct DeviceTile: View {
    let device: Device
    var showRoom = false

    @EnvironmentObject private var hub: DeviceHub
    @EnvironmentObject private var router: Router
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 126

    private var lit: Bool { device.isActive }

    /// How full the tile glows. Dim lights glow part of the way across.
    private var fill: Double {
        guard lit else { return 0 }
        if device.kind == .light { return max(device.brightness ?? 1, 0.12) }
        if device.kind == .shade { return max(device.position ?? 1, 0.12) }
        return 1
    }

    var body: some View {
        Button { router.device = OpenDevice(id: device.id) } label: { card }
            .buttonStyle(PressStyle())
            .overlay(alignment: .topLeading) { switchButton.padding(12) }
            .contextMenu { menu }
            .opacity(device.online ? 1 : 0.5)
            .sensoryFeedback(.impact(weight: .light), trigger: lit)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: 56)
            Text(device.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(showRoom && device.room != nil ? "\(device.room ?? "") · \(device.statusText)" : device.statusText)
                .font(.footnote)
                .foregroundStyle(lit ? device.glow : Theme.quiet)
                .lineLimit(1)
                .contentTransition(.numericText())
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
        .background { background }
        .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(device.name), \(device.statusText)")
        .accessibilityHint("Opens the controls")
    }

    private var background: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                Theme.panel
                LinearGradient(colors: [device.glow.opacity(0.38), device.glow.opacity(0.16)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(width: space.size.width * CGFloat(fill))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(lit ? device.glow.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1)
        }
        .animation(.spring(duration: 0.4), value: fill)
    }

    @ViewBuilder private var switchButton: some View {
        let icon = Image(systemName: device.icon)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(lit ? Theme.night : .white.opacity(0.85))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 44, height: 44)
            .background(lit ? AnyShapeStyle(device.glow) : AnyShapeStyle(Theme.panelStrong), in: Circle())
            .shadow(color: lit ? device.glow.opacity(0.55) : .clear, radius: 12)

        if device.canToggle {
            Button { hub.toggle(device) } label: { icon }
                .buttonStyle(PressStyle())
                .accessibilityLabel(toggleLabel)
        } else {
            icon.allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private var toggleLabel: String {
        switch device.kind {
        case .lock: return device.lock == .locked ? "Unlock \(device.name)" : "Lock \(device.name)"
        case .garage, .shade: return lit ? "Close \(device.name)" : "Open \(device.name)"
        default: return lit ? "Turn off \(device.name)" : "Turn on \(device.name)"
        }
    }

    @ViewBuilder private var menu: some View {
        if device.canToggle {
            Button(toggleLabel, systemImage: "power") { hub.toggle(device) }
        }
        Button(hub.isFavorite(device.id) ? "Remove from favorites" : "Add to favorites",
               systemImage: hub.isFavorite(device.id) ? "star.slash" : "star") {
            hub.toggleFavorite(device.id)
        }
        Button("Hide", systemImage: "eye.slash") { hub.setHidden(device.id, true) }
    }
}

struct TileGrid: View {
    let devices: [Device]
    var showRoom = false

    var body: some View {
        LazyVGrid(columns: tileColumns, spacing: 12) {
            ForEach(devices) { device in
                DeviceTile(device: device, showRoom: showRoom)
            }
        }
    }
}
