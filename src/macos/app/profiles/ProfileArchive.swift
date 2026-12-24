import Foundation

// Only these fields cross machines. Local identifiers and Keychain state never do.
struct PortableProfile: Codable, Hashable {
    var name, host, port, hub, user, pin, gateway, dns: String
    var insideNetworks: String?, insideDomains: String?
    init(_ p: Profile) {
        name = p.name
        host = p.host
        port = p.port
        hub = p.hub
        user = p.user
        pin = p.pin
        gateway = p.gateway
        dns = p.dns
        insideNetworks = p.insideNetworks
        insideDomains = p.insideDomains
    }
    func local() -> Profile {
        Profile(
            name: name, host: host, port: port, hub: hub, user: user, pin: pin, gateway: gateway, dns: dns,
            insideNetworks: insideNetworks, insideDomains: insideDomains)
    }
}
struct TransferError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
struct ProfileArchive: Codable {
    let format: String
    let version: Int
    let profiles: [PortableProfile]
    private static let formatName = "LanBridgeVPN"
    private static let currentVersion = 3
    static let limit = 4 * 1024 * 1024
    static let maximum = 1000
    static func write(_ profiles: [Profile], to url: URL) throws {
        guard !profiles.isEmpty else { throw TransferError("请至少选择一个配置。") }
        let file = ProfileArchive(
            format: formatName, version: currentVersion, profiles: profiles.map(PortableProfile.init))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(file)
        guard bytes.count <= limit, profiles.count <= maximum else { throw TransferError("配置过多，请分批导出。") }
        try bytes.write(to: url, options: .atomic)
    }
    static func read(_ urls: [URL], validate: (Profile) throws -> Void) throws -> [Profile] {
        var items = [Profile]()
        var remaining = limit
        for url in urls {
            guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else {
                throw TransferError("请选择本地 JSON 配置文件。")
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let bytes = try handle.read(upToCount: remaining + 1) ?? Data()
            remaining -= bytes.count
            guard remaining >= 0 else { throw TransferError("一次最多导入 4 MB，请分批选择文件。") }
            guard let file = try? JSONDecoder().decode(Self.self, from: bytes), file.format == formatName
            else {
                throw TransferError("「\(url.lastPathComponent)」格式不正确，请选择\(Product.name) 导出的 JSON 文件。")
            }
            guard (1...currentVersion).contains(file.version) else { throw TransferError("暂不支持此配置文件版本。") }
            guard !file.profiles.isEmpty else { throw TransferError("「\(url.lastPathComponent)」中没有配置。") }
            guard items.count + file.profiles.count <= maximum else {
                throw TransferError("一次最多导入 1000 条配置。")
            }
            for (index, entry) in file.profiles.enumerated() {
                var p = entry.local()
                if file.version < 3 {
                    p.insideNetworks = nil
                    p.insideDomains = nil
                }
                let origin = "「\(url.lastPathComponent)」第 \(index+1) 条"
                guard
                    ![p.name, p.host, p.port, p.user, p.hub, p.pin, p.gateway].contains(where: {
                        $0.rangeOfCharacter(from: .controlCharacters) != nil
                    })
                else { throw TransferError("\(origin)的字段无效，请检查配置。") }
                do {
                    try p.validate(passwordRequired: false, validateNetwork: validate)
                } catch {
                    throw TransferError("\(origin)：\(error.localizedDescription.prefix(150))")
                }
                items.append(p)
            }
        }
        guard !items.isEmpty else { throw TransferError("没有可导入的配置。") }
        return items
    }
}
struct Transfer: Identifiable {
    let id = UUID()
    let importing: Bool
    let items: [Profile]
    var skipped = 0
    var renamed = Set<UUID>()
    static func plan(_ incoming: [Profile], existing: [Profile]) -> Transfer {
        var titles = Set(existing.map { $0.title.lowercased() })
        var known = Set(existing.map(PortableProfile.init))
        var additions = [Profile]()
        var renamed = Set<UUID>()
        for item in incoming {
            var p = item
            var number = 2
            let base = item.title
            while titles.contains(p.title.lowercased()) && !known.contains(PortableProfile(p)) {
                p.name = "\(base)（\(number)）"
                number += 1
            }
            guard known.insert(PortableProfile(p)).inserted else { continue }
            titles.insert(p.title.lowercased())
            if p.name != item.name { renamed.insert(p.id) }
            additions.append(p)
        }
        return Transfer(
            importing: true, items: additions, skipped: incoming.count - additions.count, renamed: renamed)
    }
}
