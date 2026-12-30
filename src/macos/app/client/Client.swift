import Combine
import Foundation

final class Client: ObservableObject {
    @Published var profile = Profile() {
        didSet {
            if editing && oldValue.id == profile.id {
                if oldValue.server.lowercased() != profile.server.lowercased() {
                    let saved = original.flatMap { $0.server.lowercased() == profile.server.lowercased() ? $0 : nil }
                    profile.pin = saved?.pin ?? ""
                    profile.systemTrust = saved?.systemTrust
                }
                if oldValue != profile {
                    error = ""
                    note = ""
                }
            }
            let identityChanged = oldValue.id != profile.id || oldValue.identity != profile.identity
            if profile != oldValue { idleHelper = nil }
            if identityChanged { password = "" }
            if identityChanged || !profile.remembers { clearLogin() }
        }
    }
    @Published var password = "" {
        didSet {
            if !password.isEmpty { clearLogin() }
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
    @Published var accessingVault = false
    @Published var installingUpdate = false
    @Published var transfer: Transfer?
    @Published var transferring = false
    private let profileStore: ProfileStore
    private let vault: Vault
    private var recentLogin: Vault.Login?
    private var loginGeneration = 0
    let helper: VPNHelper
    private var pendingSave: (profile: Profile, password: String)?
    private var probe: Process?
    private var tunnel: TunnelProcess?
    private var idleHelper: TunnelProcess?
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
        busy || accessingVault || askPassword || transferring || transfer != nil || installingUpdate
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
                    self.clearLogin()
                    self.advancedOpen = false
                    self.note = ""
                    if promptIfMissing, case Vault.Failure.missing = err {
                        self.askPassword = true
                    }
                    self.error = (self.stage.hasTunnel ? "已连接，配置未保存。" : "") + err.localizedDescription
                }
            }
        }
    }
    func state(_ s: StateText) {
        stage = s
        notify?(s)
    }

    // MARK: - Sign-in and connection lifecycle
    func clearLogin() {
        recentLogin = nil
        // Discard reads that were in flight when the session went to sleep.
        loginGeneration &+= 1
    }
    func endAuthorization() {
        clearLogin()
        idleHelper = nil
        tunnel?.canWait = false
    }
    func checkNetwork() {
        guard stage.hasTunnel else { return }
        tunnel?.checkNetwork()
    }

    func connect() {
        guard ready, valid(forSave: false) else { return }
        if password.isEmpty && !canReuse {
            askPassword = true
            return
        }
        startConnection(remember: profile.remembers)
    }
    private func startConnection(remember: Bool) {
        let current = profile
        var target = current
        target.remembers = remember
        // Known servers are verified by the handshake, never rediscovered.
        guard current.pin.clean.isEmpty, current.systemTrust != true else {
            beginLogin(target)
            return
        }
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
                guard self.ready, self.profile == current else { return }
                if cancelled {
                    self.password = ""
                    return
                }
                switch result {
                case .trusted: target.systemTrust = true
                case .firstPin(let pin): target.pin = pin
                case .failure(let message):
                    self.password = ""
                    self.error = message
                    return
                }
                self.beginLogin(target)
            }
        }
    }
    private func beginLogin(_ target: Profile) {
        guard ready else { return }
        let current = profile
        if password.isEmpty {
            guard canReuse else { return }
            let previous = recentLogin
            let generation = loginGeneration
            access({ try $0.login(current, reusing: previous) }, promptIfMissing: true) { login in
                guard self.ready, self.profile == current, self.loginGeneration == generation else { return }
                if login !== previous {
                    self.recentLogin = login
                    // A reconnect must not extend the original authorization window.
                    DispatchQueue.main.asyncAfter(deadline: login.expires) { [weak self, weak login] in
                        if let login, self?.recentLogin === login { self?.recentLogin = nil }
                    }
                }
                self.launch(target, login.password)
            }
        } else {
            launch(target, password)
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
        startConnection(remember: remember)
    }
    private func launch(_ target: Profile, _ secret: String) {
        // Keep first-use trust and any credential rebind provisional until CONNECTED.
        if target != profile || (target.remembers && !password.isEmpty) {
            let writePassword = target.remembers && (!password.isEmpty || target.identity != profile.identity)
            pendingSave = (target, writePassword ? secret : "")
        }
        lastError = ""
        do {
            let packet = try target.packet(secret)
            let previous = idleHelper
            idleHelper = nil
            if let previous, previous.profile == target, previous.reconnect(packet) {
                tunnel = previous
                password = ""
                state(.connecting)
                return
            }
            let session = TunnelProcess(helper: helper, profile: target)
            tunnel = session
            state(.auth)
            try session.start(
                packet,
                receive: { [weak self, weak session] event in
                    guard let self, let session, self.tunnel === session else { return }
                    self.received(event)
                }, finish: { [weak self, weak session] in
                    guard let self, let session else { return }
                    if self.idleHelper === session { self.idleHelper = nil }
                    if self.tunnel === session { self.finish() }
                })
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
        case .stopped:
            guard stage == .closing else { return }
            if let tunnel, tunnel.canWait, tunnel.profile == profile, lastError.isEmpty {
                idleHelper = tunnel
            }
            finish()
        case _ where stage == .closing: return
        case .starting: state(.connecting)
        case .reconnecting:
            link = nil
            state(.reconnecting)
        case .gatewayReachable(let reachable):
            guard stage.hasTunnel else { return }
            state(reachable ? .online : .gatewaySilent)
        case .connected(let details):
            guard !stage.hasTunnel else { return }
            link = details
            started = Date()
            state(.online)
            if let pendingSave {
                self.pendingSave = nil
                store(pendingSave.profile, replacement: pendingSave.password)
            }
        }
    }
    private func finish() {
        let stopped = stage == .closing
        if !stopped || link == nil || !lastError.isEmpty { clearLogin() }
        tunnel = nil
        link = nil
        state(.idle)
        password = ""
        pendingSave = nil
        if stopped && lastError.isEmpty { note = "VPN 已断开。" } else { error = lastError.isEmpty ? "连接已结束，请重新连接。" : lastError }
    }
    func stop() {
        guard busy, stage != .closing else { return }
        let checking = stage == .checking
        if !stage.hasTunnel { tunnel?.canWait = false }
        lastError = ""
        state(.closing)
        if checking {
            if let task, task.isRunning { task.terminate() }
            return
        }
        tunnel?.stop()
    }
}
