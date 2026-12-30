import CryptoKit
import Foundation

/// VeSync (Levoit, Etekcity, Cosori). VeSync has no public API, so this speaks the same
/// requests as the VeSync app. Request formats follow the open-source pyvesync project (MIT).
@MainActor
final class VeSyncProvider: DeviceProvider {
    let source = Source.vesync
    let pollInterval: TimeInterval? = 60
    var onChange: (() -> Void)?

    private struct Session: Codable {
        var token: String
        var accountID: String
        var country: String
        var region: String
    }

    private static let appVersion = "5.6.60"
    private var session: Session? = Keychain.get("vesync.session")
        .flatMap { $0.data(using: .utf8) }
        .flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
    private var loginTask: Task<Void, Error>?
    private var entries: [String: Entry] = [:]
    private var traceCount = 0
    private let terminalID: String = {
        if let saved = UserDefaults.standard.string(forKey: "vesync.terminal") { return saved }
        let fresh = "2" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(fresh, forKey: "vesync.terminal")
        return fresh
    }()

    static func save(email: String, password: String) {
        Keychain.set(email, for: "vesync.email")
        Keychain.set(password, for: "vesync.password")
        Keychain.set(nil, for: "vesync.session")
    }

    static func forget() {
        for key in ["vesync.email", "vesync.password", "vesync.session"] { Keychain.set(nil, for: key) }
    }

    // MARK: Models

    /// How a model expects to be spoken to.
    enum Family: Sendable {
        case legacyPlug, plugV1, plugSwitch, plugOutdoor, plugMeter, plugProperty
        case wallSwitch, dimmer
        case bulbDim, bulbWhite, bulbColor, bulbHSV
        case towerFan, pedestalFan
        case purifierCore, purifierV2, purifierPet, purifier131
        case humidifierClassic, humidifier200, humidifierV2
        case thermostat, statusOnly
    }

    struct Spec: Sendable {
        var family: Family
        var kind: Kind
        var levels = 0
        var modes: [ModeOption] = []
    }

    private struct Entry: Sendable {
        let id: String
        let cid: String
        let uuid: String
        let name: String
        let type: String
        let module: String
        let switchNo: Int?
        let online: Bool
        let on: Bool
        let spec: Spec
    }

    private static let manual = ModeOption("manual", "Manual")
    private static let auto = ModeOption("auto", "Auto")
    private static let sleep = ModeOption("sleep", "Sleep")

