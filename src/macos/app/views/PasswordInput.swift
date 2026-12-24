import SwiftUI

struct PasswordInput: View {
    @Binding var text: String
    var saved = false
    var readSaved: ((@escaping (String) -> Void) -> Void)?
    var focusOnAppear = false
    @FocusState private var focused: Bool
    @State private var visible = false
    @State private var preview: String?
    @State private var request = UUID()

    private var usesSaved: Bool { saved && text.isEmpty }
    private var eyeLabel: String { visible ? "隐藏密码" : "显示密码" }
    private func hide() {
        request = UUID()
        visible = false
        preview = nil
    }
    private func toggle() {
        if visible {
            hide()
            return
        }
        if usesSaved {
            let id = UUID()
            request = id
            readSaved? { secret in
                guard request == id, usesSaved else { return }
                preview = secret
                visible = true
            }
        } else if !text.isEmpty {
            visible = true
        }
    }
    var body: some View {
        HStack(spacing: 4) {
            if usesSaved, visible, let preview {
                // The stored value is read-only and never becomes a replacement password.
                ScrollView(.horizontal) {
                    Text(verbatim: preview).textSelection(.enabled).fixedSize().privacySensitive()
                }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Group {
                    if visible && !usesSaved {
                        TextField("VPN 密码", text: $text, prompt: Text("")).autocorrectionDisabled(true)
                    } else {
                        SecureField("VPN 密码", text: $text, prompt: Text(""))
                    }
                }.textFieldStyle(.plain).focused($focused).privacySensitive()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(usesSaved ? "VPN 密码，已保存" : "VPN 密码")
                    .overlay {
                        if usesSaved {
                            HStack(spacing: 6) {
                                Text("••••••••").font(.system(size: 14)).tracking(1.5)
                                Spacer(minLength: 0)
                                Text("已保存").font(.system(size: 11)).foregroundStyle(.secondary)
                            }.allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
            }
            Button(action: toggle) {
                Image(systemName: visible ? "eye.slash" : "eye")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(visible ? Color.accentColor : Color.secondary)
                    .frame(width: 27, height: 27).contentShape(Rectangle())
            }.buttonStyle(.plain).help(eyeLabel).accessibilityLabel(eyeLabel)
                .disabled(!usesSaved && text.isEmpty)
        }.padding(.leading, 8).padding(.trailing, 3).frame(height: 29)
            .background(
                Color.primary.opacity(0.033), in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        focused ? Color.accentColor : Color.primary.opacity(0.075),
                        lineWidth: focused ? 1.3 : 0.7
                    )
                    .allowsHitTesting(false)
            )
            .onAppear { if focusOnAppear { focused = true } }
            .onChange(of: saved) { _, _ in hide() }
            .onChange(of: text.isEmpty) { _, empty in if empty { hide() } }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                hide()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification))
        { _ in hide() }
            .onDisappear { hide() }
    }
}
