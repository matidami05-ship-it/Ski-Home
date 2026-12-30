import Foundation
import Security

// MARK: - Errors

struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// The server said the sign-in or token isn't valid (web status 401 or 403).
struct SignInRefused: LocalizedError {
    var errorDescription: String? { "Sign-in was refused. Check the key or password in Settings." }
}

/// A short network problem that's worth trying again.
struct TemporaryNetworkError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Forgiving JSON

struct JSON: @unchecked Sendable {
    let raw: Any?

    init(_ raw: Any?) { self.raw = raw is NSNull ? nil : raw }

    init(data: Data) {
        self.init(try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    }

    subscript(key: String) -> JSON { JSON((raw as? [String: Any])?[key]) }

    subscript(index: Int) -> JSON {
        guard let list = raw as? [Any], list.indices.contains(index) else { return JSON(nil) }
        return JSON(list[index])
    }

    var exists: Bool { raw != nil }
    var array: [JSON] { (raw as? [Any])?.map { JSON($0) } ?? [] }

    var string: String? {
        if let text = raw as? String { return text }
        if let number = raw as? NSNumber { return number.stringValue }
        return nil
    }

    var double: Double? {
        if let number = raw as? NSNumber { return number.doubleValue }
        if let text = raw as? String { return Double(text) }
        return nil
    }

    var int: Int? {
        guard let value = double, value.isFinite, abs(value) < 1e15 else { return nil }
        return Int(value)
    }

    var bool: Bool? {
        if let number = raw as? NSNumber { return number.boolValue }
        switch (raw as? String)?.lowercased() {
        case "on", "true", "1", "online": return true
        case "off", "false", "0", "offline": return false
        default: return nil
        }
    }
}

// MARK: - Network

enum HTTP {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    static func body(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    static func send(_ method: String, _ address: String, headers: [String: String] = [:], body: Data? = nil) async throws -> JSON {
        JSON(data: try await data(method, address, headers: headers, body: body))
    }

    static func data(_ method: String, _ address: String, headers: [String: String] = [:], body: Data? = nil) async throws -> Data {
        guard let url = URL(string: address) else { throw AppError("That web address doesn't look right.") }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            // A cancelled request isn't a connection problem, so don't report it as one.
            if error.code == .cancelled { throw CancellationError() }
            if error.code == .notConnectedToInternet { throw AppError("Your iPhone isn't connected to the internet.") }
            if error.code == .timedOut { throw TemporaryNetworkError(message: "\(url.host ?? "The service") took too long to answer.") }
            throw TemporaryNetworkError(message: "Couldn't reach \(url.host ?? "the service").")
        }
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return result.0
        case 401, 403: throw SignInRefused()
        case 429, 500..<600: throw TemporaryNetworkError(message: status == 429 ? "Too many requests. The service will accept more in a minute." : "\(url.host ?? "The service") is having trouble (error \(status)).")
        default: throw AppError("\(url.host ?? "The service") answered with error \(status).")
        }
    }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "com.skistudio.home"

    static func set(_ value: String?, for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Saved settings

enum Saved {
    static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func store<T: Encodable>(_ value: T, _ key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
