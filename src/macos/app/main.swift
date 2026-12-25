import AppKit

let app = NSApplication.shared
#if !PREVIEW
    if AppInstaller.installIfNeeded() { exit(0) }
#endif
let delegate = AppDelegate(client: Client())
#if PREVIEW
    app.setActivationPolicy(.accessory)
#else
    app.setActivationPolicy(.regular)
#endif
app.delegate = delegate
app.run()
