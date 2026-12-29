import AppKit
import CryptoKit

/// The new copy runs the last step from a sibling directory, outside the old bundle.
/// Never write into a running application or launch the replacement before it is complete.
enum AppInstaller {
    static private(set) var handedOff = false
    private static let fm = FileManager.default
    private static let prefix = ".LanBridgeUpdate-"
    private static let identifier = "local.lanbridge.vpn"
    private static let appName = "岚桥 VPN.app"
    private struct Failure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static func run(_ binary: String, _ arguments: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = arguments
        p.standardInput = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw Failure("安装包验证或复制失败，请重新下载。") }
    }

    private static func verify(_ app: URL, version: String) throws {
        guard app.resolvingSymlinksInPath().path == app.standardizedFileURL.path,
              let bundle = Bundle(url: app), bundle.bundleIdentifier == identifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
              bundle.executableURL?.lastPathComponent == "LanBridgeVPN",
              fm.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/lanbridge").path)
        else { throw Failure("安装包与岚桥 VPN 或目标版本不符，请重新下载。") }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
    }

    static func prepare(folder: URL, update: VPNHelper.Update, target: URL = Bundle.main.bundleURL) throws -> URL {
        let image = folder.appendingPathComponent("Update.dmg")
        let data = try Data(contentsOf: image, options: .mappedIfSafe)
        guard data.count == update.size,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == update.sha256.lowercased()
        else { throw Failure("下载文件已损坏，请重新下载。") }
        let mount = folder.appendingPathComponent("mounted")
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        try run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path, image.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path]) }
        return try stage(mount.appendingPathComponent(appName), for: target, version: update.version)
    }

    private static func stage(_ source: URL, for target: URL, version: String) throws -> URL {
        let parent = target.deletingLastPathComponent().resolvingSymlinksInPath()
        guard fm.isWritableFile(atPath: parent.path) else {
            throw Failure("没有安装目录的写入权限。请退出岚桥 VPN 后，在访达中手动安装。")
        }
        let dir = parent.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        let staged = dir.appendingPathComponent(target.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try run("/usr/bin/ditto", [source.path, staged.path])
            try verify(staged, version: version)
            return staged
        } catch {
            try? fm.removeItem(at: dir)
            throw error
        }
    }

    static func handoff(_ staged: URL, launcher: URL? = nil) throws {
        let installer = Process()
        installer.executableURL = staged.appendingPathComponent("Contents/MacOS/LanBridgeVPN")
        installer.currentDirectoryURL = URL(fileURLWithPath: "/")
        installer.arguments = launcher.map { ["--finish-install", $0.path] } ?? ["--finish-update", String(getpid())]
        do { try installer.run() } catch {
            try? fm.removeItem(at: staged.deletingLastPathComponent())
            throw error
        }
        handedOff = true
    }

    private static func waitForExit(_ apps: [NSRunningApplication], timeout: TimeInterval) -> Bool {
        let end = Date(timeIntervalSinceNow: timeout)
        while apps.contains(where: { !$0.isTerminated }) && Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        return apps.allSatisfy(\.isTerminated)
    }

    private static func running(_ target: URL) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            $0.processIdentifier != getpid() && $0.bundleURL?.resolvingSymlinksInPath().path == target.path
        }
    }

    private static func confirm(_ title: String, _ message: String, action: String, cancel: String = "取消") -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action)
        alert.addButton(withTitle: cancel).keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func replace(_ staged: URL, target: URL, parentPID: pid_t?, image: InstallerImage?) throws {
        let existing = fm.fileExists(atPath: target.path)
        if existing {
            guard target.resolvingSymlinksInPath().path == target.path,
                  Bundle(url: target)?.bundleIdentifier == identifier else {
                throw Failure("安装位置已有其他应用，请检查应用程序文件夹。")
            }
        }
        if let parentPID {
            let parent = running(target).filter { $0.processIdentifier == parentPID }
            _ = waitForExit(parent, timeout: 12)
        }
        // The user already approved replacement. Ask again only if normal quit
        // is blocked, for example by unsaved changes in the old client.
        while true {
            let apps = running(target)
            if apps.isEmpty { break }
            for app in apps { app.terminate() }
            if waitForExit(apps, timeout: 8) { continue }
            guard confirm("旧版岚桥 VPN 尚未退出", "请在旧版中保存修改或关闭弹窗，再点「重试」。", action: "重试") else {
                try? fm.trashItem(at: staged, resultingItemURL: nil)
                rmdir(staged.deletingLastPathComponent().path)
                return
            }
        }
        let result = try swapAndLaunch(staged, target: target, existing: existing) {
            try openApplication(target)
        }
        if result == .cancelled {
            let message = "macOS 取消了自动打开。你可以稍后从「应用程序」打开岚桥 VPN。"
            if existing {
                if !confirm("新版已安装，但尚未打开", message, action: "保留新版", cancel: "恢复旧版") {
                    try swap(staged, target)
                }
            } else {
                let alert = NSAlert()
                alert.messageText = "岚桥 VPN 已安装，但尚未打开"
                alert.informativeText = message
                alert.runModal()
            }
        }
        if existing { try? fm.trashItem(at: staged, resultingItemURL: nil) }
        rmdir(staged.deletingLastPathComponent().path)
        image?.eject()
    }

    // Unlike /usr/bin/open's exit status, Launch Services preserves the reason
    // for a failed open, including cancellation of the first-launch dialog.
    private static func openApplication(_ target: URL) throws {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        var result: Result<Void, Error>?
        NSWorkspace.shared.openApplication(at: target, configuration: config) { _, error in
            DispatchQueue.main.async {
                if let error { result = .failure(error) } else { result = .success(()) }
            }
        }
        while result == nil { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        try result?.get()
    }

    private static func cancelled(_ error: NSError) -> Bool {
        if error.domain == NSOSStatusErrorDomain && error.code == Int(userCanceledErr) { return true }
        if error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(cancelled) ?? false
    }

    private static func swap(_ staged: URL, _ target: URL) throws {
        guard renamex_np(staged.path, target.path, UInt32(RENAME_SWAP)) == 0 else {
            throw Failure("未能交换新旧版本，请检查安装目录的写入权限。")
        }
    }

    enum LaunchResult { case opened, cancelled }

    static func swapAndLaunch(_ staged: URL, target: URL, existing: Bool, launch: () throws -> Void) throws -> LaunchResult {
        if existing {
            try swap(staged, target)
        } else {
            try fm.moveItem(at: staged, to: target)
        }
        do {
            try launch()
            return .opened
        } catch {
            let installed = fm.fileExists(atPath: target.path)
            if installed && cancelled(error as NSError) { return .cancelled }
            if existing {
                if installed {
                    try swap(staged, target)
                } else {
                    // The system's first-open sheet can also move the new app to Trash.
                    try fm.moveItem(at: staged, to: target)
                }
                throw Failure("新版无法启动，已恢复旧版。")
            }
            guard installed else { throw Failure("应用已被移除，请重新安装。") }
            throw Failure("未能自动打开，请从「应用程序」中启动岚桥 VPN。")
        }
    }

    static func installIfNeeded() -> Bool {
        let source = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let args = CommandLine.arguments
        let finishing = args.count == 3 && (args[1] == "--finish-update" || args[1] == "--finish-install")
        let installer = Bundle.main.bundleIdentifier == identifier + ".installer"
        // A newly installed client can also be translocated on its first open.
        // The standalone installer has its own identifier even when translocated.
        let fromImage = source.path.hasPrefix("/Volumes/") &&
            (try? source.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
        guard finishing || installer || fromImage else { return false }
        NSApp.setActivationPolicy(.accessory)
        do {
            guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return true }
            if finishing {
                let folder = source.deletingLastPathComponent()
                guard !installer, folder.lastPathComponent.hasPrefix(prefix),
                      UUID(uuidString: String(folder.lastPathComponent.dropFirst(prefix.count))) != nil else { return true }
                let target = folder.deletingLastPathComponent().appendingPathComponent(source.lastPathComponent)
                if args[1] == "--finish-update" {
                    guard let pid = pid_t(args[2]), pid > 0 else { return true }
                    try replace(source, target: target, parentPID: pid, image: nil)
                } else {
                    let image = InstallerImage.find(launcher: URL(fileURLWithPath: args[2]), client: source)
                    try replace(source, target: target, parentPID: nil, image: image)
                }
            } else {
                let target = URL(fileURLWithPath: "/Applications").appendingPathComponent(appName)
                let existing = fm.fileExists(atPath: target.path)
                let message = existing
                    ? "安装程序会退出旧版并打开新版。当前 VPN 连接将断开，已保存的配置会保留。"
                    : "将安装到「应用程序」并打开。"
                guard confirm("安装岚桥 VPN \(version)？", message, action: existing ? "覆盖安装" : "安装") else { return true }
                let payload = installer ? source.appendingPathComponent("Contents/Helpers/" + appName) : source
                let staged = try stage(payload, for: target, version: version)
                try handoff(staged, launcher: source)
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "安装未完成"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        return true
    }
}
