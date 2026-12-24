import Foundation

enum Product {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "岚桥 VPN"
}
