import SwiftUI

struct ProfileList: View {
    @ObservedObject var c: Client
    let ink: Color
    @Binding var removeTarget: Profile?
    var newButton: some View {
        Button {
            c.edit()
        } label: {
            Label("新增配置", systemImage: "plus").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ink).padding(.horizontal, 12).frame(height: 30)
                .background(ink.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }.buttonStyle(.plain).keyboardShortcut("n", modifiers: .command)
    }
    func entry(_ p: Profile) -> some View {
        let selected = c.profile.id == p.id
        let line =
            p.name.clean.isEmpty
            ? p.user.clean + "  ·  " + p.hub.clean + "  ·  " + p.server : p.user.clean + "  ·  " + p.server
        return HStack(spacing: 0) {
            Button {
                c.select(p)
            } label: {
                HStack(spacing: 13) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(selected ? ink : .secondary.opacity(0.48))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(p.title).font(.system(size: 14.5, weight: .semibold)).truncationMode(.middle)
                            if p.remembers {
                                Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(
                                    .secondary
                                ).help("密码已保存")
                            }
                        }
                        Text(line).font(.system(size: 12)).foregroundStyle(.secondary).truncationMode(.middle)
                    }.lineLimit(1)
                    Spacer(minLength: 6)
                }.padding(.leading, 15).frame(maxWidth: .infinity, minHeight: 61, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                .help("\(p.title)\n\(p.server)  ·  \(p.hub)  ·  \(p.user)")
            Button {
                c.edit(p)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "pencil")
                    Text("编辑")
                }
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(ink)
                .padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("编辑 \(p.title)")
            Menu {
                Button("复制配置", systemImage: "doc.on.doc") { c.edit(p, copy: true) }
                Button("导出此配置…", systemImage: "square.and.arrow.up") { c.export([p.id]) }
                Divider()
                Button("删除配置", systemImage: "trash", role: .destructive) { removeTarget = p }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .medium)).frame(
                    width: 28, height: 28
                ).contentShape(Rectangle())
            }.menuIndicator(.hidden).menuStyle(.borderlessButton).fixedSize().foregroundStyle(.secondary)
                .padding(.trailing, 10).accessibilityLabel("更多操作").help("复制、导出或删除配置")
        }
        .background(
            Color(nsColor: .controlBackgroundColor).opacity(selected ? 0.25 : 0.88),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .background(
            ink.opacity(selected ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                selected ? ink.opacity(0.85) : Color.primary.opacity(0.09), lineWidth: selected ? 1.4 : 0.8
            ).allowsHitTesting(false))
    }
    var body: some View {
        VStack(spacing: 0) {
            if c.profiles.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "network").font(.system(size: 36, weight: .light)).foregroundStyle(ink)
                        .padding(.bottom, 4)
                    Text("添加第一个 VPN 配置").font(.system(size: 19, weight: .semibold))
                    Text("已有配置文件可直接导入。\n手动新增时，请准备服务器地址、端口、虚拟 HUB 和用户名。")
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineSpacing(4)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button {
                            c.edit()
                        } label: {
                            Label("新增配置", systemImage: "plus")
                        }
                        .buttonStyle(ActionStyle(strong: true)).keyboardShortcut("n", modifiers: .command)
                        Button {
                            c.importFiles()
                        } label: {
                            Label("导入配置", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(ActionStyle()).keyboardShortcut("i", modifiers: .command)
                    }.padding(.top, 9)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 8) {
                    Text("我的配置").font(.system(size: 17, weight: .semibold))
                    if !c.profiles.isEmpty {
                        Text("\(c.profiles.count)").font(.system(size: 13, weight: .medium)).foregroundStyle(
                            .secondary)
                    }
                    Spacer()
                    HStack(spacing: 16) {
                        Button {
                            c.importFiles()
                        } label: {
                            Label("导入", systemImage: "square.and.arrow.down")
                        }
                        .keyboardShortcut("i", modifiers: .command).help("从 JSON 文件导入配置")
                        Button {
                            c.chooseExport()
                        } label: {
                            Label("导出", systemImage: "square.and.arrow.up")
                        }
                        .keyboardShortcut("e", modifiers: .command).disabled(c.profiles.isEmpty)
                        .opacity(c.profiles.isEmpty ? 0.4 : 1).help("选择要导出的配置")
                    }.font(.system(size: 13, weight: .medium)).foregroundStyle(ink).buttonStyle(.plain)
                    Divider().frame(height: 15).padding(.horizontal, 4)
                    newButton
                }.frame(height: 53)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) { ForEach(c.profiles) { p in entry(p).id(p.id) } }
                    }.scrollBounceBehavior(.basedOnSize)
                        .onAppear {
                            if let current = c.original { proxy.scrollTo(current.id, anchor: .center) }
                        }
                }
            }
        }
    }
}
