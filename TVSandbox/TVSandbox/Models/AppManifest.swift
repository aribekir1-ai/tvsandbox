import Foundation

/// Runtime API version implemented by this build of the sandbox.
enum SandboxRuntime {
    static let apiVersion = 1
    static let maxBundleBytes = 32 * 1024 * 1024
    static let maxFilesPerBundle = 512
    static let maxFileBytes = 8 * 1024 * 1024
    static let maxInstalledApps = 24
}

enum SandboxPermission: String, Codable, CaseIterable, Hashable {
    case network
    case storage
    case media
    case notify

    var title: String {
        switch self {
        case .network: return "Network"
        case .storage: return "Storage"
        case .media: return "Media playback"
        case .notify: return "Notifications"
        }
    }
}

struct AppManifest: Codable, Hashable {
    let id: String
    let name: String
    let version: String
    let entry: String
    let permissions: [SandboxPermission]
    let minRuntime: Int
    let summary: String?
}

enum ManifestError: LocalizedError, Equatable {
    case badIdentifier(String)
    case badName
    case badVersion(String)
    case badEntry(String)
    case duplicatePermission(String)
    case runtimeTooNew(Int)

    var errorDescription: String? {
        switch self {
        case .badIdentifier(let value):
            return "App id \"\(value)\" must be 3-48 characters of a-z, 0-9 and hyphen, starting with a letter or digit."
        case .badName:
            return "App name must be 1-64 characters."
        case .badVersion(let value):
            return "Version \"\(value)\" must look like 1.2.3."
        case .badEntry(let value):
            return "Entry \"\(value)\" must be a relative .html path inside the bundle."
        case .duplicatePermission(let value):
            return "Permission \"\(value)\" is listed twice."
        case .runtimeTooNew(let value):
            return "App needs runtime \(value) but this sandbox provides \(SandboxRuntime.apiVersion)."
        }
    }
}

enum ManifestValidator {
    static func validate(_ manifest: AppManifest) -> [ManifestError] {
        var errors: [ManifestError] = []

        if !isValidIdentifier(manifest.id) {
            errors.append(.badIdentifier(manifest.id))
        }

        let trimmedName = manifest.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty || trimmedName.count > 64 {
            errors.append(.badName)
        }

        if !isValidVersion(manifest.version) {
            errors.append(.badVersion(manifest.version))
        }

        if !isSafeRelativePath(manifest.entry) || !manifest.entry.lowercased().hasSuffix(".html") {
            errors.append(.badEntry(manifest.entry))
        }

        var seen = Set<String>()
        for permission in manifest.permissions {
            if !seen.insert(permission.rawValue).inserted {
                errors.append(.duplicatePermission(permission.rawValue))
            }
        }

        if manifest.minRuntime < 1 || manifest.minRuntime > SandboxRuntime.apiVersion {
            errors.append(.runtimeTooNew(manifest.minRuntime))
        }

        return errors
    }

    static func isValidIdentifier(_ value: String) -> Bool {
        guard value.count >= 3, value.count <= 48 else { return false }
        guard let first = value.first, first.isLetter || first.isNumber else { return false }
        return value.allSatisfy { character in
            character.isLowercase || character.isNumber || character == "-"
        }
    }

    static func isValidVersion(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { $0.isNumber }
        }
    }

    /// A bundle path is safe when it is relative, uses forward slashes only and
    /// cannot climb out of the app's container directory.
    static func isSafeRelativePath(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 200 else { return false }
        guard !value.hasPrefix("/"), !value.hasPrefix("~") else { return false }
        guard !value.contains("\\"), !value.contains("\0") else { return false }
        guard !value.contains(":") else { return false }
        let segments = value.split(separator: "/", omittingEmptySubsequences: false)
        guard !segments.isEmpty else { return false }
        for segment in segments {
            if segment.isEmpty { return false }
            if segment == "." || segment == ".." { return false }
        }
        return true
    }
}