    static func spec(type: String, module: String) -> Spec {
        let t = type.uppercased()
        func starts(_ prefixes: String...) -> Bool { prefixes.contains { t.hasPrefix($0) } }

        // These two plugs changed how they work without changing their model name.
        if module == "BS_WFBO_OTL_BSDOG02_UN" { return Spec(family: .plugMeter, kind: .plug) }
        if module == "WH_WFBO_OTL_S_WHOGPLUG_UN" { return Spec(family: .plugProperty, kind: .plug) }

        // Plugs
        if t == "WIFI-SWITCH-1.3" { return Spec(family: .legacyPlug, kind: .plug) }
        if starts("ESW10") { return Spec(family: .plugSwitch, kind: .plug) }
        if starts("ESW01", "ESW03", "ESW15") { return Spec(family: .plugV1, kind: .plug) }
        if starts("ESO15") { return Spec(family: .plugOutdoor, kind: .plug) }
        if starts("WHOGPLUG", "F3S202", "WYZYOG") { return Spec(family: .plugMeter, kind: .plug) }
        if starts("BSDOG", "WYSMTOD16A", "WM-PLUG", "JXUK13APLUG", "HWPLUG16", "FY-PLUG", "WYLDR16A") {
            return Spec(family: .plugProperty, kind: .plug)
        }
        // Wall switches
        if starts("ESWL") { return Spec(family: .wallSwitch, kind: .wallSwitch) }
        if starts("ESWD16") { return Spec(family: .dimmer, kind: .light) }
        // Bulbs
        if t == "ESL100CW" { return Spec(family: .bulbWhite, kind: .light) }
        if t == "ESL100MC" { return Spec(family: .bulbColor, kind: .light) }
        if starts("ESL100") { return Spec(family: .bulbDim, kind: .light) }
        if starts("XYD0001") { return Spec(family: .bulbHSV, kind: .light) }
        // Fans
        if starts("LTF-") {
            return Spec(family: .towerFan, kind: .fan, levels: 12, modes: [ModeOption("normal", "Normal"), auto, ModeOption("turbo", "Turbo"), ModeOption("advancedSleep", "Sleep")])
        }
        if starts("LPF-") {
            return Spec(family: .pedestalFan, kind: .fan, levels: 12, modes: [ModeOption("normal", "Normal"), ModeOption("eco", "Eco"), ModeOption("turbo", "Turbo"), ModeOption("advancedSleep", "Sleep")])
        }
        // Air purifiers. The newer "Eleva" models share the Core name but not its commands.
        if starts("LAP-C341", "LAP-C511") { return Spec(family: .purifierV2, kind: .purifier, levels: 4, modes: [manual, auto, sleep]) }
        if starts("CORE200", "LAP-C201", "LAP-C202") { return Spec(family: .purifierCore, kind: .purifier, levels: 3, modes: [manual, sleep]) }
        if starts("CORE300", "LAP-C301", "LAP-C302") { return Spec(family: .purifierCore, kind: .purifier, levels: 3, modes: [manual, auto, sleep]) }
        if starts("CORE", "LAP-C") { return Spec(family: .purifierCore, kind: .purifier, levels: 4, modes: [manual, auto, sleep]) }
        if starts("LV-PUR131") { return Spec(family: .purifier131, kind: .purifier, levels: 3, modes: [manual, auto, sleep]) }
        if starts("LV-RH131") { return Spec(family: .purifierCore, kind: .purifier, levels: 3, modes: [manual, auto, sleep]) }
        if starts("LAP-V") { return Spec(family: .purifierV2, kind: .purifier, levels: 4, modes: [manual, auto, sleep, ModeOption("pet", "Pet")]) }
        if starts("LAP-EL551") { return Spec(family: .purifierV2, kind: .purifier, levels: 3, modes: [manual, auto, sleep, ModeOption("turbo", "Turbo")]) }
        if starts("LAP-P") {
            return Spec(family: .purifierPet, kind: .purifier, levels: 3, modes: [manual, ModeOption("odorShieldBalanced", "Auto"), sleep])
        }
        if starts("LAP-B") { return Spec(family: .purifierV2, kind: .purifier, levels: 3, modes: [manual, auto, sleep]) }
        // Humidifiers
        let humidityAuto = ModeOption("humidity", "Auto")
        let autoPro = ModeOption("autoPro", "Auto")
        if starts("CLASSIC200S") { return Spec(family: .humidifier200, kind: .humidifier, levels: 9, modes: [manual, auto]) }
        if starts("CLASSIC300S", "LUH-A601S") { return Spec(family: .humidifierClassic, kind: .humidifier, levels: 9, modes: [manual, auto, sleep]) }
        if starts("DUAL200S", "LUH-D301S") { return Spec(family: .humidifierClassic, kind: .humidifier, levels: 2, modes: [manual, auto]) }
        if starts("LUH-A602S") { return Spec(family: .humidifierClassic, kind: .humidifier, levels: 9, modes: [manual, humidityAuto, sleep]) }
        if starts("LUH-A603S") { return Spec(family: .humidifierV2, kind: .humidifier, levels: 9, modes: [manual, humidityAuto, sleep]) }
        if starts("LUH-O451S-WEU", "LUH-O451S-WUSR") { return Spec(family: .humidifierClassic, kind: .humidifier, levels: 9, modes: [manual, auto]) }
        if starts("LUH-O") { return Spec(family: .humidifierClassic, kind: .humidifier, levels: 9, modes: [manual, auto, sleep]) }
        if starts("LUH-M101S") { return Spec(family: .humidifierV2, kind: .humidifier, levels: 9, modes: [manual, auto, sleep]) }
        if starts("LEH-S") { return Spec(family: .humidifierV2, kind: .humidifier, levels: 9, modes: [manual, autoPro, ModeOption("humidity", "Humidity"), sleep]) }
        if starts("LEH-B") { return Spec(family: .humidifierV2, kind: .humidifier, levels: 2, modes: [manual, autoPro, sleep]) }
        // Thermostat
        if starts("LTM-A401S") { return Spec(family: .thermostat, kind: .thermostat) }

        return Spec(family: .statusOnly, kind: .other)
    }

    // MARK: Requests

    private var baseURL: String { session?.region == "EU" ? "https://smartapi.vesync.eu" : "https://smartapi.vesync.com" }
    private var timeZone: String { TimeZone.current.identifier }
    private let headers = ["Content-Type": "application/json; charset=UTF-8", "User-Agent": "okhttp/3.12.1"]

    private func newTrace() -> String {
        traceCount += 1
        let tail = terminalID.suffix(5).dropLast()
        return "APP\(tail)\(Int(Date().timeIntervalSince1970))-\(String(format: "%05d", traceCount))"
    }

    private func explain(_ code: Int, _ message: String?) -> AppError {
        // VeSync groups its errors by the thousand: -11201022 is a kind of -11201000.
        switch abs(code) < 1000 ? code : code / 1000 * 1000 {
        case -11_201_000: return AppError("VeSync says the password is wrong.")
        case -11_202_000: return AppError("VeSync doesn't know that email.")
        case -11_003_000, -16_906_000: return AppError("VeSync is getting too many requests. Try again in a minute.")
        case 11, 4_041_000, -11_300_000: return AppError("The device is offline.")
        default: return AppError("VeSync: \(message ?? "error \(code)")")
        }
    }

    private static let codeTokenExpired = -11_001_000
    private static let codeCrossRegion = -11_260_022

    private func login() async throws {
        if let loginTask { return try await loginTask.value }
        let task = Task { try await self.performLogin() }
        loginTask = task
        defer { loginTask = nil }
        try await task.value
    }

