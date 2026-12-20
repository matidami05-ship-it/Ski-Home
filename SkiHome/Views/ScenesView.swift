import SwiftUI

struct ScenesView: View {
    @EnvironmentObject private var hub: DeviceHub
    @State private var editing: SkiScene?

    private let columns = [GridItem(.adaptive(minimum: 156, maximum: 260), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if hub.scenes.isEmpty { intro }
                    if !hub.scenes.isEmpty {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(hub.scenes) { scene in
                                SceneCard(name: scene.name, detail: "\(scene.actions.count) \(scene.actions.count == 1 ? "device" : "devices")", icon: scene.icon,
                                          tint: Theme.sceneTint(scene.tint), running: hub.runningScene == scene.id.uuidString) { hub.run(scene) }
                                    .contextMenu {
                                        Button("Edit", systemImage: "pencil") { editing = scene }
                                        Button("Delete", systemImage: "trash", role: .destructive) { hub.scenes.removeAll { $0.id == scene.id } }
                                    }
                            }
                        }
                    }
                    if !hub.nativeScenes.isEmpty {
                        VStack(spacing: 12) {
                            SectionTitle(text: "From your other apps")
                            LazyVGrid(columns: columns, spacing: 12) {
                                ForEach(hub.nativeScenes) { scene in
                                    SceneCard(name: scene.name, detail: scene.source.shortTitle, icon: scene.icon, tint: Theme.air,
                                              running: hub.runningScene == scene.id) { hub.run(scene) }
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background { AmbientBackground(colors: hub.scenes.prefix(3).map { Theme.sceneTint($0.tint) }) }
            .navigationTitle("Scenes")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New scene", systemImage: "plus", action: create).disabled(hub.visible.isEmpty)
                }
            }
            .sheet(item: $editing) { SceneEditor(scene: $0) }
        }
    }

    private func create() {
        editing = SkiScene(name: "", icon: "wand.and.stars", tint: hub.scenes.count, actions: [])
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("One tap, every device").font(.title2.weight(.bold)).foregroundStyle(.white)
            Text("A scene can mix devices from any service. Set your home the way you like it, then save it here.")
                .foregroundStyle(Theme.quiet)
            Button("Make a scene", action: create)
                .font(.headline)
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Theme.night)
                .disabled(hub.visible.isEmpty)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel(28)
    }
}

private struct SceneCard: View {
    let name: String
    let detail: String
    let icon: String
    let tint: Color
    let running: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                ZStack {
                    if running { ProgressView() } else { Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(tint) }
                }
                .frame(width: 36, height: 36, alignment: .leading)
                Spacer(minLength: 18)
                Text(name).font(.headline).foregroundStyle(.white).lineLimit(2).multilineTextAlignment(.leading)
                Text(detail).font(.footnote).foregroundStyle(Theme.quiet)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .leading)
            .background(LinearGradient(colors: [tint.opacity(0.30), tint.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .sensoryFeedback(.success, trigger: running) { old, new in old && !new }
    }
}

// MARK: - Editor

struct SceneEditor: View {
    @State var scene: SkiScene
    @EnvironmentObject private var hub: DeviceHub
    @Environment(\.dismiss) private var dismiss

    private let icons = ["wand.and.stars", "moon.stars.fill", "sun.horizon.fill", "sun.max.fill", "popcorn.fill", "tv.fill", "fork.knife", "book.fill",
                         "figure.walk", "house.fill", "party.popper.fill", "snowflake", "flame.fill", "leaf.fill", "gamecontroller.fill", "music.note"]

    private var isNew: Bool { !hub.scenes.contains { $0.id == scene.id } }

    private func action(for device: Device) -> SkiScene.Action? { scene.actions.first { $0.deviceID == device.id } }

    private func include(_ device: Device, _ on: Bool) {
        scene.actions.removeAll { $0.deviceID == device.id }
        if on { scene.actions.append(.init(deviceID: device.id, deviceName: device.name, commands: device.snapshot)) }
    }

    private func save() {
        scene.name = scene.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = hub.scenes.firstIndex(where: { $0.id == scene.id }) {
            hub.scenes[index] = scene
        } else {
            hub.scenes.append(scene)
        }
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Scene name", text: $scene.name)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                        ForEach(icons, id: \.self) { icon in
                            let on = scene.icon == icon
                            Button { scene.icon = icon } label: {
                                Image(systemName: icon)
                                    .foregroundStyle(on ? Theme.night : .white)
                                    .frame(width: 44, height: 44)
                                    .background(on ? AnyShapeStyle(Theme.sceneTint(scene.tint)) : AnyShapeStyle(Theme.panel), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(icon.replacingOccurrences(of: ".", with: " "))
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    HStack(spacing: 12) {
                        ForEach(0..<Theme.sceneTints.count, id: \.self) { index in
                            let on = Theme.sceneTint(scene.tint) == Theme.sceneTints[index]
                            Button { scene.tint = index } label: {
                                Circle()
                                    .fill(Theme.sceneTints[index])
                                    .frame(width: 30, height: 30)
                                    .overlay { if on { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Theme.night) } }
                                    .frame(minWidth: 34, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Color \(index + 1)")
                        }
                    }
                }

                Section {
                    Button("Use how everything is right now", systemImage: "camera.viewfinder") {
                        for action in scene.actions {
                            if let device = hub.device(action.deviceID) { include(device, true) }
                        }
                    }
                    .disabled(scene.actions.isEmpty)
                } footer: {
                    Text("Turning a device on below saves how it's set at that moment. Change the device in the app first, then come back and press this to update.")
                }

                ForEach(hub.rooms) { room in
                    let devices = room.devices.filter { !$0.snapshot.isEmpty }
                    if !devices.isEmpty {
                        Section(room.name) {
                            ForEach(devices) { device in row(device) }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { AmbientBackground(colors: [Theme.sceneTint(scene.tint)]) }
            .navigationTitle(isNew ? "New scene" : "Edit scene")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(scene.actions.isEmpty || scene.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func row(_ device: Device) -> some View {
        let saved = action(for: device)
        return Toggle(isOn: Binding(get: { saved != nil }, set: { include(device, $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name)
                Text(saved.map { Self.describe($0.commands, device) } ?? device.statusText)
                    .font(.footnote)
                    .foregroundStyle(saved == nil ? Theme.quiet : Theme.sceneTint(scene.tint))
            }
        }
        .tint(Theme.mint)
        .listRowBackground(Theme.panel)
    }

    /// Shows saved commands as plain words by trying them on a copy of the device.
    static func describe(_ commands: [Command], _ device: Device) -> String {
        var copy = device
        copy.online = true
        for command in commands { copy.apply(command) }
        return copy.statusText
    }
}
