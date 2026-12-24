import Foundation

extension Profile {
    func packet(_ password: String) throws -> Data {
        guard !password.isEmpty, password.utf8.count <= 8192 else { throw ProfileValidationError("请输入有效的 VPN 密码。") }
        let json: [String: Any] = [
            "server": server, "hub": hub.clean, "user": user.clean, "password": password,
            "cert_sha256": pin.components(separatedBy: .whitespacesAndNewlines).joined(),
            "gateway": gateway.clean, "dns": dns.parts,
            "intranet_networks": (insideNetworks ?? "").parts,
            "intranet_domains": (insideDomains ?? "").parts,
        ]
        let bytes = try JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes])
        guard bytes.count <= 32768 else { throw ProfileValidationError("连接信息过长，请减少配置项。") }
        return bytes + Data([10])
    }

}
