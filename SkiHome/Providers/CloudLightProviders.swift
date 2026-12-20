import Foundation

// MARK: - Govee

/// Govee's official developer API. Needs a free API key from the Govee Home app.
@MainActor
final class GoveeProvider: DeviceProvider {
    let source = Source.govee
    /// Govee allows 10,000 requests a day, so check gently.
    let pollInterval: TimeInterval? = 60
    var onChange: (() -> Void)?

    private struct Entry: Sendable {
        let id: String
        let sku: String
        let deviceID: String
        let name: String
        let kind: Kind
        let abilities: [String: String]   // setting name -> capability type
        let kelvin: ClosedRange<Int>?
    }

    private let base = "https://openapi.api.govee.com/router/api/v1"
    private var entries: [String: Entry] = [:]
    private var listed: Date?

    private func headers() throws -> [String: String] {
        guard let key = Keychain.get("govee.key") else { throw AppError("Add your Govee API key in Settings.") }
        return ["Govee-API-Key": key]
    }

    func devices() async throws -> [Device] {
        // The list of devices rarely changes, so only fetch it every ten minutes.
        if entries.isEmpty || Date().timeIntervalSince(listed ?? .distantPast) > 600 {
            let answer = try await HTTP.send("GET", base + "/user/devices", headers: headers())
            if let code = answer["code"].int, code != 200 { throw AppError("Govee: \(answer["message"].string ?? "error \(code)")") }
            let found = answer["data"].array.compactMap(makeEntry)
            entries = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            listed = Date()
        }
        var list: [Device] = []
        await withTaskGroup(of: Device.self) { group in
            for entry in entries.values {
                group.addTask { await self.read(entry) }
            }
            for await device in group { list.append(device) }
        }
        return list.sorted { $0.name < $1.name }
    }

    private func makeEntry(_ json: JSON) -> Entry? {
        guard let sku = json["sku"].string, let device = json["device"].string else { return nil }
        // Groups made in the Govee app have no real hardware behind them.
        if sku == "SameModeGroup" || sku == "BaseGroup" || sku == "DreamViewScenic" { return nil }
        var abilities: [String: String] = [:]
        var kelvin: ClosedRange<Int>?
        for item in json["capabilities"].array {
            guard let type = item["type"].string, let instance = item["instance"].string else { continue }
            abilities[instance] = type
            if instance == "colorTemperatureK" {
                let low = item["parameters"]["range"]["min"].int ?? 2000
                let high = item["parameters"]["range"]["max"].int ?? 9000
                kelvin = low < high ? low...high : 2000...9000
            }
        }
        let kind: Kind
        switch json["type"].string ?? "" {
        case "devices.types.light": kind = .light
        case "devices.types.socket": kind = .plug
        case "devices.types.air_purifier": kind = .purifier
        case "devices.types.humidifier": kind = .humidifier
        case "devices.types.fan": kind = .fan
        case "devices.types.thermometer", "devices.types.sensor": kind = .sensor
        default: kind = abilities["brightness"] != nil ? .light : .other
        }
        return Entry(id: "gv:\(device)", sku: sku, deviceID: device, name: json["deviceName"].string ?? sku, kind: kind, abilities: abilities, kelvin: kelvin)
    }

    private func read(_ entry: Entry) async -> Device {
        var device = Device(id: entry.id, source: .govee, name: entry.name, kind: entry.kind)
        device.model = "Govee \(entry.sku)"
        if entry.abilities["powerSwitch"] != nil { device.power = false }
        if entry.abilities["brightness"] != nil { device.brightness = 1 }
        device.supportsColor = entry.abilities["colorRgb"] != nil
        device.kelvinRange = entry.kelvin

        let body = HTTP.body([
            "requestId": UUID().uuidString,
            "payload": ["sku": entry.sku, "device": entry.deviceID]
        ])
        guard let answer = try? await HTTP.send("POST", base + "/device/state", headers: headers(), body: body) else {
            device.online = false
            return device
        }
        for item in answer["payload"]["capabilities"].array {
            let value = item["state"]["value"]
            switch item["instance"].string ?? "" {
            case "online": device.online = value.bool ?? true
            case "powerSwitch": device.power = value.bool ?? device.power
            case "brightness": if let percent = value.double { device.brightness = percent / 100 }
            case "colorRgb":
                if let number = value.int, number > 0 {
                    let color = ColorMath.hsv(red: Double((number >> 16) & 255), green: Double((number >> 8) & 255), blue: Double(number & 255))
                    device.hue = color.hue
                    device.saturation = color.saturation
                }
            case "colorTemperatureK":
                if let number = value.int, number > 0 {
                    device.kelvin = number
                    device.saturation = 0
                }
            case "sensorTemperature":
                // Govee reports thermometers in Fahrenheit.
                if let number = value.double {
                    device.currentTemp = (number - 32) * 5 / 9
                    device.reading = Format.temp((number - 32) * 5 / 9)
                }
            case "sensorHumidity":
                if let number = value.double {
                    device.humidity = number
                    device.reading = [device.currentTemp.map(Format.temp), "\(Int(number))%"].compactMap { $0 }.joined(separator: " · ")
                }
            default: break
            }
        }
        if device.kelvin == nil, let range = entry.kelvin { device.kelvin = min(max(3000, range.lowerBound), range.upperBound) }
        return device
    }

