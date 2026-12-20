import Foundation

/// Everything on a Home Assistant server, through its official REST API.
@MainActor
final class HomeAssistantProvider: DeviceProvider {
    let source = Source.homeassistant
    let pollInterval: TimeInterval? = 5
    var onChange: (() -> Void)?

    private(set) var nativeScenes: [NativeScene] = []
    private var areas: [String: String] = [:]
    private var areasLoaded: Date?
    private var fahrenheit: Bool?

    /// Adds http:// and drops a trailing slash, so "homeassistant.local:8123" works as typed.
    static func clean(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.lowercased().hasPrefix("http") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    private func request(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Data {
        guard let address = Keychain.get("ha.url"), let token = Keychain.get("ha.token") else {
            throw AppError("Add your Home Assistant address and token in Settings.")
        }
        return try await HTTP.data(method, address + path, headers: ["Authorization": "Bearer \(token)"], body: body.map(HTTP.body))
    }

    private func loadAreas() async {
        let template = "{% for s in states %}{% set a = area_name(s.entity_id) %}{% if a %}{{ s.entity_id }}|{{ a }}\n{% endif %}{% endfor %}"
        guard let data = try? await request("POST", "/api/template", ["template": template]), let text = String(data: data, encoding: .utf8) else { return }
        var found: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: "|", maxSplits: 1)
            if parts.count == 2 { found[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        areas = found
        areasLoaded = Date()
    }

    func devices() async throws -> [Device] {
        if fahrenheit == nil {
            let config = JSON(data: try await request("GET", "/api/config"))
            fahrenheit = config["unit_system"]["temperature"].string?.contains("F") ?? false
        }
        if Date().timeIntervalSince(areasLoaded ?? .distantPast) > 300 { await loadAreas() }

        let states = JSON(data: try await request("GET", "/api/states")).array
        var scenes: [NativeScene] = []
        var list: [Device] = []
        for state in states {
            guard let entity = state["entity_id"].string, let domain = entity.split(separator: ".").first.map(String.init) else { continue }
            if domain == "scene" || domain == "script" {
                scenes.append(NativeScene(
                    id: "hascene:\(entity)",
                    name: state["attributes"]["friendly_name"].string ?? entity,
                    icon: domain == "scene" ? "circle.hexagongrid.fill" : "play.circle.fill",
                    source: .homeassistant
                ))
            } else if let device = makeDevice(entity, domain, state) {
                list.append(device)
            }
        }
        nativeScenes = scenes.sorted { $0.name < $1.name }
        return list
    }

    private func celsius(_ value: Double?) -> Double? {
        guard let value else { return nil }
        return fahrenheit == true ? (value - 32) * 5 / 9 : value
    }

    private func makeDevice(_ entity: String, _ domain: String, _ json: JSON) -> Device? {
        let state = json["state"].string ?? ""
        let a = json["attributes"]
        // Settings and diagnostics aren't things people control day to day.
        let deviceClass = a["device_class"].string ?? ""

        let kind: Kind
        switch domain {
        case "light": kind = .light
        case "switch": kind = deviceClass == "outlet" ? .plug : .wallSwitch
        case "input_boolean": kind = .wallSwitch
        case "fan": kind = .fan
        case "humidifier": kind = .humidifier
        case "climate": kind = .thermostat
        case "lock": kind = .lock
        case "cover": kind = ["garage", "gate"].contains(deviceClass) ? .garage : .shade
        case "valve": kind = .valve
        case "media_player": kind = .media
        case "alarm_control_panel": kind = .security
        case "binary_sensor":
            guard ["door", "window", "garage_door", "motion", "occupancy", "moisture", "smoke", "carbon_monoxide", "gas"].contains(deviceClass) else { return nil }
            kind = .sensor
        case "sensor":
            guard ["temperature", "humidity", "pm25", "aqi"].contains(deviceClass) else { return nil }
            kind = .sensor
        default: return nil
        }

        var d = Device(id: "ha:\(entity)", source: .homeassistant, name: a["friendly_name"].string ?? entity, kind: kind, room: areas[entity])
        d.online = state != "unavailable" && state != "unknown"
        d.model = entity

        switch domain {
        case "light":
            d.power = state == "on"
            let modes = a["supported_color_modes"].array.compactMap(\.string)
            if modes.contains(where: { $0 != "onoff" }) { d.brightness = (a["brightness"].double ?? 255) / 255 }
            d.supportsColor = modes.contains { ["hs", "rgb", "rgbw", "rgbww", "xy"].contains($0) }
            if modes.contains("color_temp") {
                let low = a["min_color_temp_kelvin"].int ?? 2000
                let high = a["max_color_temp_kelvin"].int ?? 6500
                if low < high { d.kelvinRange = low...high }
                d.kelvin = a["color_temp_kelvin"].int ?? 3000
            }
            if d.supportsColor {
                d.hue = a["hs_color"][0].double ?? 0
                d.saturation = a["color_mode"].string == "color_temp" ? 0 : (a["hs_color"][1].double ?? 0) / 100
            }

        case "switch", "input_boolean":
            d.power = state == "on"

        case "fan":
            d.power = state == "on"
            d.speed = (a["percentage"].double ?? 0) / 100
            let step = a["percentage_step"].double ?? 1
            d.speedSteps = step >= 8 ? Int((100 / step).rounded()) : 0
            d.modes = a["preset_modes"].array.compactMap(\.string).map { ModeOption($0) }
            d.mode = a["preset_mode"].string
            if let on = a["oscillating"].bool { d.extras[.oscillation] = on }

        case "humidifier":
            d.power = state == "on"
            d.humidity = a["current_humidity"].double
            d.targetHumidity = a["humidity"].int
            d.modes = a["available_modes"].array.compactMap(\.string).map { ModeOption($0) }
            d.mode = a["mode"].string

        case "climate":
            d.modes = a["hvac_modes"].array.compactMap(\.string).map { ModeOption($0) }
            d.mode = state
            d.currentTemp = celsius(a["current_temperature"].double)
            d.targetTemp = celsius(a["temperature"].double)
            if d.targetTemp == nil {
                d.lowTemp = celsius(a["target_temp_low"].double)
                d.highTemp = celsius(a["target_temp_high"].double)
            }
            d.humidity = a["current_humidity"].double
            if let low = celsius(a["min_temp"].double), let high = celsius(a["max_temp"].double), low < high { d.tempLimits = low...high }

        case "lock":
            d.lock = state == "locked" ? .locked : (state == "jammed" ? .jammed : (state == "unlocked" || state == "open" ? .unlocked : .unknown))

        case "cover":
            if kind == .garage {
                d.door = DoorState(rawValue: state) ?? .closed
            } else {
                d.position = (a["current_position"].double ?? (state == "closed" ? 0 : 100)) / 100
            }

        case "valve": d.power = state == "open"
        case "media_player":
            d.power = !["off", "standby", "unavailable"].contains(state)
            d.reading = ModeOption.pretty(state)

        case "alarm_control_panel":
            d.modes = [ModeOption("disarmed", "Off"), ModeOption("armed_home", "Home"), ModeOption("armed_away", "Away"), ModeOption("armed_night", "Night")]
            d.mode = state
            d.alert = state == "triggered"

        case "binary_sensor":
            d.alert = state == "on"
            let words: (String, String)
            switch deviceClass {
            case "motion": words = ("Motion", "No motion")
            case "occupancy": words = ("Occupied", "Empty")
            case "moisture": words = ("Leak detected", "Dry")
            case "smoke", "carbon_monoxide", "gas": words = ("Detected", "Clear")
            default: words = ("Open", "Closed")
            }
            d.reading = d.alert ? words.0 : words.1

        case "sensor":
            let value = Double(state)
            switch deviceClass {
            case "temperature":
                // Sensors can use their own unit, whatever the server uses.
                let isF = a["unit_of_measurement"].string?.contains("F") ?? (fahrenheit == true)
                d.currentTemp = value.map { isF ? ($0 - 32) * 5 / 9 : $0 }
                d.reading = d.currentTemp.map(Format.temp)
            case "humidity":
                d.humidity = value
                d.reading = value.map { "\(Int($0))% humidity" }
            default:
                d.reading = state + " " + (a["unit_of_measurement"].string ?? "")
            }
        default: break
        }
        return d
    }

    // MARK: Commands

    private func service(_ domain: String, _ name: String, _ entity: String, _ data: [String: Any] = [:]) async throws {
        var body = data
        body["entity_id"] = entity
        _ = try await request("POST", "/api/services/\(domain)/\(name)", body)
    }

    func send(_ command: Command, to device: Device) async throws {
        let entity = String(device.id.dropFirst(3))
        let domain = entity.split(separator: ".").first.map(String.init) ?? ""
        func temp(_ celsius: Double) -> Double { fahrenheit == true ? (celsius * 9 / 5 + 32).rounded() : (celsius * 2).rounded() / 2 }

        switch command {
        case .power(let on):
            if domain == "valve" {
                try await service(domain, on ? "open_valve" : "close_valve", entity)
            } else {
                try await service(domain, on ? "turn_on" : "turn_off", entity)
            }
        case .brightness(let value):
            if value <= 0 {
                try await service("light", "turn_off", entity)
            } else {
                try await service("light", "turn_on", entity, ["brightness_pct": max(Int((value * 100).rounded()), 1)])
            }
        case .color(let hue, let saturation):
            try await service("light", "turn_on", entity, ["hs_color": [hue, saturation * 100]])
        case .kelvin(let kelvin):
            try await service("light", "turn_on", entity, ["color_temp_kelvin": kelvin])
        case .speed(let value):
            try await service("fan", "set_percentage", entity, ["percentage": Int((value * 100).rounded())])
        case .mode(let mode):
            switch domain {
            case "climate": try await service(domain, "set_hvac_mode", entity, ["hvac_mode": mode])
            case "fan": try await service(domain, "set_preset_mode", entity, ["preset_mode": mode])
            case "humidifier": try await service(domain, "set_mode", entity, ["mode": mode])
            case "alarm_control_panel":
                let names = ["disarmed": "alarm_disarm", "armed_home": "alarm_arm_home", "armed_away": "alarm_arm_away", "armed_night": "alarm_arm_night"]
                guard let name = names[mode] else { return }
                try await service(domain, name, entity)
            default: throw AppError("This device doesn't have modes.")
            }
        case .targetTemp(let value):
            try await service("climate", "set_temperature", entity, ["temperature": temp(value)])
        case .tempRange(let low, let high):
            try await service("climate", "set_temperature", entity, ["target_temp_low": temp(low), "target_temp_high": temp(high)])
        case .targetHumidity(let value):
            try await service("humidifier", "set_humidity", entity, ["humidity": value])
        case .position(let value):
            if value <= 0 {
                try await service("cover", "close_cover", entity)
            } else if value >= 1 {
                try await service("cover", "open_cover", entity)
            } else {
                try await service("cover", "set_cover_position", entity, ["position": Int((value * 100).rounded())])
            }
        case .lock(let locked): try await service("lock", locked ? "lock" : "unlock", entity)
        case .door(let open): try await service("cover", open ? "open_cover" : "close_cover", entity)
        case .extra(let extra, let on):
            guard extra == .oscillation else { throw AppError("This device doesn't support that.") }
            try await service("fan", "oscillate", entity, ["oscillating": on])
        }
    }

    func run(_ scene: NativeScene) async throws {
        let entity = String(scene.id.dropFirst("hascene:".count))
        let domain = entity.split(separator: ".").first.map(String.init) ?? "scene"
        try await service(domain, "turn_on", entity)
    }
}
