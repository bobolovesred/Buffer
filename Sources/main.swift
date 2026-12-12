import AppKit

// Точка входа: приложение-агент без иконки в Dock.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)

if CommandLine.arguments.contains("--log-path") {
    print(Log.fileURL.path)
    exit(0)
}

app.run()
