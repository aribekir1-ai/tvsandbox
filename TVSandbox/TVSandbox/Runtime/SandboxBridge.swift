import Foundation
import JavaScriptCore

@objc protocol SandboxBridgeExport: JSExport {
    func storageGet(_ key: String) -> String
    func storageSet(_ key: String, _ value: String) -> Bool
    func storageRemove(_ key: String) -> Bool
    func storageKeys() -> String
    func hasPermission(_ name: String) -> Bool
    func netFetch(_ url: String, _ callback: JSValue)
    func log(_ message: String)
    func exit()
}

/// The `sandbox` object an app sees in JavaScript. Every capability checks the
/// permission the user granted for this app id before doing anything.
final class SandboxBridge: NSObject, SandboxBridgeExport {
    private let appId: String
    private let dataDirectory: URL
    private let broker: PermissionBroker
    private let onExit: () -> Void
    private let session: URLSession

    private static let maxStorageBytes = 256 * 1024
    private static let maxFetchBytes = 4 * 1024 * 1024

    init(appId: String, dataDirectory: URL, broker: PermissionBroker, onExit: @escaping () -> Void) {
        self.appId = appId
        self.dataDirectory = dataDirectory
        self.broker = broker
        self.onExit = onExit
        self.session = .shared
    }

    private var storageURL: URL {
        dataDirectory.appendingPathComponent("storage.json")
    }

    private func readStorage() -> [String: String] {
        guard let data = try? Data(contentsOf: storageURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    @discardableResult
    private func writeStorage(_ storage: [String: String]) -> Bool {
        guard let data = try? JSONEncoder().encode(storage), data.count <= Self.maxStorageBytes else {
            return false
        }
        try? FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        return (try? data.write(to: storageURL, options: .atomic)) != nil
    }

    private func granted(_ permission: SandboxPermission) -> Bool {
        // JavaScriptCore calls arrive on the main thread; assert that rather than
        // hopping, so the bridge stays synchronous for the JS caller.
        MainActor.assumeIsolated { broker.isGranted(permission, for: appId) }
    }

    func storageGet(_ key: String) -> String {
        guard granted(.storage), key.count <= 128 else { return "" }
        return readStorage()[key] ?? ""
    }

    func storageSet(_ key: String, _ value: String) -> Bool {
        guard granted(.storage), key.count <= 128 else { return false }
        var storage = readStorage()
        storage[key] = value
        return writeStorage(storage)
    }

    func storageRemove(_ key: String) -> Bool {
        guard granted(.storage), key.count <= 128 else { return false }
        var storage = readStorage()
        storage.removeValue(forKey: key)
        return writeStorage(storage)
    }

    func storageKeys() -> String {
        guard granted(.storage) else { return "" }
        return readStorage().keys.sorted().joined(separator: ",")
    }

    func hasPermission(_ name: String) -> Bool {
        guard let permission = SandboxPermission(rawValue: name) else { return false }
        return granted(permission)
    }

    func netFetch(_ url: String, _ callback: JSValue) {
        guard granted(.network), let target = URL(string: url),
              let scheme = target.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            callback.call(withArguments: [nullValue(callback.context), "network permission not granted or url rejected"])
            return
        }

        var request = URLRequest(url: target)
        request.timeoutInterval = 20

        session.dataTask(with: request) { data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let body = data.flatMap { String(data: $0, encoding: .utf8) }
            Task { @MainActor in
                if let error {
                    callback.call(withArguments: [self.nullValue(callback.context), error.localizedDescription])
                } else if !(200..<300).contains(status) {
                    callback.call(withArguments: [self.nullValue(callback.context), "HTTP \(status)"])
                } else if let body, body.utf8.count <= Self.maxFetchBytes {
                    callback.call(withArguments: [body, self.nullValue(callback.context)])
                } else {
                    callback.call(withArguments: [self.nullValue(callback.context), "response too large or not text"])
                }
            }
        }.resume()
    }

    private func nullValue(_ context: JSContext?) -> JSValue {
        guard let context else { return JSValue() }
        let value: JSValue = JSValue(nullIn: context)
        return value
    }

    func log(_ message: String) {
        print("[sandbox:\(appId)] \(message)")
    }

    func exit() {
        onExit()
    }
}
