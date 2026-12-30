import SwiftUI

// MARK: - Where a device comes from

enum Source: String, Codable, CaseIterable, Identifiable, Sendable {
    case homekit, vesync, govee, lifx, homeassistant, unifi, demo

    var id: String { rawValue }

    var title: String {
        switch self {
        case .homekit: return "Apple Home & Matter"
        case .vesync: return "VeSync"
        case .govee: return "Govee"
        case .lifx: return "LIFX"
        case .homeassistant: return "Home Assistant"
        case .unifi: return "UniFi Protect"
        case .demo: return "Demo home"
        }
    }

    var shortTitle: String {
        switch self {
        case .homekit: return "Apple Home"
        default: return title
        }
    }

    var blurb: String {
        switch self {
        case .homekit: return "GE Cync Matter plugs, Hue, Eve, locks, thermostats, cameras and anything else in Apple Home"
        case .vesync: return "Levoit purifiers, humidifiers and fans, Etekcity plugs, switches and bulbs"
        case .govee: return "Lights, light strips and plugs, using a free Govee API key"
        case .lifx: return "LIFX bulbs and strips, using a LIFX access token"
        case .homeassistant: return "Everything on your Home Assistant server"
        case .unifi: return "Live view, events and recordings from your UniFi cameras"
        case .demo: return "Pretend devices, so you can look around first"
        }
    }

    var icon: String {
        switch self {
        case .homekit: return "house.fill"
        case .vesync: return "air.purifier.fill"
        case .govee: return "light.strip.2"
        case .lifx: return "lightbulb.fill"
        case .homeassistant: return "server.rack"
        case .unifi: return "video.fill"
        case .demo: return "sparkles"
        }
    }
}

// MARK: - What kind of device it is

enum Kind: String, Codable, CaseIterable, Sendable {
    case light, plug, wallSwitch, fan, purifier, humidifier, thermostat
    case lock, garage, shade, camera, sensor, security, valve, media, other

    var title: String {
        switch self {
        case .light: return "Light"
        case .plug: return "Plug"
        case .wallSwitch: return "Switch"
        case .fan: return "Fan"
        case .purifier: return "Air purifier"
        case .humidifier: return "Humidifier"
        case .thermostat: return "Thermostat"
        case .lock: return "Lock"
        case .garage: return "Garage door"
        case .shade: return "Shade"
        case .camera: return "Camera"
        case .sensor: return "Sensor"
        case .security: return "Alarm"
        case .valve: return "Valve"
        case .media: return "Media"
        case .other: return "Device"
        }
    }
}

struct ModeOption: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let label: String

    init(_ id: String, _ label: String? = nil) {
        self.id = id
        self.label = label ?? ModeOption.pretty(id)
    }

    static func pretty(_ raw: String) -> String {
        let text = raw.replacingOccurrences(of: "_", with: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    var icon: String {
        switch label.lowercased() {
        case "off": return "power"
        case "heat", "heating", "emergency heat": return "flame.fill"
        case "cool", "cooling": return "snowflake"
        case "auto", "heat cool", "smart auto": return "arrow.triangle.2.circlepath"
        case "sleep", "night": return "moon.fill"
        case "manual", "normal": return "dial.medium"
        case "turbo": return "wind"
        case "pet": return "pawprint.fill"
        case "eco": return "leaf.fill"
        case "dry", "dehumidify": return "drop.degreesign"
        case "humidity", "humidify": return "humidity.fill"
        case "fan only": return "fan.fill"
        case "home": return "house.fill"
        case "away": return "figure.walk"
        default: return "circle.grid.2x2"
        }
    }
}

enum DoorState: String, Codable, Sendable {
    case open, closed, opening, closing, stopped

    var label: String { ModeOption.pretty(rawValue) }
}

enum LockState: String, Codable, Sendable {
    case locked, unlocked, jammed, unknown

    var label: String { ModeOption.pretty(rawValue) }
}

/// Extra on/off settings some devices have.
enum Extra: String, Codable, CaseIterable, Identifiable, Sendable {
    case oscillation, display, childLock, autoStop

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oscillation: return "Oscillate"
        case .display: return "Display"
        case .childLock: return "Child lock"
        case .autoStop: return "Stop at target"
        }
    }

    var icon: String {
        switch self {
        case .oscillation: return "arrow.left.and.right"
        case .display: return "sun.max"
        case .childLock: return "lock.shield"
        case .autoStop: return "checkmark.circle"
        }
    }
}

