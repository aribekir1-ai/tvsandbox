import Foundation
import JavaScriptCore

/// A node of the declarative view tree an app returns from `render()`.
struct ViewNode: Decodable {
    let type: String
    let text: String?
    let id: String?
    let children: [ViewNode]?
    let spacing: Double?
    let size: Double?
    let color: String?
    let weight: String?
    let width: Double?
    let height: Double?
    let value: Double?
    let columns: Int?
}

enum JSRuntimeError: LocalizedError {
    case missingEntry(String)
    case unreadable(String)
    case noRender
    case badTree(String)
    case script(String)

    var errorDescription: String? {
        switch self {
        case .missingEntry(let path): return "Entry \(path) is missing from the bundle."
        case .unreadable(let detail): return "Entry could not be read: \(detail)"
        case .noRender: return "The bundle does not define render()."
        case .badTree(let detail): return "render() did not return a valid view tree: \(detail)"
        case .script(let detail): return "Script error: \(detail)"
        }
    }
}

/// Runs an app bundle in JavaScriptCore and turns its `render()` output into a
/// native SwiftUI tree. tvOS has no WebKit, so this is the runtime the sandbox uses.
@MainActor
final class JSRuntime: ObservableObject {
    @Published private(set) var tree: ViewNode?
    @Published private(set) var errorText: String?

    private let app: InstalledApp
    private let container: URL
    private let dataDirectory: URL
    private let broker: PermissionBroker
    private let onExit: () -> Void

    private var context: JSContext?
    private var bridge: SandboxBridge?

    init(
        app: InstalledApp,
        container: URL,
        dataDirectory: URL,
        broker: PermissionBroker,
        onExit: @escaping () -> Void
    ) {
        self.app = app
        self.container = container
        self.dataDirectory = dataDirectory
        self.broker = broker
        self.onExit = onExit
    }

    func start() {
        guard context == nil else { return }

        let entryURL = container.appendingPathComponent(app.manifest.entry)
        guard FileManager.default.fileExists(atPath: entryURL.path) else {
            errorText = JSRuntimeError.missingEntry(app.manifest.entry).localizedDescription
            return
        }

        let source: String
        do {
            source = try String(contentsOf: entryURL, encoding: .utf8)
        } catch {
            errorText = JSRuntimeError.unreadable(error.localizedDescription).localizedDescription
            return
        }

        guard let ctx = JSContext() else {
            errorText = JSRuntimeError.script("could not create a JS context").localizedDescription
            return
        }

        ctx.exceptionHandler = { [weak self] _, exception in
            let detail = exception?.toString() ?? "unknown"
            Task { @MainActor in self?.errorText = JSRuntimeError.script(detail).localizedDescription }
        }

        let bridge = SandboxBridge(
            appId: app.id,
            dataDirectory: dataDirectory,
            broker: broker,
            onExit: onExit
        )
        ctx.setObject(bridge, forKeyedSubscript: "sandbox" as NSString)
        ctx.setObject(app.id as NSString, forKeyedSubscript: "__appId" as NSString)
        ctx.setObject(app.version as NSString, forKeyedSubscript: "__appVersion" as NSString)

        ctx.evaluateScript(source)
        context = ctx
        self.bridge = bridge
        render()
    }

    func render() {
        guard let ctx = context else { return }
        guard let fn = ctx.objectForKeyedSubscript("render"), !fn.isUndefined, !fn.isNull else {
            errorText = JSRuntimeError.noRender.localizedDescription
            return
        }
        guard let value = fn.call(withArguments: []), let json = value.toString() else {
            errorText = JSRuntimeError.badTree("render() returned nothing").localizedDescription
            return
        }
        guard let data = json.data(using: .utf8) else {
            errorText = JSRuntimeError.badTree("render() output was not text").localizedDescription
            return
        }
        do {
            tree = try JSONDecoder().decode(ViewNode.self, from: data)
            errorText = nil
        } catch {
            errorText = JSRuntimeError.badTree(error.localizedDescription).localizedDescription
        }
    }

    func dispatch(_ id: String) {
        guard let ctx = context,
              let fn = ctx.objectForKeyedSubscript("handle"),
              !fn.isUndefined, !fn.isNull else { return }
        fn.call(withArguments: [id])
        render()
    }

    func stop() {
        context = nil
        bridge = nil
    }
}
