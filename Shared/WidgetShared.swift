import AppIntents
import SwiftUI

// Shared by the app and its widgets. The app writes what the widgets show;
// widget buttons run their actions inside the app, which is the only place
// Apple lets HomeKit be controlled from.

// MARK: - What the widgets see

struct WidgetDevice: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var room: String?
    var icon: String
    var status: String
    var active: Bool
    /// The tile's button can act straight away (false for offline devices, sensors, and doors that need Face ID).
    var canToggle: Bool
    var rgb: [Double]

    var glow: Color {
        rgb.count == 3 ? Color(red: rgb[0], green: rgb[1], blue: rgb[2]) : WidgetPalette.lamp
    }

    var link: URL {
        var parts = URLComponents()
        parts.scheme = "skihome"
        parts.host = "device"
        parts.queryItems = [URLQueryItem(name: "id", value: id)]
        return parts.url ?? URL(string: "skihome://")!
    }
}

struct WidgetScene: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var icon: String
    var rgb: [Double]

    var tint: Color {
        rgb.count == 3 ? Color(red: rgb[0], green: rgb[1], blue: rgb[2]) : WidgetPalette.lamp
    }
}

struct WidgetSnapshot: Codable, Equatable, Sendable {
    var devices: [WidgetDevice] = []
    var favorites: [String] = []
    var scenes: [WidgetScene] = []

    func device(_ id: String) -> WidgetDevice? { devices.first { $0.id == id } }

    /// Favorites first, then everything else that can be switched.
    var suggested: [WidgetDevice] {
        let favs = favorites.compactMap(device)
        return favs + devices.filter { !favorites.contains($0.id) && $0.canToggle }
    }
}

enum WidgetStore {
    static let group = "group.com.skistudio.home"
    private static let key = "snapshot"

    static func load() -> WidgetSnapshot {
        guard let data = UserDefaults(suiteName: group)?.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return WidgetSnapshot() }
        return snapshot
    }

    /// Returns true when something changed, so the widgets only reload when they need to.
    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        guard snapshot != load(), let data = try? JSONEncoder().encode(snapshot) else { return false }
        UserDefaults(suiteName: group)?.set(data, forKey: key)
        return true
    }
}

enum WidgetPalette {
    static let night = Color(red: 0.043, green: 0.055, blue: 0.086)
    static let dusk = Color(red: 0.098, green: 0.118, blue: 0.172)
    static let lamp = Color(red: 1.0, green: 0.77, blue: 0.40)
}

// MARK: - Picking devices and scenes in widget settings

struct DeviceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Device"
    static let defaultQuery = DeviceQuery()

    var id: String
    var name: String
    var room: String?
    var icon: String

    init(_ device: WidgetDevice) {
        id = device.id
        name = device.name
        room = device.room
        icon = device.icon
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: room.map { LocalizedStringResource(stringLiteral: $0) }, image: .init(systemName: icon))
    }
}

struct DeviceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [DeviceEntity] {
        let snapshot = WidgetStore.load()
        return identifiers.compactMap(snapshot.device).map(DeviceEntity.init)
    }

    func suggestedEntities() async throws -> [DeviceEntity] {
        WidgetStore.load().suggested.map(DeviceEntity.init)
    }
}

struct SceneEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Scene"
    static let defaultQuery = SceneQuery()

    var id: String
    var name: String
    var icon: String

    init(_ scene: WidgetScene) {
        id = scene.id
        name = scene.name
        icon = scene.icon
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: icon))
    }
}

struct SceneQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SceneEntity] {
        let scenes = WidgetStore.load().scenes
        return identifiers.compactMap { id in scenes.first { $0.id == id } }.map(SceneEntity.init)
    }

    func suggestedEntities() async throws -> [SceneEntity] {
        WidgetStore.load().scenes.map(SceneEntity.init)
    }
}

// MARK: - Widget settings

struct ChooseDevicesIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose devices"
    static let description = IntentDescription("Leave empty to show your favorites.")

    @Parameter(title: "Devices")
    var devices: [DeviceEntity]?

    init() {}
}

struct ChooseDeviceIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a device"

    @Parameter(title: "Device")
    var device: DeviceEntity?

    init() {}
}

struct ChooseDeviceControl: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a device"

    @Parameter(title: "Device")
    var device: DeviceEntity?

    init() {}
}

struct ChooseSceneControl: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Choose a scene"

    @Parameter(title: "Scene")
    var scene: SceneEntity?

    init() {}
}

// MARK: - Actions

enum WidgetAction: Sendable {
    case set(deviceID: String, on: Bool)
    case scene(String)
}

struct WidgetError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// The app fills this in when it starts. LiveActivityIntent makes the system run
/// widget buttons in the app's process, so the handler is there when they fire.
enum WidgetBridge {
    @MainActor static var handler: (@MainActor (WidgetAction) async throws -> Void)?

    @MainActor
    static func run(_ action: WidgetAction) async throws {
        guard let handler else { throw WidgetError(message: "Open Ski Home once, then try again.") }
        try await handler(action)
    }
}

/// A tap on a widget tile.
struct ToggleDeviceIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Switch a device"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Device ID") var deviceID: String
    @Parameter(title: "Turn on") var turnOn: Bool

    init() {}

    init(deviceID: String, turnOn: Bool) {
        self.deviceID = deviceID
        self.turnOn = turnOn
    }

    func perform() async throws -> some IntentResult {
        try await WidgetBridge.run(.set(deviceID: deviceID, on: turnOn))
        return .result()
    }
}

/// The switch in Control Center.
struct SetDeviceIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Set a device"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Device ID") var deviceID: String
    @Parameter(title: "On") var value: Bool

    init() {}

    init(deviceID: String) {
        self.deviceID = deviceID
    }

    func perform() async throws -> some IntentResult {
        try await WidgetBridge.run(.set(deviceID: deviceID, on: value))
        return .result()
    }
}

struct RunSceneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Run a scene"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Scene ID") var sceneID: String

    init() {}

    init(sceneID: String) {
        self.sceneID = sceneID
    }

    func perform() async throws -> some IntentResult {
        try await WidgetBridge.run(.scene(sceneID))
        return .result()
    }
}
