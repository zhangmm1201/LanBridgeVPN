import Foundation
import Security

struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}
func check(_ condition: Bool, _ msg: String) throws { if !condition { throw TestFailure(msg) } }
func waitUntil(_ msg: String, _ test: () -> Bool) throws {
    let limit = Date(timeIntervalSinceNow: 8)
    while !test() && Date() < limit { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
    try check(test(), msg)
}
func didFail(_ action: () throws -> String) -> Bool {
    do {
        _ = try action()
        return false
    } catch { return true }
}
func verify() throws {
    let domain = "local.lanbridge.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    var vault = Vault(service: domain)
    var passwordReads = 0
    vault.copyMatching = { query, result in
        if (query as NSDictionary)[kSecReturnData] as? Bool == true { passwordReads += 1 }
        return SecItemCopyMatching(query, result)
    }
    var a = Profile()
    a.name = "A"
    a.user = "test"
    a.hub = "office"
    a.host = "vpn.example.org"
    a.port = "443"
    var ids = [a.id]
    defer {
        for id in ids { try? vault.remove(id) }
        defaults.removePersistentDomain(forName: domain)
    }
    let legacy = try JSONEncoder().encode([a])
    try check(!String(decoding: legacy, as: UTF8.self).contains("rememberPassword"), "old schema")
    defaults.set(legacy, forKey: "connections")
    let c = Client(defaults: defaults, vault: vault)
    try check(c.profiles == [a] && !c.ready && !c.editing && !c.saved, "old profiles shown without selection")
    c.connect()
    try check(c.task == nil && !c.askPassword, "cannot auto-connect")
    c.select(a)
    try check(c.ready && c.task == nil, "select without connecting")
    c.edit()
    try check(
        c.profile == Profile(id: c.profile.id) && !c.profile.remembers && c.password.isEmpty && !c.ready,
        "blank profile")
    c.save()
    try check(c.editing && !c.error.isEmpty && c.profiles == [a], "blank validation")
    c.profile.host = "draft.example.org"
    c.password = UUID().uuidString
    c.cancelEdit()
    try check(c.ready && c.profile == a && c.password.isEmpty && !c.editing, "cancel add")
    print("PASS: unselected launch, list selection, blank new profile, validation and cancel")
    let first = "A " + UUID().uuidString + " 密码\" "
    do {
        let client = Client(defaults: defaults, vault: vault)
        var sample = a
        sample.user = "reconnect-sample"
        client.profiles = [sample]
        client.select(sample)
        client.password = first
        var transitions: [StateText] = []
        var firstSession: [Date] = []
        var clearedLink = false
        client.notify = { [weak client] state in
            transitions.append(state)
            if let client, client.link?.device == "A" { firstSession.append(client.started) }
            if state == .reconnecting { clearedLink = client?.link == nil && client?.busy == true }
        }
        client.connect()
        try waitUntil("reconnect timeout") { client.link?.device == "new" }
        try check(firstSession.count == 3 && Set(firstSession).count == 1, "gateway status lost the link or reset its timer")
        try check(clearedLink && transitions.suffix(5) == [.online, .gatewaySilent, .online, .reconnecting, .online], "reconnect did not update the link")
        client.stop()
        try waitUntil("stop after reconnect") { !client.busy }
    }
    let second = "B " + UUID().uuidString
    let updated = "A " + UUID().uuidString
    func saved(_ c: Client) throws {
        try waitUntil("saving time out") { !c.accessingVault }
        try check(c.error.isEmpty, "save error: " + c.error)
    }
    func connected(_ expected: String) throws {
        try waitUntil("connect timed out") { !c.accessingVault && (c.stage == .online || c.stage == .idle) }
        try check(c.stage == .online && c.link?.device == expected, "wrong password used, " + c.error)
        let active = c.profile
        c.edit()
        c.remove(active)
        c.select(a)
        try check(!c.editing && c.profile == active && c.saved, "edit locked while connected")
        c.stop()
        try waitUntil("disconnect timeout") { c.stage == .idle }
    }
    func prompt() throws {
        c.connect()
        try waitUntil("password prompt") { c.askPassword }
        try check(!c.ready && c.task == nil, "password required")
    }
    try prompt()
    c.submitPassword("", remember: true)
    try check(c.askPassword && c.task == nil, "empty password blocked")
    c.submitPassword(first, remember: false)
    try connected("A")
    try check(!c.profile.remembers && didFail({ try vault.get(a) }) && c.password.isEmpty, "one use only")
    a = c.profile
    try check(a.systemTrust == true && a.pin.isEmpty, "system trust not retained")
    c.edit(a)
    c.profile.remembers = true
    c.password = first
    c.save()
    try saved(c)
    a = c.profile
    try check(
        try vault.get(a) == first && c.password.isEmpty && c.canReuse && c.ready && !c.editing, "save to list"
    )
    var viewed = false
    c.edit(a)
    c.viewSavedPassword { viewed = $0 == first }
    try saved(c)
    try check(viewed && !c.changed && c.password.isEmpty, "reading the saved password edited the draft")
    viewed = false
    c.password = updated
    c.viewSavedPassword { _ in viewed = true }
    try saved(c)
    try check(!viewed && c.password == updated, "stored password shown over a replacement")
    c.password = ""
    c.profile.user = "different"
    c.viewSavedPassword { _ in viewed = true }
    try saved(c)
    try check(try !viewed && vault.get(a) == first, "saved password shown for a different identity")
    c.cancelEdit()
    print(
        "PASS: viewing a saved password leaves the draft and keychain unchanged, respects replacement and identity"
    )
    c.edit(a, copy: true)
    ids.append(c.profile.id)
    try check(
        c.profile.id != a.id && !c.profile.remembers && !c.canReuse && c.password.isEmpty,
        "copy inherited secret")
    c.profile.name = "B"
    c.save()
    try check(
        c.editing && c.error.contains("密码") && !c.accessingVault && c.profiles == [a]
            && Client(defaults: defaults, vault: vault).profiles == [a],
        "copy saved without a password")
    c.password = second
    c.save()
    try saved(c)
    try check(
        c.profile.name == "B" && c.ready && c.task == nil && !c.askPassword && c.password == second
            && didFail({ try vault.get(c.profile) }),
        "save selects but does not connect")
    let copy = c.profile
    c.select(a)
    c.select(copy)
    try check(c.password.isEmpty, "switching profiles kept a one-use password")
    try prompt()
    c.submitPassword("reject" + UUID().uuidString, remember: true)
    try waitUntil("rejection") { c.stage == .idle && !c.accessingVault }
    try check(
        !c.profile.remembers && !c.error.isEmpty && didFail({ try vault.get(c.profile) }),
        "failure stored password")
    try prompt()
    c.submitPassword(second, remember: true)
    try connected("B")
    let b = c.profile
    try check(
        try vault.get(b) == second && (try vault.get(a)) == first && c.profiles.count == 2, "two credentials")
    print(
        "PASS: password dialog, single-use password, isolated copy, rejected login and successful-login autosave"
    )
    c.select(a)
    c.edit(b)
    c.profile.name = "discarded"
    c.cancelEdit()
    try check(c.profile == a && c.profiles == [a, b], "restore original selection on cancel")
    c.connect()
    try connected("A")
    let reads = passwordReads
    c.connect()
    try connected("A")
    try check(passwordReads == reads && c.password.isEmpty, "reconnect requested Keychain password again")
    c.edit(a)
    viewed = false
    c.viewSavedPassword { viewed = $0 == first }
    try saved(c)
    try check(viewed && passwordReads == reads + 1, "password display reused a connection credential")
    c.cancelEdit()
    try vault.put(second, for: a)
    c.connect()
    try connected("B")
    try vault.remove(a.id)
    try prompt()
    c.askPassword = false
    try vault.put(first, for: a)
    c.connect()
    try connected("A")
    let beforeSwitch = passwordReads
    c.select(b)
    c.select(a)
    c.connect()
    try connected("A")
    try check(passwordReads == beforeSwitch + 1, "switching profiles retained the password")
    print("PASS: reconnect avoids password access and respects Keychain changes and deletion")
    c.select(b)
    c.connect()
    try connected("B")
    c.edit(a)
    c.password = updated
    c.save()
    try saved(c)
    try check(try vault.get(a) == updated && (try vault.get(b)) == second, "independent update")
    let prefs = String(decoding: defaults.data(forKey: "connections")!, as: UTF8.self)
    try check(
        ![first, second, updated].contains(where: prefs.contains) && !prefs.contains("\"password\""),
        "plaintext settings")
    defaults.synchronize()
    let child = Process()
    child.executableURL = Bundle.main.executableURL!
    child.arguments = ["--reload", domain]
    try child.run()
    child.waitUntilExit()
    try check(child.terminationStatus == 0, "relaunch failed")
    print("PASS: switching, failed login, replacement, independent restart, no plaintext in preferences")
    for key in [\Profile.host, \Profile.port, \Profile.hub, \Profile.user, \Profile.pin] {
        c.edit(a)
        c.password = first
        c.profile[keyPath: key] += "1"
        try check(
            c.password.isEmpty && !c.canReuse && didFail({ try vault.get(c.profile) }), "identity mismatch")
        c.cancelEdit()
    }
    c.edit(a)
    c.profile.name = "renamed"
    c.save()
    try saved(c)
    a = c.profile
    try check(try vault.get(a) == updated, "rename")
    c.edit(a)
    c.profile.remembers = false
    c.save()
    try saved(c)
    a = c.profile
    try check(didFail({ try vault.get(a) }) && (try vault.get(b)) == second, "uncheck")
    c.remove(b)
    try saved(c)
    try check(c.profiles.count == 1 && c.profile.id == a.id && didFail({ try vault.get(b) }), "delete")
    print("PASS: identity guards, rename, forget and delete; both temporary items removed")
    c.edit(a)
    c.profile.remembers = true
    c.password = updated
    c.save()
    try saved(c)
    try vault.remove(a.id)
    c.connect()
    try waitUntil("missing secret") { !c.accessingVault && c.askPassword }
    try check(!c.error.isEmpty && c.task == nil && c.askPassword, "missing secret connected")
    c.askPassword = false
    c.remove(c.profile)
    try saved(c)
    try check(c.profiles.isEmpty && !c.ready && !c.editing, "deleted last item")
    print("PASS: missing credential opens dialog; deleting last row returns to empty list")
    var local = Profile(name: "Local", host: "self.example.org", port: "992", hub: "Lab", user: "test")
    local.remembers = true
    ids.append(local.id)
    try vault.put(first, for: local)
    c.profiles = [local]
    c.select(local)
    c.connect()
    c.stop()
    try waitUntil("cancel probe") { !c.busy }
    try check(try c.profile == local && c.task == nil && vault.get(local) == first, "cancel changed identity")
    try vault.put("reject", for: local)
    c.connect()
    try waitUntil("rejected first login") { !c.busy && !c.accessingVault && !c.error.isEmpty }
    try check(try c.profile == local && vault.get(local) == "reject", "failed login saved trust")
    try vault.put(first, for: local)
    c.connect()
    try connected("A")
    let trusted = c.profile
    try check(
        try trusted.pin == String(repeating: "c", count: 64) && vault.get(trusted) == first
            && didFail({ try vault.get(local) }), "pin binding")
    c.edit(trusted)
    c.profile.name = "Renamed"
    try check(c.profile.pin == trusted.pin && c.canReuse, "rename detached the trusted identity")
    c.profile.host = "other.example.org"
    try check(c.profile.pin.isEmpty && !c.canReuse, "changing host kept a stale pin")
    c.cancelEdit()
    try check(c.profile == trusted && c.canReuse, "cancel failed to restore pin and password binding")
    let restored = Client(defaults: defaults, vault: vault)
    try check(restored.profiles == [trusted], "first trust not persisted")
    c.connect()
    try connected("A")
    var different = trusted
    different.pin = String(repeating: "b", count: 64)
    different.remembers = false
    c.profiles = [different]
    c.profile = different
    c.password = first
    c.connect()
    try waitUntil("pin mismatch") { !c.busy }
    try check(
        !c.error.isEmpty && c.profile == different && !c.askPassword,
        "replaced changed pin")
    print(
        "PASS: first trust, cancellation, rejected login, saved password, reconnect and changed pin blocked")
    let freshID = domain + ".first"
    let freshDefaults = UserDefaults(suiteName: freshID)!
    defer { freshDefaults.removePersistentDomain(forName: freshID) }
    let fresh = Client(defaults: freshDefaults, vault: vault)
    fresh.edit()
    ids.append(fresh.profile.id)
    fresh.enterServer(" self.example.org:992 ")
    try check(fresh.profile.host == "self.example.org" && fresh.profile.port == "992", "pasted address")
    fresh.save()
    try check(fresh.editing && fresh.error.contains("HUB"), "missing HUB guidance")
    fresh.profile.hub = "Lab"
    fresh.profile.user = "test"
    for remember in [false, true] {
        fresh.profile.remembers = remember
        fresh.advancedOpen = true
        fresh.save()
        try check(
            fresh.editing && !fresh.advancedOpen && fresh.error.contains("密码") && !fresh.accessingVault
                && fresh.profiles.isEmpty && freshDefaults.data(forKey: "connections") == nil
                && didFail({ try vault.get(fresh.profile) }),
            "new profile accepted an empty password, remember=\(remember)")
    }
    fresh.profile.remembers = false
    fresh.password = first
    fresh.save()
    try saved(fresh)
    try check(
        fresh.ready && fresh.profile.name.isEmpty && fresh.password == first && fresh.task == nil
            && didFail({ try vault.get(fresh.profile) }),
        "optional name and one-use password")
    fresh.connect()
    try waitUntil("new user's first login") { (fresh.stage == .online && !fresh.accessingVault) || fresh.askPassword }
    try check(!fresh.askPassword && fresh.link?.device == "A", "first login did not use the entered password")
    fresh.stop()
    try waitUntil("new user's disconnect") { !fresh.busy }
    try check(
        fresh.profile.pin == String(repeating: "c", count: 64) && !fresh.profile.remembers && fresh.password.isEmpty
            && didFail({ try vault.get(fresh.profile) }),
        "first user secret persisted")
    let imported = Client(defaults: freshDefaults, vault: vault)
    imported.profiles = []
    imported.transfer = Transfer(importing: true, items: [fresh.profile])
    imported.applyImport([fresh.profile.id])
    try check(
        imported.ready && !imported.busy && !imported.askPassword,
        "single first import must select, not connect")
    imported.connect()
    try check(
        imported.task == nil && imported.askPassword, "imported pin did not skip first-use discovery")
    print(
        "PASS: required password with either remember setting, one-use login after first trust and trusted import"
    )
}
do {
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--reload" {
        let domain = CommandLine.arguments[2]
        let v = Vault(service: domain)
        let c = Client(defaults: UserDefaults(suiteName: domain)!, vault: v)
        try check(
            c.profiles.count == 2 && !c.saved && !c.ready && c.password.isEmpty, "unselected list on relaunch"
        )
        for p in c.profiles { try check(try v.get(p).hasPrefix(p.name + " "), "reopen") }
    } else {
        try verifyAppSwap()
        try verifyTransfer()
        try verify()
    }
} catch {
    print("FAIL:", error)
    exit(1)
}
