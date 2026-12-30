import LocalAuthentication
import SwiftUI

// MARK: - What every service has to offer

@MainActor
protocol DeviceProvider: AnyObject {
    var source: Source { get }
    var onChange: (() -> Void)? { get set }
    /// Seconds between checks. nil when the service reports changes by itself.
    var pollInterval: TimeInterval? { get }
    var nativeScenes: [NativeScene] { get }
    func devices() async throws -> [Device]
    func send(_ command: Command, to device: Device) async throws
    func run(_ scene: NativeScene) async throws
}

extension DeviceProvider {
    var nativeScenes: [NativeScene] { [] }
    func run(_ scene: NativeScene) async throws {}
}

/// A scene that lives in Apple Home or Home Assistant.
struct NativeScene: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let icon: String
    let source: Source
}

/// A scene made in Ski Home. It can mix devices from any service.
struct SkiScene: Identifiable, Codable, Hashable, Sendable {
    struct Action: Codable, Hashable, Identifiable, Sendable {
        var deviceID: String
        var deviceName: String
        var commands: [Command]
        var id: String { deviceID }
    }

    var id = UUID()
    var name: String
    var icon: String
    var tint: Int
    var actions: [Action]
}

struct Preferences: Codable {
    var connected: [Source] = []
    var favorites: [String] = []
    var hidden: [String] = []
    var names: [String: String] = [:]
    var rooms: [String: String] = [:]
    var faceIDForDoors = true
    /// Icons picked in Ski Home. Optional so settings saved by older versions still load.
    var icons: [String: String]?
}

struct RoomGroup: Identifiable {
    let name: String
    let devices: [Device]
    var id: String { name.lowercased() }
}

enum LinkState: Equatable {
    case connecting
    case ready
    case failed(String)
}

// MARK: - Hub

/// Holds every device from every service, and sends commands to the right one.
@MainActor
final class DeviceHub: ObservableObject {
    static let shared = DeviceHub()

    @Published private(set) var devices: [Device] = []
    @Published private(set) var nativeScenes: [NativeScene] = []
    @Published private(set) var links: [Source: LinkState] = [:]
    @Published private(set) var runningScene: String?
    @Published var toast: String?
    @Published var prefs: Preferences {
        didSet {
            if !isDemoRun {
                Saved.store(prefs, "prefs")
                if !applyingCloud { CloudSettings.store(prefs, "prefs") }
            }
            rebuild()
        }
    }
    @Published var scenes: [SkiScene] {
        didSet {
            if !isDemoRun {
                Saved.store(scenes, "scenes")
                if !applyingCloud { CloudSettings.store(scenes, "scenes") }
            }
            scheduleWidgetSnapshot()
        }
    }

    private(set) var homeKit: HomeKitProvider?
    private var providers: [Source: DeviceProvider] = [:]
    private var raw: [Source: [Device]] = [:]
    private var lastPoll: [Source: Date] = [:]
    private var refreshing: Set<Source> = []
    private var refreshAgain: Set<Source> = []
    /// Checks in a row that failed. One bad answer doesn't make a service look disconnected.
    private var failures: [Source: Int] = [:]
    /// Ignore old readings for a moment after a command, so switches don't flicker back.
    private var holdUntil: [String: Date] = [:]
    private var pollTask: Task<Void, Never>?
    private var widgetTask: Task<Void, Never>?
    private let isDemoRun = ProcessInfo.processInfo.arguments.contains("-demo")
    /// True while settings from another device are being put in place, so they aren't sent straight back.
    private var applyingCloud = false

    private init() {
        if ProcessInfo.processInfo.arguments.contains("-demo") {
            var demo = Preferences()
            demo.connected = [.demo]
            demo.favorites = DemoProvider.favorites
            prefs = demo
            scenes = DemoProvider.scenes
        } else {
            Keychain.moveToICloud()
            CloudSettings.synchronize()
            prefs = CloudSettings.newer(Preferences.self, "prefs") ?? Saved.load(Preferences.self, "prefs") ?? Preferences()
            scenes = CloudSettings.newer([SkiScene].self, "scenes") ?? Saved.load([SkiScene].self, "scenes") ?? []
        }
        for source in prefs.connected { attach(source) }
        if !isDemoRun {
            CloudSettings.watch { [weak self] in self?.applyCloud() }
            // First run of this version: put this phone's settings in iCloud if iCloud has none yet.
            if UserDefaults.standard.object(forKey: "changed.prefs") == nil { CloudSettings.store(prefs, "prefs") }
            if UserDefaults.standard.object(forKey: "changed.scenes") == nil { CloudSettings.store(scenes, "scenes") }
        }
    }

