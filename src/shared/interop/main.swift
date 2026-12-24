// Compile this standalone harness with the shipping Swift profile types.
import Foundation

let args = CommandLine.arguments
let example = URL(fileURLWithPath: args[1])
let windowsFile = URL(fileURLWithPath: args[2])
let swiftFile = URL(fileURLWithPath: args[3])
let expected = try ProfileArchive.read([example], validate: VPNHelper.bundled.validate)
let fromWindows = try ProfileArchive.read([windowsFile], validate: VPNHelper.bundled.validate)
precondition(expected.map(PortableProfile.init) == fromWindows.map(PortableProfile.init))
precondition(!fromWindows[0].remembers && expected[0].id != fromWindows[0].id)
try ProfileArchive.write(fromWindows, to: swiftFile)
print("PASS: Windows → Swift archive and Mac helper validation, no local password or ID reuse")

struct ValidationCase: Decodable { let field: String, value: String, valid: Bool }
let casesURL = example.deletingLastPathComponent().appendingPathComponent("validation.json")
let cases = try JSONDecoder().decode([ValidationCase].self, from: Data(contentsOf: casesURL))
let scratch = swiftFile.deletingLastPathComponent().appendingPathComponent("validation-" + UUID().uuidString + ".json")
defer { try? FileManager.default.removeItem(at: scratch) }
for item in cases {
    var archive = try JSONSerialization.jsonObject(with: Data(contentsOf: example)) as! [String: Any]
    var rows = archive["profiles"] as! [[String: String]]
    rows[0][item.field] = item.value
    archive["profiles"] = rows
    try JSONSerialization.data(withJSONObject: archive).write(to: scratch)
    do {
        _ = try ProfileArchive.read([scratch], validate: VPNHelper.bundled.validate)
        precondition(item.valid, "unexpectedly accepted: " + item.field)
    } catch let error as TransferError {
        if item.valid { throw error }
    }
}
print("PASS: macOS import — \(cases.count) shared validation cases.")
