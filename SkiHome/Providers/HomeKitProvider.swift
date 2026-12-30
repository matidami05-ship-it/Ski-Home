import HomeKit

/// Apple's short codes for HomeKit services and their settings.
enum HAP: String, CaseIterable {
    // Settings
    case on = "25", brightness = "8", hue = "13", saturation = "2F", colorTemperature = "CE"
    case active = "B0", rotationSpeed = "29", swingMode = "B6"
    case currentTemperature = "11", targetTemperature = "35"
    case currentHeatCool = "F", targetHeatCool = "33"
    case coolingThreshold = "D", heatingThreshold = "12"
    case currentHeaterCooler = "B1", targetHeaterCooler = "B2"
    case currentHumidity = "10", targetHumidity = "34", humidifierThreshold = "CA"
    case targetHumidifier = "B4"
    case targetPurifier = "A8", filterLife = "AB"
    case currentLock = "1D", targetLock = "1E"
    case currentDoor = "E", targetDoor = "32"
    case currentPosition = "6D", targetPosition = "7C"
    case currentSecurity = "66", targetSecurity = "67"
    case motion = "22", contact = "6A", leak = "70", smoke = "76", carbonMonoxide = "69", occupancy = "71"
    case airQuality = "95", pm25 = "C6", lightLevel = "6B"
    case battery = "68", childLock = "A7"

    var uuid: String {
        String(repeating: "0", count: 8 - rawValue.count) + rawValue + "-0000-1000-8000-0026BB765291"
    }
}

enum HAPService: String, CaseIterable {
    case light = "43", outlet = "47", wallSwitch = "49", fan = "40", fan2 = "B7"
    case thermostat = "4A", heaterCooler = "BC", lock = "45", garage = "41"
    case shade = "8C", window = "8B", door = "81"
    case purifier = "BB", humidifier = "BD", security = "7E", valve = "D0", television = "D8"
    case temperatureSensor = "8A", humiditySensor = "82", motionSensor = "85", contactSensor = "80"
    case leakSensor = "83", smokeSensor = "87", carbonMonoxideSensor = "7F", occupancySensor = "86"
    case airQualitySensor = "8D", lightSensor = "84"

    var uuid: String {
        String(repeating: "0", count: 8 - rawValue.count) + rawValue + "-0000-1000-8000-0026BB765291"
    }

    static func from(_ type: String) -> HAPService? {
        let upper = type.uppercased()
        return allCases.first { $0.uuid == upper }
    }

    var kind: Kind {
        switch self {
        case .light: return .light
        case .outlet: return .plug
        case .wallSwitch: return .wallSwitch
        case .fan, .fan2: return .fan
        case .thermostat, .heaterCooler: return .thermostat
        case .lock: return .lock
        case .garage: return .garage
        case .shade, .window, .door: return .shade
        case .purifier: return .purifier
        case .humidifier: return .humidifier
        case .security: return .security
        case .valve: return .valve
        case .television: return .media
        default: return .sensor
        }
    }
}

/// Everything in Apple Home, including Matter devices such as GE Cync plugs.
@MainActor
final class HomeKitProvider: NSObject, DeviceProvider {
    let source = Source.homekit
    let pollInterval: TimeInterval? = nil
    var onChange: (() -> Void)?

    private let manager = HMHomeManager()
    private var loaded = false
    private var watched: Set<UUID> = []
    private var notifyTask: Task<Void, Never>?

    override init() {
        super.init()
        manager.delegate = self
    }

    // MARK: Homes

    var homes: [HMHome] { manager.homes }

    var selectedHomeID: String? {
        get { UserDefaults.standard.string(forKey: "homekit.home") }
        set {
            UserDefaults.standard.set(newValue, forKey: "homekit.home")
            watched = []
            changed()
        }
    }

    var current: HMHome? {
        let homes = manager.homes
        if let id = selectedHomeID, let match = homes.first(where: { $0.uniqueIdentifier.uuidString == id }) { return match }
        return homes.first { $0.isPrimary } ?? homes.first
    }

