import Foundation
import Security

struct Vault {
    static let app = Vault(service: "local.lanbridge.vpn.password")
    let service: String
    private struct Record: Codable {
        let identity: [String]
        let password: String
    }
    enum Failure: LocalizedError {
        case unavailable(OSStatus)
        case missing
        var errorDescription: String? {
            switch self {
            case .missing: return "此配置的密码不可用，请重新输入并保存。"
            case .unavailable(errSecUserCanceled): return "已取消钥匙串授权，请重试。"
            case .unavailable(let code): return "无法访问钥匙串（\(code)），请解锁或允许访问后重试。"
            }
        }
    }
    private func query(_ id: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id.uuidString,
        ]
    }
    func put(_ password: String, for profile: Profile) throws {
        guard !password.isEmpty else { throw Failure.missing }
        let data = try JSONEncoder().encode(Record(identity: profile.identity, password: password))
        let key = query(profile.id)
        let attrs: [String: Any] = [
            kSecValueData as String: data, kSecAttrLabel as String: "\(Product.name) · \(profile.title)",
        ]
        var status = SecItemAdd(key.merging(attrs) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(key as CFDictionary, attrs as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure.unavailable(status) }
    }
    func get(_ profile: Profile) throws -> String {
        var q = query(profile.id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { throw Failure.missing }
        guard status == errSecSuccess else { throw Failure.unavailable(status) }
        guard let bytes = item as? Data,
            let record = try? JSONDecoder().decode(Record.self, from: bytes),
            record.identity == profile.identity, !record.password.isEmpty
        else { throw Failure.missing }
        return record.password
    }
    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.unavailable(status)
        }
    }
}
