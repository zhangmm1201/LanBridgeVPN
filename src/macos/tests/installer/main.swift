import Foundation

// Use only the temporary mount and copy created by verify_dmg.
let launcher = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
let copy = URL(fileURLWithPath: CommandLine.arguments[2]).resolvingSymlinksInPath()
precondition(InstallerImage.find(launcher: copy, client: copy) == nil, "matched a local app to an unrelated mount")
guard let image = InstallerImage.find(launcher: launcher, client: copy) else {
    fatalError("could not identify the mounted installer")
}
image.eject()
precondition(!FileManager.default.fileExists(atPath: launcher.path), "installer is still mounted")
precondition(FileManager.default.fileExists(atPath: copy.path), "client depends on the mounted installer")
print("PASS: ejected the source DMG and retained the standalone client")
