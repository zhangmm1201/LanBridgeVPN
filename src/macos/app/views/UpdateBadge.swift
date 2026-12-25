import SwiftUI

struct UpdateBadge: View {
    @ObservedObject var updates: UpdateController
    @ObservedObject var client: Client

    var body: some View {
        if updates.phase != .idle {
            HStack(spacing: 8) {
                switch updates.phase {
                case .idle: EmptyView()
                case .downloading(let percent):
                    ProgressView(value: Double(percent), total: 100)
                        .progressViewStyle(.circular).controlSize(.small)
                    Text("下载中 \(percent)%").monospacedDigit()
                    dismissButton("取消下载")
                case .ready:
                    if client.busy || client.editing {
                        Text(client.editing ? "请先完成编辑" : "请先断开 VPN").foregroundStyle(.secondary)
                    }
                    Button { updates.install() } label: {
                        Label("立即更新", systemImage: "arrow.up.circle.fill")
                    }.foregroundStyle(Color.accentColor)
                        .disabled(client.locked || client.editing)
                        .help(client.editing ? "请先保存或取消编辑" : client.busy ? "请先断开 VPN" : "安装更新并重新打开岚桥 VPN")
                case .installing:
                    ProgressView().controlSize(.small)
                    Text("正在准备安装…")
                case .failed:
                    Text("更新失败")
                    Button("重试") { updates.retry() }.foregroundStyle(Color.accentColor)
                    dismissButton("关闭")
                }
            }.font(.system(size: 13, weight: .semibold)).buttonStyle(.plain)
                .padding(.horizontal, 13).frame(height: 34).background(.regularMaterial, in: Capsule())
        }
    }

    private func dismissButton(_ title: String) -> some View {
        Button { updates.cancel() } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 20, height: 26)
        }.accessibilityLabel(title).help(title)
    }
}