    private func performLogin() async throws {
        guard let email = Keychain.get("vesync.email"), let password = Keychain.get("vesync.password") else {
            throw AppError("Sign in to VeSync in Settings.")
        }
        let country = session?.country ?? Locale.current.region?.identifier ?? "US"
        var region = ["US", "CA", "MX", "JP"].contains(country) ? "US" : "EU"
        func host() -> String { region == "EU" ? "https://smartapi.vesync.eu" : "https://smartapi.vesync.com" }

        let hash = Insecure.MD5.hash(data: Data(password.utf8)).map { String(format: "%02x", $0) }.joined()
        let common: [String: Any] = [
            "acceptLanguage": "en",
            "accountID": "",
            "clientInfo": "SkiHome",
            "clientType": "vesyncApp",
            "clientVersion": "VeSync \(Self.appVersion)",
            "debugMode": false,
            "osInfo": "Android",
            "terminalId": terminalID,
            "timeZone": timeZone,
            "token": "",
            "userCountryCode": country
        ]

        // Step 1: email and password for a one-time code.
        var first = common
        first["method"] = "authByPWDOrOTM"
        first["email"] = email
        first["password"] = hash
        first["authProtocolType"] = "generic"
        first["appID"] = "eldodkfj"
        first["sourceAppID"] = "eldodkfj"
        first["traceId"] = newTrace()
        let step1 = try await HTTP.send("POST", host() + "/globalPlatform/api/accountAuth/v1/authByPWDOrOTM", body: HTTP.body(first))
        let code1 = step1["code"].int ?? -1
        guard code1 == 0, let oneTimeCode = step1["result"]["authorizeCode"].string else { throw explain(code1, step1["msg"].string) }

        // Step 2: the one-time code for a token. The account may live in another region, so this can take two tries.
        var second = common
        second["method"] = "loginByAuthorizeCode4Vesync"
        second["authorizeCode"] = oneTimeCode
        second["emailSubscriptions"] = false
        for attempt in 0..<2 {
            second["traceId"] = newTrace()
            let step2 = try await HTTP.send("POST", host() + "/user/api/accountManage/v1/loginByAuthorizeCode4Vesync", body: HTTP.body(second))
            let code2 = step2["code"].int ?? -1
            let result = step2["result"]
            if code2 == Self.codeCrossRegion, attempt == 0 {
                region = result["currentRegion"].string ?? (region == "US" ? "EU" : "US")
                second["userCountryCode"] = result["countryCode"].string ?? country
                second["bizToken"] = result["bizToken"].string ?? ""
                second["regionChange"] = "lastRegion"
                continue
            }
            guard code2 == 0, let token = result["token"].string, let account = result["accountID"].string else {
                throw explain(code2, step2["msg"].string)
            }
            let fresh = Session(token: token, accountID: account, country: result["countryCode"].string ?? country, region: region)
            session = fresh
            if let data = try? JSONEncoder().encode(fresh) { Keychain.set(String(data: data, encoding: .utf8), for: "vesync.session") }
            return
        }
        throw AppError("Couldn't sign in to VeSync.")
    }

    /// VeSync's "busy", "slow down" and server-error groups. These pass in a moment.
    private static let temporaryCodes: Set<Int> = [
        -11_003_000, -16_906_000, -11_100_000, -11_101_000, -11_102_000, -11_103_000,
        -11_104_000, -11_105_000, -11_106_000, -11_107_000
    ]

    private static func group(_ code: Int) -> Int { abs(code) < 1000 ? code : code / 1000 * 1000 }

    /// Sends a request. Signs in again once if VeSync rejects the session, and tries
    /// again after a short pause when VeSync is busy or the network blips.
    private func call(_ path: String, _ makeBody: () -> [String: Any]) async throws -> JSON {
        var retries = 0
        var signedInAgain = false
        while true {
            if session == nil { try await login() }
            let usedToken = session?.token
            let answer: JSON
            do {
                answer = try await HTTP.send("POST", baseURL + path, headers: headers, body: HTTP.body(makeBody()))
            } catch is SignInRefused where !signedInAgain {
                signedInAgain = true
                if session?.token == usedToken { try await login() }
                continue
            } catch is TemporaryNetworkError where retries < 2 {
                retries += 1
                try await pause(retries)
                continue
            }
            let code = answer["code"].int ?? -1
            if code == 0 { return answer }
            let group = Self.group(code)
            if group == Self.codeTokenExpired && !signedInAgain {
                signedInAgain = true
                if session?.token == usedToken { try await login() }
                continue
            }
            if Self.temporaryCodes.contains(group) && retries < 2 {
                retries += 1
                try await pause(retries)
                continue
            }
            throw explain(code, answer["msg"].string)
        }
    }

