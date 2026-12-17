import AppKit

// メニューバーだけに出す（Info.plist の LSUIElement と同じ。swift run で動かしたときも Dock に出さない）
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
