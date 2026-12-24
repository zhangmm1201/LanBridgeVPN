import SwiftUI

struct Well<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }.padding(.horizontal, 16)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(0.88),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(
                    Color.primary.opacity(0.09), lineWidth: 0.8))
    }
}
struct Row<Content: View>: View {
    var symbol: String, title: String
    @ViewBuilder var content: () -> Content
    init(_ symbol: String, _ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.symbol = symbol
        self.title = title
        self.content = content
    }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(
                Color.accentColor
            ).frame(width: 18)
            Text(title).font(.system(size: 13, weight: .medium)).frame(width: 83, alignment: .leading)
            content().frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
        }.frame(height: 46).textFieldStyle(.plain)
    }
}
struct ActionStyle: ButtonStyle {
    var strong = false
    @Environment(\.isEnabled) var enabled
    @Environment(\.colorScheme) var theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(strong ? Color.white : Color.primary)
            .padding(.horizontal, strong ? 21 : 15).frame(height: 36)
            .background(
                strong ? Color(red: 0.045, green: 0.45, blue: 0.425) : Color.primary.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
    }
}
struct FieldBox: ViewModifier {
    @FocusState private var hasFocus: Bool
    func body(content: Content) -> some View {
        content.focused($hasFocus).padding(.horizontal, 8).frame(height: 29)
            .background(
                Color.primary.opacity(0.033), in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        hasFocus ? Color.accentColor : Color.primary.opacity(0.075),
                        lineWidth: hasFocus ? 1.3 : 0.7
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(Rectangle())
            .onTapGesture { hasFocus = true }
    }
}