// MARK: - Commands

enum Command: Codable, Hashable, Sendable {
    case power(Bool)
    case brightness(Double)               // 0...1
    case color(hue: Double, saturation: Double) // 0...360, 0...1
    case kelvin(Int)
    case speed(Double)                    // 0...1
    case mode(String)
    case targetTemp(Double)               // Celsius
    case tempRange(low: Double, high: Double)
    case targetHumidity(Int)
    case position(Double)                 // 0 closed ... 1 open
    case lock(Bool)
    case door(Bool)                       // true = open
    case extra(Extra, Bool)
}

// MARK: - Device

struct Device: Identifiable, Equatable, Sendable {
    let id: String
    let source: Source
    var name: String
    var room: String?
    var kind: Kind
    var online = true
    var model: String?

    // Controls. nil means the device doesn't have it.
    var power: Bool?
    var brightness: Double?
    var hue: Double?
    var saturation: Double?
    var supportsColor = false
    var kelvin: Int?
    var kelvinRange: ClosedRange<Int>?
    var speed: Double?
    var speedSteps = 0                    // 0 = smooth
    var modes: [ModeOption] = []
    var mode: String?
    var targetTemp: Double?
    var lowTemp: Double?
    var highTemp: Double?
    var tempLimits: ClosedRange<Double> = 10...32
    var targetHumidity: Int?
    var position: Double?
    var lock: LockState?
    var door: DoorState?
    var extras: [Extra: Bool] = [:]

    // Readings
    var currentTemp: Double?
    var humidity: Double?
    var watts: Double?
    var kwhToday: Double?
    var airQuality: String?
    var pm25: Double?
    var filterLife: Int?
    var battery: Int?
    var reading: String?
    var alert = false
    /// An icon picked in Ski Home, used instead of the automatic one.
    var customIcon: String?
    var waterEmpty = false

    init(id: String, source: Source, name: String, kind: Kind, room: String? = nil) {
        self.id = id
        self.source = source
        self.name = name
        self.kind = kind
        self.room = room
    }

    /// True when the tile should look "lit".
    var isActive: Bool {
        guard online else { return false }
        switch kind {
        case .lock: return lock == .unlocked || lock == .jammed
        case .garage: return door != nil && door != .closed
        case .shade: return (position ?? 0) > 0.01
        case .sensor: return alert
        case .security: return alert || (mode != nil && mode != "3" && mode != "disarmed")
        case .thermostat:
            if let power { return power }
            return mode != nil && mode != "0" && mode != "off"
        default: return power ?? false
        }
    }

    /// Can the tile's round button do something straight away?
    var canToggle: Bool {
        guard online else { return false }
        switch kind {
        case .lock: return lock != nil
        case .garage: return door != nil
        case .shade: return position != nil
        case .sensor, .camera, .security: return false
        case .thermostat: return power != nil
        default: return power != nil
        }
    }

    var toggleCommand: Command? {
        switch kind {
        case .lock: return .lock(lock != .locked)
        case .garage: return .door(door == .closed)
        case .shade: return .position((position ?? 0) > 0.01 ? 0 : 1)
        default:
            guard let power else { return nil }
            return .power(!power)
        }
    }

