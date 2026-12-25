import Foundation

/// Only eject the read-only disk image that supplied this installation.
struct InstallerImage {
    private let mount: URL
    private let device: dev_t

    private static func diskImages() -> [URL] {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        task.arguments = ["info", "-plist"]
        task.standardOutput = pipe
        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0,
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let images = info["images"] as? [[String: Any]] else { return [] }
        return images.flatMap { image -> [URL] in
            guard image["writeable"] as? Bool == false,
                  let entries = image["system-entities"] as? [[String: Any]] else { return [] }
            return entries.compactMap { entry in
                guard let path = entry["mount-point"] as? String else { return nil }
                return URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
            }
        }
    }

    static func find(launcher: URL, client: URL) -> InstallerImage? {
        let translocated = launcher.path.contains("/AppTranslocation/")
        let signature = "Contents/_CodeSignature/CodeResources"
        let matches = diskImages().filter { mount in
            let installer = mount.appendingPathComponent("安装岚桥 VPN.app")
            guard translocated || installer.path == launcher.path else { return false }
            // Gatekeeper can obscure the original path. Match the signed payload
            // and skip ejection if multiple copies of the same image are mounted.
            let payload = installer.appendingPathComponent("Contents/Helpers/岚桥 VPN.app")
            return mount.appendingPathComponent("岚桥 VPN.app").resolvingSymlinksInPath().path == payload.path &&
                FileManager.default.contentsEqual(atPath: payload.appendingPathComponent(signature).path,
                                                   andPath: client.appendingPathComponent(signature).path)
        }
        var info = stat()
        guard matches.count == 1, let mount = matches.first,
              stat(mount.path, &info) == 0 else { return nil }
        return InstallerImage(mount: mount, device: info.st_dev)
    }

    func eject() {
        // The launcher may still be releasing the image. Never force an eject.
        for delay in [0.0, 0.5, 1.0, 2.0] {
            if delay > 0 { Thread.sleep(forTimeInterval: delay) }
            var info = stat()
            guard stat(mount.path, &info) == 0, info.st_dev == device else { return }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            task.arguments = ["detach", "-quiet", mount.path]
            do { try task.run() } catch { return }
            task.waitUntilExit()
            if task.terminationStatus == 0 { return }
        }
    }
}
