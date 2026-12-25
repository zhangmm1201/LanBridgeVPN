import AppKit
import Combine

/// The helper compares versions without reading a profile or starting a VPN session.
final class UpdateController: ObservableObject {
    enum Phase: Equatable { case idle, downloading(Int), ready, installing, failed }
    @Published private(set) var phase = Phase.idle
    private var active: VPNHelper.Update?
    private var folder: URL?
    private var worker: Process?
    weak var client: Client?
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
        guard let current, phase == .idle else { return }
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
            alert.informativeText = result == nil ? "未能从 GitHub 获取版本信息，请稍后重试。" : "当前版本：\(current)"
            alert.addButton(withTitle: "好")
            alert.beginSheetModal(for: window)
        }
    }

    func presentIfReady() {
        guard phase == .idle, let update = pending, let window, window.isVisible, !window.isMiniaturized,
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
        alert.beginSheetModal(for: window) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.download(update) }
        }
    }

    func install() {
        guard phase == .ready, let active, let folder, let client, !client.locked, !client.editing,
              window?.attachedSheet == nil else { return }
        phase = .installing
        client.installingUpdate = true
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try AppInstaller.prepare(folder: folder, update: active) }
            DispatchQueue.main.async {
                do {
                    let staged = try result.get()
                    try AppInstaller.handoff(staged)
                    try? FileManager.default.removeItem(at: folder)
                    NSApp.terminate(nil)
                } catch {
                    client.installingUpdate = false
                    self.phase = .failed
                    let alert = NSAlert()
                    alert.messageText = "无法安装更新"
                    alert.informativeText = error.localizedDescription
                    if let window = self.window { alert.beginSheetModal(for: window) }
                }
            }
        }
    }

    func cancel() {
        guard phase != .installing else { return }
        if let worker, worker.isRunning { worker.terminate() }
        worker = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        active = nil
        phase = .idle
    }

    func retry() {
        guard phase == .failed, let active else { return }
        cancel()
        download(active)
    }

    private func download(_ update: VPNHelper.Update) {
        guard phase == .idle else { return }
        active = update
        phase = .downloading(0)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = helper.executable
        process.arguments = ["download-update"]
        process.currentDirectoryURL = directory
        process.standardInput = input
        process.standardOutput = output
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            folder = directory
            worker = process
            try process.run()
            try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(update) + Data([10]))
            try input.fileHandleForWriting.close()
        } catch {
            if process.isRunning { process.terminate() }
            phase = .failed
            return
        }
        DispatchQueue.global(qos: .utility).async {
            var buffer = Data()
            while true {
                let chunk = output.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let end = buffer.firstIndex(of: 10) {
                    let line = String(decoding: buffer[..<end], as: UTF8.self)
                    buffer.removeSubrange(...end)
                    guard let percent = Int(line), (0...99).contains(percent) else { continue }
                    DispatchQueue.main.async {
                        if self.worker === process { self.phase = .downloading(percent) }
                    }
                }
            }
            process.waitUntilExit()
            DispatchQueue.main.async {
                guard self.worker === process else { return }
                self.worker = nil
                self.phase = process.terminationStatus == 0 ? .ready : .failed
            }
        }
    }
}