    /// Opening a lock or garage door asks for Face ID.
    static func needsConfirmation(_ command: Command, kind: Kind) -> Bool {
        switch command {
        case .lock(let locked): return !locked
        case .door(let open): return open
        case .mode: return kind == .security
        default: return false
        }
    }

    var statusText: String {
        guard online else { return "No response" }
        switch kind {
        case .light:
            guard power == true else { return "Off" }
            if let brightness { return "\(Int((brightness * 100).rounded()))%" }
            return "On"
        case .plug, .wallSwitch, .valve, .other, .media:
            guard let power else { return reading ?? "Connected" }
            if power, let watts, watts > 0 { return "On · \(Format.watts(watts))" }
            return power ? "On" : "Off"
        case .fan, .purifier:
            guard power == true else { return "Off" }
            if let mode, let option = modes.first(where: { $0.id == mode }),
               !["manual", "normal"].contains(option.label.lowercased()) {
                return option.label
            }
            if let speed, speed > 0 {
                return speedSteps > 1 ? "Speed \(Int((speed * Double(speedSteps)).rounded()))" : "\(Int((speed * 100).rounded()))%"
            }
            return "On"
        case .humidifier:
            if waterEmpty { return "Add water" }
            let now = humidity.map { "\(Int($0))%" }
            guard power == true else { return now.map { "Off · \($0)" } ?? "Off" }
            return now.map { "On · \($0)" } ?? "On"
        case .thermostat:
            if let currentTemp { return Format.temp(currentTemp) + (isActive ? thermostatTargetSuffix : " · Off") }
            return isActive ? "On" : "Off"
        case .lock: return lock?.label ?? "Unknown"
        case .garage: return door?.label ?? "Unknown"
        case .shade:
            let open = Int(((position ?? 0) * 100).rounded())
            return open == 0 ? "Closed" : (open == 100 ? "Open" : "\(open)% open")
        case .camera: return "Live view"
        case .sensor: return reading ?? "—"
        case .security:
            if alert { return "Alarm triggered" }
            return modes.first(where: { $0.id == mode })?.label ?? "Unknown"
        }
    }

    private var thermostatTargetSuffix: String {
        if let targetTemp { return " → \(Format.temp(targetTemp))" }
        if let lowTemp, let highTemp { return " · \(Format.tempNumber(lowTemp))–\(Format.tempNumber(highTemp))°" }
        return ""
    }

    var icon: String {
        if let customIcon { return customIcon }
        return automaticIcon
    }

    var automaticIcon: String {
        let on = isActive
        switch kind {
        case .light: return on ? "lightbulb.fill" : "lightbulb"
        case .plug: return on ? "powerplug.fill" : "powerplug"
        case .wallSwitch: return on ? "lightswitch.on.fill" : "lightswitch.off"
        case .fan: return on ? "fan.fill" : "fan"
        case .purifier: return on ? "air.purifier.fill" : "air.purifier"
        case .humidifier: return on ? "humidifier.and.droplets.fill" : "humidifier"
        case .thermostat: return "thermometer.medium"
        case .lock: return lock == .locked ? "lock.fill" : "lock.open.fill"
        case .garage: return door == .closed ? "door.garage.closed" : "door.garage.open"
        case .shade: return on ? "blinds.vertical.open" : "blinds.vertical.closed"
        case .camera: return "video.fill"
        case .sensor: return alert ? "sensor.fill" : "sensor"
        case .security: return on ? "shield.lefthalf.filled" : "shield"
        case .valve: return on ? "spigot.fill" : "spigot"
        case .media: return "hifispeaker.fill"
        case .other: return "app.connected.to.app.below.fill"
        }
    }

