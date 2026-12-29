import Foundation

func verifyTransfer() throws {
    let domain = "local.lanbridge.transfer." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    let vault = Vault(service: domain)
    let dir = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent(domain)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var a = Profile(
        name: "研发中心", host: "vpn.example.org", port: "443", hub: "测试", user: "alice",
        pin: String(repeating: "a", count: 64), gateway: "192.0.2.254", dns: "192.0.2.21")
    a.remembers = true
    defer {
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: domain)
        try? vault.remove(a.id)
    }
    let secret = UUID().uuidString
    try vault.put(secret, for: a)
    let b = Profile(
        name: "实验室", host: "lab.example.org", port: "992", hub: "Lab", user: "bob",
        insideNetworks: "10.32.0.0/16", insideDomains: "lab.example.org")
    var conflict = a
    conflict.id = UUID()
    conflict.host = "second.example.org"
    let multi = dir.appendingPathComponent("多条.json")
    let single = dir.appendingPathComponent("单条.json")
    let invalid = dir.appendingPathComponent("invalid.json")
    try ProfileArchive.write([a, b], to: multi)
    try ProfileArchive.write([conflict], to: single)
    let data = try Data(contentsOf: multi)
    let raw = String(decoding: data, as: UTF8.self)
    try check(
        !raw.contains(secret) && !raw.contains(a.id.uuidString) && !raw.lowercased().contains("password"),
        "credential leaked")
    try check(
        !raw.contains("routes") && !raw.contains("suffix") && !raw.contains("dns_domains"),
        "rules in exported file")
    var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as! [String: Any]
    old["routes"] = "192.0.2.0/24"
    old["suffix"] = "example.org"
    old["default_gateway"] = false
    let legacy = dir.appendingPathComponent("legacy.json")
    try JSONSerialization.data(withJSONObject: ["format": "LanBridgeVPN", "version": 1, "profiles": [old]])
        .write(to: legacy)
    let imported = try ProfileArchive.read([legacy], validate: VPNHelper.bundled.validate)[0]
    defaults.set(try JSONSerialization.data(withJSONObject: [old]), forKey: "connections")
    let fromLocal = Client(defaults: defaults, vault: vault)
    try check(
        try fromLocal.profiles == [a] && vault.get(fromLocal.profiles[0]) == secret,
        "legacy password or id changed")
    for p in [fromLocal.profiles[0], imported, Profile()] {
        let req = try JSONSerialization.jsonObject(with: p.packet("validation")) as! [String: Any]
        try check(
            req["default_gateway"] == nil && (req["intranet_networks"] as? [String]) == []
                && (req["intranet_domains"] as? [String]) == [] && req["routes"] == nil
                && req["dns_domains"] == nil && req["suffix"] == nil, "legacy or new profile leaked rules")
    }
    try check(
        PortableProfile(imported) == PortableProfile(a) && !imported.remembers && imported.id != a.id,
        "legacy archive retained local data")
    let scoped = try JSONSerialization.jsonObject(with: b.packet("validation")) as! [String: Any]
    try check(
        (scoped["intranet_networks"] as? [String]) == ["10.32.0.0/16"]
            && (scoped["intranet_domains"] as? [String]) == ["lab.example.org"]
            && scoped["default_gateway"] == nil, "lost private network scope")
    print("PASS: no default routes or legacy rules; private prefixes and scoped DNS survive transfer")
    let roundtrip = try ProfileArchive.read([multi, single], validate: VPNHelper.bundled.validate)
    try check(
        roundtrip.map(PortableProfile.init) == [a, b, conflict].map(PortableProfile.init)
            && roundtrip.allSatisfy { !$0.remembers } && roundtrip.first?.id != a.id, "round trip fields")
    print("PASS: one/multiple JSON files, all network settings, no keychain references, fresh local IDs")
    defaults.set(try JSONEncoder().encode([a]), forKey: "connections")
    let c = Client(defaults: defaults, vault: vault)
    c.select(a)
    c.edit(a)
    try check(!c.advancedOpen && c.canReuse, "existing profile must open in basic settings")
    c.advancedOpen = true
    c.profile.dns = "invalid"
    c.advancedOpen = false
    c.save()
    try check(
        c.advancedOpen && !c.error.isEmpty && c.profiles == [a],
        "advanced validation must reveal invalid field")
    c.profile.dns = a.dns
    c.advancedOpen = false
    c.save()
    try waitUntil("save collapsed profile") { !c.accessingVault }
    let again = Client(defaults: defaults, vault: vault)
    try check(
        try vault.get(a) == secret && c.ready && again.profiles == [a],
        "collapsed save lost the pin, DNS, gateway or credentials")
    c.edit(a)
    c.profile.port = "8443"
    try check(c.profile.pin.isEmpty && !c.canReuse && c.profiles == [a], "new server reused saved trust")
    c.profile.port = a.port
    try check(c.profile == a && c.canReuse, "restoring original endpoint dropped its identity")
    c.cancelEdit()
    c.edit()
    c.advancedOpen = true
    c.save()
    try check(
        !c.advancedOpen && c.editing && c.password.isEmpty && c.profile == Profile(id: c.profile.id),
        "missing required basic fields must reopen basic settings")
    c.cancelEdit()
    print(
        "PASS: hidden advanced settings, validation routing, saved server identity and complete collapsed save"
    )
    func preview(_ urls: [URL]) throws {
        c.prepareImport(urls)
        try waitUntil("import timeout") { !c.transferring }
    }
    try preview([multi, single])
    try check(
        c.transfer?.skipped == 1 && c.transfer?.renamed.count == 1 && c.profiles == [a] && !c.ready,
        "conflict preview")
    c.transfer = nil
    try check(c.ready && c.profiles == [a], "cancel preview")
    try preview([multi, single])
    let onlyB = c.transfer!.items.first { $0.user == b.user }!
    c.applyImport([onlyB.id])
    try check(c.profiles == [a, onlyB] && c.ready && c.task == nil, "partial import")
    try preview([multi, single])
    c.applyImport(Set(c.transfer!.items.map(\.id)))
    try check(c.profiles.count == 3 && c.profiles.last?.name == "研发中心（2）" && c.profile == a, "collision data")
    try preview([multi, single])
    try check(c.transfer == nil && c.profiles.count == 3 && c.error.isEmpty, "repeat import duplicated")
    let restored = Client(defaults: defaults, vault: vault)
    try check(
        try vault.get(a) == secret && restored.profiles == c.profiles && !restored.ready,
        "untouched password and restart")
    print(
        "PASS: cancel, selected subset, duplicate skip, rename, restart, no auto-connect or local password changes"
    )
    let saved = defaults.data(forKey: "connections")!
    var bad = b
    bad.gateway = "invalid"
    let mal = ProfileArchive(
        format: "LanBridgeVPN", version: 1, profiles: [PortableProfile(b), PortableProfile(bad)])
    for payload in [
        Data("not JSON".utf8), try JSONEncoder().encode(mal),
        try JSONEncoder().encode(
            ProfileArchive(format: "LanBridgeVPN", version: 99, profiles: [PortableProfile(b)])),
        Data(repeating: 0, count: ProfileArchive.limit + 1),
    ] {
        try payload.write(to: invalid)
        try preview([single, invalid])
        try check(
            !c.error.isEmpty && c.transfer == nil && defaults.data(forKey: "connections") == saved,
            "malformed input wrote changes")
    }
    print("PASS: invalid gateways, corrupt, oversized and unsupported files leave settings intact")
}

