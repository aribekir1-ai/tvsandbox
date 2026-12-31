import SwiftUI

struct AppRuntimeView: View {
    let app: InstalledApp
    let container: URL
    let dataDirectory: URL
    let broker: PermissionBroker
    let onExit: () -> Void

    @StateObject private var runtime: JSRuntime
    @State private var showPermissions = false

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
        _runtime = StateObject(
            wrappedValue: JSRuntime(
                app: app,
                container: container,
                dataDirectory: dataDirectory,
                broker: broker,
                onExit: onExit
            )
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            content
                .padding(.horizontal, 60)
                .padding(.top, 100)
                .padding(.bottom, 60)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            HStack(spacing: 16) {
                Text(app.name)
                    .font(.callout.weight(.semibold))
                Text("v\(app.version)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !app.manifest.permissions.isEmpty {
                    PillButton(title: "Permissions") { showPermissions = true }
                }
                PillButton(title: "Exit", action: onExit)
            }
            .padding(.horizontal, 40)
            .padding(.vertical, 16)
            .background(Color.black.opacity(0.55))
        }
        .onAppear { runtime.start() }
        .onDisappear { runtime.stop() }
        .sheet(isPresented: $showPermissions) {
            PermissionSheet(app: app)
                .environmentObject(broker)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let error = runtime.errorText {
            VStack(alignment: .leading, spacing: 16) {
                Text("This app could not start")
                    .font(.title2.weight(.semibold))
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } else if let tree = runtime.tree {
            SandboxRenderer(node: tree) { id in
                runtime.dispatch(id)
            }
        } else {
            Text("Starting…")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

struct PermissionSheet: View {
    let app: InstalledApp
    @EnvironmentObject private var broker: PermissionBroker
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("\(app.name) permissions")
                .font(.title2.weight(.semibold))

            if app.manifest.permissions.isEmpty {
                Text("This app requests no permissions.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(app.manifest.permissions, id: \.self) { permission in
                    HStack {
                        Text(permission.title)
                        Spacer()
                        PillButton(
                            title: broker.isGranted(permission, for: app.id) ? "Revoke" : "Grant"
                        ) {
                            if broker.isGranted(permission, for: app.id) {
                                broker.revoke(permission, for: app.id)
                            } else {
                                broker.grant(permission, for: app.id)
                            }
                        }
                    }
                }
            }

            PillButton(title: "Done") { dismiss() }
        }
        .padding(60)
        .frame(minWidth: 700)
    }
}