    /// The color this device gives off when it's on.
    var glow: Color {
        switch kind {
        case .light:
            if supportsColor, let hue, let saturation, saturation > 0.08 {
                return Color(hue: hue / 360, saturation: 0.35 + saturation * 0.5, brightness: 1)
            }
            if let kelvin { return Color.kelvin(kelvin) }
            return Theme.lamp
        case .plug, .wallSwitch, .other, .media: return Theme.mint
        case .fan, .purifier: return Theme.air
        case .humidifier, .valve: return Theme.water
        case .thermostat: return (modes.first { $0.id == mode }?.label.lowercased().contains("cool") ?? false) ? Theme.water : Theme.heat
        case .lock, .garage: return Theme.warning
        case .shade: return Theme.lamp
        case .security, .sensor: return alert ? Theme.danger : Theme.mint
        case .camera: return Theme.air
        }
    }

    /// Changes the device right away on screen, before the real one answers.
    mutating func apply(_ command: Command) {
        switch command {
        case .power(let on): power = on
        case .brightness(let value):
            brightness = value
            if power != nil { power = value > 0 }
        case .color(let h, let s):
            hue = h
            saturation = s
            if power != nil { power = true }
        case .kelvin(let k):
            kelvin = k
            saturation = 0
            if power != nil { power = true }
        case .speed(let value):
            speed = value
            if power != nil { power = value > 0 }
            if let manual = modes.first(where: { ["manual", "normal"].contains($0.label.lowercased()) }) { mode = manual.id }
        case .mode(let value):
            mode = value
            if kind != .security && power != nil { power = true }
        case .targetTemp(let value): targetTemp = value
        case .tempRange(let low, let high):
            lowTemp = low
            highTemp = high
        case .targetHumidity(let value): targetHumidity = value
        case .position(let value): position = value
        case .lock(let locked): lock = locked ? .locked : .unlocked
        case .door(let open): door = open ? .opening : .closing
        case .extra(let extra, let on): extras[extra] = on
        }
    }

    /// The commands that would put a device back the way it is now. Used to save scenes.
    var snapshot: [Command] {
        switch kind {
        case .lock: return lock == .locked ? [.lock(true)] : []
        case .garage: return door == .closed ? [.door(false)] : []
        case .shade: return position.map { [.position($0)] } ?? []
        case .sensor, .camera, .security: return []
        case .thermostat:
            var list: [Command] = []
            if let mode { list.append(.mode(mode)) }
            if isActive {
                if let targetTemp {
                    list.append(.targetTemp(targetTemp))
                } else if let lowTemp, let highTemp {
                    list.append(.tempRange(low: lowTemp, high: highTemp))
                }
            }
            return list
        default:
            guard let power else { return [] }
            guard power else { return [.power(false)] }
            var list: [Command] = [.power(true)]
            if supportsColor, let hue, let saturation, saturation > 0.08 {
                list.append(.color(hue: hue, saturation: saturation))
            } else if let kelvin {
                list.append(.kelvin(kelvin))
            }
            if let brightness { list.append(.brightness(brightness)) }
            if let mode, let option = modes.first(where: { $0.id == mode }),
               !["manual", "normal"].contains(option.label.lowercased()) {
                list.append(.mode(mode))
            } else if let speed, speed > 0 {
                list.append(.speed(speed))
            }
            return list
        }
    }
}

// MARK: - Formatting

enum Format {
    static var usesFahrenheit: Bool { Locale.current.measurementSystem == .us }

    static func display(_ celsius: Double) -> Double { usesFahrenheit ? celsius * 9 / 5 + 32 : celsius }
    static func celsius(_ display: Double) -> Double { usesFahrenheit ? (display - 32) * 5 / 9 : display }

    static func tempNumber(_ celsius: Double) -> String {
        let value = display(celsius)
        if usesFahrenheit || value.rounded() == value { return "\(Int(value.rounded()))" }
        return String(format: "%.1f", value)
    }

    static func temp(_ celsius: Double) -> String { tempNumber(celsius) + "°" }

    static func watts(_ value: Double) -> String {
        value >= 1000 ? String(format: "%.1f kW", value / 1000) : (value < 10 ? String(format: "%.1f W", value) : "\(Int(value.rounded())) W")
    }
}
