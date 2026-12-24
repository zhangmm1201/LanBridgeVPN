import AppKit

let app = NSApplication.shared
let delegate = AppDelegate(client: Client())
#if PREVIEW
    app.setActivationPolicy(.accessory)
#else
    app.setActivationPolicy(.regular)
#endif
app.delegate = delegate
app.run()
