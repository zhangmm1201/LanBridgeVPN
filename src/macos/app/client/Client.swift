import Combine
import Foundation

final class Client: ObservableObject {
    @Published var profile = Profile() {
        didSet {
            if editing && oldValue.id == profile.id {
                if oldValue.server != profile.server && !oldValue.pin.isEmpty {
                    profile.pin = ""
                    note = "服务器已更改，请重新核对证书。"
                } else if oldValue != profile && oldValue.pin == profile.pin {
                    error = ""
                    note = ""
                }
            }
            if oldValue.id != profile.id || oldValue.identity != profile.identity {
                password = ""
            }
        }
    }
    @Published var password = "" {
        didSet {
            if editing && !password.isEmpty {
                error = ""
                note = ""
            }
        }
    }
    @Published var profiles = [Profile]()
    @Published var stage = StateText.idle
    @Published var link: Link?
    @Published var started = Date()
    @Published var note = ""
    @Published var error = "" {
        didSet { if !error.isEmpty { needsAttention?() } }
    }
    @Published var advancedOpen = false
    @Published var editing = false
    @Published var askPassword = false {
        didSet { if askPassword { needsAttention?() } }
    }
    var returnSelection: UUID?
    @Published var fetching = false
    @Published var candidate = ""
    @Published var askPin = false
    @Published private(set) var trustRequest: TrustRequest?
    @Published var editingCertificate = false
    @Published var certificateDraft = ""
    @Published var certificateError = ""
    @Published var accessingVault = false
    @Published var transfer: Transfer?
    @Published var transferring = false
    private let profileStore: ProfileStore
    private let vault: Vault
    let helper: VPNHelper
    private var pendingPassword = ""
    private var probe: Process?
    private var tunnel: TunnelProcess?
    var task: Process? { probe ?? tunnel?.process }
    var notify: ((StateText) -> Void)?
    var needsAttention: (() -> Void)?
    var busy: Bool { stage != .idle }
    var original: Profile? { profiles.first { $0.id == profile.id } }
    var saved: Bool { original != nil }
    var stored: Bool { original?.remembers == true && original?.identity == profile.identity }
    var canReuse: Bool { profile.remembers && stored }
    private var lastError = ""

    init(defaults: UserDefaults = .standard, vault: Vault = .app, helper: VPNHelper = .bundled) {
        self.profileStore = ProfileStore(defaults: defaults)
        self.vault = vault
        self.helper = helper
        #if !PREVIEW
            profiles = profileStore.load()
        #endif
    }

