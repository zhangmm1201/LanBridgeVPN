import Foundation

extension Client {
    func prepareImport(_ urls: [URL]) {
        guard !locked, !editing, !urls.isEmpty else { return }
        transferring = true
        error = ""
        note = ""
        let existing = profiles
        let helper = self.helper
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                Transfer.plan(try ProfileArchive.read(urls, validate: helper.validate), existing: existing)
            }
            DispatchQueue.main.async {
                self.transferring = false
                switch result {
                case .success(let draft):
                    if draft.items.isEmpty {
                        self.note = "已跳过 \(draft.skipped) 条重复配置。"
                    } else {
                        self.transfer = draft
                    }
                case .failure(let err): self.error = err.localizedDescription
                }
            }
        }
    }
    func applyImport(_ selection: Set<UUID>) {
        guard let draft = transfer, draft.importing, !transferring else { return }
        let additions = draft.items.filter { selection.contains($0.id) }
        guard !additions.isEmpty else { return }
        let firstImport = profiles.isEmpty && additions.count == 1
        profiles.append(contentsOf: additions)
        persist()
        transfer = nil
        error = ""
        if firstImport {
            select(additions[0])
            note = "已导入并选中配置。请核对用户名，再点「连接」。"
            return
        }
        note = "已导入 \(additions.count) 条配置。" + (draft.skipped > 0 ? "已跳过 \(draft.skipped) 条重复配置。" : "")
    }
    func chooseExport() {
        guard !locked, !editing, !profiles.isEmpty else { return }
        error = ""
        note = ""
        transfer = Transfer(importing: false, items: profiles)
    }
    func writeExport(_ items: [Profile], to url: URL) {
        transfer = nil
        transferring = true
        error = ""
        note = ""
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try ProfileArchive.write(items, to: url) }
            DispatchQueue.main.async {
                self.transferring = false
                switch result {
                case .success: self.note = "已导出 \(items.count) 条配置，不含密码。"
                case .failure(let err): self.error = "导出失败：" + err.localizedDescription
                }
            }
        }
    }

}
