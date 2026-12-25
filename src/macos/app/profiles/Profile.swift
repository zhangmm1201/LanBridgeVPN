import Foundation

extension String {
    var clean: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var parts: [String] { split { $0.isWhitespace || ",，;；、".contains($0) }.map(String.init) }
}
struct Profile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "", host = "", port = "", hub = "", user = "", pin = ""
    var gateway = "", dns = ""
    // Older profiles have no intranet scope. Do not revive legacy routing rules.
    var insideNetworks: String?, insideDomains: String?
    // Optional so that profiles created before 2.2 still decode.
    var rememberPassword: Bool?
    // Once system trust succeeds, never fall back to first-use trust for this server.
    var systemTrust: Bool?
    var remembers: Bool {
        get { rememberPassword == true }
        set { rememberPassword = newValue ? true : nil }
    }
    var identity: [String] {
        [
            server.lowercased(), hub.clean, user.clean,
            pin.components(separatedBy: .whitespacesAndNewlines).joined().replacingOccurrences(
                of: ":", with: ""
            ).lowercased(),
        ]
    }
    var title: String { name.clean.isEmpty ? host.clean : name.clean }
    var server: String {
        (host.contains(":") && !host.hasPrefix("[") ? "[\(host.clean)]" : host.clean) + ":" + port.clean
    }
}
