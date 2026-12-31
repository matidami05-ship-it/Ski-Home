import CryptoKit
import Foundation

/// A motion or smart-detection event recorded by UniFi Protect.
struct ProtectEvent: Identifiable, Hashable, Sendable {
    let id: String
    let cameraID: String
    let type: String
    let smartTypes: [String]
    let start: Date
    let end: Date?
    let thumbnailID: String?

    var title: String {
        if let first = smartTypes.first { return ModeOption.pretty(first) }
        switch type {
        case "ring": return "Doorbell"
        case "motion": return "Motion"
        case "smartAudioDetect": return "Sound"
        default: return ModeOption.pretty(type)
        }
    }

    var icon: String {
        switch smartTypes.first ?? type {
        case "person": return "figure.walk"
        case "vehicle", "licensePlate": return "car.fill"
        case "animal": return "pawprint.fill"
        case "package": return "shippingbox.fill"
        case "face": return "person.crop.circle"
        case "ring": return "bell.fill"
        case "smartAudioDetect", "alrmSmoke", "alrmCmonx", "alrmSiren", "alrmBabyCry", "alrmSpeak", "alrmBark", "alrmBurglar", "alrmCarHorn", "alrmGlassBreak":
            return "waveform"
        default: return "figure.run"
        }
    }

    /// The bit of recording to play: a little before and after the event.
    var clipRange: (Date, Date) {
        let finish = end ?? start.addingTimeInterval(20)
        return (start.addingTimeInterval(-3), min(max(finish, start.addingTimeInterval(8)), start.addingTimeInterval(300)).addingTimeInterval(3))
    }
}

/// Talks to a UniFi console on the home network.
/// The official Integration API (API key) gives cameras, snapshots and live streams.
/// Events and recordings use Protect's own API, which needs a local user.
/// Addresses follow the open-source uiprotect library (MIT) used by Home Assistant.
@MainActor
final class UniFiClient: NSObject {
    static let shared = UniFiClient()

    static func save(host: String, apiKey: String, username: String, password: String) {
        Keychain.set(clean(host), for: "unifi.host")
        Keychain.set(apiKey, for: "unifi.key")
        Keychain.set(username.isEmpty ? nil : username, for: "unifi.user")
        Keychain.set(password.isEmpty ? nil : password, for: "unifi.pass")
        Keychain.set(nil, for: "unifi.cert")
        shared.signedIn = false
    }

    static func forget() {
        for key in ["unifi.host", "unifi.key", "unifi.user", "unifi.pass", "unifi.cert"] { Keychain.set(nil, for: key) }
        shared.signedIn = false
        shared.streams = [:]
    }

