import Foundation

struct TrustRequest: Identifiable {
    let id = UUID()
    let profile: Profile
    let fingerprint: String
    var displayFingerprint: String {
        let chars = Array(fingerprint)
        return stride(from: 0, to: chars.count, by: 8).map { i in
            (i == 0 ? "" : (i == 32 ? "\n" : " ")) + String(chars[i..<min(i + 8, chars.count)])
        }.joined()
    }
    enum Comparison { case invalid, mismatch, match }
    func compare(_ text: String) -> Comparison {
        let value = text.filter { !$0.isWhitespace && $0 != ":" }.lowercased()
        guard value.count == 64, value.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return .invalid }
        return value == fingerprint ? .match : .mismatch
    }
}
