import SwiftUI

struct AppRuntimeView: View {
    let app: InstalledApp
    let container: URL
    let dataDirectory: URL
    let broker: PermissionBroker
    let onExit: () -> Void

    @State private var showPermissions = false

    var body: some View {
        ZStack(alignment: .top) {
            SandboxWebView(
                app: app,
                container: container,
                dataDirectory: dataDirectory,
                broker: broker,
                onExit: onExit
            )
            .ignoresSafeArea()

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
        .sheet(isPresented: $showPermissions) {
            PermissionSheet(app: app)
                .environmentObject(broker)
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
