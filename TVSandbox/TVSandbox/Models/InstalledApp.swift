import Foundation

struct InstalledApp: Codable, Identifiable, Hashable {
    let manifest: AppManifest
    let installedAt: Date
    let bundleBytes: Int
    let sourceSHA256: String

    var id: String { manifest.id }
    var name: String { manifest.name }
    var version: String { manifest.version }
}

struct CatalogEntry: Codable, Identifiable, Hashable {
    let manifest: AppManifest
    let bundleURL: URL
    let sha256: String
    let bytes: Int
    let icon: String?

    var id: String { manifest.id }
    var name: String { manifest.name }
    var version: String { manifest.version }
}

struct Catalog: Codable {
    let generatedAt: Date?
    let apps: [CatalogEntry]
}

struct BootstrapEntry: Codable, Identifiable, Hashable {
    let manifest: AppManifest
    let bundleURL: URL
    let sha256: String
    let bytes: Int
    let bundleBase64: String

    var id: String { manifest.id }
    var name: String { manifest.name }
    var version: String { manifest.version }
}

struct Bootstrap: Codable {
    let generatedAt: Date?
    let apps: [BootstrapEntry]
}

enum CatalogError: LocalizedError {
    case badResponse(Int)
    case emptyBody
    case decode(String)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code): return "Server answered HTTP \(code)."
        case .emptyBody: return "Server returned an empty catalog."
        case .decode(let detail): return "Catalog could not be read: \(detail)"
        }
    }
}

struct CatalogClient {
    var baseURL: URL
    var session: URLSession = .shared

    func fetchCatalog() async throws -> Catalog {
        let url = baseURL.appendingPathComponent("api/catalog")
        return try await get(url)
    }

    func fetchBootstrap() async throws -> Bootstrap {
        let url = baseURL.appendingPathComponent("api/bootstrap")
        return try await get(url)
    }

    private func get<T: Decodable>(_ url: URL) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw CatalogError.decode("response was not HTTP")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw CatalogError.badResponse(http.statusCode)
        }
        guard !data.isEmpty else { throw CatalogError.emptyBody }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw CatalogError.decode(error.localizedDescription)
        }
    }

    /// Highest version wins when the same app id appears more than once.
    static func newestPerIdentifier(_ entries: [CatalogEntry]) -> [CatalogEntry] {
        var best: [String: CatalogEntry] = [:]
        for entry in entries {
            guard let current = best[entry.id] else {
                best[entry.id] = entry
                continue
            }
            if compareVersions(entry.version, current.version) > 0 {
                best[entry.id] = entry
            }
        }
        return best.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func compareVersions(_ lhs: String, _ rhs: String) -> Int {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }
}
