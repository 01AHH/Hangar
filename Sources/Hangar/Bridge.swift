import Foundation

/// Sends session status to LiveWall's Dynamic Island.
///
/// Uses the same channel as LiveWall's `scripts/livewall-activity`: the
/// distributed notification `com.livewall.activity` with string keys `id`,
/// `source`, `title`, `state` and optional `detail` and `app`. Every update
/// for one session reuses its `id`, so LiveWall keeps it to a single row.
///
/// Only a short title (the repo's folder name) and a fixed status phrase are
/// ever sent: never prompts, transcripts, file paths or credentials.
enum LiveWallBridge {
    static let notification = Notification.Name("com.livewall.activity")
    static let bundleID = "com.arthurhinton.LiveWall"

    enum State: String, Codable { case running, attention, done }

    static func send(id: String, state: State, title: String, detail: String?,
                     source: String = "Claude Code", app: String? = "com.apple.Terminal", force: Bool = false) {
        guard force || Prefs.liveWall else { return }
        var info: [String: String] = ["id": id, "state": state.rawValue,
                                      "title": String(title.prefix(40)), "source": source]
        if let detail { info["detail"] = detail }
        if let app { info["app"] = app }
        DistributedNotificationCenter.default()
            .postNotificationName(notification, object: nil, userInfo: info, deliverImmediately: true)
    }

    /// A dummy session that appears, updates in place, asks for attention,
    /// carries on and finishes, all on one row. Proves the bridge without an agent.
    static func runDemo(step: TimeInterval = 4, log: (String) -> Void = { print($0) }) {
        let id = "hangar-demo-" + String(UUID().uuidString.prefix(4)).lowercased()
        let steps: [(State, String)] = [
            (.running, "Starting"),
            (.running, "Step 2 of 3"),
            (.attention, "Needs approval"),
            (.running, "Step 3 of 3"),
            (.done, "Finished"),
        ]
        for (i, (state, detail)) in steps.enumerated() {
            if i > 0 { Thread.sleep(forTimeInterval: step) }
            send(id: id, state: state, title: "Bridge test", detail: detail, source: "Hangar", app: nil, force: true)
            log("\(Date().formatted(date: .omitted, time: .standard))  \(id)  \(state.rawValue)  \(detail)")
        }
    }
}

/// One launched agent session, kept as a small JSON file so the hook
/// processes Claude Code runs and the Hangar window share its state.
struct Session: Codable, Identifiable, Equatable {
    enum Status: String, Codable { case ready, running, attention, finished, ended }

    let id: String
    let repo: String          // local path; never sent to LiveWall
    let title: String         // repo folder name; the only label sent
    let agent: String
    var status: Status
    var pid: Int32?
    /// Claude Code's own session ID, chosen at launch, so it can be resumed.
    var claudeSession: String?
    /// Whether anything was asked in it; only those can be resumed.
    var used: Bool?
    let started: Date
    var updated: Date

    var detail: String {
        switch status {
        case .ready:     return "Ready"
        case .running:   return "Working"
        case .attention: return "Needs approval"
        case .finished:  return "Finished, your turn"
        case .ended:     return "Session ended"
        }
    }
}

enum SessionStore {
    static let root: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Hangar", isDirectory: true)
        try? FileManager.default.createDirectory(at: url.appendingPathComponent("sessions"),
                                                 withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return url
    }()
    static var sessionsDir: URL { root.appendingPathComponent("sessions", isDirectory: true) }

    static func file(_ id: String) -> URL { sessionsDir.appendingPathComponent("\(id).json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = .prettyPrinted; return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }()

    static func load(_ id: String) -> Session? {
        (try? Data(contentsOf: file(id))).flatMap { try? decoder.decode(Session.self, from: $0) }
    }

    static func save(_ session: Session) {
        guard let data = try? encoder.encode(session) else { return }
        try? data.write(to: file(session.id), options: .atomic)
    }

    static func all() -> [Session] {
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasSuffix(".settings.json") }
            .compactMap { load($0.deletingPathExtension().lastPathComponent) }
            .sorted { $0.started > $1.started }
    }

    static func delete(_ id: String) {
        for name in ["\(id).json", "\(id).settings.json", "\(id).command", "\(id).prompt", "\(id).window"] {
            try? FileManager.default.removeItem(at: sessionsDir.appendingPathComponent(name))
        }
    }

    /// Move a session to a new status and tell LiveWall, only when it changed.
    @discardableResult
    static func transition(_ id: String, to status: Session.Status) -> Session? {
        guard var session = load(id), session.status != status else { return nil }
        // Once a session has ended, late hooks can't revive it.
        if session.status == .ended { return nil }
        session.status = status
        session.updated = Date()
        if status == .running { session.used = true }
        save(session)
        let state: LiveWallBridge.State
        switch status {
        case .ready: return session
        case .running: state = .running
        case .attention: state = .attention
        case .finished, .ended: state = .done
        }
        LiveWallBridge.send(id: id, state: state, title: session.title, detail: session.detail)
        return session
    }
}
