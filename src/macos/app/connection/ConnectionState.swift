import Foundation

struct Link: Codable { var device: String, address: String, gateway: String, dns: String }
enum StateText: String {
    case idle = "未连接"
    case checking = "正在验证证书"
    case auth = "等待系统授权"
    case connecting = "正在连接"
    case reconnecting = "正在重连"
    case online = "已连接"
    case closing = "正在断开"
}
