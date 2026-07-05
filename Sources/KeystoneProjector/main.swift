import AppKit

// Programmatic AppKit entry point. Using main.swift (rather than @main) keeps
// the app buildable as a plain SwiftPM executable that we later wrap into a
// .app bundle so macOS grants it Screen Recording permission.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
