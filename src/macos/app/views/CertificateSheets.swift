import SwiftUI

struct TrustSheet: View {
    @ObservedObject var c: Client
    let request: TrustRequest
    @State private var result: TrustRequest.Comparison?
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("确认服务器证书", systemImage: "checkmark.seal").font(.system(size: 18, weight: .semibold))
            Text(request.profile.server).font(.headline).textSelection(.enabled)
            Text("这台服务器使用自签名证书。请向管理员核对指纹，也可以复制管理员发来的指纹，点「粘贴核对」。")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("服务器的 SHA-256 指纹").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("粘贴核对") {
                        result = request.compare(NSPasteboard.general.string(forType: .string) ?? "")
                    }.controlSize(.small).help("将剪贴板中的指纹与服务器证书在本机比对")
                }
                Text(request.displayFingerprint).font(.system(size: 14, design: .monospaced)).lineSpacing(4)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let result {
                    Text(
                        result == .match
                            ? "指纹一致。"
                            : result == .mismatch ? "指纹不一致，请停止连接并联系管理员。" : "未找到有效的 SHA-256 指纹，请重新复制。"
                    )
                    .font(.callout).foregroundStyle(result == .match ? Color.green : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            Text(request.profile.remembers ? "确认后，此配置会记住证书，并使用已保存的密码连接。" : "确认后，此配置会记住证书，以后连接时自动核对。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { c.resolveTrust(request.id, accept: false) }.buttonStyle(ActionStyle())
                    .keyboardShortcut(.cancelAction)
                Button("信任并连接") { c.resolveTrust(request.id, accept: true) }.buttonStyle(
                    ActionStyle(strong: true)
                )
                .disabled(result != nil && result != .match)
            }
        }.frame(width: 360, alignment: .leading).padding(24)
    }
}
struct CertificateSheet: View {
    @ObservedObject var c: Client
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("证书验证", systemImage: "checkmark.seal").font(.system(size: 18, weight: .semibold))
            HStack {
                Text(
                    c.profile.host.clean.isEmpty || c.profile.port.clean.isEmpty
                        ? "尚未填写服务器和端口" : c.profile.server
                )
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Button(c.fetching ? "读取中…" : "读取证书") { c.inspect() }.disabled(c.fetching)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("SHA-256 证书指纹").fontWeight(.medium)
                TextEditor(text: $c.certificateDraft)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden).frame(height: 48).padding(7)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7).strokeBorder(Color.primary.opacity(0.15))
                            .allowsHitTesting(false)
                    )
                    .accessibilityLabel("SHA-256 证书指纹").disabled(c.fetching)
                Text(
                    c.certificateError.isEmpty
                        ? "留空时自动检查证书，自签名证书会在首次连接时提示核对。填写后，只有指纹匹配才能连接。" : c.certificateError
                )
                .font(.callout).foregroundStyle(c.certificateError.isEmpty ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { c.finishCertificate(apply: false) }.buttonStyle(ActionStyle())
                    .keyboardShortcut(.cancelAction)
                Button("完成") { c.finishCertificate(apply: true) }.buttonStyle(ActionStyle(strong: true))
                    .keyboardShortcut(.defaultAction)
            }.disabled(c.fetching)
        }.frame(width: 384, alignment: .leading).padding(23)
            .onChange(of: c.certificateDraft) { _, _ in c.certificateError = "" }
            .alert("核对服务器证书", isPresented: $c.askPin) {
                Button("取消", role: .cancel) {}
                Button("使用此指纹") { c.certificateDraft = c.candidate }
            } message: {
                Text(
                    "\(c.profile.server)\n请与管理员提供的 SHA-256 指纹核对，一致后再使用。\n\n\(String(c.candidate.prefix(32)))\n\(String(c.candidate.suffix(32)))"
                )
            }
    }
}
