import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: SandboxStore
    @Environment(\.dismiss) private var dismiss

    @State private var draft: String = ""

    private let presets = [
        "http://10.0.0.222:5098",
        "http://10.0.0.222:5099"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Settings")
                .font(.title2.weight(.semibold))

            VStack(alignment: .leading, spacing: 10) {
                Text("App server")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                TextField("http://host:5099", text: $draft)
                    .textFieldStyle(.plain)
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.1)))
            }

            HStack(spacing: 16) {
                ForEach(presets, id: \.self) { preset in
                    PillButton(title: preset) { draft = preset }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Storage")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("\(store.installed.count) app(s), \(byteString(store.totalBytes()))")
                    .font(.callout)
            }

            HStack(spacing: 16) {
                PillButton(title: "Save") {
                    store.serverURLString = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                }
                PillButton(title: "Cancel") { dismiss() }
            }
        }
        .padding(60)
        .frame(minWidth: 760)
        .onAppear { draft = store.serverURLString }
    }

    private func byteString(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
