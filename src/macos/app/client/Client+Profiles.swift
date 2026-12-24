import Foundation

extension Client {
    private func load(_ p: Profile) {
        profile = p
        password = ""
        error = ""
        note = ""
        advancedOpen = false
        candidate = ""
    }
    func select(_ p: Profile) {
        guard !locked, !editing, let item = profiles.first(where: { $0.id == p.id }) else { return }
        if item.id != profile.id { load(item) }
    }
    func edit(_ target: Profile? = nil, copy: Bool = false) {
        guard !locked, !editing else { return }
        returnSelection = original?.id
        var draft = target ?? Profile()
        if copy {
            draft.id = UUID()
            draft.remembers = false
            draft.name = ""
        }
        load(draft)
        editing = true
        if copy { note = "已复制网络和账号设置，未复制密码。" }
    }
    func cancelEdit() {
        guard editing, !locked else { return }
        editing = false
        load(profiles.first(where: { $0.id == returnSelection }) ?? Profile())
        returnSelection = nil
    }
    func viewSavedPassword(_ display: @escaping (String) -> Void) {
        guard editing, !locked, !advancedOpen, canReuse, password.isEmpty else { return }
        let current = profile
        error = ""
        access({ try $0.get(current) }) { secret in
            guard self.editing, !self.locked, !self.advancedOpen, self.profile == current,
                self.canReuse, self.password.isEmpty
            else { return }
            display(secret)
        }
    }
    func remove(_ target: Profile) {
        guard !locked, !editing, let old = profiles.first(where: { $0.id == target.id }) else { return }
        access({ if old.remembers { try $0.remove(old.id) } }) { _ in
            self.profiles.removeAll { $0.id == old.id }
            if self.profile.id == old.id { self.load(Profile()) }
            self.persist()
            self.error = ""
            self.note = old.remembers ? "配置及其密码已删除。" : "配置已删除。"
        }
    }

    func enterServer(_ text: String) { profile.enterServer(text) }

    var needsPasswordOnSave: Bool { !saved || (profile.remembers && !canReuse) }

    func valid(forSave: Bool) -> Bool {
        error = ""
        note = ""
        let missingPassword = forSave && needsPasswordOnSave && password.isEmpty
        do {
            try profile.validate(passwordRequired: missingPassword, validateNetwork: helper.validate)
            if !password.isEmpty { _ = try profile.packet(password) }
            return true
        } catch {
            self.error = error.localizedDescription
            advancedOpen = editing && (error as? ProfileValidationError)?.advanced == true
            return false
        }
    }
    func save() {
        guard editing, !locked, valid(forSave: true) else { return }
        store(profile, replacement: profile.remembers ? password : "")
    }
    func store(_ p: Profile, replacement: String) {
        let old = original
        let forget = old?.remembers == true && !p.remembers
        access({ vault in
            if p.remembers {
                if !replacement.isEmpty {
                    try vault.put(replacement, for: p)
                } else if let old, old.remembers, old.identity == p.identity {
                    if old.title != p.title { try vault.put(vault.get(old), for: p) }
                } else {
                    throw Vault.Failure.missing
                }
            } else if forget {
                try vault.remove(p.id)
            }
        }) { _ in
            let firstSave = self.profiles.isEmpty
            if let idx = self.profiles.firstIndex(where: { $0.id == p.id }) {
                self.profiles[idx] = p
            } else {
                self.profiles.append(p)
            }
            self.editing = false
            self.returnSelection = nil
            self.advancedOpen = false
            self.profile = p
            self.persist()
            if p.remembers { self.password = "" }
            self.note = p.remembers ? "配置已保存，密码存于本机钥匙串。" : forget ? "配置已保存，已删除钥匙串中的密码。" : "配置已保存。"
            if firstSave { self.note = "配置已保存。点「连接」后将自动检查服务器证书。" }
            self.error = ""
        }
    }

}
