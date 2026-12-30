import Foundation
import Security

struct Vault {
    static let app = Vault(service: "local.lanbridge.vpn.password")
    let service: String
    var copyMatching = SecItemCopyMatching
    private struct Record: Codable {
        let identity: [String]
        let password: String
    }
    // Only a connection can reuse this value. Viewing a password always reads the Keychain.
    final class Login {
        let expires = DispatchTime.now() + 15 * 60
        private let id: UUID
        private let identity: [String]
        private let modified: Date?
        private let revision: Data?
        private var bytes: Data
        var password: String { String(decoding: bytes, as: UTF8.self) }

        fileprivate init(_ profile: Profile, password: String, attributes: [String: Any]) {
            id = profile.id
            identity = profile.identity
            modified = attributes[kSecAttrModificationDate as String] as? Date
            revision = attributes[kSecAttrGeneric as String] as? Data
            bytes = Data(password.utf8)
        }
        deinit { bytes.resetBytes(in: bytes.indices) }

        fileprivate func matches(_ profile: Profile, attributes: [String: Any]) -> Bool {
            DispatchTime.now() < expires && profile.remembers && profile.id == id && profile.identity == identity
                && modified != nil && modified == (attributes[kSecAttrModificationDate as String] as? Date)
                && revision == (attributes[kSecAttrGeneric as String] as? Data)
        }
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
            // Keychain timestamps alone may not distinguish two writes in the same second.
            kSecAttrGeneric as String: Data(UUID().uuidString.utf8),
        ]
        var status = SecItemAdd(key.merging(attrs) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(key as CFDictionary, attrs as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure.unavailable(status) }
    }
    private func lookup(_ profile: Profile, includePassword: Bool) throws -> [String: Any] {
        var q = query(profile.id)
        q[kSecReturnAttributes as String] = true
        if includePassword { q[kSecReturnData as String] = true }
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = copyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { throw Failure.missing }
        guard status == errSecSuccess else { throw Failure.unavailable(status) }
        guard let attributes = item as? [String: Any] else { throw Failure.missing }
        return attributes
    }
    func login(_ profile: Profile, reusing previous: Login? = nil) throws -> Login {
        if let previous, try previous.matches(profile, attributes: lookup(profile, includePassword: false)) {
            return previous
        }
        let attributes = try lookup(profile, includePassword: true)
        guard let bytes = attributes[kSecValueData as String] as? Data,
            let record = try? JSONDecoder().decode(Record.self, from: bytes),
            record.identity == profile.identity, !record.password.isEmpty
        else { throw Failure.missing }
        return Login(profile, password: record.password, attributes: attributes)
    }
    func get(_ profile: Profile) throws -> String {
        try login(profile).password
    }
    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure.unavailable(status)
        }
    }
}
