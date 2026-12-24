import AppKit
import SwiftUI

#if PREVIEW
    extension AppDelegate {
        func render(_ h: NSView) {
            var first = Profile(
                name: "工作网络", host: "vpn.example.org", port: "443", hub: "Office", user: "alex",
                pin: String(repeating: "a32b91dc", count: 8), gateway: "198.51.100.1")
            first.remembers = true
            let second = Profile(name: "实验室", host: "lab.example.org", port: "443", hub: "Lab", user: "river")
            let list = [
                first, second,
                Profile(name: "远程办公", host: "home.example.org", port: "8443", hub: "Remote", user: "alex"),
            ]
            for idx in 0..<12 {
                client.link = nil
                client.stage = .idle
                window.appearance = NSAppearance(named: [1, 5, 7, 9, 11].contains(idx) ? .darkAqua : .aqua)
                switch idx {
                case 0: break
                case 1: client.profiles = list
                case 2: client.select(first)
                case 3: client.edit()
                case 4: client.advancedOpen = true
                case 5:
                    client.cancelEdit()
                    client.edit(first)
                case 6:
                    client.cancelEdit()
                    client.select(second)
                    client.link = Link(
                        device: "utun7", address: "198.51.100.18/24", gateway: "198.51.100.1",
                        dns: "198.51.100.53")
                    client.stage = .online
                case 7:
                    client.profiles.append(
                        Profile(
                            name: String(repeating: "远程分支办公室网络", count: 4), host: "research.example.org",
                            port: "443", user: "alex"))
                    client.select(client.profiles.last!)
                case 8:
                    client.profiles = [first]
                    client.profile = Profile()
                case 9: client.edit()
                case 10:
                    client.cancelEdit()
                    client.edit(first)
                default: client.advancedOpen = true
                }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.17))
                h.layoutSubtreeIfNeeded()
                if let b = h.bitmapImageRepForCachingDisplay(in: h.bounds) {
                    h.cacheDisplay(in: h.bounds, to: b)
                    try! b.representation(using: .png, properties: [:])!.write(
                        to: URL(fileURLWithPath: CommandLine.arguments[1] + "/screen-\(idx).png"))
                }
            }
            client.certificateDraft = client.profile.pin
            let pinView = NSHostingView(
                rootView: CertificateSheet(c: client).background(Color(nsColor: .windowBackgroundColor)))
            pinView.appearance = NSAppearance(named: .aqua)
            window.contentView = pinView
            window.setContentSize(pinView.fittingSize)
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
            pinView.layoutSubtreeIfNeeded()
            if let b = pinView.bitmapImageRepForCachingDisplay(in: pinView.bounds) {
                pinView.cacheDisplay(in: pinView.bounds, to: b)
                try! b.representation(using: .png, properties: [:])!.write(
                    to: URL(fileURLWithPath: CommandLine.arguments[1] + "/certificate.png"))
            }
            client.cancelEdit()
            client.profiles = list
            client.select(second)
            var conflicting = first
            conflicting.host = "backup.example.org"
            for draft in [
                Transfer.plan([first, conflicting, second], existing: [first]),
                Transfer(importing: false, items: list),
            ] {
                let sheet = NSHostingView(
                    rootView: TransferSheet(c: client, draft: draft).tint(Color.teal).background(
                        Color(nsColor: .windowBackgroundColor)))
                sheet.appearance = NSAppearance(named: draft.importing ? .aqua : .darkAqua)
                window.contentView = sheet
                window.setContentSize(sheet.fittingSize)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
                sheet.layoutSubtreeIfNeeded()
                if let b = sheet.bitmapImageRepForCachingDisplay(in: sheet.bounds) {
                    sheet.cacheDisplay(in: sheet.bounds, to: b)
                    try! b.representation(using: .png, properties: [:])!.write(
                        to: URL(
                            fileURLWithPath: CommandLine.arguments[1]
                                + (draft.importing ? "/import.png" : "/export.png")))
                }
            }
            exit(0)
        }
    }
#endif
