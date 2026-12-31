import Foundation

/// Per-app permission grants. Nothing is granted until the user answers the prompt,
/// and a grant is stored per app id so an update keeps the user's decision.
@MainActor
final class PermissionBroker: ObservableObject {
    @Published private(set) var grants: [String: Set<SandboxPermission>] = [:]

    private let defaultsKey = "sandbox.grants"
    private let defaults = UserDefaults.standard

    init() {
        load()
    }

    func load() {
        guard let raw = defaults.dictionary(forKey: defaultsKey) as? [String: [String]] else { return }
        grants = raw.mapValues { values in
            Set(values.compactMap { SandboxPermission(rawValue: $0) })
        }
    }

    private func persist() {
        let raw = grants.mapValues { $0.map(\.rawValue).sorted() }
        defaults.set(raw, forKey: defaultsKey)
    }

    func isGranted(_ permission: SandboxPermission, for id: String) -> Bool {
        grants[id]?.contains(permission) ?? false
    }

    func grant(_ permission: SandboxPermission, for id: String) {
        grants[id, default: []].insert(permission)
        persist()
    }

    func revoke(_ permission: SandboxPermission, for id: String) {
        grants[id]?.remove(permission)
        persist()
    }

    func revokeAll(for id: String) {
        grants[id] = []
        persist()
    }

    func pending(for manifest: AppManifest) -> [SandboxPermission] {
        manifest.permissions.filter { !isGranted($0, for: manifest.id) }
    }
}
