import AppKit

if CommandLine.arguments.contains(HyperGuard.argument) { HyperGuard.run() }

Launch.handOverIfRunning()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