    /// Another iPhone or iPad changed names, rooms, icons, favorites, scenes or services.
    private func applyCloud() {
        applyingCloud = true
        defer { applyingCloud = false }
        if let newScenes = CloudSettings.newer([SkiScene].self, "scenes") { scenes = newScenes }
        guard let newPrefs = CloudSettings.newer(Preferences.self, "prefs") else { return }
        let before = Set(prefs.connected)
        let after = Set(newPrefs.connected)
        // Services turned off elsewhere: stop using them here. Their sign-ins leave with iCloud Keychain.
        for source in before.subtracting(after) {
            providers[source]?.onChange = nil
            providers[source] = nil
            raw[source] = nil
            links[source] = nil
            failures[source] = nil
            if source == .homekit { homeKit = nil }
        }
        prefs = newPrefs
        // Services turned on elsewhere: their sign-ins arrive with iCloud Keychain.
        for source in after.subtracting(before) {
            attach(source)
            Task { await refresh(source) }
        }
    }

    // MARK: Services

    var isEmpty: Bool { prefs.connected.isEmpty }

    func isConnected(_ source: Source) -> Bool { prefs.connected.contains(source) }

    private func makeProvider(_ source: Source) -> DeviceProvider {
        switch source {
        case .homekit:
            let provider = HomeKitProvider()
            homeKit = provider
            return provider
        case .vesync: return VeSyncProvider()
        case .govee: return GoveeProvider()
        case .lifx: return LIFXProvider()
        case .homeassistant: return HomeAssistantProvider()
        case .unifi: return UniFiProvider()
        case .demo: return DemoProvider()
        }
    }

    private func attach(_ source: Source) {
        let provider = makeProvider(source)
        provider.onChange = { [weak self] in
            Task { await self?.refresh(source, again: true) }
        }
        providers[source] = provider
        links[source] = .connecting
    }

    func connect(_ source: Source) async {
        attach(source)
        if !prefs.connected.contains(source) { prefs.connected.append(source) }
        await refresh(source)
        if source == .demo, prefs.favorites.isEmpty { prefs.favorites = DemoProvider.favorites }
    }

    func disconnect(_ source: Source) {
        providers[source]?.onChange = nil
        providers[source] = nil
        raw[source] = nil
        links[source] = nil
        failures[source] = nil
        if source == .homekit { homeKit = nil }
        switch source {
        case .vesync: VeSyncProvider.forget()
        case .govee: Keychain.set(nil, for: "govee.key")
        case .lifx: Keychain.set(nil, for: "lifx.token")
        case .unifi: UniFiClient.forget()
        case .homeassistant:
            Keychain.set(nil, for: "ha.token")
            Keychain.set(nil, for: "ha.url")
        default: break
        }
        prefs.connected.removeAll { $0 == source }
    }

    // MARK: Reading

