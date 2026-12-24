import Foundation

/// Commands shared by the editor, imported profile validation and the sign-in flow.
struct VPNHelper {
    let executable: URL
    static let bundled = VPNHelper(
        executable: Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("lanbridge")
    )

    func validate(_ profile: Profile) throws {
        let request = try profile.packet("validation")
        let (valid, message) = try run("validate", request)
        if !valid {
            let reason = message.replacingOccurrences(of: "连接失败: ", with: "")
            let advanced = ["网关", "DNS", "指纹", "内网网段", "内网域名"].contains(where: reason.contains)
            throw ProfileValidationError(reason, advanced: advanced)
        }
    }

    func fingerprint(_ target: String) throws -> (Bool, String) {
        try run("fingerprint", Data((target + "\n").utf8))
    }

    struct Update: Decodable {
        let version, notes, download: String
    }

    func checkUpdate(current: String) throws -> Update {
        let (ok, text) = try run("check-update", Data((current + "\n").utf8))
        guard ok else { throw URLError(.cannotLoadFromNetwork) }
        return try JSONDecoder().decode(Update.self, from: Data(text.utf8))
    }

    func checkCertificate(_ target: String, process: Process) -> CertificateCheck {
        do {
            let (ok, response) = try run("check-cert", Data((target + "\n").utf8), process: process)
            return CertificateCheck(ok: ok, response: response)
        } catch {
            return .failure("无法检查服务器证书。")
        }
    }

    private func run(_ mode: String, _ data: Data, process p: Process = Process()) throws -> (Bool, String) {
        let i = Pipe()
        let o = Pipe()
        p.executableURL = executable
        p.arguments = [mode]
        p.standardInput = i
        p.standardOutput = o
        p.standardError = o
        try p.run()
        try i.fileHandleForWriting.write(contentsOf: data)
        try i.fileHandleForWriting.close()
        let txt = String(decoding: o.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).clean
        p.waitUntilExit()
        return (p.terminationStatus == 0, txt)
    }
}
