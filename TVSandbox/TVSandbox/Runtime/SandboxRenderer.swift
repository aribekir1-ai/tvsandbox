import SwiftUI

/// Renders a view tree produced by an app bundle with native SwiftUI controls, so
/// focus, the remote and the tvOS look all behave normally.
struct SandboxRenderer: View {
    let node: ViewNode
    let onAction: (String) -> Void

    var body: some View {
        build(node)
    }

    private func build(_ node: ViewNode) -> AnyView {
        switch node.type {
        case "vstack":
            return AnyView(
                VStack(alignment: .leading, spacing: node.spacing ?? 16) {
                    ForEach(Array((node.children ?? []).enumerated()), id: \.offset) { _, child in
                        build(child)
                    }
                }
            )

        case "hstack":
            return AnyView(
                HStack(alignment: .center, spacing: node.spacing ?? 16) {
                    ForEach(Array((node.children ?? []).enumerated()), id: \.offset) { _, child in
                        build(child)
                    }
                }
            )

        case "text":
            return AnyView(
                Text(node.text ?? "")
                    .font(.system(size: node.size ?? 28, weight: weight(node.weight)))
                    .foregroundStyle(color(node.color, fallback: .primary))
                    .multilineTextAlignment(.leading)
            )

        case "button":
            return AnyView(
                Button {
                    if let id = node.id { onAction(id) }
                } label: {
                    Text(node.text ?? "Button")
                        .font(.system(size: node.size ?? 26, weight: weight(node.weight)))
                        .padding(.horizontal, 28)
                        .padding(.vertical, 14)
                        .background(Capsule().fill(color(node.color, fallback: Color.white.opacity(0.14))))
                }
                .buttonStyle(.plain)
            )

        case "spacer":
            return AnyView(Spacer(minLength: node.size.map { CGFloat($0) } ?? 8))

        case "image":
            return AnyView(
                Image(systemName: node.text ?? "square")
                    .font(.system(size: node.size ?? 40))
                    .foregroundStyle(color(node.color, fallback: .secondary))
            )

        case "scroll":
            return AnyView(
                ScrollView {
                    VStack(alignment: .leading, spacing: node.spacing ?? 16) {
                        ForEach(Array((node.children ?? []).enumerated()), id: \.offset) { _, child in
                            build(child)
                        }
                    }
                }
            )

        case "grid":
            let count = max(1, min(node.columns ?? 3, 8))
            let gridColumns = Array(
                repeating: GridItem(.flexible(), spacing: node.spacing ?? 16),
                count: count
            )
            return AnyView(
                LazyVGrid(columns: gridColumns, spacing: node.spacing ?? 16) {
                    ForEach(Array((node.children ?? []).enumerated()), id: \.offset) { _, child in
                        build(child)
                    }
                }
            )

        case "progress":
            return AnyView(
                ProgressView(value: min(max(node.value ?? 0, 0), 1))
                    .progressViewStyle(.linear)
                    .tint(color(node.color, fallback: .accentColor))
                    .frame(width: node.width.map { CGFloat($0) })
            )

        case "box":
            return AnyView(
                VStack(alignment: .leading, spacing: node.spacing ?? 12) {
                    ForEach(Array((node.children ?? []).enumerated()), id: \.offset) { _, child in
                        build(child)
                    }
                }
                .padding(24)
                .frame(width: node.width.map { CGFloat($0) }, height: node.height.map { CGFloat($0) }, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20).fill(color(node.color, fallback: Color.white.opacity(0.08))))
            )

        default:
            return AnyView(
                Text("unsupported node: \(node.type)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            )
        }
    }

    private func weight(_ value: String?) -> Font.Weight {
        switch value {
        case "bold": return .bold
        case "semibold": return .semibold
        case "medium": return .medium
        case "light": return .light
        default: return .regular
        }
    }

    private func color(_ value: String?, fallback: Color) -> Color {
        guard let value, value.hasPrefix("#"), value.count == 7 else { return fallback }
        let hex = String(value.dropFirst())
        guard let number = UInt32(hex, radix: 16) else { return fallback }
        return Color(
            red: Double((number >> 16) & 0xFF) / 255,
            green: Double((number >> 8) & 0xFF) / 255,
            blue: Double(number & 0xFF) / 255
        )
    }
}