    func send(_ command: Command, to device: Device) async throws {
        guard let entry = entries[device.id] else { throw AppError("This device is no longer in your Govee account.") }
        switch command {
        case .power(let on): try await control(entry, "powerSwitch", on ? 1 : 0)
        case .brightness(let value):
            if value <= 0 { return try await control(entry, "powerSwitch", 0) }
            if device.power == false { try await control(entry, "powerSwitch", 1) }
            try await control(entry, "brightness", max(Int((value * 100).rounded()), 1))
        case .color(let hue, let saturation):
            let rgb = ColorMath.rgb(hue: hue, saturation: saturation, value: 1)
            try await control(entry, "colorRgb", rgb.red << 16 | rgb.green << 8 | rgb.blue)
        case .kelvin(let kelvin):
            let range = entry.kelvin ?? 2000...9000
            try await control(entry, "colorTemperatureK", min(max(kelvin, range.lowerBound), range.upperBound))
        default: throw AppError("Use the Govee app for that setting.")
        }
    }

    private func control(_ entry: Entry, _ instance: String, _ value: Int) async throws {
        guard let type = entry.abilities[instance] else { throw AppError("This device doesn't support that.") }
        let capability: [String: Any] = ["type": type, "instance": instance, "value": value]
        let payload: [String: Any] = ["sku": entry.sku, "device": entry.deviceID, "capability": capability]
        let answer = try await HTTP.send("POST", base + "/device/control", headers: headers(), body: HTTP.body(["requestId": UUID().uuidString, "payload": payload]))
        if let code = answer["code"].int, code != 200 {
            throw AppError("Govee: \(answer["message"].string ?? answer["msg"].string ?? "error \(code)")")
        }
    }
}

// MARK: - LIFX

@MainActor
final class LIFXProvider: DeviceProvider {
    let source = Source.lifx
    let pollInterval: TimeInterval? = 20
    var onChange: (() -> Void)?

    private let base = "https://api.lifx.com/v1/lights"

    private func headers() throws -> [String: String] {
        guard let token = Keychain.get("lifx.token") else { throw AppError("Add your LIFX token in Settings.") }
        return ["Authorization": "Bearer \(token)"]
    }

    func devices() async throws -> [Device] {
        let answer = try await HTTP.send("GET", base + "/all", headers: headers())
        return answer.array.compactMap { light in
            guard let id = light["id"].string else { return nil }
            var device = Device(id: "lx:\(id)", source: .lifx, name: light["label"].string ?? "LIFX", kind: .light, room: light["group"]["name"].string)
            device.online = light["connected"].bool ?? true
            device.model = light["product"]["name"].string
            device.power = light["power"].bool ?? false
            device.brightness = light["brightness"].double ?? 1
            let abilities = light["product"]["capabilities"]
            device.supportsColor = abilities["has_color"].bool ?? true
            let low = abilities["min_kelvin"].int ?? 2500
            let high = abilities["max_kelvin"].int ?? 9000
            if low < high { device.kelvinRange = low...high }
            device.hue = light["color"]["hue"].double
            device.saturation = light["color"]["saturation"].double
            device.kelvin = light["color"]["kelvin"].int
            return device
        }
    }

    func send(_ command: Command, to device: Device) async throws {
        var change: [String: Any] = ["duration": 0.3]
        switch command {
        case .power(let on): change["power"] = on ? "on" : "off"
        case .brightness(let value):
            change["power"] = value > 0 ? "on" : "off"
            if value > 0 { change["brightness"] = value }
        case .color(let hue, let saturation):
            change["power"] = "on"
            change["color"] = String(format: "hue:%.1f saturation:%.3f", locale: Locale(identifier: "en_US_POSIX"), hue, saturation)
        case .kelvin(let kelvin):
            change["power"] = "on"
            change["color"] = "kelvin:\(kelvin)"
        default: throw AppError("This light doesn't support that.")
        }
        let id = String(device.id.dropFirst(3))
        let answer = try await HTTP.send("PUT", base + "/id:\(id)/state", headers: headers(), body: HTTP.body(change))
        let status = answer["results"][0]["status"].string
        if let status, status != "ok" { throw AppError(status == "offline" ? "The light is offline." : "The light didn't answer.") }
    }
}
