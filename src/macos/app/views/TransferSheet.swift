import SwiftUI

struct TransferSheet: View {
    @ObservedObject var c: Client
    let draft: Transfer
    @State private var selection: Set<UUID>
    init(c: Client, draft: Transfer) {
        self.c = c
        self.draft = draft
        if !draft.importing, let selected = c.original {
            _selection = State(initialValue: [selected.id])
        } else {
            _selection = State(initialValue: Set(draft.items.map(\.id)))
        }
    }
    private var action: String { draft.importing ? "导入" : "导出" }
    private var all: Bool { selection.count == draft.items.count }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("\(action)配置").font(.system(size: 19, weight: .semibold))
                Spacer()
                Button(all ? "取消全选" : "全选") {
                    selection = all ? [] : Set(draft.items.map(\.id))
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
            }
            Text(draft.importing ? "只导入可信来源的配置。请核对用户名，首次连接时再输入密码。" : "JSON 文件包含用户名和网络设置，不包含密码。")
                .foregroundStyle(.secondary).font(.system(size: 13))
            if draft.skipped > 0 || !draft.renamed.isEmpty {
                Text(
                    [
                        draft.skipped > 0 ? "已跳过 \(draft.skipped) 条重复配置" : nil,
                        !draft.renamed.isEmpty ? "\(draft.renamed.count) 条同名配置将另存" : nil,
                    ].compactMap { $0 }.joined(separator: "，")
                )
                .font(.system(size: 12)).foregroundStyle(Color.accentColor)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(draft.items) { p in
                        Toggle(
                            isOn: Binding(
                                get: { selection.contains(p.id) },
                                set: { on in
                                    if on { selection.insert(p.id) } else { selection.remove(p.id) }
                                })
                        ) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(p.title).font(.system(size: 14, weight: .semibold))
                                    if !p.pin.clean.isEmpty {
                                        Text("含证书指纹").font(.caption).foregroundStyle(.secondary)
                                    }
                                    if draft.renamed.contains(p.id) {
                                        Text("另存").font(.caption).foregroundStyle(Color.accentColor)
                                    }
                                }
                                Text(p.user.clean + "  ·  " + p.server + "  ·  " + p.hub.clean).font(
                                    .system(size: 12)
                                ).foregroundStyle(.secondary)
                            }.lineLimit(1).truncationMode(.middle).padding(.leading, 6)
                                .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading).contentShape(
                                    Rectangle())
                        }.toggleStyle(.checkbox).padding(.horizontal, 14)
                            .help("\(p.title)\n\(p.user.clean)  ·  \(p.server)  ·  \(p.hub.clean)")
                        if p.id != draft.items.last?.id { Divider().padding(.leading, 14) }
                    }
                }
            }.frame(height: min(CGFloat(draft.items.count * 59), 257)).scrollBounceBehavior(.basedOnSize)
                .background(
                    Color(nsColor: .controlBackgroundColor),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(
                        Color.primary.opacity(0.08)
                    ).allowsHitTesting(false))
            HStack(spacing: 10) {
                Text("已选 \(selection.count) / \(draft.items.count)").font(.callout).foregroundStyle(
                    .secondary)
                Spacer()
                Button("取消") { c.transfer = nil }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(draft.importing ? "导入" : "导出…") {
                    if draft.importing { c.applyImport(selection) } else { c.export(selection) }
                }.buttonStyle(ActionStyle(strong: true)).keyboardShortcut(.defaultAction).disabled(
                    selection.isEmpty)
            }
        }.frame(width: 394, alignment: .leading).padding(23)
    }
}
