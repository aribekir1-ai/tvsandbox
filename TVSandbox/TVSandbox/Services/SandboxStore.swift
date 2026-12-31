import Foundation

@MainActor
final class SandboxStore: ObservableObject {
    @Published private(set) var installed: [InstalledApp] = []
    @Published private(set) var lastError: String?
    @Published var serverURLString: String {
        didSet { UserDefaults.standard.set(serverURLString, forKey: Self.serverKey) }
    }

    private static let serverKey = "sandbox.server.url"
    private static let registryName = "installed.json"

    /// The TV cannot reach `localhost`; the server lives on the LAN.
    static let defaultServerURL = "http://10.0.0.222:5098"
    static let candidateServerURLs = [
        defaultServerURL,
        "http://10.0.0.222:5099",
        "http://localhost:5099"
    ]

    private let manager = FileManager.default

    init() {
        serverURLString = UserDefaults.standard.string(forKey: Self.serverKey) ?? Self.defaultServerURL
        load()
        installBundledSeeds()
    }

    var rootDirectory: URL {
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        return base.appendingPathComponent("Sandbox", isDirectory: true)
    }

    var appsDirectory: URL { rootDirectory.appendingPathComponent("apps", isDirectory: true) }
    private var registryURL: URL { rootDirectory.appendingPathComponent(Self.registryName) }

    func container(for id: String) -> URL {
        appsDirectory.appendingPathComponent(id, isDirectory: true)
    }

    func dataDirectory(for id: String) -> URL {
        rootDirectory.appendingPathComponent("data/\(id)", isDirectory: true)
    }

    func isInstalled(_ id: String) -> Bool {
        installed.contains { $0.id == id }
    }

    func installedVersion(_ id: String) -> String? {
        installed.first { $0.id == id }?.version
    }

    func load() {
        guard let data = try? Data(contentsOf: registryURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        installed = (try? decoder.decode([InstalledApp].self, from: data)) ?? []
    }

    private func persist() {
        do {
            try manager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(installed).write(to: registryURL, options: .atomic)
        } catch {
            lastError = "Could not save the app registry: \(error.localizedDescription)"
        }
    }

    func install(entry: CatalogEntry, session: URLSession = .shared) async {
        guard installed.count < SandboxRuntime.maxInstalledApps || isInstalled(entry.id) else {
            lastError = InstallError.quotaExceeded(installed.count).localizedDescription
            return
        }

        do {
            var request = URLRequest(url: entry.bundleURL)
            request.timeoutInterval = 30
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw CatalogError.badResponse(http.statusCode)
            }

            let bundle = try BundleInstaller.validate(data, expectedSHA256: entry.sha256)
            guard bundle.manifest.id == entry.id else {
                throw InstallError.malformed("bundle id \(bundle.manifest.id) does not match catalog id \(entry.id)")
            }

            let destination = container(for: entry.id)
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try BundleInstaller.write(bundle, to: destination)

            installed.removeAll { $0.id == entry.id }
            installed.append(
                InstalledApp(
                    manifest: bundle.manifest,
                    installedAt: Date(),
                    bundleBytes: data.count,
                    sourceSHA256: BundleInstaller.sha256Hex(data)
                )
            )
            installed.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            persist()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Installs from a bootstrap entry whose bundle arrived inline, so a launch
    /// needs one request instead of one per app.
    @discardableResult
    func installInline(_ entry: BootstrapEntry) -> Bool {
        guard installed.count < SandboxRuntime.maxInstalledApps || isInstalled(entry.id) else {
            lastError = InstallError.quotaExceeded(installed.count).localizedDescription
            return false
        }
        guard let data = Data(base64Encoded: entry.bundleBase64) else {
            lastError = InstallError.malformed("bundle for \(entry.id) was not valid base64").localizedDescription
            return false
        }

        do {
            let bundle = try BundleInstaller.validate(data, expectedSHA256: entry.sha256)
            guard bundle.manifest.id == entry.id else {
                throw InstallError.malformed("bundle id \(bundle.manifest.id) does not match catalog id \(entry.id)")
            }

            let destination = container(for: entry.id)
            if manager.fileExists(atPath: destination.path) {
                try manager.removeItem(at: destination)
            }
            try BundleInstaller.write(bundle, to: destination)

            installed.removeAll { $0.id == entry.id }
            installed.append(
                InstalledApp(
                    manifest: bundle.manifest,
                    installedAt: Date(),
                    bundleBytes: data.count,
                    sourceSHA256: BundleInstaller.sha256Hex(data)
                )
            )
            installed.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            persist()
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// Installs the bundles shipped inside the app, so `Ready to run` is never empty
    /// even when no server is reachable. Returns how many were installed.
    @discardableResult
    func installBundledSeeds() -> Int {
        var count = 0
        for url in bundledSeedURLs() {
            guard let data = try? Data(contentsOf: url),
                  let bundle = try? BundleInstaller.validate(data, expectedSHA256: BundleInstaller.sha256Hex(data))
            else { continue }
            if installedVersion(bundle.manifest.id) == bundle.manifest.version { continue }
            let destination = container(for: bundle.manifest.id)
            if manager.fileExists(atPath: destination.path) {
                try? manager.removeItem(at: destination)
            }
            guard (try? BundleInstaller.write(bundle, to: destination)) != nil else { continue }
            installed.removeAll { $0.id == bundle.manifest.id }
            installed.append(
                InstalledApp(
                    manifest: bundle.manifest,
                    installedAt: Date(),
                    bundleBytes: data.count,
                    sourceSHA256: BundleInstaller.sha256Hex(data)
                )
            )
            count += 1
        }
        if count > 0 {
            installed.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            persist()
        }
        return count
    }

    private func bundledSeedURLs() -> [URL] {
        let flat = Bundle.main.urls(forResourcesWithExtension: "sbx", subdirectory: nil) ?? []
        let nested = Bundle.main.urls(forResourcesWithExtension: "sbx", subdirectory: "Seeds") ?? []
        return flat + nested
    }

    /// Installs every app the device does not already have at the catalog version.
    /// Returns how many were installed.
    @discardableResult
    func bootstrap(from entries: [BootstrapEntry]) -> Int {
        var count = 0
        for entry in entries {
            if installedVersion(entry.id) == entry.version { continue }
            if installInline(entry) { count += 1 }
        }
        return count
    }

    func uninstall(_ id: String) {        installed.removeAll { $0.id == id }
        try? manager.removeItem(at: container(for: id))
        try? manager.removeItem(at: dataDirectory(for: id))
        persist()
    }

    func totalBytes() -> Int {
        installed.reduce(0) { $0 + $1.bundleBytes }
    }
}
