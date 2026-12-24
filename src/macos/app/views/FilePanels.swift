import AppKit
import UniformTypeIdentifiers

extension Client {
    func importFiles() {
        guard !locked, !editing, let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "导入\(Product.name) 配置"
        panel.prompt = "预览"
        panel.message = "选择一个或多个\(Product.name) 导出的 JSON 文件。"
        panel.beginSheetModal(for: window) { response in
            if response == .OK { self.prepareImport(panel.urls) }
        }
    }
    func export(_ selection: Set<UUID>) {
        guard !busy, !editing, !transferring, !accessingVault, transfer?.importing != true else { return }
        let items = profiles.filter { selection.contains($0.id) }
        guard !items.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.title = "导出配置"
        panel.prompt = "导出"
        panel.message = "导出 \(items.count) 条配置，包含用户名和网络设置，不含密码。"
        let title = items.count == 1 ? items[0].title : "\(Product.name) 配置"
        let safeName = String(
            title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters)).joined(
                separator: "-"
            ).prefix(50))
        panel.nameFieldStringValue = "\(safeName.hasPrefix(".") ? "\(Product.name) 配置":safeName).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writeExport(items, to: url)
    }

}