    func startPolling() {
        guard pollTask == nil else { return }
        // Coming back to the app: check everything again unless it was only a moment ago.
        lastPoll = lastPoll.filter { Date().timeIntervalSince($0.value) < 20 }
        homeKit?.wake()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollDue()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func pollDue() async {
        for (source, provider) in providers {
            if let last = lastPoll[source] {
                guard let interval = provider.pollInterval, Date().timeIntervalSince(last) >= interval else { continue }
            }
            Task { await refresh(source) }
        }
    }

    /// Pull to refresh. SwiftUI cancels its own task when the screen redraws, so the refresh runs on its own and isn't cut off halfway.
    func refreshFromPull() async {
        await Task { await self.refreshAll() }.value
    }

    func refreshAll() async {
        // Its own task, so a pull-to-refresh that iOS ends early can't cancel the requests halfway.
        let sources = prefs.connected
        let work = Task {
            await withTaskGroup(of: Void.self) { group in
                for source in sources {
                    group.addTask { await self.refresh(source) }
                }
            }
        }
        await work.value
    }

    /// `again` asks for one more check if one is already running, because something changed since it began.
    func refresh(_ source: Source, again: Bool = false) async {
        guard let provider = providers[source] else { return }
        if refreshing.contains(source) {
            if again { refreshAgain.insert(source) }
            return
        }
        refreshing.insert(source)
        lastPoll[source] = Date()
        let started = Date()
        do {
            let fresh = try await provider.devices()
            guard providers[source] != nil else {
                refreshing.remove(source)
                return
            }
            let old = Dictionary((raw[source] ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            raw[source] = fresh.map { device in
                // A reading that began before the last command settled is out of date.
                if let hold = holdUntil[device.id], started < hold, let current = old[device.id] { return current }
                return device
            }
            links[source] = .ready
            failures[source] = 0
        } catch is CancellationError {
            // Stopped partway, not a failure. Leave everything as it was.
        } catch {
            let count = (failures[source] ?? 0) + 1
            failures[source] = count
            // Keep showing the last good state through a brief hiccup. Only after
            // three failed checks in a row (or on the very first connect) report it.
            if raw[source] == nil || count >= 3 {
                links[source] = .failed(error.localizedDescription)
                raw[source] = raw[source]?.map { device in
                    var copy = device
                    copy.online = false
                    return copy
                }
            }
        }
        refreshing.remove(source)
        rebuild()
        if refreshAgain.remove(source) != nil { await refresh(source) }
    }

    private func rebuild() {
        var list: [Device] = []
        for source in Source.allCases {
            guard prefs.connected.contains(source) else { continue }
            for device in raw[source] ?? [] {
                var copy = device
                if let name = prefs.names[device.id], !name.isEmpty { copy.name = name }
                if let room = prefs.rooms[device.id] { copy.room = room.isEmpty ? nil : room }
                copy.customIcon = prefs.icons?[device.id]
                list.append(copy)
            }
        }
        if list != devices { devices = list }
        let found = Source.allCases.flatMap { providers[$0]?.nativeScenes ?? [] }
        if found != nativeScenes { nativeScenes = found }
        scheduleWidgetSnapshot()
    }

    /// Many changes arrive together, so wait a moment and update the widgets once.
    private func scheduleWidgetSnapshot() {
        guard !isDemoRun else { return }
        widgetTask?.cancel()
        widgetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            self?.writeWidgetSnapshot()
        }
    }

    // MARK: Lists for the screens

    var visible: [Device] {
        let hidden = Set(prefs.hidden)
        return devices.filter { !hidden.contains($0.id) }
    }

    var favorites: [Device] {
        let byID = Dictionary(visible.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return prefs.favorites.compactMap { byID[$0] }
    }

    /// Rooms are matched by name, so a VeSync purifier set to "Bedroom" sits beside the Apple Home devices there.
    var rooms: [RoomGroup] {
        let groups = Dictionary(grouping: visible) { ($0.room ?? "Other").trimmingCharacters(in: .whitespaces).lowercased() }
        return groups.values
            .map { list in
                RoomGroup(
                    name: list.first?.room?.trimmingCharacters(in: .whitespaces) ?? "Other",
                    devices: list.sorted { a, b in
                        let rank = DeviceHub.order(a.kind) - DeviceHub.order(b.kind)
                        return rank == 0 ? a.name.localizedStandardCompare(b.name) == .orderedAscending : rank < 0
                    }
                )
            }
            .sorted { a, b in
                if a.name == "Other" { return false }
                if b.name == "Other" { return true }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    var roomNames: [String] { rooms.map(\.name).filter { $0 != "Other" } }

    private static func order(_ kind: Kind) -> Int { Kind.allCases.firstIndex(of: kind) ?? 99 }

    func device(_ id: String) -> Device? { devices.first { $0.id == id } }

    // MARK: Commands

    func toggle(_ device: Device) {
        guard let command = device.toggleCommand else { return }
        send(command, to: device)
    }

    func send(_ command: Command, to device: Device) {
        Task { await perform(command, deviceID: device.id) }
    }

    private func confirmed(_ command: Command, _ device: Device) async -> Bool {
        guard prefs.faceIDForDoors, device.source != .demo,
              Device.needsConfirmation(command, kind: device.kind) else { return true }
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        let verb = device.kind == .lock ? "Unlock" : (device.kind == .garage ? "Open" : "Change")
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "\(verb) \(device.name)")) ?? false
    }

    @discardableResult
    private func perform(_ command: Command, deviceID: String, quiet: Bool = false) async -> Bool {
        guard let device = self.device(deviceID), let provider = providers[device.source] else { return false }
        guard await confirmed(command, device) else { return false }

        let source = device.source
        guard let index = raw[source]?.firstIndex(where: { $0.id == deviceID }), let before = raw[source]?[index] else { return false }
        raw[source]?[index].apply(command)
        holdUntil[deviceID] = Date().addingTimeInterval(3)
        rebuild()
        do {
            try await provider.send(command, to: before)
            holdUntil[deviceID] = Date().addingTimeInterval(2)
            if provider.pollInterval == nil {
                // Check where a lock, door or shade really ended up.
                Task {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    await self.refresh(source, again: true)
                }
            }
            return true
        } catch {
            holdUntil[deviceID] = nil
            if let now = raw[source]?.firstIndex(where: { $0.id == deviceID }) { raw[source]?[now] = before }
            rebuild()
            if !quiet { toast = "\(device.name): \(error.localizedDescription)" }
            return false
        }
    }

    func turnOff(_ list: [Device]) {
        Task {
            let failed = await runAll(list.filter { $0.power == true }.map {
                SkiScene.Action(deviceID: $0.id, deviceName: $0.name, commands: [.power(false)])
            })
            report(failed)
        }
    }

    // MARK: Scenes

    func run(_ scene: SkiScene) {
        Task { await runNow(scene) }
    }

    func run(_ scene: NativeScene) {
        Task {
            do {
                try await runNow(scene)
            } catch {
                toast = "\(scene.name): \(error.localizedDescription)"
            }
        }
    }

    /// Runs a scene and waits until every device has answered. Returns the names that failed.
    @discardableResult
    func runNow(_ scene: SkiScene) async -> [String] {
        runningScene = scene.id.uuidString
        let failed = await runAll(scene.actions)
        runningScene = nil
        report(failed)
        return failed
    }

    func runNow(_ scene: NativeScene) async throws {
        guard let provider = providers[scene.source] else { throw AppError("\(scene.source.title) isn't connected.") }
        runningScene = scene.id
        defer { runningScene = nil }
        try await provider.run(scene)
        try? await Task.sleep(nanoseconds: 700_000_000)
        await refresh(scene.source)
    }

    /// Sends a command and waits for the answer. Used by widgets.
    func performNow(_ command: Command, deviceID: String) async -> Bool {
        await perform(command, deviceID: deviceID, quiet: true)
    }

    /// Runs devices side by side, and each device's steps in order. Returns the names that failed.
    private func runAll(_ actions: [SkiScene.Action]) async -> [String] {
        await withTaskGroup(of: String?.self) { group in
            for action in actions {
                group.addTask {
                    for command in action.commands {
                        let worked = await self.perform(command, deviceID: action.deviceID, quiet: true)
                        if !worked { return action.deviceName }
                    }
                    return nil
                }
            }
            var failed: [String] = []
            for await name in group {
                if let name { failed.append(name) }
            }
            return failed
        }
    }

    private func report(_ failed: [String]) {
        guard !failed.isEmpty else { return }
        toast = failed.count == 1 ? "\(failed[0]) didn't respond." : "\(failed.count) devices didn't respond: \(failed.joined(separator: ", "))"
    }

    // MARK: Personal touches

    func isFavorite(_ id: String) -> Bool { prefs.favorites.contains(id) }

    func toggleFavorite(_ id: String) {
        if let index = prefs.favorites.firstIndex(of: id) {
            prefs.favorites.remove(at: index)
        } else {
            prefs.favorites.append(id)
        }
    }

    func setHidden(_ id: String, _ hidden: Bool) {
        prefs.hidden.removeAll { $0 == id }
        if hidden { prefs.hidden.append(id) }
    }

    func rename(_ id: String, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        prefs.names[id] = clean.isEmpty ? nil : clean
    }

    /// nil goes back to the automatic icon.
    func setIcon(_ id: String, to symbol: String?) {
        var icons = prefs.icons ?? [:]
        icons[id] = symbol
        prefs.icons = icons
    }

    func move(_ id: String, to room: String) {
        prefs.rooms[id] = room.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
