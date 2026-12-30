import SwiftUI

struct MainView: View {
    @ObservedObject var c: Client
    @ObservedObject var updates: UpdateController
    @Environment(\.colorScheme) var theme
    @State private var removeTarget: Profile?
    @State private var discardAsk = false
    var ink: Color {
        theme == .dark
            ? Color(red: 0.39, green: 0.84, blue: 0.77) : Color(red: 0.035, green: 0.425, blue: 0.42)
    }
    var headline: some View {
        ZStack(alignment: .leading) {
            Image(
                nsImage: NSImage(
                    contentsOf: Bundle.main.url(
                        forResource: theme == .dark ? "Dusk" : "Dawn", withExtension: "png")!)!
            )
            .resizable().frame(width: 560, height: 146)
            .frame(height: c.editing ? 115 : 146, alignment: .bottom).clipped()
            VStack(alignment: .leading, spacing: 9) {
                Text(c.editing ? (c.saved ? "编辑配置" : "新增配置") : Product.name).font(
                    .system(size: 27, weight: .bold, design: .rounded)
                ).tracking(0.4)
                    .foregroundStyle(theme == .dark ? .white : Color(red: 0.07, green: 0.20, blue: 0.23))
                if c.editing && !c.saved {
                    Text("请按管理员提供的信息填写").font(.system(size: 13)).foregroundStyle(.secondary)
                } else if !c.editing {
                    HStack(spacing: 7) {
                        Circle().fill(
                            c.stage == .online
                                ? Color.green : (c.busy ? Color.orange : Color.secondary.opacity(0.64))
                        ).frame(width: 8, height: 8)
                        Text(c.stage.rawValue).fontWeight(.medium)
                        if c.stage.hasTunnel {
                            Text(c.started, style: .timer).monospacedDigit().frame(
                                width: 98, alignment: .leading)
                        } else if !c.busy {
                            Text("·")
                            Text("SoftEther")
                        }
                    }.font(.system(size: 13)).foregroundStyle(.primary.opacity(0.72))
                }
            }.padding(.leading, 28).padding(.top, 21)
        }.frame(width: 560, height: c.editing ? 115 : 146)
    }
    func cancel() {
        if c.changed { discardAsk = true } else { c.cancelEdit() }
    }
    func detail(_ icon: String, _ title: String, _ value: String) -> some View {
        Row(icon, title) {
            Text(value.isEmpty ? "—" : value).textSelection(.enabled).help(value).truncationMode(.middle)
        }
    }
    func connected(_ info: Link) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(c.profile.title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Spacer()
                Label {
                    Text("系统 VPN")
                } icon: {
                    Image(nsImage: mountainMark(.online))
                }.foregroundStyle(ink)
            }.frame(height: 44)
            VStack(spacing: 12) {
                Well {
                    detail("server.rack", "服务器", c.profile.server)
                    Divider()
                    detail("network", "内网地址", info.address + "  ·  " + info.device)
                    Divider()
                    detail("arrow.left.arrow.right", "网关", info.gateway)
                }
                Well {
                    detail("globe", "连接模式", "仅内网 · 其他流量走本地网络")
                    Divider()
                    detail("network", "内网 DNS", info.dns.isEmpty ? "使用本地解析" : info.dns)
                }
            }
        }
    }
    var hint: String {
        if c.transferring { return "正在处理配置文件…" }
        if c.accessingVault { return "正在访问本机钥匙串…" }
        if !c.error.isEmpty { return c.error }
        if c.stage == .checking { return "正在连接服务器…" }
        if c.stage == .auth { return "请在 macOS 窗口中授权系统 VPN。" }
        if c.stage == .connecting { return "正在登录并配置网络…" }
        if c.stage == .reconnecting { return "网络中断，正在尝试恢复内网连接…" }
        if c.stage == .gatewaySilent { return "VPN 已连接，正在等待内网恢复。" }
        if c.stage == .closing { return "正在恢复原有网络设置…" }
        if !c.note.isEmpty { return c.note }
        if c.stage == .online { return "关闭窗口后，VPN 会在菜单栏继续运行。" }
        if !c.editing {
            guard let chosen = c.original else {
                return c.profiles.isEmpty ? "" : "选择配置后点「连接」，也可通过菜单栏的山峰图标快速连接。"
            }
            return "仅内网  ·  " + chosen.title
        }
        if c.advancedOpen { return "仅内网走 VPN。网段填 CIDR，域名不含网址前缀。" }
        if c.original?.remembers == true && !c.profile.remembers { return "保存配置后，将删除此配置的密码。" }
        if c.canReuse { return c.password.isEmpty ? "如需更换密码，直接输入新密码。" : "保存后将使用新密码，清空输入可保留原密码。" }
        if c.needsPasswordOnSave && c.password.isEmpty {
            return c.profile.remembers ? "请输入 VPN 密码，保存后将存入本机钥匙串。" : "密码必填。未勾选「记住密码」时，密码仅用于下一次连接。"
        }
        if c.profile.remembers { return "密码将保存到本机钥匙串。" }
        if !c.password.isEmpty { return "密码仅用于下一次连接，切换配置后清除。" }
        return "密码可在连接时输入。"
    }
    var footer: some View {
        HStack(spacing: 10) {
            if c.transferring || c.accessingVault || (c.busy && !c.stage.hasTunnel) {
                ProgressView().controlSize(.small)
            }
            Text(hint).font(.system(size: 12)).foregroundStyle(c.error.isEmpty ? Color.secondary : Color.red)
                .lineLimit(3).frame(maxWidth: .infinity, alignment: .leading).help(hint)
            if c.editing {
                Button("取消") { cancel() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction).disabled(
                    c.locked)
                Button("保存配置") { c.save() }.buttonStyle(ActionStyle(strong: true)).disabled(c.locked)
                    .keyboardShortcut("s", modifiers: .command)
            } else if !c.profiles.isEmpty {
                Button {
                    if c.busy { c.stop() } else { c.connect() }
                } label: {
                    Label(
                        c.stage.hasTunnel ? "断开连接" : c.busy ? "取消" : "连接",
                        systemImage: c.busy && !c.stage.hasTunnel ? "xmark" : "power")
                }.buttonStyle(ActionStyle(strong: true)).disabled(c.busy ? c.stage == .closing : !c.ready)
                    .keyboardShortcut(.return, modifiers: c.busy ? [.command] : [])
            }
        }.frame(height: 60).disabled(c.accessingVault)
    }
    var body: some View {
        VStack(spacing: 0) {
            headline
                .overlay(alignment: .topTrailing) {
                    UpdateBadge(updates: updates, client: c).padding(.top, 30).padding(.trailing, 22)
                }
            VStack(spacing: 0) {
                if let link = c.link {
                    connected(link)
                } else if c.editing {
                    ProfileEditor(c: c, ink: ink)
                } else {
                    ProfileList(c: c, ink: ink, removeTarget: $removeTarget).disabled(c.locked)
                }
                Spacer(minLength: 5)
                if c.editing || !c.profiles.isEmpty || !hint.isEmpty || c.transferring { footer }
            }.padding(.horizontal, 25).padding(.top, 4).padding(.bottom, 11)
        }.frame(width: 560, height: 550).background(
            theme == .dark
                ? Color(red: 0.105, green: 0.126, blue: 0.133) : Color(red: 0.965, green: 0.973, blue: 0.973)
        )
        .tint(ink).accentColor(ink).ignoresSafeArea()
        .sheet(isPresented: $c.askPassword) {
            PasswordPrompt(c: c).id(c.profile.id).interactiveDismissDisabled()
        }
        .sheet(item: $c.transfer) { draft in TransferSheet(c: c, draft: draft) }
        .alert(
            "删除此配置？",
            isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
            presenting: removeTarget
        ) { p in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { c.remove(p) }
        } message: { p in
            Text("将删除「\(p.title)」及其保存的密码。")
        }
        .alert("放弃未保存的修改？", isPresented: $discardAsk) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃修改", role: .destructive) { c.cancelEdit() }
        } message: {
            Text("列表中已保存的配置不会改变。")
        }
    }
}
