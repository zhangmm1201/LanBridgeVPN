import Foundation

extension Client {
    func showCertificate() {
        guard editing, advancedOpen, !locked else { return }
        certificateDraft = profile.pin
        candidate = ""
        certificateError = ""
        editingCertificate = true
    }
    func finishCertificate(apply: Bool) {
        guard editingCertificate, !fetching, !askPin else { return }
        if apply && profile.pin != certificateDraft {
            let pin = certificateDraft.filter { !$0.isWhitespace && $0 != ":" }.lowercased()
            guard
                certificateDraft.clean.isEmpty
                    || (pin.count == 64 && pin.allSatisfy { $0.isASCII && $0.isHexDigit })
            else {
                certificateError = "SHA-256 指纹应为 64 个十六进制字符。"
                return
            }
            let hadPassword = canReuse || !password.isEmpty
            profile.pin = pin
            error = ""
            if hadPassword && !canReuse && password.isEmpty {
                note = "证书验证已更改，请在基础设置中重新输入密码。"
            } else {
                note = pin.isEmpty ? "将使用系统证书验证。" : "证书指纹已更新，请保存配置。"
            }
        }
        editingCertificate = false
        certificateDraft = ""
        certificateError = ""
        candidate = ""
    }
    func inspect() {
        guard editingCertificate, !fetching, !askPin else { return }
        let target = profile.server
        guard !profile.host.clean.isEmpty, let port = UInt16(profile.port.clean), port > 0 else {
            certificateError = "请先在基础设置中填写服务器地址和端口。"
            return
        }
        fetching = true
        certificateError = ""
        DispatchQueue.global().async {
            let result = try? self.helper.fingerprint(target)
            DispatchQueue.main.async {
                self.fetching = false
                guard self.editingCertificate, self.profile.server == target else { return }
                guard let (ok, fp) = result, ok, fp.count == 64 else {
                    self.certificateError = result?.1 ?? "无法读取证书。"
                    return
                }
                self.candidate = fp
                self.askPin = true
            }
        }
    }

}
