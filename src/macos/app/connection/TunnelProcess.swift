import Foundation

/// STOP tears down the VPN. Closing stdin also releases the authorized helper.
final class TunnelProcess {
    let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    let profile: Profile
    var canWait = true

    init(helper: VPNHelper, profile: Profile) {
        self.profile = profile
        // The helper may have exited just before a reconnect.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL = helper.executable
        process.arguments = ["desktop"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
    }

    func start(_ packet: Data, receive: @escaping (HelperEvent) -> Void, finish: @escaping () -> Void) throws
    {
        try process.run()
        do { try input.fileHandleForWriting.write(contentsOf: packet) } catch {
            if process.isRunning { process.terminate() }
            throw error
        }
        DispatchQueue.global(qos: .userInitiated).async { [process, output] in
            var pending = Data()
            while true {
                let part = output.fileHandleForReading.availableData
                if part.isEmpty { break }
                pending.append(part)
                while let pos = pending.firstIndex(of: 10) {
                    let line = String(decoding: pending[..<pos], as: UTF8.self)
                    pending.removeSubrange(...pos)
                    if let event = HelperEvent(line) { DispatchQueue.main.async { receive(event) } }
                }
            }
            process.waitUntilExit()
            DispatchQueue.main.async { finish() }
        }
    }
    func reconnect(_ packet: Data) -> Bool {
        guard process.isRunning else { return false }
        do {
            try input.fileHandleForWriting.write(contentsOf: packet)
            return true
        } catch {
            close()
            return false
        }
    }
    func checkNetwork() {
        try? input.fileHandleForWriting.write(contentsOf: Data("CHECK_NETWORK\n".utf8))
    }
    func stop() {
        guard canWait else { return close() }
        do { try input.fileHandleForWriting.write(contentsOf: Data("STOP\n".utf8)) }
        catch { close() }
    }
    func close() { try? input.fileHandleForWriting.close() }
    deinit { close() }
}