    /// Waits a little longer on each try: about 1 second, then 2.
    private func pause(_ attempt: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000 + UInt64.random(in: 0...300_000_000))
    }

    private func baseBody(_ method: String) -> [String: Any] {
        [
            "acceptLanguage": "en",
            "accountID": session?.accountID ?? "",
            "appVersion": Self.appVersion,
            "method": method,
            "phoneBrand": "SkiHome",
            "phoneOS": "Android",
            "timeZone": timeZone,
            "token": session?.token ?? "",
            "traceId": String(Int(Date().timeIntervalSince1970))
        ]
    }

    private func deviceBody(_ entry: Entry, _ method: String) -> [String: Any] {
        var body = baseBody(method)
        body["cid"] = entry.cid
        body["deviceId"] = entry.cid
        body["configModule"] = entry.module
        body["configModel"] = entry.module
        body["debugMode"] = false
        body["userCountryCode"] = session?.country ?? "US"
        return body
    }

    /// Older devices: one web address per action.
    @discardableResult
    private func v1(_ entry: Entry, _ method: String, _ extra: [String: Any] = [:]) async throws -> JSON {
        let answer = try await call("/cloud/v1/deviceManaged/\(method)") {
            var body = deviceBody(entry, method)
            body["uuid"] = entry.uuid
            return body.merging(extra) { _, new in new }
        }
        return answer["result"]
    }

    /// Newer devices: one web address, with the action inside.
    @discardableResult
    private func v2(_ entry: Entry, _ method: String, _ data: [String: Any] = [:], extra: [String: Any] = [:]) async throws -> JSON {
        let answer = try await call("/cloud/v2/deviceManaged/bypassV2") {
            var body = deviceBody(entry, "bypassV2")
            let payload: [String: Any] = ["method": method, "source": "APP", "data": data]
            body["payload"] = payload.merging(extra) { _, new in new }
            return body
        }
        let code = answer["result"]["code"].int ?? 0
        guard code == 0 else { throw explain(code, answer["result"]["msg"].string ?? "the device refused that") }
        return answer["result"]["result"]
    }

    private func legacy(_ method: String, _ path: String) async throws -> JSON {
        if session == nil { try await login() }
        return try await HTTP.send(method, baseURL + path, headers: [
            "accept-language": "en",
            "accountId": session?.accountID ?? "",
            "appVersion": Self.appVersion,
            "Content-Type": "application/json",
            "tk": session?.token ?? "",
            "tz": timeZone
        ])
    }

    // MARK: Reading

    func devices() async throws -> [Device] {
        let answer = try await call("/cloud/v1/deviceManaged/devices") {
            var body = baseBody("devices")
            body["pageNo"] = 1
            body["pageSize"] = 100
            return body
        }
        let found = answer["result"]["list"].array.compactMap(makeEntry)
        entries = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var list: [Device] = []
        // A few at a time, so VeSync doesn't see a burst of requests and push back.
        for start in stride(from: 0, to: found.count, by: 3) {
            let chunk = found[start..<min(start + 3, found.count)]
            await withTaskGroup(of: Device.self) { group in
                for entry in chunk {
                    group.addTask { await self.read(entry) }
                }
                for await device in group { list.append(device) }
            }
        }
        return list.sorted { $0.name < $1.name }
    }

    private func makeEntry(_ json: JSON) -> Entry? {
        let props = json["deviceProp"]
        guard let cid = json["cid"].string ?? json["uuid"].string ?? json["macID"].string ?? props["wifiMac"].string else { return nil }
        let type = json["deviceType"].string ?? ""
        let module = json["configModule"].string ?? ""
        let switchNo = json["subDeviceNo"].int
        let connection = props["connectionStatus"].string ?? json["connectionStatus"].string
        let power = props["powerSwitch"].bool ?? json["deviceStatus"].bool
        return Entry(
            id: "vs:\(cid)" + (switchNo.map { "-\($0)" } ?? ""),
            cid: cid,
            uuid: json["uuid"].string ?? "",
            name: json["deviceName"].string ?? type,
            type: type,
            module: module,
            switchNo: switchNo,
            online: connection != "offline",
            on: power ?? false,
            spec: Self.spec(type: type, module: module)
        )
    }

    private func read(_ entry: Entry) async -> Device {
        let spec = entry.spec
        var device = Device(id: entry.id, source: .vesync, name: entry.name, kind: spec.kind)
        device.online = entry.online
        device.model = entry.type
        device.speedSteps = spec.levels
        device.modes = spec.modes
        if spec.family == .statusOnly {
            device.reading = entry.online ? "Connected" : "Offline"
            return device
        }
        device.power = spec.family == .thermostat ? nil : entry.on
        guard entry.online else { return device }
        do {
            try await fill(&device, entry)
        } catch {
            // Keep the basics from the list if the details can't be read.
        }
        return device
    }

    private func fill(_ device: inout Device, _ entry: Entry) async throws {
        let steps = Double(max(entry.spec.levels, 1))

        switch entry.spec.family {
        case .legacyPlug:
            let r = try await legacy("GET", "/v1/device/\(entry.cid)/detail")
            device.power = r["deviceStatus"].bool ?? device.power
            device.kwhToday = r["energy"].double
            device.watts = Self.hexReading(r["power"].string)

        case .plugV1:
            let r = try await v1(entry, "deviceDetail")
            readMeter(r, &device)

        case .plugOutdoor:
            let r = try await v1(entry, "deviceDetail")
            device.watts = r["power"].double
            device.kwhToday = r["energy"].double
            for part in r["subDevices"].array where part["subDeviceNo"].int == entry.switchNo {
                device.power = part["subDeviceStatus"].bool ?? device.power
            }

        case .plugSwitch:
            device.power = try await v2(entry, "getSwitch", ["id": 0])["enabled"].bool ?? device.power

        case .plugMeter:
            let r = try await v2(entry, "getOutletStatus")
            device.power = r["enabled"].bool ?? device.power
            device.watts = r["power"].double
            device.kwhToday = r["energy"].double

        case .plugProperty:
            let r = try await v2(entry, "getProperty", ["properties": [
                "powerSwitch_1", "realTimeVoltage", "realTimePower", "electricalEnergy",
                "protectionStatus", "voltageUpperThreshold", "currentUpperThreshold", "scheduleNum"
            ]])
            device.power = r["powerSwitch_1"].bool ?? device.power
            device.watts = r["realTimePower"].double
            device.kwhToday = r["electricalEnergy"].double

        case .wallSwitch:
            device.power = try await v1(entry, "deviceDetail")["deviceStatus"].bool ?? device.power

        case .dimmer, .bulbDim:
            let r = try await v1(entry, "deviceDetail")
            device.power = r["deviceStatus"].bool ?? device.power
            device.brightness = ((r["brightness"].double ?? r["brightNess"].double) ?? 100) / 100

        case .bulbWhite:
            let light = try await v1(entry, "bypass", ["jsonCmd": ["getLightStatus": "get"]])["light"]
            device.power = light["action"].bool ?? device.power
            device.brightness = (light["brightness"].double ?? 100) / 100
            device.kelvinRange = 2700...6500
            device.kelvin = Self.kelvin(percent: light["colorTempe"].double ?? 0)

        case .bulbColor:
            let r = try await v2(entry, "getLightStatus")
            device.power = r["action"].bool ?? device.power
            device.brightness = (r["brightness"].double ?? 100) / 100
            device.supportsColor = true
            let color = ColorMath.hsv(red: r["red"].double ?? 0, green: r["green"].double ?? 0, blue: r["blue"].double ?? 0)
            device.hue = color.hue
            device.saturation = r["colorMode"].string == "color" ? color.saturation : 0

        case .bulbHSV:
            let r = try await v2(entry, "getLightStatusV2")
            device.power = r["enabled"].bool ?? device.power
            device.supportsColor = true
            device.kelvinRange = 2700...6500
            device.kelvin = Self.kelvin(percent: r["colorTemp"].double ?? 0)
            let inColor = r["colorMode"].string == "hsv"
            device.hue = (r["hue"].double ?? 0) * 9 / 250
            device.saturation = inColor ? (r["saturation"].double ?? 0) / 10_000 : 0
            device.brightness = ((inColor ? r["value"].double : r["brightness"].double) ?? 100) / 100

        case .towerFan, .pedestalFan:
            let tower = entry.spec.family == .towerFan
            let r = try await v2(entry, tower ? "getTowerFanStatus" : "getFanStatus")
            device.power = r["powerSwitch"].bool ?? device.power
            device.mode = r["workMode"].string
            device.speed = Self.level(r["fanSpeedLevel"]) / steps
            device.extras[.oscillation] = (r["oscillationState"].bool ?? r["horizontalOscillationState"].bool) ?? false
            if let on = r["screenSwitch"].bool { device.extras[.display] = on }

        case .purifierCore:
            let r = try await v2(entry, "getPurifierStatus")
            device.power = r["enabled"].bool ?? device.power
            device.mode = r["mode"].string
            device.speed = Self.level(r["level"]) / steps
            device.filterLife = r["filter_life"].int
            device.airQuality = Self.airQuality(r["air_quality"])
            device.pm25 = r["air_quality_value"].double
            device.extras[.childLock] = r["child_lock"].bool ?? false
            device.extras[.display] = r["display"].bool ?? false

        case .purifierV2, .purifierPet:
            let r = try await v2(entry, "getPurifierStatus")
            device.power = r["powerSwitch"].bool ?? device.power
            let mode = r["workMode"].string
            device.mode = (mode?.hasPrefix("odorShield") ?? false) ? "odorShieldBalanced" : mode
            device.speed = Self.level(r["fanSpeedLevel"]) / steps
            device.filterLife = r["filterLifePercent"].int
            device.airQuality = Self.airQuality(r["AQLevel"])
            device.pm25 = r["PM25"].double
            // The pet models need extra settings sent along with these two, so leave them to the VeSync app.
            if entry.spec.family == .purifierV2 {
                device.extras[.childLock] = r["childLockSwitch"].bool ?? false
                device.extras[.display] = r["screenSwitch"].bool ?? false
            }

        case .purifier131:
            let r = try await v1(entry, "deviceDetail")
            device.power = r["deviceStatus"].bool ?? device.power
            device.mode = r["mode"].string
            device.speed = Self.level(r["level"]) / steps
            device.filterLife = r["filterLife"]["percent"].int
            device.airQuality = Self.airQuality(r["airQuality"])

        case .humidifierClassic, .humidifier200:
            let r = try await v2(entry, "getHumidifierStatus")
            device.power = r["enabled"].bool ?? device.power
            device.humidity = r["humidity"].double
            device.mode = r["mode"].string
            device.speed = Self.level(r["mist_virtual_level"]) / steps
            device.waterEmpty = (r["water_lacks"].bool ?? false) || (r["water_tank_lifted"].bool ?? false)
            let settings = r["configuration"]
            device.targetHumidity = settings["auto_target_humidity"].int ?? 50
            device.extras[.autoStop] = settings["automatic_stop"].bool ?? false
            device.extras[.display] = (r["display"].bool ?? r["indicator_light_switch"].bool) ?? false

        case .humidifierV2:
            let r = try await v2(entry, "getHumidifierStatus")
            device.power = r["powerSwitch"].bool ?? device.power
            device.humidity = r["humidity"].double
            device.mode = r["workMode"].string
            device.speed = Self.level(r["virtualLevel"]) / steps
            device.waterEmpty = (r["waterLacksState"].bool ?? false) || (r["waterTankLifted"].bool ?? false)
            device.targetHumidity = r["targetHumidity"].int ?? 50
            device.filterLife = r["filterLifePercent"].int
            device.extras[.autoStop] = r["autoStopSwitch"].bool ?? false
            device.extras[.display] = (r["screenSwitch"].bool ?? r["screenState"].bool) ?? false

        case .thermostat:
            let r = try await v2(entry, "getTsStatus")
            let names = [0: "Off", 1: "Heat", 2: "Cool", 3: "Auto", 4: "Emergency heat", 5: "Smart auto"]
            device.modes = r["supportMode"].array.compactMap(\.int).compactMap { id in names[id].map { ModeOption(String(id), $0) } }
            let mode = r["workMode"].int ?? 0
            device.mode = String(mode)
            let fahrenheit = (r["tempUnit"].string ?? "f").lowercased().hasPrefix("f")
            func celsius(_ value: Double?) -> Double? { value.map { fahrenheit ? ($0 - 32) * 5 / 9 : $0 } }
            thermostatUsesFahrenheit[entry.id] = fahrenheit
            device.currentTemp = celsius(r["temperature"].double)
            device.humidity = r["humidity"].double
            let heat = celsius(r["heatToTemp"].double)
            let cool = celsius(r["coolToTemp"].double)
            if mode == 3 || mode == 5 {
                device.lowTemp = heat
                device.highTemp = cool
            } else {
                device.targetTemp = mode == 2 ? cool : heat
            }

        case .statusOnly:
            break
        }
    }

    private var thermostatUsesFahrenheit: [String: Bool] = [:]

    private func readMeter(_ r: JSON, _ device: inout Device) {
        device.power = r["deviceStatus"].bool ?? device.power
        device.watts = r["power"].double
        device.kwhToday = r["energy"].double
    }

    /// 255 is VeSync's way of saying the fan isn't turning.
    private static func level(_ json: JSON) -> Double {
        guard let value = json.double, value > 0, value < 255 else { return 0 }
        return value
    }

    private static func kelvin(percent: Double) -> Int { Int(2700 + percent / 100 * 3800) }

    private static func airQuality(_ json: JSON) -> String? {
        if let level = json.int {
            let names = [1: "Excellent", 2: "Good", 3: "Fair", 4: "Poor"]
            return names[level]
        }
        return json.string.map { ModeOption.pretty($0) }
    }

    /// The first Etekcity plugs report power as two hexadecimal numbers.
    private static func hexReading(_ text: String?) -> Double? {
        guard let parts = text?.split(separator: ":"), parts.count == 2,
              let a = Int(parts[0], radix: 16), let b = Int(parts[1], radix: 16) else { return text.flatMap { Double($0) } }
        return Double(a + b) / 8192
    }

    // MARK: Commands

    func send(_ command: Command, to device: Device) async throws {
        guard let entry = entries[device.id] else { throw AppError("This device is no longer in your VeSync account.") }
        let unsupported = AppError("This device doesn't support that.")
        let family = entry.spec.family

        switch command {
        case .power(let on):
            try await setPower(entry, on)

        case .brightness(let value):
            let percent = min(max(Int((value * 100).rounded()), 0), 100)
            if percent == 0 { return try await setPower(entry, false) }
            switch family {
            case .dimmer: try await v1(entry, "dimmerBrightnessCtl", ["brightness": percent])
            case .bulbDim: try await v1(entry, "smartBulbBrightnessCtl", ["brightNess": String(percent), "status": "on"])
            case .bulbWhite: try await setWhiteBulb(entry, device, brightness: percent)
            case .bulbColor: try await setColorBulb(entry, brightness: percent)
            case .bulbHSV:
                if let hue = device.hue, let saturation = device.saturation, saturation > 0.08 {
                    try await setHSV(entry, hue: hue, saturation: saturation, value: percent)
                } else {
                    try await setLight(entry, ["brightness": percent])
                }
            default: throw unsupported
            }

        case .color(let hue, let saturation):
            switch family {
            case .bulbColor:
                let rgb = ColorMath.rgb(hue: hue, saturation: saturation, value: device.brightness ?? 1)
                try await v2(entry, "setLightStatus", [
                    "action": "on", "speed": 0, "brightness": 100, "colorMode": "color",
                    "red": rgb.red, "green": rgb.green, "blue": rgb.blue
                ])
            case .bulbHSV:
                try await setHSV(entry, hue: hue, saturation: saturation, value: max(Int((device.brightness ?? 1) * 100), 1))
            default: throw unsupported
            }

        case .kelvin(let kelvin):
            let percent = min(max(Int(Double(kelvin - 2700) / 3800 * 100), 0), 100)
            switch family {
            case .bulbWhite: try await setWhiteBulb(entry, device, warmth: percent)
            case .bulbHSV: try await setLight(entry, ["colorTemp": percent, "colorMode": "white", "force": 1])
            default: throw unsupported
            }

        case .speed(let value):
            guard entry.spec.levels > 0 else { throw unsupported }
            if value <= 0 { return try await setPower(entry, false) }
            if device.power == false { try await setPower(entry, true) }
            try await setLevel(entry, min(max(Int((value * Double(entry.spec.levels)).rounded()), 1), entry.spec.levels))

        case .mode(let mode):
            if device.power == false { try await setPower(entry, true) }
            try await setMode(entry, device, mode)

        case .targetTemp(let celsius):
            guard family == .thermostat else { throw unsupported }
            try await hold(entry, device.mode == "2" ? "coolToTemp" : "heatToTemp", celsius)

        case .tempRange(let low, let high):
            guard family == .thermostat else { throw unsupported }
            try await hold(entry, "heatToTemp", low)
            try await hold(entry, "coolToTemp", high)

        case .targetHumidity(let value):
            switch family {
            case .humidifierClassic, .humidifier200: try await v2(entry, "setTargetHumidity", ["target_humidity": value])
            case .humidifierV2: try await v2(entry, "setTargetHumidity", ["targetHumidity": value])
            default: throw unsupported
            }

        case .extra(let extra, let on):
            try await setExtra(entry, extra, on)

        case .position, .lock, .door:
            throw unsupported
        }
    }

    private func setPower(_ entry: Entry, _ on: Bool) async throws {
        let status = on ? "on" : "off"
        switch entry.spec.family {
        case .legacyPlug: _ = try await legacy("PUT", "/v1/wifi-switch-1.3/\(entry.cid)/status/\(status)")
        case .plugV1: try await v1(entry, "deviceStatus", ["status": status])
        case .plugOutdoor: try await v1(entry, "deviceStatus", ["status": status, "switchNo": entry.switchNo ?? 1])
        case .wallSwitch: try await v1(entry, "deviceStatus", ["status": status, "switchNo": 0])
        case .dimmer: try await v1(entry, "dimmerPowerSwitchCtl", ["status": status])
        case .bulbDim: try await v1(entry, "smartBulbPowerSwitchCtl", ["status": status])
        case .bulbWhite: try await v1(entry, "bypass", ["jsonCmd": ["light": ["action": status]]])
        case .purifier131: try await v1(entry, "airPurifierPowerSwitchCtl", ["status": status])
        case .plugProperty: try await v2(entry, "setProperty", ["powerSwitch_1": on ? 1 : 0], extra: ["subDeviceNo": 0])
        case .plugSwitch, .plugMeter, .bulbColor, .bulbHSV, .purifierCore, .humidifierClassic, .humidifier200:
            try await v2(entry, "setSwitch", ["id": 0, "enabled": on])
        case .towerFan, .pedestalFan, .purifierV2, .purifierPet, .humidifierV2:
            try await v2(entry, "setSwitch", ["powerSwitch": on ? 1 : 0, "switchIdx": 0])
        case .thermostat, .statusOnly:
            throw AppError("This device can't be switched from here.")
        }
    }

    private func setLevel(_ entry: Entry, _ level: Int) async throws {
        switch entry.spec.family {
        case .purifierCore:
            try await v2(entry, "setLevel", ["id": 0, "level": level, "type": "wind"])
        case .purifierV2, .purifierPet, .towerFan, .pedestalFan:
            try await v2(entry, "setLevel", ["levelIdx": 0, "manualSpeedLevel": level, "levelType": "wind"])
        case .purifier131:
            try await v1(entry, "airPurifierSpeedCtl", ["level": level])
        case .humidifierClassic, .humidifier200:
            try await v2(entry, "setVirtualLevel", ["id": 0, "level": level, "type": "mist"])
        case .humidifierV2:
            try await v2(entry, "setVirtualLevel", ["levelIdx": 0, "virtualLevel": level, "levelType": "mist"])
        default:
            throw AppError("This device doesn't have speeds.")
        }
    }

    private func setMode(_ entry: Entry, _ device: Device, _ mode: String) async throws {
        switch entry.spec.family {
        case .purifierCore, .purifierV2, .purifierPet, .purifier131:
            // Purifiers go to manual when you pick a speed.
            if mode == "manual" {
                let current = Int(((device.speed ?? 0) * Double(entry.spec.levels)).rounded())
                return try await setLevel(entry, max(current, 1))
            }
            switch entry.spec.family {
            case .purifierCore: try await v2(entry, "setPurifierMode", ["mode": mode])
            case .purifier131: try await v1(entry, "airPurifierRunModeCtl", ["mode": mode])
            default: try await v2(entry, "setPurifierMode", ["workMode": mode])
            }
        case .towerFan: try await v2(entry, "setTowerFanMode", ["workMode": mode])
        case .pedestalFan: try await v2(entry, "setFanMode", ["workMode": mode])
        case .humidifierClassic, .humidifier200: try await v2(entry, "setHumidityMode", ["mode": mode])
        case .humidifierV2: try await v2(entry, "setHumidityMode", ["workMode": mode])
        case .thermostat: try await v2(entry, "setTsMode", ["tsMode": Int(mode) ?? 0])
        default: throw AppError("This device doesn't have modes.")
        }
    }

    private func setExtra(_ entry: Entry, _ extra: Extra, _ on: Bool) async throws {
        let number = on ? 1 : 0
        switch (entry.spec.family, extra) {
        case (.purifierCore, .display), (.humidifierClassic, .display): try await v2(entry, "setDisplay", ["state": on])
        case (.humidifier200, .display): try await v2(entry, "setIndicatorLightSwitch", ["enabled": on, "id": 0])
        case (_, .display): try await v2(entry, "setDisplay", ["screenSwitch": number])
        case (.purifierCore, .childLock): try await v2(entry, "setChildLock", ["child_lock": on])
        case (_, .childLock): try await v2(entry, "setChildLock", ["childLockSwitch": number])
        case (.towerFan, .oscillation): try await v2(entry, "setOscillationSwitch", ["oscillationSwitch": number])
        case (.pedestalFan, .oscillation):
            try await v2(entry, "setOscillationStatus", ["horizontalOscillationState": number, "actType": "default"])
        case (.humidifierClassic, .autoStop), (.humidifier200, .autoStop): try await v2(entry, "setAutomaticStop", ["enabled": on])
        case (.humidifierV2, .autoStop): try await v2(entry, "setAutoStopSwitch", ["autoStopSwitch": number])
        default: throw AppError("This device doesn't support that.")
        }
    }

    private func setWhiteBulb(_ entry: Entry, _ device: Device, brightness: Int? = nil, warmth: Int? = nil) async throws {
        let currentWarmth = Int(Double((device.kelvin ?? 2700) - 2700) / 3800 * 100)
        let light: [String: Any] = [
            "action": "on",
            "brightness": brightness ?? Int((device.brightness ?? 1) * 100),
            "colorTempe": warmth ?? currentWarmth
        ]
        try await v1(entry, "bypass", ["jsonCmd": ["light": light]])
    }

    private func setColorBulb(_ entry: Entry, brightness: Int) async throws {
        try await v2(entry, "setLightStatus", [
            "action": "on", "speed": 0, "brightness": brightness, "red": 0, "green": 0, "blue": 0, "colorMode": "white"
        ])
    }

    private func setHSV(_ entry: Entry, hue: Double, saturation: Double, value: Int) async throws {
        try await setLight(entry, [
            "hue": Int(hue * 250 / 9), "saturation": Int(saturation * 10_000), "value": value, "colorMode": "hsv", "force": 1
        ])
    }

    /// This bulb wants every field present, with blanks for the ones that aren't changing.
    private func setLight(_ entry: Entry, _ changes: [String: Any]) async throws {
        let blank: [String: Any] = ["force": 0, "brightness": "", "colorTemp": "", "colorMode": "", "hue": "", "saturation": "", "value": ""]
        try await v2(entry, "setLightStatusV2", blank.merging(changes) { _, new in new })
    }

    private func hold(_ entry: Entry, _ key: String, _ celsius: Double) async throws {
        let value = thermostatUsesFahrenheit[entry.id] ?? true ? (celsius * 9 / 5 + 32).rounded() : (celsius * 2).rounded() / 2
        try await v2(entry, "setHoldStatus", [key: value, "holdStatus": 1])
    }
}

