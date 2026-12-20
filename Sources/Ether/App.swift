import SwiftUI

final class Delegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor()
    var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        let app = menu("Ether")
        app.addItem(
            withTitle: "About Ether", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Ether", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Ether", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let view = menu("Monitor")
        view.addItem(withTitle: "Pause or Resume Monitoring", action: #selector(pause), keyEquivalent: "p")
            .target = self
        view.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        for (title, key, action) in [
            ("Cut", "x", #selector(NSText.cut(_:))), ("Copy", "c", #selector(NSText.copy(_:))),
            ("Paste", "v", #selector(NSText.paste(_:))), ("Select All", "a", #selector(NSText.selectAll(_:))),
        ] {
            edit.addItem(withTitle: title, action: action, keyEquivalent: key)
        }
        let windows = menu("Window")
        windows.addItem(
            withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1230, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        w.title = "Ether"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.contentMinSize = NSSize(width: 1010, height: 690)
        let host = NSHostingView(rootView: Dashboard(m: monitor))
        host.sizingOptions = []
        w.contentView = host
        if let visible = NSScreen.main?.visibleFrame {
            w.setContentSize(NSSize(width: min(1230, visible.width - 30), height: min(820, visible.height - 26)))
        }
        w.center()
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        monitor.openArchive()
        let paused =
            CommandLine.arguments.contains("--disconnected") || UserDefaults.standard.bool(forKey: "usbPaused")
        monitor.start(disconnected: paused)
    }
    @objc func pause() { if monitor.phase == .paused { monitor.connect() } else { monitor.pause() } }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        UserDefaults.standard.set(monitor.phase == .paused, forKey: "usbPaused")
        monitor.pause()
    }
}

@main enum Start {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = Delegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
