import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: SandboxStore
    @EnvironmentObject private var broker: PermissionBroker

    @State private var catalog: [CatalogEntry] = []
    @State private var running: InstalledApp?
    @State private var showSettings = false
    @State private var showNativeApps = false
    @State private var loading = false
    @State private var status: String?

    private let columns = [GridItem(.adaptive(minimum: 260, maximum: 340), spacing: 32)]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let app = running {
                AppRuntimeView(
                    app: app,
                    container: store.container(for: app.id),
                    dataDirectory: store.dataDirectory(for: app.id),
                    broker: broker,
                    onExit: { running = nil }
                )
            } else {
                main
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showNativeApps) {
            NativeAppsView()
        }
    }

    private var main: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 40) {
                header

                if let status {
                    Text(status)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                section(title: "Ready to run", count: store.installed.count) {
                    if store.installed.isEmpty {
                        emptyCard(loading ? "Preparing apps…" : "Nothing installed yet. Refresh the catalog and install an app.")
                    } else {
                        LazyVGrid(columns: columns, spacing: 32) {
                            ForEach(store.installed) { app in
                                AppCard(
                                    title: app.name,
                                    subtitle: "v\(app.version)",
                                    badge: "Sandboxed",
                                    action: { running = app }
                                )
                            }
                        }
                    }
                }

                section(title: "Catalog", count: catalog.count) {
                    if catalog.isEmpty {
                        emptyCard(loading ? "Loading catalog…" : "No catalog loaded. Check the server address in Settings.")
                    } else {
                        LazyVGrid(columns: columns, spacing: 32) {
                            ForEach(catalog) { entry in
                                AppCard(
                                    title: entry.name,
                                    subtitle: "v\(entry.version)",
                                    badge: store.isInstalled(entry.id) ? "Update" : "Install",
                                    action: { Task { await install(entry) } }
                                )
                            }
                        }
                    }
                }
            }
            .padding(60)
        }
        .task { await bootstrap() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sandbox")
                    .font(.system(size: 64, weight: .bold))
                Text(store.serverURLString)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 20) {
                PillButton(title: loading ? "Refreshing…" : "Refresh") {
                    Task { await refresh() }
                }
                PillButton(title: "Native Apps") { showNativeApps = true }
                PillButton(title: "Settings") { showSettings = true }
            }
        }
    }

    private func section<Content: View>(
        title: String,
        count: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.title2.weight(.semibold))
                Text("\(count)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            content()
        }
    }

    private func emptyCard(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.white.opacity(0.06)))
    }

    private func refresh() async {
        guard let base = URL(string: store.serverURLString) else {
            status = "Server address is not a valid URL."
            return
        }
        loading = true
        defer { loading = false }
        do {
            let fetched = try await CatalogClient(baseURL: base).fetchCatalog()
            catalog = CatalogClient.newestPerIdentifier(fetched.apps)
            status = "Catalog refreshed: \(catalog.count) app(s)."
        } catch {
            status = error.localizedDescription
        }
    }

    /// One request on launch: install everything missing, then list what is ready.
    private func bootstrap() async {
        loading = true
        defer { loading = false }
        var candidates = [store.serverURLString]
        for url in SandboxStore.candidateServerURLs where !candidates.contains(url) {
            candidates.append(url)
        }
        var lastError: Error?
        for candidate in candidates {
            guard let base = URL(string: candidate) else { continue }
            do {
                let client = CatalogClient(baseURL: base)
                let fetched = try await client.fetchBootstrap()
                if store.serverURLString != candidate { store.serverURLString = candidate }
                let installed = store.bootstrap(from: fetched.apps)
                catalog = fetched.apps.map {
                    CatalogEntry(manifest: $0.manifest, bundleURL: $0.bundleURL, sha256: $0.sha256, bytes: $0.bytes, icon: nil)
                }
                status = installed == 0
                    ? "\(store.installed.count) app(s) ready to run."
                    : "Installed \(installed) app(s), \(store.installed.count) ready to run."
                return
            } catch {
                lastError = error
            }
        }
        status = lastError.map { "Server unreachable (\($0.localizedDescription)). \(store.installed.count) app(s) ready to run from the built-in set." }
            ?? "Server address is not a valid URL."
    }

    private func install(_ entry: CatalogEntry) async {
        status = "Installing \(entry.name)…"
        await store.install(entry: entry)
        if let error = store.lastError {
            status = error
        } else {
            status = "\(entry.name) v\(entry.version) installed."
        }
    }
}

struct AppCard: View {
    let title: String
    let subtitle: String
    let badge: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(badge.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(width: 300, height: 170, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

struct PillButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(.medium))
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }
}
