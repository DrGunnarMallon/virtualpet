import AppKit

// Desktop Cats for macOS: a menu bar app (no Dock icon) that puts little cats on your desktop.
let application = NSApplication.shared
let controller = CatApp()
application.delegate = controller
application.setActivationPolicy(.accessory)
application.run()
