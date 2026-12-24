import AppKit

/// The helper compares versions without reading a profile or starting a VPN session.
final class UpdateController {
    private let helper: VPNHelper
    private let current: String?
    private weak var window: NSWindow?
    private var ready: () -> Bool = { false }
    private var checking = false
    private var manualRequest = false
    private var pending: VPNHelper.Update?
    private var lastPresented = ""

    init(helper: VPNHelper, current: String? = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) {
        self.helper = helper
        self.current = current
    }

    func start(window: NSWindow, ready: @escaping () -> Bool) {
        self.window = window
        self.ready = ready
        guard current != nil else { return } // No network checks in command-line test hosts.
        check(manual: false)
        Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
            self?.check(manual: false)
        }
    }

    func check(manual: Bool) {
        guard let current else { return }
        if manual { manualRequest = true }
        guard !checking else { return }
        checking = true
        DispatchQueue.global(qos: .utility).async { [weak self, helper] in
            let result = try? helper.checkUpdate(current: current)
            DispatchQueue.main.async { self?.received(result, current: current) }
        }
    }

    private func received(_ result: VPNHelper.Update?, current: String) {
        checking = false
        let manual = manualRequest
        manualRequest = false
        if let result, !result.version.isEmpty {
            guard manual || lastPresented != result.version else { return }
            pending = result
            presentIfReady()
        } else {
            if result != nil { pending = nil }
            guard manual, let window, window.isVisible, window.attachedSheet == nil else { return }
            let alert = NSAlert()
            alert.messageText = result == nil ? "暂时无法检查更新" : "已是最新版本"
            alert.informativeText = result == nil ? "请检查网络连接，稍后重试。" : "当前版本：\(current)"
            alert.addButton(withTitle: "好")
            alert.beginSheetModal(for: window)
        }
    }

    func presentIfReady() {
        guard let update = pending, let window, window.isVisible, !window.isMiniaturized,
              window.attachedSheet == nil, NSApp.modalWindow == nil, ready(),
              let url = URL(string: update.download), url.scheme == "https", url.host == "github.com"
        else { return }
        pending = nil
        lastPresented = update.version
        let alert = NSAlert()
        alert.messageText = "发现新版本 \(update.version)"
        alert.informativeText = "当前版本：\(current ?? "")\n\n" + update.notes
        alert.addButton(withTitle: "下载更新")
        alert.addButton(withTitle: "稍后").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
        }
    }
}
