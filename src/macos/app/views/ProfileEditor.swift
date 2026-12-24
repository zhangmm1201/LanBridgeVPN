import SwiftUI

struct ProfileEditor: View {
    @ObservedObject var c: Client
    let ink: Color
    func sectionButton(advanced: Bool) -> some View {
        let open = c.advancedOpen == advanced
        let p = c.profile
        let count = [p.gateway, p.dns, p.pin, p.insideNetworks ?? "", p.insideDomains ?? ""].filter {
            !$0.clean.isEmpty
        }.count
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { c.advancedOpen.toggle() }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0)).frame(width: 14)
                Text(advanced ? "高级设置" : "基础设置").font(.system(size: 14, weight: .semibold))
                Spacer()
                if advanced && !open {
                    Text(count == 0 ? "可选" : "已设置 \(count) 项").font(.system(size: 12)).foregroundStyle(
                        .secondary)
                }
            }.padding(.horizontal, 4).frame(height: 46).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(open ? ink : Color.primary)
            .accessibilityValue(open ? "已展开" : "已折叠")
    }
    var body: some View {
        VStack(spacing: 0) {
            sectionButton(advanced: false)
            if !c.advancedOpen { account.padding(.bottom, 9).transition(.opacity) }
            Divider()
            sectionButton(advanced: true)
            if c.advancedOpen { network.padding(.bottom, 9).transition(.opacity) }
        }.disabled(c.locked)
    }
    func field(_ label: String, _ value: Binding<String>, help: String = "") -> some View {
        TextField(label, text: value, prompt: Text("")).modifier(FieldBox())
            .accessibilityLabel(label).help(help.isEmpty ? label : help)
    }
    var account: some View {
        VStack(spacing: 12) {
            Well {
                Row("tag", "名称（选填）") { field("配置名称", $c.profile.name, help: "用于区分不同配置，留空时显示服务器地址") }
                Divider()
                Row("server.rack", "服务器") {
                    HStack(spacing: 9) {
                        field(
                            "服务器", Binding(get: { c.profile.host }, set: { c.enterServer($0) }),
                            help: "IP 地址或主机名，也可以粘贴「地址:端口」")
                        Text("端口").foregroundStyle(.secondary)
                        field("端口", $c.profile.port).frame(width: 70)
                    }
                }
                Divider()
                Row("point.3.connected.trianglepath.dotted", "虚拟 HUB") {
                    field("虚拟 HUB", $c.profile.hub, help: "服务器上的虚拟网络名称，可向 VPN 管理员获取")
                }
            }
            Well {
                Row("person", "用户名") { field("用户名", $c.profile.user) }
                Divider()
                Row("lock", "密码") {
                    HStack(spacing: 10) {
                        PasswordInput(text: $c.password, saved: c.canReuse, readSaved: c.viewSavedPassword)
                            .id(c.profile.id)
                        Toggle("记住密码", isOn: $c.profile.remembers).toggleStyle(.checkbox).fixedSize()
                            .help("将此配置的密码保存在本机钥匙串中")
                    }
                }
            }
        }
    }
    var network: some View {
        VStack(spacing: 12) {
            Well {
                Row("rectangle.connected.to.line.below", "内网网段") {
                    field(
                        "内网网段",
                        Binding(
                            get: { c.profile.insideNetworks ?? "" },
                            set: { c.profile.insideNetworks = $0.isEmpty ? nil : $0 }),
                        help: "填写私有 IPv4 网段（CIDR），多个用逗号分隔。留空仅连接 VPN 分配的子网。")
                }
                Divider()
                Row("globe", "内网域名") {
                    field(
                        "内网域名",
                        Binding(
                            get: { c.profile.insideDomains ?? "" },
                            set: { c.profile.insideDomains = $0.isEmpty ? nil : $0 }),
                        help: "域名及其子域名使用 VPN 的 DNS。多个用逗号分隔，留空使用 VPN 下发的域名。")
                }
            }
            Well {
                Row("arrow.left.arrow.right", "网关") {
                    field("网关", $c.profile.gateway, help: "留空使用 VPN 分配的 IPv4 网关")
                }
                Divider()
                Row("network", "DNS 服务器") {
                    field("DNS 服务器", $c.profile.dns, help: "留空使用 VPN 分配的 DNS，多个 IPv4 地址用逗号分隔")
                }
            }
            Well {
                Row("checkmark.seal", "证书验证") {
                    HStack {
                        Text(c.profile.pin.isEmpty ? "连接时自动检查" : "已设置指纹").foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            c.showCertificate()
                        } label: {
                            HStack(spacing: 5) {
                                Text(c.profile.pin.isEmpty ? "设置" : "查看")
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                            }.frame(height: 30).contentShape(Rectangle())
                        }.buttonStyle(.plain).foregroundStyle(ink)
                    }
                }
            }
        }
    }
}