    /// "192.168.1.1" or "https://unifi.local/" both become "https://192.168.1.1".
    static func clean(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        if !text.lowercased().hasPrefix("https://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }

    var hasRecordingsLogin: Bool { Keychain.get("unifi.user") != nil && Keychain.get("unifi.pass") != nil }

    private var signedIn = false
    private var csrf: String?
    private var streams: [String: URL] = [:]
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.httpCookieAcceptPolicy = .always
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private var host: String {
        get throws {
            guard let host = Keychain.get("unifi.host") else { throw AppError("Add your UniFi console in Settings.") }
            return host
        }
    }

    // MARK: Requests

    private func data(_ path: String, method: String = "GET", query: [URLQueryItem] = [], body: Data? = nil, apiKey: Bool) async throws -> Data {
        guard var parts = URLComponents(string: try host + path) else { throw AppError("That UniFi address doesn't look right.") }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw AppError("That UniFi address doesn't look right.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if apiKey {
            guard let key = Keychain.get("unifi.key") else { throw AppError("Add your UniFi API key in Settings.") }
            request.setValue(key, forHTTPHeaderField: "X-API-KEY")
        } else if let csrf {
            request.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .serverCertificateUntrusted || error.code == .secureConnectionFailed {
            throw AppError("The UniFi console's security certificate changed. Reconnect UniFi Protect in Settings if you replaced the console.")
        } catch {
            throw AppError("Couldn't reach your UniFi console. Ski Home can only reach it on your home Wi-Fi (or over a VPN).")
        }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        if let token = (result.1 as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-CSRF-Token") { csrf = token }
        switch status {
        case 200..<300: return result.0
        case 401, 403:
            throw apiKey ? AppError("UniFi refused the API key. Make a new one in your console and add it in Settings.") : UnauthorizedError()
        case 404: throw AppError("UniFi Protect isn't answering at that address. Update Protect, or check the address.")
        default: throw AppError("UniFi answered with error \(status).")
        }
    }

    private struct UnauthorizedError: Error {}

    /// Protect's own API: signs in with the local user, and again if the session ran out.
    private func protectData(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        guard hasRecordingsLogin else { throw AppError("Add a local UniFi user in Settings to see events and recordings.") }
        if !signedIn { try await signIn() }
        do {
            return try await data("/proxy/protect/api" + path, query: query, apiKey: false)
        } catch is UnauthorizedError {
            try await signIn()
            do {
                return try await data("/proxy/protect/api" + path, query: query, apiKey: false)
            } catch is UnauthorizedError {
                throw AppError("UniFi refused the local user. It needs access to Protect.")
            }
        }
    }

    private func signIn() async throws {
        guard let user = Keychain.get("unifi.user"), let pass = Keychain.get("unifi.pass") else {
            throw AppError("Add a local UniFi user in Settings to see events and recordings.")
        }
        csrf = nil
        session.configuration.httpCookieStorage?.removeCookies(since: .distantPast)
        do {
            _ = try await data("/api/auth/login", method: "POST", body: HTTP.body(["username": user, "password": pass, "rememberMe": true]), apiKey: false)
        } catch is UnauthorizedError {
            throw AppError("UniFi says the local username or password is wrong. Use a local account, not your UI.com login.")
        }
        signedIn = true
    }

    // MARK: Cameras (API key)

    func cameras() async throws -> [JSON] {
        JSON(data: try await data("/proxy/protect/integration/v1/cameras", apiKey: true)).array
    }

    func snapshot(_ cameraID: String) async throws -> Data {
        try await data("/proxy/protect/integration/v1/cameras/\(cameraID)/snapshot", query: [URLQueryItem(name: "highQuality", value: "false")], apiKey: true)
    }

    /// The live stream address. VLC plays Protect's plain RTSP port more reliably than its SRTP one, so that is tried first.
    func streamURLs(_ cameraID: String) async throws -> [URL] {
        if let saved = streams[cameraID] { return Self.variants(of: saved) }
        let path = "/proxy/protect/integration/v1/cameras/\(cameraID)/rtsps-stream"
        var found = JSON(data: (try? await data(path, apiKey: true)) ?? Data())
        if found["high"].string == nil {
            found = JSON(data: try await data(path, method: "POST", body: HTTP.body(["qualities": ["high"]]), apiKey: true))
        }
        guard let text = found["high"].string ?? found["medium"].string ?? found["low"].string, let url = URL(string: text) else {
            throw AppError("UniFi didn't give a live stream for this camera.")
        }
        streams[cameraID] = url
        return Self.variants(of: url)
    }

    private static func variants(of url: URL) -> [URL] {
        guard var plain = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [url] }
        plain.scheme = "rtsp"
        plain.port = 7447
        plain.query = nil
        return [plain.url, url].compactMap { $0 }
    }

    // MARK: Events and recordings (local user)

    func events(camera cameraID: String, hours: Double = 24) async throws -> [ProtectEvent] {
        let end = Date()
        let start = end.addingTimeInterval(-hours * 3600)
        var query = [
            URLQueryItem(name: "start", value: String(Int64(start.timeIntervalSince1970 * 1000))),
            URLQueryItem(name: "end", value: String(Int64(end.timeIntervalSince1970 * 1000))),
            URLQueryItem(name: "orderDirection", value: "DESC"),
            URLQueryItem(name: "limit", value: "150"),
            URLQueryItem(name: "withoutDescriptions", value: "true")
        ]
        for type in ["motion", "smartDetectZone", "smartDetectLine", "ring", "smartAudioDetect"] {
            query.append(URLQueryItem(name: "types", value: type))
        }
        let list = JSON(data: try await protectData("/events", query: query)).array
        return list.compactMap { item -> ProtectEvent? in
            guard let id = item["id"].string, item["camera"].string == cameraID || item["cameraId"].string == cameraID,
                  let startMS = item["start"].double else { return nil }
            return ProtectEvent(
                id: id,
                cameraID: cameraID,
                type: item["type"].string ?? "motion",
                smartTypes: item["smartDetectTypes"].array.compactMap(\.string),
                start: Date(timeIntervalSince1970: startMS / 1000),
                end: item["end"].double.map { Date(timeIntervalSince1970: $0 / 1000) },
                thumbnailID: item["thumbnail"].string
            )
        }
    }

    func thumbnail(_ event: ProtectEvent) async throws -> Data {
        try await protectData("/events/\(event.thumbnailID ?? event.id)/thumbnail", query: [
            URLQueryItem(name: "w", value: "320"), URLQueryItem(name: "h", value: "180")
        ])
    }

    /// Saves a piece of recording as an MP4 file on the phone, ready to play or share.
    func clip(camera cameraID: String, from start: Date, to end: Date) async throws -> URL {
        let video = try await protectData("/video/export", query: [
            URLQueryItem(name: "camera", value: cameraID),
            URLQueryItem(name: "start", value: String(Int64(start.timeIntervalSince1970 * 1000))),
            URLQueryItem(name: "end", value: String(Int64(end.timeIntervalSince1970 * 1000))),
            URLQueryItem(name: "channel", value: "0")
        ])
        guard video.count > 1000 else { throw AppError("There's no recording for that time.") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("clip-\(cameraID)-\(Int(start.timeIntervalSince1970)).mp4")
        try video.write(to: file, options: .atomic)
        return file
    }
}

// MARK: - The console's own certificate

extension UniFiClient: URLSessionDelegate {
    /// UniFi consoles use a self-made certificate. Ski Home remembers the one it sees the first time
    /// and only talks to a console showing that same certificate afterwards.
    nonisolated func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                                completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let expected = Keychain.get("unifi.host").flatMap({ URL(string: $0)?.host }),
              challenge.protectionSpace.host == expected,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let print = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        if let saved = Keychain.get("unifi.cert") {
            guard saved == print else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
        } else {
            Keychain.set(print, for: "unifi.cert")
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

// MARK: - Cameras as devices

@MainActor
final class UniFiProvider: DeviceProvider {
    let source = Source.unifi
    let pollInterval: TimeInterval? = 60
    var onChange: (() -> Void)?

    func devices() async throws -> [Device] {
        try await UniFiClient.shared.cameras().compactMap { camera in
            guard let id = camera["id"].string else { return nil }
            var device = Device(id: "uf:\(id)", source: .unifi, name: camera["name"].string ?? "Camera", kind: .camera)
            device.online = (camera["state"].string ?? "CONNECTED").uppercased() == "CONNECTED"
            device.model = "UniFi Protect"
            return device
        }
    }

    func send(_ command: Command, to device: Device) async throws {
        throw AppError("Use the UniFi Protect app to change camera settings.")
    }
}