func verifyAppSwap() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at: root) }
    let installed = root.appendingPathComponent("应用程序/岚桥 VPN.app")
    let staged = root.appendingPathComponent("准备更新/岚桥 VPN.app")
    func makeApp(_ url: URL, _ version: String) throws {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        try Data(version.utf8).write(to: url.appendingPathComponent("version"))
    }
    try makeApp(installed, "old")
    try makeApp(staged, "new")
    func version(_ url: URL) throws -> String {
        try String(contentsOf: url.appendingPathComponent("version"), encoding: .utf8)
    }
    var attempted = false
    do {
        _ = try AppInstaller.swapAndLaunch(staged, target: installed, existing: true) {
            attempted = try version(installed) == "new"
            throw TestFailure("simulated launch error")
        }
    } catch { /* A failed launch must restore the original. */ }
    try check(try attempted && version(installed) == "old" && version(staged) == "new", "failed rollback")
    let cancelled = NSError(domain: NSOSStatusErrorDomain, code: -128)
    let result = try AppInstaller.swapAndLaunch(staged, target: installed, existing: true) {
        throw cancelled
    }
    try check(try result == .cancelled && version(installed) == "new" && version(staged) == "old",
              "cancelled first open must keep both versions available")
    let next = root.appendingPathComponent("next.app")
    try makeApp(next, "next")
    let removed = try? AppInstaller.swapAndLaunch(next, target: installed, existing: true) {
        try fm.removeItem(at: installed)
        throw cancelled
    }
    try check(try removed == nil && version(installed) == "new" && !fm.fileExists(atPath: next.path),
              "lost existing client when new app was removed")
    try makeApp(next, "next")
    let opened = try AppInstaller.swapAndLaunch(next, target: installed, existing: true) {}
    try check(try opened == .opened && version(installed) == "next" && version(next) == "new", "failed replacement")
    print("PASS: application replacement, cancelled first open, removal and rollback on launch failure")
}
