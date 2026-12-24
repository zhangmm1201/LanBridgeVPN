import Foundation

/// Keep stdin open until disconnect; EOF tells the helper to remove its routes.
final class TunnelProcess {
    let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init(helper: VPNHelper) {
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
    func stop() { try? input.fileHandleForWriting.close() }
}
