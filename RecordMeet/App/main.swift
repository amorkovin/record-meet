import AppKit

// The MP3 encoder runs as a child process fed through a pipe; a dead encoder must not kill the app.
signal(SIGPIPE, SIG_IGN)

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
