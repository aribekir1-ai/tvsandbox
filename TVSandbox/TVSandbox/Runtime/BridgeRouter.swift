import Foundation
import WebKit

struct BridgeRequest: Codable {
    let id: Int
    let method: String
    let params: [String: String]?
}

struct BridgeResponse: Codable {
    let id: Int
    let ok: Bool
    let result: String?
    let error: String?
}

/// Routes calls from a sandboxed app to host capabilities, enforcing the
/// permissions the user granted for that app id.
@MainActor
final class BridgeRouter {
    private let appId: String
    private let dataDirectory: URL
    private let broker: PermissionBroker
    private let session: URLSession
    private weak var webView: WKWebView?
    private let onExit: () -> Void

    private static let maxStorageBytes = 256 * 1024
    private static let maxFetchBytes = 4 * 1024 * 1024

    init(
        appId: String,
        dataDirectory: URL,
        broker: PermissionBroker,
        session: URLSession = .shared,
        onExit: @escaping () -> Void
    ) {
        self.appId = appId
        self.dataDirectory = dataDirectory
        self.broker = broker
        self.session = session
        self.onExit = onExit
    }

    func attach(webView: WKWebView) {
        self.webView = webView
    }

    var webViewForScript: WKWebView? { webView }

    func handle(_ body: Any) async -> String? {
        guard let dictionary = body as? [String: Any],
              let id = dictionary["id"] as? Int,
              let method = dictionary["method"] as? String else {
            return nil
        }
        let params = dictionary["params"] as? [String: String] ?? [:]

        do {
            let result = try await dispatch(method: method, params: params)
            return encode(BridgeResponse(id: id, ok: true, result: result, error: nil))
        } catch {
            return encode(BridgeResponse(id: id, ok: false, result: nil, error: error.localizedDescription))
        }
    }

    private func encode(_ response: BridgeResponse) -> String? {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(response) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func require(_ permission: SandboxPermission) throws {
        guard broker.isGranted(permission, for: appId) else {
            throw BridgeError.permissionDenied(permission.rawValue)
        }
    }

    private func dispatch(method: String, params: [String: String]) async throws -> String {
        switch method {
        case "storage.get":
            let key = try requireKey(params)
            return try readStorage()[key] ?? ""

        case "storage.set":
            try require(.storage)
            let key = try requireKey(params)
            guard let value = params["value"] else { throw BridgeError.badParams("value") }
            var storage = try readStorage()
            storage[key] = value
            try writeStorage(storage)
            return "ok"

        case "storage.remove":
            try require(.storage)
            let key = try requireKey(params)
            var storage = try readStorage()
            storage.removeValue(forKey: key)
            try writeStorage(storage)
            return "ok"

        case "storage.keys":
            return try readStorage().keys.sorted().joined(separator: ",")

        case "net.fetch":
            try require(.network)
            guard let raw = params["url"], let url = URL(string: raw) else {
                throw BridgeError.badParams("url")
            }
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                throw BridgeError.unsupported("only http and https can be fetched")
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw BridgeError.unsupported("server answered HTTP \(http.statusCode)")
            }
            guard data.count <= Self.maxFetchBytes else {
                throw BridgeError.unsupported("response over \(Self.maxFetchBytes) bytes")
            }
            return String(data: data, encoding: .utf8) ?? ""

        case "media.play":
            try require(.media)
            guard let raw = params["url"], let url = URL(string: raw) else {
                throw BridgeError.badParams("url")
            }
            guard let scheme = url.scheme?.lowercased(),
                  ["http", "https", "sandbox"].contains(scheme) else {
                throw BridgeError.unsupported("unsupported media scheme")
            }
            return "queued:\(url.absoluteString)"

        case "notify":
            try require(.notify)
            return "ok"

        case "log":
            return "ok"

        case "exit":
            onExit()
            return "ok"

        default:
            throw BridgeError.unknownMethod(method)
        }
    }

    private func requireKey(_ params: [String: String]) throws -> String {
        guard let key = params["key"], !key.isEmpty, key.count <= 128 else {
            throw BridgeError.badParams("key")
        }
        return key
    }

    private var storageURL: URL {
        dataDirectory.appendingPathComponent("storage.json")
    }

    private func readStorage() throws -> [String: String] {
        guard let data = try? Data(contentsOf: storageURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private func writeStorage(_ storage: [String: String]) throws {
        let data = try JSONEncoder().encode(storage)
        guard data.count <= Self.maxStorageBytes else {
            throw BridgeError.unsupported("storage over \(Self.maxStorageBytes) bytes")
        }
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try data.write(to: storageURL, options: .atomic)
    }
}

enum BridgeError: LocalizedError, Equatable {
    case permissionDenied(String)
    case badParams(String)
    case unknownMethod(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied(let name): return "Permission \"\(name)\" was not granted."
        case .badParams(let name): return "Missing or invalid parameter \"\(name)\"."
        case .unknownMethod(let name): return "Unknown bridge method \"\(name)\"."
        case .unsupported(let detail): return detail
        }
    }
}
