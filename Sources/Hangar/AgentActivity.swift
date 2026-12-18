import AppKit
import ApplicationServices

/// Which wing apps have an agent working, or waiting on you, from signals the
/// apps give themselves (never guessed from screen text):
///
/// - Terminals such as Warp: Claude Code sessions report through LiveWall's
///   `com.livewall.activity` notification, tagged with the app they run in.
/// - Claude and ChatGPT desktop: while a reply is being written they show a
///   Stop button, and Claude's sidebar marks the chat "Running" (the same
///   signal LiveWall reads), seen through Accessibility.
@MainActor
final class AgentActivity {
    struct Snapshot: Equatable {
        var working: Set<String> = []
        var attention: Set<String> = []
    }

    var onChange: ((Snapshot) -> Void)?
    private(set) var snapshot = Snapshot()

    /// Activity ID → (app bundle ID, state, when), from the notification.
    private var reported: [String: (app: String, state: String, at: Date)] = [:]
    private var chatAppsBusy: Set<String> = []
    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "hangar.activity")
    private var scanning = false

    static let chatApps = ["com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex"]

    init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.livewall.activity"), object: nil, queue: .main) { [weak self] note in
            let info = note.userInfo ?? [:]
            MainActor.assumeIsolated { self?.received(info) }
        }
    }

    private func received(_ info: [AnyHashable: Any]) {
        guard let id = info["id"] as? String, let app = info["app"] as? String, !app.isEmpty,
              let state = info["state"] as? String else { return }
        if state == "done" { reported[id] = nil } else { reported[id] = (app, state, Date()) }
        publish()
    }

    /// Call every second or two with the bundle IDs on the wings.
    func poll(apps: [String]) {
        // A session that went quiet for hours without finishing is stale.
        reported = reported.filter { Date().timeIntervalSince($0.value.at) < 3 * 3600 }
        let targets = apps.filter { Self.chatApps.contains($0) }
        guard !scanning, AppWindows.isTrusted(), !targets.isEmpty else { publish(); return }
        let pids = targets.compactMap { id in
            NSRunningApplication.runningApplications(withBundleIdentifier: id).first.map { (id, $0.processIdentifier) }
        }
        scanning = true
        queue.async {
            let busy = Set(pids.filter { Self.isGenerating(pid: $0.1) }.map(\.0))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.scanning = false
                    self.chatAppsBusy = busy
                    self.publish()
                }
            }
        }
    }

    private func publish() {
        var next = Snapshot()
        for entry in reported.values {
            if entry.state == "attention" { next.attention.insert(entry.app) } else { next.working.insert(entry.app) }
        }
        next.working.formUnion(chatAppsBusy)
        next.working.subtract(next.attention)
        guard next != snapshot else { return }
        snapshot = next
        onChange?(next)
    }

    // MARK: Chat apps

    private nonisolated static let stopLabels: Set<String> = ["stop response", "stop generating", "stop streaming", "stop"]

    private nonisolated static func value(_ element: AXUIElement, _ attribute: String) -> AnyObject? {
        var result: AnyObject?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
    }

    /// True while the app shows a Stop button, or a chat marked "Running".
    private nonisolated static func isGenerating(pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        for window in (value(app, "AXWindows") as? [AXUIElement]) ?? [] {
            var stack = [window]
            var visited = 0
            while let element = stack.popLast(), visited < 6000 {
                visited += 1
                let role = value(element, "AXRole") as? String
                if role == "AXButton" {
                    let labels = [value(element, "AXDescription") as? String, value(element, "AXTitle") as? String]
                        .compactMap { $0?.lowercased() }
                    if labels.contains(where: stopLabels.contains) { return true }
                }
                if role == "AXImage" || (value(element, "AXSubrole") as? String) == "AXApplicationStatus",
                   (value(element, "AXDescription") as? String)?.lowercased() == "running" {
                    return true
                }
                stack += (value(element, "AXChildren") as? [AXUIElement]) ?? []
            }
        }
        return false
    }
}
