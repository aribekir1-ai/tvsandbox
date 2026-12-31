import CryptoKit
import Foundation

struct BundleFile: Codable {
    let path: String
    let encoding: String
    let data: String
}

struct AppBundle: Codable {
    let manifest: AppManifest
    let files: [BundleFile]
}

enum InstallError: LocalizedError, Equatable {
    case tooLarge(Int)
    case checksumMismatch(expected: String, actual: String)
    case malformed(String)
    case invalidManifest([String])
    case unsafePath(String)
    case tooManyFiles(Int)
    case fileTooLarge(String)
    case missingEntry(String)
    case quotaExceeded(Int)

    var errorDescription: String? {
        switch self {
        case .tooLarge(let bytes):
            return "Bundle is \(bytes) bytes, over the \(SandboxRuntime.maxBundleBytes) byte limit."
        case .checksumMismatch(let expected, let actual):
            return "Checksum mismatch: expected \(expected.prefix(12))…, got \(actual.prefix(12))…."
        case .malformed(let detail):
            return "Bundle is not readable: \(detail)"
        case .invalidManifest(let details):
            return "Manifest rejected: " + details.joined(separator: " ")
        case .unsafePath(let path):
            return "Bundle contains an unsafe path: \(path)"
        case .tooManyFiles(let count):
            return "Bundle has \(count) files, over the \(SandboxRuntime.maxFilesPerBundle) limit."
        case .fileTooLarge(let path):
            return "File \(path) is over the \(SandboxRuntime.maxFileBytes) byte limit."
        case .missingEntry(let path):
            return "Entry point \(path) is missing from the bundle."
        case .quotaExceeded(let count):
            return "Already \(count) apps installed, the limit is \(SandboxRuntime.maxInstalledApps)."
        }
    }
}

enum BundleInstaller {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Validates a bundle completely before anything is written to disk.
    static func validate(_ data: Data, expectedSHA256: String?) throws -> AppBundle {
        guard data.count <= SandboxRuntime.maxBundleBytes else {
            throw InstallError.tooLarge(data.count)
        }

        if let expected = expectedSHA256?.lowercased(), !expected.isEmpty {
            let actual = sha256Hex(data)
            guard actual == expected else {
                throw InstallError.checksumMismatch(expected: expected, actual: actual)
            }
        }

        let bundle: AppBundle
        do {
            bundle = try JSONDecoder().decode(AppBundle.self, from: data)
        } catch {
            throw InstallError.malformed(error.localizedDescription)
        }

        let manifestErrors = ManifestValidator.validate(bundle.manifest)
        guard manifestErrors.isEmpty else {
            throw InstallError.invalidManifest(manifestErrors.compactMap { $0.errorDescription })
        }

        guard bundle.files.count <= SandboxRuntime.maxFilesPerBundle else {
            throw InstallError.tooManyFiles(bundle.files.count)
        }

        var paths = Set<String>()
        for file in bundle.files {
            guard ManifestValidator.isSafeRelativePath(file.path) else {
                throw InstallError.unsafePath(file.path)
            }
            guard paths.insert(file.path).inserted else {
                throw InstallError.unsafePath(file.path)
            }
            guard file.encoding == "utf8" || file.encoding == "base64" else {
                throw InstallError.malformed("unknown encoding \(file.encoding) for \(file.path)")
            }
            if let decoded = Data(base64Encoded: file.data), decoded.count > SandboxRuntime.maxFileBytes {
                throw InstallError.fileTooLarge(file.path)
            }
        }

        guard paths.contains(bundle.manifest.entry) else {
            throw InstallError.missingEntry(bundle.manifest.entry)
        }

        return bundle
    }

    static func write(_ bundle: AppBundle, to directory: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)

        for file in bundle.files {
            let destination = directory.appendingPathComponent(file.path)
            let parent = destination.deletingLastPathComponent()
            try manager.createDirectory(at: parent, withIntermediateDirectories: true)

            let payload: Data
            if file.encoding == "base64" {
                guard let decoded = Data(base64Encoded: file.data) else {
                    throw InstallError.malformed("bad base64 in \(file.path)")
                }
                payload = decoded
            } else {
                payload = Data(file.data.utf8)
            }
            try payload.write(to: destination, options: .atomic)
        }
    }
}
