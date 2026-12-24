import Foundation

struct ProfileValidationError: LocalizedError {
    let message: String
    let advanced: Bool
    var errorDescription: String? { message }
    init(_ message: String, advanced: Bool = false) {
        self.message = message
        self.advanced = advanced
    }
}

extension Profile {
    mutating func enterServer(_ text: String) {
        // Split a pasted address without guessing a port or overriding a different one.
        let parts = text.clean.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, !parts[0].isEmpty, !parts[0].contains("/"),
            !host.contains(":"), !parts[1].isEmpty, parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
            port.clean.isEmpty || port.clean == parts[1]
        {
            host = String(parts[0])
            port = String(parts[1])
        } else {
            host = text
        }
    }
    func validate(passwordRequired: Bool, validateNetwork: (Profile) throws -> Void) throws {
        let fields = [name, self.host, self.port, hub, user, pin, gateway, dns, insideNetworks ?? "", insideDomains ?? ""]
        guard fields.allSatisfy({ $0.utf16.count <= 4096 }) else {
            throw ProfileValidationError("配置字段过长，请减少配置项。")
        }
        let host = self.host.clean
        let port = self.port.clean
        guard !host.isEmpty else { throw ProfileValidationError("请填写 VPN 服务器的 IP 地址或主机名。") }
        guard !host.contains("/") else { throw ProfileValidationError("服务器只填 IP 地址或主机名，不含网址前缀或路径。") }
        guard host.filter({ $0 == ":" }).count != 1 else {
            throw ProfileValidationError("请把地址和端口分开填写，并核对端口号。")
        }
        guard !port.isEmpty else { throw ProfileValidationError("请填写管理员提供的 VPN 端口。") }
        guard port.allSatisfy({ $0.isASCII && $0.isNumber }), let n = UInt16(port), n > 0 else {
            throw ProfileValidationError("端口应为 1 到 65535 之间的整数。")
        }
        guard !hub.clean.isEmpty else { throw ProfileValidationError("请填写虚拟 HUB 名称，可向 VPN 管理员获取。") }
        guard !user.clean.isEmpty else { throw ProfileValidationError("请填写 VPN 用户名。") }
        if passwordRequired { throw ProfileValidationError("请输入 VPN 密码。") }
        try validateNetwork(self)
    }
}