    /// Forget what was already asked for, so every accessory is read again after a break.
    func wake() { watched = [] }

    /// Several updates often arrive together, so wait a moment and report them once.
    private func changed() {
        notifyTask?.cancel()
        notifyTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            self?.onChange?()
        }
    }

    // MARK: Reading

    func devices() async throws -> [Device] {
        let status = manager.authorizationStatus
        if status.contains(.determined) && !status.contains(.authorized) {
            throw AppError("Ski Home isn't allowed to use Apple Home. Turn on Home Data in iPhone Settings › Apps › Ski Home.")
        }
        // Apple Home can take a few seconds to load the first time.
        var waited = 0
        while !loaded && waited < 40 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            waited += 1
        }
        guard loaded else { throw AppError("Apple Home is still loading.") }
        guard let home = current else { throw AppError("There's no home set up in the Apple Home app yet.") }

        home.delegate = self
        watch(home)

        let wholeHome = home.roomForEntireHome().uniqueIdentifier
        var list: [Device] = []
        for accessory in home.accessories {
            let room = accessory.room.flatMap { $0.uniqueIdentifier == wholeHome ? nil : $0.name }
            let usable = accessory.services.filter { HAPService.from($0.serviceType) != nil }
            for service in usable {
                if let device = makeDevice(service, accessory, room: room, alone: usable.count == 1) { list.append(device) }
            }
            if !(accessory.cameraProfiles ?? []).isEmpty {
                var camera = Device(id: "hkcam:\(accessory.uniqueIdentifier.uuidString)", source: .homekit, name: accessory.name, kind: .camera, room: room)
                camera.online = accessory.isReachable
                camera.model = modelName(accessory)
                list.append(camera)
            }
        }
        return list
    }

    /// Ask each accessory for its current state once, then let it tell us about changes.
    private func watch(_ home: HMHome) {
        for accessory in home.accessories where accessory.isReachable && !watched.contains(accessory.uniqueIdentifier) {
            watched.insert(accessory.uniqueIdentifier)
            accessory.delegate = self
            let services = accessory.services.filter {
                HAPService.from($0.serviceType) != nil || $0.serviceType == HMServiceTypeBattery
            }
            // Only the settings Ski Home shows, one at a time, so a plug behind the home hub
            // isn't flooded with requests just as you tap it.
            let used = Set(HAP.allCases.map(\.uuid))
            let wanted = services.flatMap(\.characteristics).filter { used.contains($0.characteristicType.uppercased()) }
            Task {
                for characteristic in wanted {
                    let properties = characteristic.properties
                    if properties.contains(HMCharacteristicPropertySupportsEventNotification) && !characteristic.isNotificationEnabled {
                        try? await characteristic.enableNotification(true)
                    }
                    if properties.contains(HMCharacteristicPropertyReadable) { try? await characteristic.readValue() }
                }
                changed()
            }
        }
    }

    private func modelName(_ accessory: HMAccessory) -> String? {
        let text = [accessory.manufacturer, accessory.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    private func find(_ service: HMService, _ type: HAP) -> HMCharacteristic? {
        service.characteristics.first { $0.characteristicType.uppercased() == type.uuid }
    }

    private func number(_ service: HMService, _ type: HAP) -> Double? {
        (find(service, type)?.value as? NSNumber)?.doubleValue
    }

    private func flag(_ service: HMService, _ type: HAP) -> Bool? { number(service, type).map { $0 != 0 } }

    /// Keeps only the choices the accessory says it supports.
    private func options(_ service: HMService, _ type: HAP, _ all: [(Int, String)]) -> [ModeOption] {
        let metadata = find(service, type)?.metadata
        let valid = metadata?.validValues?.map(\.intValue)
        let low = metadata?.minimumValue?.intValue ?? 0
        let high = metadata?.maximumValue?.intValue ?? 99
        return all
            .filter { item in valid?.contains(item.0) ?? (item.0 >= low && item.0 <= high) }
            .map { ModeOption(String($0.0), $0.1) }
    }

    private func makeDevice(_ service: HMService, _ accessory: HMAccessory, room: String?, alone: Bool) -> Device? {
        guard let type = HAPService.from(service.serviceType) else { return nil }
        let name = alone || service.name.isEmpty ? accessory.name : service.name
        var device = Device(id: "hk:\(service.uniqueIdentifier.uuidString)", source: .homekit, name: name, kind: type.kind, room: room)
        device.online = accessory.isReachable
        device.model = modelName(accessory)
        if let batteryService = accessory.services.first(where: { $0.serviceType == HMServiceTypeBattery }) {
            device.battery = number(batteryService, .battery).map { Int($0) }
        }

        if find(service, .on) != nil {
            device.power = flag(service, .on) ?? false
        } else if find(service, .active) != nil {
            device.power = flag(service, .active) ?? false
        }

        switch type {
        case .light:
            if find(service, .brightness) != nil { device.brightness = (number(service, .brightness) ?? 100) / 100 }
            if find(service, .hue) != nil {
                device.supportsColor = true
                device.hue = number(service, .hue) ?? 0
                device.saturation = (number(service, .saturation) ?? 0) / 100
            }
            if let warmth = find(service, .colorTemperature) {
                let low = max(warmth.metadata?.minimumValue?.doubleValue ?? 153, 50)
                let high = max(warmth.metadata?.maximumValue?.doubleValue ?? 500, low + 1)
                device.kelvinRange = Int(1_000_000 / high)...Int(1_000_000 / low)
                let value = number(service, .colorTemperature) ?? 370
                device.kelvin = Int(1_000_000 / max(value, 50))
            }

        case .fan, .fan2:
            readSpeed(service, &device)
            if find(service, .swingMode) != nil { device.extras[.oscillation] = flag(service, .swingMode) ?? false }

        case .purifier:
            readSpeed(service, &device)
            device.modes = options(service, .targetPurifier, [(0, "Manual"), (1, "Auto")])
            device.mode = number(service, .targetPurifier).map { String(Int($0)) }
            if find(service, .childLock) != nil { device.extras[.childLock] = flag(service, .childLock) ?? false }
            for other in accessory.services {
                if let life = number(other, .filterLife) { device.filterLife = Int(life) }
                if let level = number(other, .airQuality) { device.airQuality = airQualityName(Int(level)) }
                if let dust = number(other, .pm25) { device.pm25 = dust }
            }

        case .humidifier:
            device.humidity = number(service, .currentHumidity)
            device.modes = options(service, .targetHumidifier, [(0, "Auto"), (1, "Humidify"), (2, "Dehumidify")])
            device.mode = number(service, .targetHumidifier).map { String(Int($0)) }
            if find(service, .humidifierThreshold) != nil { device.targetHumidity = Int(number(service, .humidifierThreshold) ?? 45) }
            readSpeed(service, &device)

        case .thermostat:
            device.power = nil
            device.currentTemp = number(service, .currentTemperature)
            device.humidity = number(service, .currentHumidity)
            device.modes = options(service, .targetHeatCool, [(0, "Off"), (1, "Heat"), (2, "Cool"), (3, "Auto")])
            let mode = Int(number(service, .targetHeatCool) ?? 0)
            device.mode = String(mode)
            if mode == 3, let low = number(service, .heatingThreshold), let high = number(service, .coolingThreshold) {
                device.lowTemp = low
                device.highTemp = high
            } else {
                device.targetTemp = number(service, .targetTemperature)
            }
            device.tempLimits = limits(service, .targetTemperature)

        case .heaterCooler:
            device.currentTemp = number(service, .currentTemperature)
            device.modes = options(service, .targetHeaterCooler, [(0, "Auto"), (1, "Heat"), (2, "Cool")])
            let mode = Int(number(service, .targetHeaterCooler) ?? 0)
            device.mode = String(mode)
            let low = number(service, .heatingThreshold)
            let high = number(service, .coolingThreshold)
            if mode == 0, let low, let high {
                device.lowTemp = low
                device.highTemp = high
            } else {
                device.targetTemp = mode == 1 ? (low ?? high) : (high ?? low)
            }
            device.tempLimits = limits(service, mode == 1 ? .heatingThreshold : .coolingThreshold)
            readSpeed(service, &device)
            if find(service, .swingMode) != nil { device.extras[.oscillation] = flag(service, .swingMode) ?? false }

        case .lock:
            switch Int(number(service, .currentLock) ?? 3) {
            case 0: device.lock = .unlocked
            case 1: device.lock = .locked
            case 2: device.lock = .jammed
            default: device.lock = .unknown
            }

        case .garage:
            switch Int(number(service, .currentDoor) ?? 1) {
            case 0: device.door = .open
            case 2: device.door = .opening
            case 3: device.door = .closing
            case 4: device.door = .stopped
            default: device.door = .closed
            }

        case .shade, .window, .door:
            device.position = (number(service, .currentPosition) ?? 0) / 100

        case .security:
            device.modes = options(service, .targetSecurity, [(0, "Home"), (1, "Away"), (2, "Night"), (3, "Off")])
            let current = Int(number(service, .currentSecurity) ?? 3)
            device.alert = current == 4
            device.mode = number(service, .targetSecurity).map { String(Int($0)) } ?? String(current)

        case .outlet, .wallSwitch, .valve, .television:
            break

        case .temperatureSensor:
            device.currentTemp = number(service, .currentTemperature)
            device.reading = device.currentTemp.map(Format.temp)
        case .humiditySensor:
            device.humidity = number(service, .currentHumidity)
            device.reading = device.humidity.map { "\(Int($0))% humidity" }
        case .motionSensor: setAlert(&device, flag(service, .motion), "Motion", "No motion")
        case .contactSensor: setAlert(&device, flag(service, .contact), "Open", "Closed")
        case .leakSensor: setAlert(&device, flag(service, .leak), "Leak detected", "Dry")
        case .smokeSensor: setAlert(&device, flag(service, .smoke), "Smoke detected", "No smoke")
        case .carbonMonoxideSensor: setAlert(&device, flag(service, .carbonMonoxide), "CO detected", "No CO")
        case .occupancySensor: setAlert(&device, flag(service, .occupancy), "Occupied", "Empty")
        case .airQualitySensor:
            device.airQuality = number(service, .airQuality).map { airQualityName(Int($0)) }
            device.pm25 = number(service, .pm25)
            device.reading = device.airQuality.map { "\($0) air" }
        case .lightSensor:
            device.reading = number(service, .lightLevel).map { "\(Int($0)) lux" }
        }
        return device
    }

    private func readSpeed(_ service: HMService, _ device: inout Device) {
        guard let characteristic = find(service, .rotationSpeed) else { return }
        device.speed = (number(service, .rotationSpeed) ?? 0) / 100
        let step = characteristic.metadata?.stepValue?.doubleValue ?? 1
        device.speedSteps = step >= 8 ? Int((100 / step).rounded()) : 0
    }

    private func setAlert(_ device: inout Device, _ value: Bool?, _ yes: String, _ no: String) {
        device.alert = value ?? false
        device.reading = value.map { $0 ? yes : no }
    }

    private func limits(_ service: HMService, _ type: HAP) -> ClosedRange<Double> {
        let metadata = find(service, type)?.metadata
        let low = metadata?.minimumValue?.doubleValue ?? 10
        let high = metadata?.maximumValue?.doubleValue ?? 32
        return low < high ? low...high : 10...32
    }

    private func airQualityName(_ level: Int) -> String {
        ["Unknown", "Excellent", "Good", "Fair", "Poor", "Very poor"][min(max(level, 0), 5)]
    }

    // MARK: Commands

    private func service(for device: Device) -> HMService? {
        let id = String(device.id.dropFirst(3))
        return current?.accessories.flatMap { $0.services }.first { $0.uniqueIdentifier.uuidString == id }
    }

    /// Fits a number to the accessory's own range and step. HomeKit refuses anything outside it.
    private func write(_ service: HMService, _ type: HAP, _ value: Double) async throws {
        guard let characteristic = find(service, type) else { throw AppError("This device doesn't support that.") }
        let metadata = characteristic.metadata
        var result = value
        if let step = metadata?.stepValue?.doubleValue, step > 0 { result = (result / step).rounded() * step }
        if let low = metadata?.minimumValue?.doubleValue { result = max(result, low) }
        if let high = metadata?.maximumValue?.doubleValue { result = min(result, high) }
        let isDecimal = metadata?.format == HMCharacteristicMetadataFormatFloat
        let number: NSNumber = isDecimal ? NSNumber(value: result) : NSNumber(value: Int(result.rounded()))
        try await send(number, to: characteristic)
    }

    /// Writes a value, trying again once if the accessory missed it, the way Apple's Home app does.
    private func send(_ value: NSNumber, to characteristic: HMCharacteristic) async throws {
        do {
            try await characteristic.writeValue(value)
        } catch {
            guard Self.isMissed(error) else { throw Self.explain(error) }
            try? await Task.sleep(nanoseconds: 700_000_000)
            do {
                try await characteristic.writeValue(value)
            } catch {
                changed()
                throw Self.explain(error)
            }
        }
    }

    private static func isMissed(_ error: Error) -> Bool {
        guard let error = error as? HMError else { return false }
        switch error.code {
        case .readWriteFailure, .communicationFailure, .timedOutWaitingForAccessory, .accessoryIsBusy, .accessoryNotReachable, .operationTimedOut:
            return true
        default:
            return false
        }
    }

    private static func explain(_ error: Error) -> Error {
        guard isMissed(error) else { return error }
        return AppError("It didn't answer. If it doesn't work in Apple's Home app either, unplug it for 10 seconds or restart your home hub.")
    }

    private func writePower(_ service: HMService, _ on: Bool) async throws {
        if let characteristic = find(service, .on) {
            try await send(NSNumber(value: on), to: characteristic)
        } else {
            try await write(service, .active, on ? 1 : 0)
        }
    }

    func send(_ command: Command, to device: Device) async throws {
        guard let service = self.service(for: device) else { throw AppError("This device is no longer in Apple Home.") }
        switch command {
        case .power(let on):
            try await writePower(service, on)

        case .brightness(let value):
            if value <= 0 { return try await writePower(service, false) }
            if device.power == false { try await writePower(service, true) }
            try await write(service, .brightness, max(value * 100, 1))

        case .color(let hue, let saturation):
            if device.power == false { try await writePower(service, true) }
            try await write(service, .hue, hue)
            try await write(service, .saturation, saturation * 100)

        case .kelvin(let kelvin):
            if device.power == false { try await writePower(service, true) }
            try await write(service, .colorTemperature, 1_000_000 / Double(max(kelvin, 1000)))

        case .speed(let value):
            if value <= 0 { return try await writePower(service, false) }
            if device.power == false { try await writePower(service, true) }
            try await write(service, .rotationSpeed, value * 100)

        case .mode(let mode):
            let value = Double(mode) ?? 0
            if device.power == false { try await writePower(service, true) }
            switch HAPService.from(service.serviceType) {
            case .thermostat?: try await write(service, .targetHeatCool, value)
            case .heaterCooler?: try await write(service, .targetHeaterCooler, value)
            case .purifier?: try await write(service, .targetPurifier, value)
            case .humidifier?: try await write(service, .targetHumidifier, value)
            case .security?: try await write(service, .targetSecurity, value)
            default: throw AppError("This device doesn't have modes.")
            }
            changed()

        case .targetTemp(let value):
            if find(service, .targetTemperature) != nil {
                try await write(service, .targetTemperature, value)
            } else if device.mode == "1" {
                try await write(service, .heatingThreshold, value)
            } else {
                try await write(service, .coolingThreshold, value)
            }

        case .tempRange(let low, let high):
            try await write(service, .heatingThreshold, low)
            try await write(service, .coolingThreshold, high)

        case .targetHumidity(let value):
            try await write(service, .humidifierThreshold, Double(value))

        case .position(let value):
            try await write(service, .targetPosition, value * 100)

        case .lock(let locked):
            try await write(service, .targetLock, locked ? 1 : 0)

        case .door(let open):
            try await write(service, .targetDoor, open ? 0 : 1)

        case .extra(let extra, let on):
            switch extra {
            case .oscillation: try await write(service, .swingMode, on ? 1 : 0)
            case .childLock: try await write(service, .childLock, on ? 1 : 0)
            default: throw AppError("This device doesn't support that.")
            }
        }
    }

    // MARK: Scenes

    var nativeScenes: [NativeScene] {
        guard let home = current else { return [] }
        return home.actionSets
            .filter { $0.actionSetType != HMActionSetTypeTriggerOwned && !$0.actions.isEmpty }
            .map { set in
                let icon: String
                switch set.actionSetType {
                case HMActionSetTypeWakeUp: icon = "sun.horizon.fill"
                case HMActionSetTypeSleep: icon = "moon.stars.fill"
                case HMActionSetTypeHomeDeparture: icon = "figure.walk"
                case HMActionSetTypeHomeArrival: icon = "house.fill"
                default: icon = "circle.hexagongrid.fill"
                }
                return NativeScene(id: "hkscene:\(set.uniqueIdentifier.uuidString)", name: set.name, icon: icon, source: .homekit)
            }
            .sorted { $0.name < $1.name }
    }

    func run(_ scene: NativeScene) async throws {
        let id = String(scene.id.dropFirst("hkscene:".count))
        guard let home = current, let set = home.actionSets.first(where: { $0.uniqueIdentifier.uuidString == id }) else {
            throw AppError("This scene is no longer in Apple Home.")
        }
        try await home.executeActionSet(set)
    }

    // MARK: Adding devices and cameras

    /// Opens Apple's own "Add Accessory" screen. It handles HomeKit and Matter codes.
    func addAccessory() async throws {
        let request = HMAccessorySetupRequest()
        request.homeUniqueIdentifier = current?.uniqueIdentifier
        _ = try await HMAccessorySetupManager().performAccessorySetup(using: request)
        changed()
    }

    func camera(for device: Device) -> HMCameraProfile? {
        let id = String(device.id.dropFirst("hkcam:".count))
        return current?.accessories.first { $0.uniqueIdentifier.uuidString == id }?.cameraProfiles?.first
    }
}

// MARK: - Updates from HomeKit

extension HomeKitProvider: HMHomeManagerDelegate, HMHomeDelegate, HMAccessoryDelegate {
    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in
            self.loaded = true
            self.changed()
        }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in self.changed() }
    }

    nonisolated func home(_ home: HMHome, didAdd accessory: HMAccessory) {
        Task { @MainActor in self.changed() }
    }

    nonisolated func home(_ home: HMHome, didRemove accessory: HMAccessory) {
        Task { @MainActor in self.changed() }
    }

    nonisolated func home(_ home: HMHome, didUpdate room: HMRoom, for accessory: HMAccessory) {
        Task { @MainActor in self.changed() }
    }

    nonisolated func accessoryDidUpdateReachability(_ accessory: HMAccessory) {
        let id = accessory.uniqueIdentifier
        let reachable = accessory.isReachable
        Task { @MainActor in
            if reachable { self.watched.remove(id) }
            self.changed()
        }
    }

    nonisolated func accessory(_ accessory: HMAccessory, service: HMService, didUpdateValueFor characteristic: HMCharacteristic) {
        Task { @MainActor in self.changed() }
    }
}