// MARK: - Color conversion

enum ColorMath {
    static func hsv(red: Double, green: Double, blue: Double) -> (hue: Double, saturation: Double, value: Double) {
        let r = red / 255, g = green / 255, b = blue / 255
        let high = max(r, g, b), low = min(r, g, b)
        let delta = high - low
        var hue = 0.0
        if delta > 0 {
            if high == r {
                hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
            } else if high == g {
                hue = 60 * ((b - r) / delta + 2)
            } else {
                hue = 60 * ((r - g) / delta + 4)
            }
        }
        if hue < 0 { hue += 360 }
        return (hue, high == 0 ? 0 : delta / high, high)
    }

    static func rgb(hue: Double, saturation: Double, value: Double) -> (red: Int, green: Int, blue: Int) {
        let c = value * saturation
        let h = (hue.truncatingRemainder(dividingBy: 360)) / 60
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let m = value - c
        let base: (Double, Double, Double)
        switch h {
        case ..<1: base = (c, x, 0)
        case ..<2: base = (x, c, 0)
        case ..<3: base = (0, c, x)
        case ..<4: base = (0, x, c)
        case ..<5: base = (x, 0, c)
        default: base = (c, 0, x)
        }
        return (Int(((base.0 + m) * 255).rounded()), Int(((base.1 + m) * 255).rounded()), Int(((base.2 + m) * 255).rounded()))
    }
}
