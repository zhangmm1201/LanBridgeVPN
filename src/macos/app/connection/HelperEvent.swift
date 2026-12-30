import Foundation

/// Text messages are private to the helper protocol; the client handles typed events.
enum HelperEvent {
    case starting, reconnecting, stopped
    case gatewayReachable(Bool)
    case connected(Link)
    case failure(String, cleanup: Bool)

    init?(_ s: String) {
        if s == "STARTING" {
            self = .starting
        } else if s == "STOPPED" {
            self = .stopped
        } else if s == "RECONNECTING" {
            self = .reconnecting
        } else if s == "GATEWAY_UNRESPONSIVE" || s == "GATEWAY_RESTORED" {
            self = .gatewayReachable(s == "GATEWAY_RESTORED")
        } else if s.hasPrefix("CONNECTED ") {
            let data = Data(s.dropFirst("CONNECTED ".count).utf8)
            guard let link = try? JSONDecoder().decode(Link.self, from: data) else { return nil }
            self = .connected(link)
        } else if s.hasPrefix("ERROR ") || s.hasPrefix("连接失败:") {
            struct Failure: Decodable { let code, message: String }
            let prefix = s.hasPrefix("ERROR ") ? "ERROR " : "连接失败:"
            let text = String(s.dropFirst(prefix.count)).clean
            if let error = try? JSONDecoder().decode(Failure.self, from: Data(text.utf8)) {
                self = .failure(error.message, cleanup: error.code == "cleanup")
            } else {
                self = .failure(text, cleanup: false)
            }
        } else {
            return nil
        }
    }
}

enum CertificateCheck {
    case trusted
    case firstPin(String)
    case failure(String)

    init(ok: Bool, response: String) {
        let prefix = "PIN "
        let fingerprint = String(response.dropFirst(prefix.count))
        if !ok {
            self = .failure(response.isEmpty ? "无法验证服务器身份，请联系管理员。" : response)
        } else if response == "SYSTEM" {
            self = .trusted
        } else if response.hasPrefix(prefix), fingerprint.count == 64,
            fingerprint.allSatisfy({ $0.isASCII && $0.isHexDigit })
        {
            self = .firstPin(fingerprint)
        } else {
            self = .failure("无法验证服务器身份，请联系管理员。")
        }
    }
}
