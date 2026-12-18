import AppKit
import Foundation

/// Launches Claude Code in a Terminal window for one repo, with Hangar's hooks
/// attached to that session only (`claude --settings <file>`). Nothing global
/// changes: your own settings, login and approval rules load as usual.
enum Launcher {
    struct LaunchError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The installed `claude` CLI. Never installs anything.
    static func findClaude() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        if let hit = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return hit }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/zsh")
        task.arguments = ["-lc", "command -v claude"]
        let pipe = Pipe(); task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        task.waitUntilExit()
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return FileManager.default.isExecutableFile(atPath: path) ? path : nil
    }

    /// This executable; the hooks call back into it.
    static var selfPath: String {
        Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? CommandLine.arguments[0]
    }

    /// Start a session. `resume` is a Claude Code session ID to carry on.
    @discardableResult
    static func launch(repo: URL, prompt: String? = nil, resume: String? = nil, startFrame: NSRect? = nil) throws -> Session {
        guard let claude = findClaude() else {
            throw LaunchError(message: "Claude Code isn't installed (no `claude` on this Mac).")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: repo.path, isDirectory: &isDir), isDir.boolValue else {
            throw LaunchError(message: "\(repo.path) isn't a folder.")
        }

        let id = "hangar-" + String(UUID().uuidString.prefix(8)).lowercased()
        let claudeSession = resume ?? UUID().uuidString.lowercased()
        let now = Date()
        var session = Session(id: id, repo: repo.path, title: repo.lastPathComponent, agent: "Claude Code",
                              status: .ready, pid: nil, claudeSession: claudeSession, used: resume != nil,
                              started: now, updated: now)
        SessionStore.save(session)

        let dir = SessionStore.sessionsDir
        let settingsURL = dir.appendingPathComponent("\(id).settings.json")
        try settingsJSON(id: id).write(to: settingsURL, options: .atomic)

        // A first prompt goes to Claude only, through a file the script reads
        // and deletes at once.
        var promptLines = ""
        if let prompt, !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let promptURL = dir.appendingPathComponent("\(id).prompt")
            try Data(prompt.utf8).write(to: promptURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: promptURL.path)
            promptLines = """
            prompt=$(cat \(q(promptURL.path))); rm -f \(q(promptURL.path))
            set -- "$@" -- "$prompt"
            """
        }

        let me = q(selfPath)
        let sessionFlag = resume != nil ? "--resume" : "--session-id"
        let script = """
        #!/bin/zsh
        # Hangar session \(id). Generated; deletes itself.
        rm -f -- "$0"
        cd \(q(repo.path)) || exit 1
        \(me) hook pid \(id) $$
        set -- \(sessionFlag) \(claudeSession)
        \(promptLines)
        clear
        \(q(claude)) --settings \(q(settingsURL.path)) "$@"
        \(me) hook exit \(id) </dev/null
        """
        let scriptURL = dir.appendingPathComponent("\(id).command")
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        guard let windowID = TerminalWindows.open(command: "\(q(scriptURL.path)); exit",
                                                  title: repo.lastPathComponent,
                                                  startFrame: startFrame) else {
            SessionStore.delete(id)
            throw LaunchError(message: "Couldn't open a Terminal window. Allow Hangar to control Terminal in System Settings → Privacy & Security → Automation.")
        }
        SessionStore.setWindow(windowID, for: id)
        session.updated = Date()
        return session
    }

    /// Session-only hooks. Async so they can never slow or block Claude Code.
    static func settingsJSON(id: String) throws -> Data {
        func hook(_ event: String) -> [[String: Any]] {
            [["hooks": [["type": "command", "command": "\(q(selfPath)) hook \(event) \(id)",
                         "timeout": 10, "async": true]]]]
        }
        let hooks: [String: Any] = [
            "UserPromptSubmit": hook("prompt"),
            "Notification": hook("notify"),
            "PostToolUse": hook("tool"),
            "Stop": hook("stop"),
            "SessionEnd": hook("end"),
        ]
        return try JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys])
    }

    /// Single-quote for the shell.
    static func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

extension SessionStore {
    static func setWindow(_ windowID: Int, for id: String) {
        try? String(windowID).write(to: sessionsDir.appendingPathComponent("\(id).window"), atomically: true, encoding: .utf8)
    }

    static func window(for id: String) -> Int? {
        (try? String(contentsOf: sessionsDir.appendingPathComponent("\(id).window"), encoding: .utf8))
            .flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}

/// Terminal windows, through Terminal's AppleScript dictionary. macOS asks
/// once for permission to control Terminal.
enum TerminalWindows {
    private static let terminal = "com.apple.Terminal"

