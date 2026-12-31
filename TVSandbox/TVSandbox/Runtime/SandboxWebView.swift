import SwiftUI
import WebKit

/// Hosts one installed app inside a WKWebView whose only content source is the
/// app's own container directory.
struct SandboxWebView: UIViewRepresentable {
    let app: InstalledApp
    let container: URL
    let dataDirectory: URL
    let broker: PermissionBroker
    let onExit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let handler = SandboxSchemeHandler(container: container, entry: app.manifest.entry)
        configuration.setURLSchemeHandler(handler, forURLScheme: SandboxSchemeHandler.scheme)

        let router = BridgeRouter(
            appId: app.id,
            dataDirectory: dataDirectory,
            broker: broker,
            onExit: onExit
        )
        context.coordinator.router = router
        context.coordinator.handler = handler

        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "sandbox")
        controller.addUserScript(
            WKUserScript(
                source: Self.bridgeShim,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
        )
        configuration.userContentController = controller

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.allowsBackForwardNavigationGestures = false
        router.attach(webView: webView)

        var components = URLComponents()
        components.scheme = SandboxSchemeHandler.scheme
        components.host = app.id
        components.path = "/" + app.manifest.entry
        if let url = components.url {
            webView.load(URLRequest(url: url))
        }

        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "sandbox")
        webView.stopLoading()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var router: BridgeRouter?
        var handler: SandboxSchemeHandler?

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard let router else { return }
            let body = message.body
            Task { @MainActor in
                guard let payload = await router.handle(body) else { return }
                let escaped = payload
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "'", with: "\\'")
                    .replacingOccurrences(of: "\n", with: "\\n")
                let script = "window.__sandboxResolve && window.__sandboxResolve('\(escaped)');"
                router.webViewForScript?.evaluateJavaScript(script, completionHandler: nil)
            }
        }
    }

    static let bridgeShim = """
    (function () {
      var pending = {};
      var nextId = 1;
      window.__sandboxResolve = function (payload) {
        var message;
        try { message = JSON.parse(payload); } catch (e) { return; }
        var entry = pending[message.id];
        if (!entry) { return; }
        delete pending[message.id];
        if (message.ok) { entry.resolve(message.result); }
        else { entry.reject(new Error(message.error || "sandbox error")); }
      };
      function call(method, params) {
        return new Promise(function (resolve, reject) {
          var id = nextId++;
          pending[id] = { resolve: resolve, reject: reject };
          try {
            window.webkit.messageHandlers.sandbox.postMessage({ id: id, method: method, params: params || {} });
          } catch (e) {
            delete pending[id];
            reject(e);
          }
        });
      }
      window.sandbox = {
        apiVersion: \(SandboxRuntime.apiVersion),
        storage: {
          get: function (key) { return call("storage.get", { key: key }); },
          set: function (key, value) { return call("storage.set", { key: key, value: String(value) }); },
          remove: function (key) { return call("storage.remove", { key: key }); },
          keys: function () { return call("storage.keys", {}); }
        },
        net: { fetch: function (url) { return call("net.fetch", { url: url }); } },
        media: { play: function (url) { return call("media.play", { url: url }); } },
        notify: function (text) { return call("notify", { text: String(text) }); },
        log: function (text) { return call("log", { text: String(text) }); },
        exit: function () { return call("exit", {}); }
      };
    })();
    """
}
