import AppKit
import ApplicationServices

/// An app on the wing, such as Claude, ChatGPT or Warp.
struct WingApp: Identifiable, Equatable {
    let bundleID: String
    var id: String { "app:" + bundleID }

    var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
    var name: String {
        guard let url else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
    var icon: NSImage {
        url.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "app", accessibilityDescription: nil)!
    }
    var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
    }

    /// Messaging apps offered first when adding to People, if installed.
    static let suggestedPeople = ["com.tinyspeck.slackmacgap", "com.apple.MobileSMS", "com.hnc.Discord",
                                  "com.microsoft.teams2", "ru.keepcoder.Telegram", "net.whatsapp.WhatsApp",
                                  "org.whispersystems.signal-desktop", "com.apple.mail", "com.superhuman.electron",
                                  "notion.id", "com.linear"]

    /// Agent apps offered first when adding, if installed.
    static let suggested = ["com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex",
                            "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "com.googlecode.iterm2",
                            "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "ai.perplexity.mac",
                            "com.microsoft.VSCode", "dev.zed.Zed", "com.apple.Terminal"]
}

/// Moves other apps' windows through the Accessibility API, which macOS
/// lets Hangar do once you allow it.
enum AppWindows {
    /// Open or bring forward an app the ordinary way (no window moving).
    static func open(_ app: WingApp) {
        if let running = app.running, !running.isTerminated {
            if running.isHidden { running.unhide() }
            running.activate()
        }
        // Also asks the app to reopen a window if it has none.
        guard let url = app.url else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    /// Dock badges (unread counts) by app name, read from the Dock.
    static func dockBadges() -> [String: String] {
        guard isTrusted(), let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return [:] }
        var badges: [String: String] = [:]
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        for list in (value(root, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            for item in (value(list, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                if let title = value(item, kAXTitleAttribute) as? String,
                   let label = value(item, "AXStatusLabel") as? String, !label.isEmpty {
                    badges[title] = label
                }
            }
        }
        return badges
    }

    static func isTrusted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    /// The app's window to slide, launching or reopening the app if needed.
    /// With park, the window is moved there (off screen) as soon as it's
    /// found, before a hidden app is shown, so it never flashes in its old
    /// spot. Call off the main thread: it may wait for the app to start.
    static func prepareWindow(for app: WingApp, park: NSRect? = nil) -> (AXUIElement, NSRunningApplication, NSRect?)? {
        var running = app.running
        if running == nil || running?.isTerminated == true {
            guard let url = app.url else { return nil }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: config)
            for _ in 0..<100 where running == nil { Thread.sleep(forTimeInterval: 0.05); running = app.running }
        }
        guard let running else { return nil }
        for attempt in 0..<160 {
            if let window = mainWindow(of: running.processIdentifier) {
                let before = frame(of: window)
                if let park { setFrame(window, park) }
                setBool(window, kAXMinimizedAttribute, false)
                if running.isHidden { running.unhide() }
                return (window, running, before)
            }
            // Some hidden apps only list their windows once shown.
            if attempt == 6, running.isHidden { running.unhide() }
            // Running with no window (closed): ask it to reopen one.
            if attempt == 15, let url = app.url {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = false
                NSWorkspace.shared.openApplication(at: url, configuration: config)
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
        return nil
    }

    static func mainWindow(of pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        for attr in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let w = value(app, attr), CFGetTypeID(w) == AXUIElementGetTypeID() {
                return (w as! AXUIElement)
            }
        }
        let windows = (value(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        return windows.first { (value($0, kAXSubroleAttribute) as? String) == kAXStandardWindowSubrole } ?? windows.first
    }

    /// Frame in AppKit coordinates (bottom-left origin).
    static func frame(of window: AXUIElement) -> NSRect? {
        guard let posValue = value(window, kAXPositionAttribute), let sizeValue = value(window, kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posValue as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: pos.x, y: mainHeight - pos.y - size.height, width: size.width, height: size.height)
    }

    static func setFrame(_ window: AXUIElement, _ r: NSRect, sizeToo: Bool = true) {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        var pos = CGPoint(x: r.minX, y: mainHeight - r.maxY)
        var size = r.size
        guard let posValue = AXValueCreate(.cgPoint, &pos) else { return }
        // Move first, then size, then move again: macOS caps a window's size
        // to the screen it's on at the time, so sizing it while it's still on
        // a smaller screen (say, the laptop's) leaves it short on a bigger one.
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        if sizeToo, let v = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, v)
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, posValue)
        }
    }

    static func raise(_ window: AXUIElement) {
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }

    /// How long a window takes to slide in or out; the wing moves with it.
    static let slideDuration: TimeInterval = 0.28

    /// Slide horizontally from one frame to another, timed rather than
    /// stepped, so it stays smooth however long each move takes.
    static func slide(_ window: AXUIElement, from: NSRect, to: NSRect, duration: TimeInterval = slideDuration) {
        setFrame(window, from, sizeToo: false)
        let start = ProcessInfo.processInfo.systemUptime
        while true {
            let t = min(1, (ProcessInfo.processInfo.systemUptime - start) / duration)
            let e = 1 - pow(1 - CGFloat(t), 3)
            setFrame(window, NSRect(x: from.minX + (to.minX - from.minX) * e, y: to.minY, width: to.width, height: to.height),
                     sizeToo: false)
            if t >= 1 { break }
            Thread.sleep(forTimeInterval: 1.0 / 120)
        }
    }

    private static func value(_ element: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attr as CFString, &v) == .success ? v : nil
    }

    private static func setBool(_ element: AXUIElement, _ attr: String, _ on: Bool) {
        AXUIElementSetAttributeValue(element, attr as CFString, (on ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
    }
}
