import Foundation

/// A pretend home for looking around before connecting anything. Nothing here is real.
@MainActor
final class DemoProvider: DeviceProvider {
    let source = Source.demo
    let pollInterval: TimeInterval? = nil
    var onChange: (() -> Void)?
    private var home: [Device] = DemoProvider.build()

    static let favorites = ["demo:sofa", "demo:tree", "demo:thermostat", "demo:front", "demo:purifier", "demo:kitchen"]

    static let scenes: [SkiScene] = [
        SkiScene(name: "Movie night", icon: "popcorn.fill", tint: 3, actions: [
            .init(deviceID: "demo:sofa", deviceName: "Sofa lamp", commands: [.power(true), .brightness(0.2)]),
            .init(deviceID: "demo:kitchen", deviceName: "Counter lights", commands: [.power(false)]),
            .init(deviceID: "demo:shade", deviceName: "Window shade", commands: [.position(0)])
        ]),
        SkiScene(name: "Bedtime", icon: "moon.stars.fill", tint: 2, actions: [
            .init(deviceID: "demo:sofa", deviceName: "Sofa lamp", commands: [.power(false)]),
            .init(deviceID: "demo:kitchen", deviceName: "Counter lights", commands: [.power(false)]),
            .init(deviceID: "demo:tree", deviceName: "Christmas tree", commands: [.power(false)]),
            .init(deviceID: "demo:purifier", deviceName: "Air purifier", commands: [.mode("sleep")]),
            .init(deviceID: "demo:front", deviceName: "Front door", commands: [.lock(true)])
        ]),
        SkiScene(name: "Good morning", icon: "sun.horizon.fill", tint: 0, actions: [
            .init(deviceID: "demo:kitchen", deviceName: "Counter lights", commands: [.power(true), .brightness(0.9)]),
            .init(deviceID: "demo:shade", deviceName: "Window shade", commands: [.position(1)])
        ])
    ]

    private static func build() -> [Device] {
        func make(_ id: String, _ name: String, _ kind: Kind, _ room: String, _ edit: (inout Device) -> Void) -> Device {
            var device = Device(id: "demo:\(id)", source: .demo, name: name, kind: kind, room: room)
            edit(&device)
            return device
        }
        let purifierModes = [ModeOption("manual", "Manual"), ModeOption("auto", "Auto"), ModeOption("sleep", "Sleep"), ModeOption("pet", "Pet")]
        return [
            make("sofa", "Sofa lamp", .light, "Living room") {
                $0.power = true
                $0.brightness = 0.64
                $0.supportsColor = true
                $0.hue = 28
                $0.saturation = 0
                $0.kelvin = 2700
                $0.kelvinRange = 2000...6500
            },
            make("strip", "TV light strip", .light, "Living room") {
                $0.power = true
                $0.brightness = 0.45
                $0.supportsColor = true
                $0.hue = 268
                $0.saturation = 0.75
                $0.kelvin = 4000
                $0.kelvinRange = 2000...9000
            },
            make("tree", "Christmas tree", .plug, "Living room") {
                $0.power = true
                $0.watts = 18.4
                $0.kwhToday = 0.11
                $0.model = "GE Cync Matter plug"
            },
            make("thermostat", "Thermostat", .thermostat, "Living room") {
                $0.modes = [ModeOption("0", "Off"), ModeOption("1", "Heat"), ModeOption("2", "Cool"), ModeOption("3", "Auto")]
                $0.mode = "1"
                $0.currentTemp = 20
                $0.targetTemp = 21.1
                $0.humidity = 38
            },
            make("shade", "Window shade", .shade, "Living room") { $0.position = 0.6 },
            make("kitchen", "Counter lights", .light, "Kitchen") {
                $0.power = false
                $0.brightness = 0.8
                $0.kelvin = 3500
                $0.kelvinRange = 2700...5000
            },
            make("coffee", "Coffee maker", .plug, "Kitchen") {
                $0.power = false
                $0.watts = 0
                $0.kwhToday = 0.32
                $0.model = "Etekcity ESW15-USA"
            },
            make("leak", "Under the sink", .sensor, "Kitchen") { $0.reading = "Dry" },
            make("purifier", "Air purifier", .purifier, "Bedroom") {
                $0.power = true
                $0.modes = purifierModes
                $0.mode = "auto"
                $0.speed = 0.5
                $0.speedSteps = 4
                $0.airQuality = "Excellent"
                $0.pm25 = 3
                $0.filterLife = 72
                $0.extras = [.display: true, .childLock: false]
                $0.model = "Levoit Vital 200S"
            },
            make("humidifier", "Humidifier", .humidifier, "Bedroom") {
                $0.power = true
                $0.humidity = 41
                $0.targetHumidity = 50
                $0.modes = [ModeOption("manual", "Manual"), ModeOption("auto", "Auto"), ModeOption("sleep", "Sleep")]
                $0.mode = "auto"
                $0.speed = 0.33
                $0.speedSteps = 9
                $0.extras = [.display: false, .autoStop: true]
                $0.model = "Levoit Classic 300S"
            },
            make("bedfan", "Tower fan", .fan, "Bedroom") {
                $0.power = false
                $0.speed = 0
                $0.speedSteps = 12
                $0.modes = [ModeOption("normal", "Normal"), ModeOption("auto", "Auto"), ModeOption("turbo", "Turbo"), ModeOption("advancedSleep", "Sleep")]
                $0.mode = "normal"
                $0.extras = [.oscillation: false]
            },
            make("front", "Front door", .lock, "Entry") {
                $0.lock = .locked
                $0.battery = 84
            },
            make("garage", "Garage door", .garage, "Garage") { $0.door = .closed },
            make("garagemotion", "Garage motion", .sensor, "Garage") { $0.reading = "No motion" }
        ]
    }

    func devices() async throws -> [Device] { home }

    func send(_ command: Command, to device: Device) async throws {
        guard let index = home.firstIndex(where: { $0.id == device.id }) else { return }
        home[index].apply(command)
        if home[index].door == .opening { home[index].door = .open }
        if home[index].door == .closing { home[index].door = .closed }
        if home[index].id == "demo:coffee" { home[index].watts = home[index].power == true ? 870 : 0 }
    }
}
