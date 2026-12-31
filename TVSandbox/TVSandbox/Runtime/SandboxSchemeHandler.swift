import Foundation
import WebKit

/// Serves an installed app bundle from its container directory over the
/// `sandbox://` scheme. Every request is resolved inside the container and
/// rejected if it escapes it.
final class SandboxSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "sandbox"

    private let container: URL
    private let entry: String

    init(container: URL, entry: String) {
        self.container = container.standardizedFileURL
        self.entry = entry
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(SandboxSchemeError.badRequest)
            return
        }

        let relative = Self.relativePath(from: url)
        let requested = relative.isEmpty ? entry : relative

        guard ManifestValidator.isSafeRelativePath(requested) else {
            urlSchemeTask.didFailWithError(SandboxSchemeError.unsafePath(requested))
            return
        }

        let resolved = container.appendingPathComponent(requested).standardizedFileURL
        guard resolved.path.hasPrefix(container.path + "/") else {
            urlSchemeTask.didFailWithError(SandboxSchemeError.unsafePath(requested))
            return
        }

        guard let data = try? Data(contentsOf: resolved) else {
            urlSchemeTask.didFailWithError(SandboxSchemeError.notFound(requested))
            return
        }

        let response = URLResponse(
            url: url,
            mimeType: Self.mimeType(for: requested),
            expectedContentLength: data.count,
            textEncodingName: "utf-8"
        )
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // Responses are delivered synchronously from disk, so there is nothing to cancel.
    }

    static func relativePath(from url: URL) -> String {
        var path = url.path
        while path.hasPrefix("/") { path.removeFirst() }
        return path
    }

    static func mimeType(for path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "html", "htm": return "text/html"
        case "js", "mjs": return "text/javascript"
        case "css": return "text/css"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "woff2": return "font/woff2"
        case "txt": return "text/plain"
        default: return "application/octet-stream"
        }
    }
}

enum SandboxSchemeError: LocalizedError {
    case badRequest
    case unsafePath(String)
    case notFound(String)

    var errorDescription: String? {
        switch self {
        case .badRequest: return "Malformed sandbox request."
        case .unsafePath(let path): return "Refused unsafe path \(path)."
        case .notFound(let path): return "Not found in bundle: \(path)."
        }
    }
}
