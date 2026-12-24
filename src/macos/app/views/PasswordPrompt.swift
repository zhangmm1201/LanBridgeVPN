import SwiftUI

struct PasswordPrompt: View {
    @ObservedObject var c: Client
    @State private var secret = ""
    @State private var remember = false
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("连接到 \(c.profile.title)", systemImage: "lock").font(.system(size: 17, weight: .semibold))
                .lineLimit(1)
            Text(c.profile.user.clean + "  ·  " + c.profile.server).foregroundStyle(.secondary).lineLimit(1)
                .truncationMode(.middle)
            if !c.error.isEmpty { Text(c.error).font(.callout).foregroundStyle(.red) }
            HStack(spacing: 12) {
                Text("VPN 密码")
                PasswordInput(text: $secret, focusOnAppear: true)
            }
            Toggle("记住密码", isOn: $remember).toggleStyle(.checkbox)
            HStack(spacing: 10) {
                Spacer()
                Button("取消") {
                    secret = ""
                    c.askPassword = false
                }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button("连接") {
                    c.submitPassword(secret, remember: remember)
                    secret = ""
                }.buttonStyle(ActionStyle(strong: true)).keyboardShortcut(.defaultAction).disabled(
                    secret.isEmpty)
            }
        }.frame(width: 338, alignment: .leading).padding(24)
    }
}