    @discardableResult
    private static func run(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("Hangar: AppleScript failed: \(error)") }
        return error == nil ? result : nil
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// Run a command in a new Terminal window; returns the window's ID.
    /// With startFrame, the window is moved there straight away, in the same
    /// script, so it doesn't sit in Terminal's default spot first.
    static func open(command: String, title: String, startFrame: NSRect? = nil) -> Int? {
        let place = startFrame.map { "set bounds of w to \(appleBounds($0))" } ?? ""
        let result = run("""
        tell application id "\(terminal)"
            set t to do script "\(esc(command))"
            set w to window 1
            repeat with cw in windows
                if (tabs of cw) contains t then
                    set w to cw
                    exit repeat
                end if
            end repeat
            \(place)
            set custom title of t to "\(esc(title))"
            set title displays custom title of t to true
            return id of w
        end tell
        """)
        guard let result, result.int32Value != 0 else { return nil }
        return Int(result.int32Value)
    }

    static func exists(_ id: Int) -> Bool {
        run("tell application id \"\(terminal)\" to return exists window id \(id)")?.booleanValue ?? false
    }

    /// Slide a window between two frames (screen coordinates, bottom-left
    /// origin), showing it first or hiding it after.
    static func slide(_ id: Int, from: NSRect, to: NSRect, show: Bool, steps: Int = 7) {
        var frames: [NSRect] = []
        for i in 1...steps {
            let t = easeOut(CGFloat(i) / CGFloat(steps))
            frames.append(NSRect(x: from.minX + (to.minX - from.minX) * t, y: to.minY,
                                 width: to.width, height: to.height))
        }
        let bounds = frames.map(appleBounds).joined(separator: ", ")
        run("""
        tell application id "\(terminal)"
            if not (exists window id \(id)) then return
            set w to window id \(id)
            \(show ? "set bounds of w to \(appleBounds(from))\n    set visible of w to true\n    set index of w to 1" : "")
            repeat with b in {\(bounds)}
                set bounds of w to (contents of b)
            end repeat
            \(show ? "activate" : "set visible of w to false")
        end tell
        """)
    }

    /// Show a window again at a normal size, centred: "put it back".
    static func restore(_ id: Int, in screen: NSScreen) {
        let v = screen.visibleFrame
        let frame = NSRect(x: v.midX - 400, y: v.midY - 280, width: 800, height: 560)
        run("""
        tell application id "\(terminal)"
            if not (exists window id \(id)) then return
            set bounds of window id \(id) to \(appleBounds(frame))
            set visible of window id \(id) to true
        end tell
        """)
    }

    /// AppleScript bounds: {left, top, right, bottom}, top-left origin.
    private static func appleBounds(_ r: NSRect) -> String {
        let mainHeight = NSScreen.screens.first?.frame.height ?? r.maxY
        return "{\(Int(r.minX)), \(Int(mainHeight - r.maxY)), \(Int(r.maxX)), \(Int(mainHeight - r.minY))}"
    }

    private static func easeOut(_ t: CGFloat) -> CGFloat { 1 - pow(1 - t, 3) }
}

/// What each hook means for the session. Hook input arrives on stdin and is
/// read only for Notification, and then only its `notification_type`; the
/// prompt, message and transcript path in it are ignored.
enum HookHandler {
    static func handle(event: String, id: String, extra: [String]) {
        switch event {
        case "pid":
            if var s = SessionStore.load(id), let pid = extra.first.flatMap(Int32.init) {
                s.pid = pid; s.updated = Date(); SessionStore.save(s)
            }
        case "prompt":
            drainStdin()
            SessionStore.transition(id, to: .running)
        case "notify":
            // Only Claude Code's own signal that it is waiting on the person
            // counts. Idle reminders and other notices are ignored.
            let type = readNotificationType()
            if type == "permission_prompt" || type == "elicitation_dialog" {
                SessionStore.transition(id, to: .attention)
            }
        case "tool":
            drainStdin()
            // A tool ran, so any approval it waited on was given.
            if SessionStore.load(id)?.status == .attention { SessionStore.transition(id, to: .running) }
        case "stop":
            drainStdin()
            SessionStore.transition(id, to: .finished)
        case "end", "exit":
            if event == "end" { drainStdin() }
            SessionStore.transition(id, to: .ended)
        default:
            break
        }
    }

    private static func drainStdin() {
        if isatty(STDIN_FILENO) == 0 { _ = FileHandle.standardInput.readDataToEndOfFile() }
    }

    private static func readNotificationType() -> String? {
        guard isatty(STDIN_FILENO) == 0 else { return nil }
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return json?["notification_type"] as? String
    }
}
