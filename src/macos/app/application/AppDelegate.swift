import AppKit
import SwiftUI
import SystemConfiguration

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let client: Client
    init(client: Client) {
        self.client = client
        super.init()
    }
    var window: NSWindow!
    private(set) var item: NSStatusItem?
    private var trackingMenu = false
    private(set) var networkStore: SCDynamicStore?
    private lazy var updates = UpdateController(helper: client.helper)
    func applicationDidFinishLaunching(_ n: Notification) {
        let menu = NSMenu()
        let application = NSMenu()
        let edit = NSMenu()
        menu.addItem(withTitle: Product.name, action: nil, keyEquivalent: "").submenu = application
        application.addItem(
            withTitle: "关于\(Product.name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        application.addItem(withTitle: "检查更新…", action: #selector(checkUpdates), keyEquivalent: "").target = self
        application.addItem(.separator())
        application.addItem(
            withTitle: "隐藏\(Product.name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        application.addItem(
            withTitle: "退出\(Product.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        )
        menu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        for (t, s, k) in [
            ("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"),
            ("全选", "selectAll:", "a"),
        ] { edit.addItem(withTitle: t, action: NSSelectorFromString(s), keyEquivalent: k) }
        let windows = NSMenu()
        menu.addItem(withTitle: "窗口", action: nil, keyEquivalent: "").submenu = windows
        windows.addItem(withTitle: "打开\(Product.name)", action: #selector(show), keyEquivalent: "").target =
            self
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = menu
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 550),
            styleMask: [.titled, .miniaturizable, .closable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window = w
        w.title = Product.name
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.delegate = self
        let host = NSHostingView(rootView: MainView(c: client, updates: updates))
        host.sizingOptions = []
        w.contentView = host
        w.setContentSize(NSSize(width: 560, height: 550))
        w.center()
        #if PREVIEW
            render(host)
            return
        #else
            let statusMenu = NSMenu()
            statusMenu.autoenablesItems = false
            statusMenu.delegate = self
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item?.menu = statusMenu
            for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                         NSWorkspace.sessionDidResignActiveNotification] {
                NSWorkspace.shared.notificationCenter.addObserver(
                    self, selector: #selector(clearLogin), name: name, object: nil)
            }
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(clearLogin), name: Notification.Name("com.apple.screenIsLocked"),
                object: nil)
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
            watchNetwork()
            client.notify = { [weak self] s in self?.refresh(s) }
            client.needsAttention = { [weak self] in
                guard let self else { return }
                if !window.isVisible || window.isMiniaturized || NSApp.isHidden || !NSApp.isActive { show() }
            }
            refresh(client.stage)
            show()
            updates.client = client
            updates.start(window: w) { [weak self] in
                guard let self else { return false }
                return !client.editing && (canStart || client.stage.hasTunnel)
            }
        #endif
    }
    @objc private func clearLogin(_ notification: Notification) { client.endAuthorization() }
    @objc private func didWake(_ notification: Notification) { client.checkNetwork() }

    private func watchNetwork() {
        let patterns = [
            "State:/Network/Global/(IPv4|IPv6|DNS)",
            "State:/Network/Interface/[^/]+/(Link|IPv4|IPv6)",
            "State:/Network/Service/lanbridge-utun[0-9]+/DNS",
        ]
        guard let store = SCDynamicStoreCreate(nil, "LanBridgeVPN" as CFString, { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.client.checkNetwork() }
        }, nil),
            SCDynamicStoreSetNotificationKeys(store, nil, patterns as CFArray),
            SCDynamicStoreSetDispatchQueue(store, .main)
        else { return }
        networkStore = store
    }
    @objc func checkUpdates() {
        show()
        updates.check(manual: true)
    }
    func windowDidBecomeKey(_ notification: Notification) {
        updates.presentIfReady()
    }
    @objc func show() {
        if NSApp.isHidden { NSApp.unhide(nil) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    private var canStart: Bool {
        !client.locked && !client.editing && window.attachedSheet == nil && NSApp.modalWindow == nil
    }
    @objc func quickConnect(_ sender: NSMenuItem) {
        guard canStart, let id = sender.representedObject as? UUID,
            let current = client.profiles.first(where: { $0.id == id })
        else { return }
        client.select(current)
        client.connect()
    }
    @objc func addProfile() {
        guard canStart else { return }
        show()
        client.edit()
    }
    @objc func stop() { client.stop() }
    func menuWillOpen(_ menu: NSMenu) { trackingMenu = true }
    func menuDidClose(_ menu: NSMenu) { trackingMenu = false }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult func row(_ title: String, action: Selector? = nil, symbol: String? = nil)
            -> NSMenuItem
        {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = action != nil
            if let symbol { entry.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            return entry
        }
        let stage = client.stage
        row("\(Product.name) · " + stage.rawValue)
        if client.busy {
            row(menuTitle(client.profile.title))
            menu.addItem(.separator())
            if stage != .closing {
                row(stage.hasTunnel ? "断开连接" : "取消连接", action: #selector(stop), symbol: "power")
            }
        } else if canStart {
            menu.addItem(.separator())
            if client.profiles.isEmpty {
                row("新增配置…", action: #selector(addProfile), symbol: "plus")
            } else {
                menu.addItem(.sectionHeader(title: "快速连接"))
                let names = Dictionary(grouping: client.profiles, by: { menuTitle($0.title) })
                var indices = [String: Int]()
                for p in client.profiles {
                    let name = menuTitle(p.title)
                    indices[name, default: 0] += 1
                    let label = names[name]?.count == 1 ? name : "\(name)（\(indices[name,default:1])）"
                    let entry = row(label, action: #selector(quickConnect(_:)), symbol: "power")
                    entry.representedObject = p.id
                    entry.toolTip = "连接到 \(p.title) · \(p.server) · \(p.hub) · \(p.user)"
                }
            }
            menu.addItem(.separator())
        } else {
            row(client.accessingVault ? "正在访问钥匙串…" : "请先完成窗口中的操作")
            menu.addItem(.separator())
        }
        row("打开\(Product.name)", action: #selector(show), symbol: "macwindow")
        row("检查更新…", action: #selector(checkUpdates), symbol: "arrow.triangle.2.circlepath")
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "退出\(Product.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"
        ).target = NSApp
    }
    private func menuTitle(_ title: String) -> String {
        let line = title.components(separatedBy: .controlCharacters).joined(separator: " ")
        return line.count > 32 ? String(line.prefix(22)) + "…" + String(line.suffix(8)) : line
    }
    func refresh(_ s: StateText) {
        guard let button = item?.button else { return }
        let label =
            "\(Product.name) · " + s.rawValue + (s == .idle ? "" : " · " + menuTitle(client.profile.title))
        button.image = mountainMark(s)
        button.toolTip = label
        button.setAccessibilityLabel(label)
        if trackingMenu, let menu = item?.menu { menuNeedsUpdate(menu) }
        if s == .idle || s.hasTunnel { updates.presentIfReady() }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        show()
        return true
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if client.installingUpdate && !AppInstaller.handedOff { return .terminateCancel }
        if client.changed {
            show()
            let alert = NSAlert()
            alert.messageText = "放弃未保存的修改并退出？"
            alert.informativeText = "已保存的配置不会改变。"
            alert.addButton(withTitle: "继续编辑")
            alert.addButton(withTitle: "放弃修改并退出").hasDestructiveAction = true
            if alert.runModal() != .alertSecondButtonReturn { return .terminateCancel }
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ n: Notification) {
        updates.cancel()
        client.endAuthorization()
        client.stop()
    }
}