    func persist() {
        do { try profileStore.save(profiles) } catch { self.error = "无法保存配置：" + error.localizedDescription }
    }
    var locked: Bool {
        busy || accessingVault || editingCertificate || fetching || askPin || trustRequest != nil
            || askPassword || transferring || transfer != nil
    }
    var ready: Bool { !locked && !editing && original == profile }
    var changed: Bool { editing && (profile != (original ?? Profile(id: profile.id)) || !password.isEmpty) }
    // A keychain operation can prompt for user approval. Keep it off the UI thread.
    func access<T>(
        _ operation: @escaping (Vault) throws -> T, promptIfMissing: Bool = false, then: @escaping (T) -> Void
    ) {
        accessingVault = true
        let store = vault
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try operation(store) }
            DispatchQueue.main.async {
                self.accessingVault = false
                switch result {
                case .success(let value): then(value)
                case .failure(let err):
                    self.advancedOpen = false
                    self.note = ""
                    if promptIfMissing, case Vault.Failure.missing = err {
                        self.askPassword = true
                    }
                    self.error = (self.stage == .online ? "已连接，配置未保存。" : "") + err.localizedDescription
                }
            }
        }
    }
    func state(_ s: StateText) {
        stage = s
        notify?(s)
    }

    // MARK: - Sign-in and connection lifecycle
    func connect() {
        guard ready, valid(forSave: false) else { return }
        // Saved pins are enforced by the VPN handshake, never replaced by discovery.
        guard profile.pin.clean.isEmpty else {
            beginLogin()
            return
        }
        let current = profile
        let probe = Process()
        self.probe = probe
        state(.checking)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = self.helper.checkCertificate(current.server, process: probe)
            DispatchQueue.main.async {
                guard self.probe === probe else { return }
                let cancelled = self.stage == .closing
                self.probe = nil
                self.state(.idle)
                guard !cancelled, self.ready, self.profile == current else { return }
                switch result {
                case .trusted: self.beginLogin()
                case .failure(let message): self.error = message
                case .confirm(let fingerprint):
                    self.trustRequest = TrustRequest(profile: current, fingerprint: fingerprint)
                    self.needsAttention?()
                }
            }
        }
    }
    func resolveTrust(_ id: UUID, accept: Bool) {
        guard let request = trustRequest, request.id == id else { return }
        trustRequest = nil
        guard accept, ready, profile == request.profile, profile.pin.clean.isEmpty else { return }
        let old = profile
        let oneUse = password
        var pinned = old
        pinned.pin = request.fingerprint
        // Only an explicitly confirmed first pin can rebind a saved password.
        // Editing a server, a user or a pre-existing pin still requires re-entry.
        access({ store -> String? in
            guard old.remembers else { return nil }
            let secret: String
            do { secret = try store.get(old) } catch Vault.Failure.missing { return nil }
            try store.put(secret, for: pinned)
            return secret
        }) { secret in
            guard self.ready, self.profile == old, let i = self.profiles.firstIndex(of: old) else { return }
            pinned.remembers = secret != nil
            self.profiles[i] = pinned
            self.profile = pinned
            self.persist()
            if let secret {
                self.launch(secret)
            } else {
                self.password = oneUse
                self.beginLogin()
            }
        }
    }
    private func beginLogin() {
        guard ready else { return }
        if password.isEmpty && !canReuse {
            note = ""
            error = ""
            askPassword = true
            return
        }
        let current = profile
        if password.isEmpty {
            guard canReuse else { return }
            access({ try $0.get(current) }, promptIfMissing: true) { secret in
                guard self.ready, self.profile == current else { return }
                self.launch(secret)
            }
        } else {
            launch(password)
        }
    }
    func submitPassword(_ value: String, remember: Bool) {
        guard askPassword, !value.isEmpty else { return }
        askPassword = false
        guard ready else { return }
        password = value
        guard valid(forSave: false) else {
            password = ""
            return
        }
        launch(value, remember: remember)
    }
    private func launch(_ secret: String, remember: Bool = false) {
        pendingPassword = remember ? secret : ""
        let session = TunnelProcess(helper: helper)
        tunnel = session
        lastError = ""
        state(.auth)
        do {
            try session.start(
                profile.packet(secret),
                receive: { [weak self] event in
                    self?.received(event)
                }, finish: { [weak self] in self?.finish() })
            password = ""
        } catch {
            lastError = error.localizedDescription
            finish()
        }
    }
    private func received(_ event: HelperEvent) {
        switch event {
        case .failure(let message, let cleanup):
            if stage != .closing || cleanup { lastError = message }
        case _ where stage == .closing: return
        case .starting: state(.connecting)
        case .reconnecting:
            link = nil
            state(.reconnecting)
        case .connected(let details):
            guard stage != .online else { return }
            link = details
            started = Date()
            state(.online)
            if !pendingPassword.isEmpty {
                var updated = profile
                updated.remembers = true
                store(updated, replacement: pendingPassword)
                pendingPassword = ""
            }
        }
    }
    private func finish() {
        let stopped = stage == .closing
        tunnel = nil
        link = nil
        state(.idle)
        password = ""
        pendingPassword = ""
        if stopped && lastError.isEmpty { note = "VPN 已断开。" } else { error = lastError.isEmpty ? "连接已结束，请重新连接。" : lastError }
    }
    func stop() {
        guard busy, stage != .closing else { return }
        let checking = stage == .checking
        lastError = ""
        state(.closing)
        if checking {
            if let task, task.isRunning { task.terminate() }
            return
        }
        tunnel?.stop()
    }
}
