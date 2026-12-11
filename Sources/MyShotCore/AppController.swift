import AppKit

@MainActor
public final class AppController: NSObject, NSApplicationDelegate {
    private let capture = CaptureCoordinator()
    private let shortcut = GlobalShortcut()
    private var statusItem: NSStatusItem?

    public static func run() {
        let app = NSApplication.shared
        let delegate = AppController()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if let identifier = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
           }) {
            NSApp.terminate(nil)
            return
        }

        let hasShortcut = shortcut.register { [weak self] in self?.startCapture() }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "myshot")
        item.button?.toolTip = "myshot"

        let menu = NSMenu()
        menu.autoenablesItems = false
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
        menu.addItem(withTitle: "myshot \(version)", action: nil, keyEquivalent: "").isEnabled = false
        menu.addItem(.separator())
        let captureItem = menu.addItem(withTitle: "区域截图", action: #selector(startCapture), keyEquivalent: "")
        captureItem.target = self
        if hasShortcut {
            captureItem.keyEquivalent = "a"
            captureItem.keyEquivalentModifierMask = [.command, .shift]
        } else {
            let notice = menu.addItem(withTitle: "⇧⌘A 无法注册", action: nil, keyEquivalent: "")
            notice.isEnabled = false
        }
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出 myshot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        item.menu = menu
        statusItem = item
    }

    public func applicationDidChangeScreenParameters(_ notification: Notification) {
        capture.displaysChanged()
    }

    @objc private func startCapture() {
        capture.begin()
    }
}

