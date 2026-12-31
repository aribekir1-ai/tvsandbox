import SwiftUI
import UIKit

/// Lists apps already installed on the Apple TV that the sandbox can hand off to
/// through their URL schemes. The sandbox cannot host them; it can only launch them.
struct NativeAppsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private struct Candidate: Identifiable {
        let id: String
        let name: String
        let scheme: String
        let probe: URL
    }

    private let candidates: [Candidate] = [
        Candidate(id: "tvstream", name: "TVStream", scheme: "tvstream", probe: URL(string: "tvstream://")!),
        Candidate(id: "youtube", name: "YouTube", scheme: "youtube", probe: URL(string: "youtube://")!),
        Candidate(id: "netflix", name: "Netflix", scheme: "nflx", probe: URL(string: "nflx://")!),
        Candidate(id: "plex", name: "Plex", scheme: "plex", probe: URL(string: "plex://")!),
        Candidate(id: "vlc", name: "VLC", scheme: "vlc", probe: URL(string: "vlc://")!),
        Candidate(id: "infuse", name: "Infuse", scheme: "infuse", probe: URL(string: "infuse://")!),
        Candidate(id: "spotify", name: "Spotify", scheme: "spotify", probe: URL(string: "spotify://")!)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Native apps")
                .font(.title2.weight(.semibold))
            Text("Apps installed on this Apple TV that the sandbox can open. The sandbox cannot run their binaries itself.")
                .font(.callout)
                .foregroundStyle(.secondary)

            ForEach(candidates) { candidate in
                HStack {
                    Text(candidate.name)
                    Spacer()
                    if UIApplication.shared.canOpenURL(candidate.probe) {
                        PillButton(title: "Open") { openURL(candidate.probe) }
                    } else {
                        Text("not installed")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            PillButton(title: "Done") { dismiss() }
        }
        .padding(60)
        .frame(minWidth: 760)
    }
}
