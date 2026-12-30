import AppKit
import Combine
import Security

let domain = "local.lanbridge.menu.test." + UUID().uuidString
let settings = UserDefaults(suiteName: domain)!
var passwordReads = 0
var store = Vault(service: domain)
store.copyMatching = { query, result in
    if (query as NSDictionary)[kSecReturnData] as? Bool == true { passwordReads += 1 }
    return SecItemCopyMatching(query, result)
}
let app = NSApplication.shared
let d = AppDelegate(client: Client(defaults: settings, vault: store))
app.setActivationPolicy(.accessory)
app.delegate = d
struct Issue: Error { var reason: String }
func verify(_ cond: Bool, _ msg: String) throws { if !cond { throw Issue(reason: msg) } }
func waitFor(_ msg: String, _ condition: () -> Bool) throws {
    let limit = Date(timeIntervalSinceNow: 5)
    while !condition(), Date() < limit { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)) }
    try verify(condition(), msg)
}
func checkMenu() throws {
    let c = d.client
    try verify(d.networkStore != nil, "network change notifications not available")
    guard let window = d.window else { throw Issue(reason: "no main window after launch") }
    guard let item = d.item, let button = item.button, let menu = item.menu else {
        throw Issue(reason: "no status item")
    }
    func labels() -> [String] {
        d.menuNeedsUpdate(menu)
        return menu.items.map(\.title)
    }
    func click(_ label: String) throws {
        d.menuNeedsUpdate(menu)
        let i = menu.indexOfItem(withTitle: label)
        try verify(i >= 0 && menu.items[i].isEnabled, "absent or disabled: " + label)
        menu.performActionForItem(at: i)
    }
    func closeWindow() throws {
        window.performClose(nil)
        try verify(!window.isVisible && d.item === item && item.isVisible, "close changed item")
    }
    let finish = Timer(timeInterval: 0.25, repeats: false) { _ in menu.cancelTracking() }
    RunLoop.main.add(finish, forMode: .eventTracking)
    RunLoop.main.add(finish, forMode: .default)
    button.performClick(nil)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.32))
    try verify(menu.item(withTitle: "新增配置…") != nil, "menu did not populate when the status button opened")
    try verify(
        c.profiles.isEmpty && labels().contains("新增配置…") && labels().contains("退出岚桥 VPN"), "initial menu")
    try verify(
        !d.applicationShouldTerminateAfterLastWindowClosed(app) && item.isVisible
            && button.image?.isTemplate == true && button.toolTip?.contains("未连接") == true, "idle icon")
    try verify(labels().contains("检查更新…"), "update menu missing")
    let updates = UpdateController(helper: c.helper, current: "0.9.9")
    updates.start(window: window) { true }
    try waitFor("update sheet did not appear") { window.attachedSheet != nil }
    func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
    let sheet = views(window.attachedSheet!.contentView!)
    let text = sheet.compactMap { ($0 as? NSTextField)?.stringValue }.joined()
    let actions = sheet.compactMap { $0 as? NSButton }
    try verify(text.contains("0.9.10") && text.contains("更新弹窗示例") &&
        actions.contains { $0.title == "下载更新" }, "release notes or download missing")
    actions.first { $0.title == "稍后" }?.performClick(nil)
    try waitFor("update sheet did not close") { window.attachedSheet == nil }
    updates.check(manual: true)
    try waitFor("reopen update sheet") { window.attachedSheet != nil }
    let download = views(window.attachedSheet!.contentView!).compactMap { $0 as? NSButton }
    var states = [UpdateController.Phase]()
    let observation = updates.$phase.sink { states.append($0) }
    download.first { $0.title == "下载更新" }?.performClick(nil)
    try waitFor("download did not finish") { window.attachedSheet == nil && updates.phase == .ready }
    try verify(states.contains(.downloading(53)), "missing progress from helper")
    observation.cancel()
    updates.cancel()
    print("PASS: release notes, defer, dismiss on download, progress and install readiness")
    try closeWindow()
    try click("新增配置…")
    try verify(window.isVisible && c.editing && !labels().contains("新增配置…"), "new from menu")
    c.profile.name = "draft"
    try closeWindow()
    try click("打开岚桥 VPN")
    try verify(c.changed && c.profile.name == "draft" && window.isVisible, "draft lost")
    c.cancelEdit()
    print("PASS: idle item, close and reopen, new profile, edited draft retained")
    var a = Profile(name: "办公", host: "vpn.example.org", port: "443", hub: "office", user: "test")
    a.remembers = true
    var b = a
    b.id = UUID()
    b.remembers = false
    b.user = "lab"
    b.name = "实验室"
    defer {
        try? store.remove(a.id)
        settings.removePersistentDomain(forName: domain)
    }
    c.profiles = [a, b]
    // A pre-upgrade item has no revision marker or saved trust decision.
    let legacy: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: domain,
        kSecAttrAccount as String: a.id.uuidString,
        kSecValueData as String: try JSONSerialization.data(withJSONObject: [
            "identity": a.identity, "password": "A " + UUID().uuidString,
        ]),
    ]
    try verify(SecItemAdd(legacy as CFDictionary, nil) == errSecSuccess, "legacy Keychain entry")
    let entries = labels()
    try verify(entries.contains("办公") && entries.contains("实验室"), "missing profiles")
    let old = menu.item(withTitle: "实验室")!
    c.profiles = [a]
    d.quickConnect(old)
    try verify(!c.askPassword && c.task == nil && !labels().contains("实验室"), "deleted item ran")
    c.profiles = [a, b]
    c.edit(a)
    d.quickConnect(old)
    try verify(c.editing && !labels().contains("实验室") && !c.askPassword, "edit lock")
    c.cancelEdit()
    c.chooseExport()
    d.quickConnect(old)
    try verify(!labels().contains("办公") && !c.askPassword, "export lock")
    c.transfer = nil
    for stage in [StateText.checking, .auth, .connecting, .reconnecting, .online, .gatewaySilent, .closing, .idle] {
        c.state(stage)
        try verify(
            d.item === item && item.isVisible && button.image?.isTemplate == true
                && button.toolTip?.contains(stage.rawValue) == true, "icon: " + stage.rawValue)
        if stage == .auth || stage == .connecting || stage == .reconnecting { try verify(labels().contains("取消连接"), "cancel missing") }
        if stage == .gatewaySilent { try verify(labels().contains("断开连接"), "gateway warning hid disconnect") }
        if stage == .closing {
            try verify(!labels().contains("取消连接") && !labels().contains("断开连接"), "stop during closing")
        }
    }
    print("PASS: dynamic menu, status icons, delete, edit and export guards")
    try closeWindow()
    try click("办公")
    try waitFor("quick connect") { c.stage == .online && !c.accessingVault }
    try verify(
        c.profile.id == a.id && !window.isVisible && labels().contains("断开连接") && !labels().contains("实验室"),
        "online state")
    guard let firstHelper = c.task else { throw Issue(reason: "no network helper") }
    let start = c.started
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
    try waitFor("wake did not request a network check") { c.stage == .gatewaySilent }
    try verify(c.task === firstHelper && c.started == start && passwordReads == 1, "wake restarted session")
    try click("断开连接")
    try waitFor("disconnect") { !c.busy }
    try verify(
        d.item === item && item.isVisible && !window.isVisible && labels().contains("实验室"),
        "disconnect opened window")
    for sleep in [false, true] {
        if sleep {
            NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: nil)
        }
        try click("办公")
        try waitFor("quick reconnect") { c.stage == .online && !c.accessingVault }
        try verify(passwordReads == (sleep ? 2 : 1), "unexpected password reads on reconnect, sleep=\(sleep)")
        try verify((c.task === firstHelper) == !sleep, "unexpected helper reuse, sleep=\(sleep)")
        try click("断开连接")
        try waitFor("disconnect again") { !c.busy }
    }
    try waitFor("old helper did not exit after sleep") { !firstHelper.isRunning }
    print("PASS: quick reconnect reuses the password and network helper only until sleep")
    try click("实验室")
    try waitFor("password prompt invisible") { window.isVisible && c.askPassword && c.profile.id == b.id }
    c.askPassword = false
    try waitFor("sheet dismissal") { window.attachedSheet == nil && labels().contains("办公") }
    try closeWindow()
    try store.put("reject " + UUID().uuidString, for: a)
    try click("办公")
    try waitFor("error attention") { !c.error.isEmpty && window.isVisible && !c.busy }
    try closeWindow()
    try store.remove(a.id)
    try click("办公")
    try waitFor("missing entry attention") { c.askPassword && window.isVisible && !c.accessingVault }
    print(
        "PASS: background connect, disconnect stays hidden, password prompt, failed login and missing Keychain entry bring back the window"
    )
    c.askPassword = false
    try waitFor("password sheet dismissed") { window.attachedSheet == nil && labels().contains("办公") }
    b.host = "self.example.org"
    b.port = "992"
    c.profiles = [b]
    try closeWindow()
    try click("实验室")
    try waitFor("first use should only ask for the password") {
        window.isVisible && c.askPassword && window.attachedSheet != nil
    }
    try verify(c.profile == b && !labels().contains("实验室"), "saved identity before login")
    c.submitPassword("A " + UUID().uuidString, remember: false)
    try waitFor("first login") { c.stage == .online && !c.accessingVault && window.attachedSheet == nil }
    try verify(c.profile.pin.count == 64, "first login did not save the server identity")
    try click("断开连接")
    try waitFor("disconnect first login") { !c.busy }
    print("PASS: first use from menu only asks for the password, then connects automatically")
}
// A cold Rosetta launch may enter the run loop before the delegate creates its window.
let launchObserver = NotificationCenter.default.addObserver(
    forName: NSApplication.didFinishLaunchingNotification, object: app, queue: .main
) { _ in
    _ = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { _ in
        do {
            try checkMenu()
            exit(0)
        } catch {
            print("FAIL", error, d.client.stage, d.client.accessingVault, d.client.error)
            exit(1)
        }
    }
}
app.run()
