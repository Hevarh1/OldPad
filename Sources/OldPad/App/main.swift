import AppKit
import Foundation

// Strip inherited host/IDE environment variables (most critically ELECTRON_RUN_AS_NODE=1)
// so Electron apps launched through OldPad (e.g. Antigravity, Antigravity IDE, VS Code)
// don't boot in headless Node mode and exit immediately with status 0.
let pollutedExactKeys = [
    "ELECTRON_RUN_AS_NODE",
    "ELECTRON_NO_ATTACH_CONSOLE",
    "ELECTRON_NO_ASAR"
]
let pollutedPrefixes = [
    "VSCODE_",
    "ANTIGRAVITY_",
    "NODE_",
    "CURSOR_"
]
for key in ProcessInfo.processInfo.environment.keys {
    if pollutedExactKeys.contains(key) || pollutedPrefixes.contains(where: { key.hasPrefix($0) }) {
        unsetenv(key)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
