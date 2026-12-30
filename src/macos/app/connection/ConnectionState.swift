import Foundation

struct Link: Codable { var device: String, address: String, gateway: String, dns: String }
enum StateText: String {
    case idle = "未连接"
    case checking = "正在准备连接"
    case auth = "等待系统授权"
    case connecting = "正在连接"
    case reconnecting = "正在重连"
    case online = "已连接"
    case gatewaySilent = "内网网关无响应"
    case closing = "正在断开"

    var hasTunnel: Bool { self == .online || self == .gatewaySilent }
}
