import AppKit
import SwiftUI
import CoreServices
import UniformTypeIdentifiers

/// Hangar lives in the menu bar and on the edge of the screen; Settings is
/// the only window.
@MainActor
final class AppModel: ObservableObject {
    @Published var repos: [String] = Prefs.repos
    @Published var liveSessions: [Session] = []
    @Published var recent: [Session] = []
    @Published var demoRunning = false
    @Published var hotKeysTaken = 0
    @Published var liveWallRunning = false
    @Published var wallpaper: NSImage?
    @Published var terminalAccess = TerminalAccess.check()
    @Published var accessibility = AppWindows.isTrusted()
    @Published var apps: [WingApp] = Prefs.apps(.agents).map(WingApp.init)
    @Published var people: [WingApp] = Prefs.apps(.people).map(WingApp.init)
    @Published var lastError: String?
    @Published private(set) var paused = Prefs.paused
    var onShowSettings: (() -> Void)?
    var onPausedChange: ((Bool) -> Void)?
    let claudePath = Launcher.findClaude()

    let wing = WingController(kind: .agents)
    let peopleWing = WingController(kind: .people)
    private var ticks = 0
    private let activity = AgentActivity()
    /// `Hangar launch <repo>` from a shell, for a repo already in the list.
    nonisolated static let launchRequest = Notification.Name("local.hangar.launch")
    private let hotKeys = HotKeys()
    private var timer: Timer?

    init() {
        // Repos picked in the earlier launcher window.
        if Prefs.repos.isEmpty, let old = UserDefaults.standard.stringArray(forKey: "repos"), !old.isEmpty {
            Prefs.repos = old
            repos = old
        }
        wing.onNewSession = { [weak self] point in self?.showNewSessionMenu(at: point) }
        HotKeys.handler = { [weak self] n in
            if n > 100 { self?.peopleWing.toggle(number: n - 100) } else { self?.wing.toggle(number: n) }
        }
        for w in [wing, peopleWing] {
            w.onNeedsAccess = { [weak self] in self?.onShowSettings?(); self?.requestAccessibility() }
            w.onOpenSettings = { [weak self] in self?.onShowSettings?() }
            w.onTogglePause = { [weak self] in guard let self else { return }; self.setPaused(!self.paused) }
        }
        // Another app coming to the front covers a docked window: let each
        // wing react (tuck it, or step off the edge if it's locked).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = app?.bundleIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                let agents = self.wing.dockedBundleID, people = self.peopleWing.dockedBundleID
                self.wing.appActivated(bundleID, otherDocked: people)
                self.peopleWing.appActivated(bundleID, otherDocked: agents)
            }
        }
        activity.onChange = { [weak self] snap in
            guard let self else { return }
            for w in [self.wing, self.peopleWing] {
                w.working = snap.working
                w.attention = snap.attention
            }
        }
        wing.onWillOpen = { [weak self] in self?.peopleWing.tuckUnlessLocked() }
        peopleWing.onWillOpen = { [weak self] in self?.wing.tuckUnlessLocked() }
        EveryDesktop.apply(Prefs.apps(.agents) + Prefs.apps(.people))
        setShortcuts(Prefs.shortcuts)
        DistributedNotificationCenter.default().addObserver(forName: Self.launchRequest, object: nil, queue: .main) { [weak self] note in
            let repo = note.userInfo?["repo"] as? String
            MainActor.assumeIsolated {
                guard let self, let repo, Prefs.repos.contains(repo) else { return }
                self.launch(repo: repo)
            }
        }
        // Another app's container would trigger a macOS privacy prompt; skip it.
        if let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen),
           !url.path.contains("/Library/Containers/") {
            wallpaper = NSImage(contentsOf: url)
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Switch Hangar's automations off or on: the wings, shortcuts and
    /// reacting to other apps. Pausing tucks away anything docked.
    func setPaused(_ on: Bool) {
        guard on != paused else { return }
        Prefs.paused = on
        paused = on
        hlog("paused=\(on)")
        wing.setPaused(on)
        peopleWing.setPaused(on)
        setShortcuts(Prefs.shortcuts)
        onPausedChange?(on)
    }

    func setShortcuts(_ on: Bool) {
        hotKeys.setEnabled(on && !Prefs.paused)
        hotKeysTaken = hotKeys.taken
    }

    /// Reread sessions. One whose Terminal shell has gone (window closed) is
    /// ended, and LiveWall told, so nothing is left showing as running.
    func refresh() {
        var all = SessionStore.all()
        for i in all.indices where all[i].status != .ended {
            if let pid = all[i].pid, kill(pid, 0) != 0, errno == ESRCH,
               let s = SessionStore.transition(all[i].id, to: .ended) { all[i] = s }
        }
        let live = all.filter { $0.status != .ended }
        if live != liveSessions { liveSessions = live }
        wing.update(live)
        let recent = Array(all.filter { $0.status == .ended && $0.used == true && $0.claudeSession != nil }.prefix(8))
        if recent != self.recent { self.recent = recent }
        let trusted = AppWindows.isTrusted()
        if trusted != accessibility { accessibility = trusted; hlog("accessibility trusted=\(trusted)") }
        // Unread badges in the Dock turn that app's ring orange.
        ticks += 1
        activity.poll(apps: Prefs.apps(.agents) + Prefs.apps(.people))
        if accessibility, ticks % 2 == 0 {
            let badges = AppWindows.dockBadges()
            for w in [wing, peopleWing] {
                let set = Set(w.apps.filter { badges[$0.name] != nil }.map(\.bundleID))
                if set != w.badged { w.badged = set }
            }
        }
        if terminalAccess != .granted {
            let access = TerminalAccess.check()
            if access != terminalAccess { terminalAccess = access }
        }
        let lw = !NSRunningApplication.runningApplications(withBundleIdentifier: LiveWallBridge.bundleID).isEmpty
        if lw != liveWallRunning { liveWallRunning = lw }
        // Forget old ended sessions.
        for s in all.filter({ $0.status == .ended }).dropFirst(20) { SessionStore.delete(s.id) }
    }

    // MARK: Launching

    func launch(repo: String, resume: Session? = nil) {
        Prefs.remember(repo: repo)
        repos = Prefs.repos
        // Ask for Terminal access first (in Settings), never mid-launch.
        guard terminalAccess == .granted else {
            lastError = nil
            onShowSettings?()
            return
        }
        do {
            let session = try Launcher.launch(repo: URL(fileURLWithPath: repo), resume: resume?.claudeSession,
                                              startFrame: wing.sessionStartFrame())
            if let resume { SessionStore.delete(resume.id) }
            refresh()
            // Slide the new session in, as if its icon had been clicked.
            if let s = liveSessions.first(where: { $0.id == session.id }) { wing.open(s) }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            terminalAccess = TerminalAccess.check()
            onShowSettings?()
        }
    }

    func chooseRepo(andLaunch: Bool) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = andLaunch ? "Launch" : "Add"
        panel.message = "Pick a local repo"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let path = url.standardizedFileURL.path
        if andLaunch { launch(repo: path) } else { Prefs.remember(repo: path); repos = Prefs.repos }
    }

    /// macOS asks once; the answer comes back on its own time.
    func requestTerminalAccess() {
        if terminalAccess == .denied {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            return
        }
        NSApp.activate()
        Task.detached {
            let access = TerminalAccess.check(ask: true)
            await MainActor.run { self.terminalAccess = access }
        }
    }

    func requestAccessibility() {
        _ = AppWindows.isTrusted(prompt: true)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    // MARK: Apps on the wing

    private func setApps(_ list: [String], _ kind: Prefs.Kind) {
        Prefs.setApps(list, kind)
        apps = Prefs.apps(.agents).map(WingApp.init)
        people = Prefs.apps(.people).map(WingApp.init)
        wing.reloadApps()
        peopleWing.reloadApps()
        EveryDesktop.apply(Prefs.apps(.agents) + Prefs.apps(.people))
    }

    func add(app bundleID: String, to kind: Prefs.Kind) {
        let list = Prefs.apps(kind)
        guard !list.contains(bundleID) else { return }
        setApps(list + [bundleID], kind)
    }

    func remove(app bundleID: String, from kind: Prefs.Kind) {
        setApps(Prefs.apps(kind).filter { $0 != bundleID }, kind)
    }

    /// Clicking an app in Settings opens it, beside its wing if allowed.
    func openApp(_ app: WingApp, kind: Prefs.Kind) {
        (kind == .agents ? wing : peopleWing).open(app)
    }

    /// "Add app": suggested installed apps first, then any other app.
    func showAddAppMenu(for kind: Prefs.Kind) {
        let menu = NSMenu()
        let current = Set(Prefs.apps(kind))
        let pool = kind == .agents ? WingApp.suggested : WingApp.suggestedPeople
        let suggested = pool.map(WingApp.init).filter { $0.url != nil && !current.contains($0.bundleID) }
        for app in suggested {
            let item = ActionItem(title: app.name) { [weak self] in self?.add(app: app.bundleID, to: kind) }
            let icon = app.icon.copy() as! NSImage
            icon.size = NSSize(width: 18, height: 18)
            item.image = icon
            menu.addItem(item)
        }
        if !suggested.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ActionItem(title: "Choose another app…") { [weak self] in self?.chooseApp(for: kind) })
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func chooseApp(for kind: Prefs.Kind) {
        NSApp.activate()
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = "Add"
        panel.message = "Choose an app to put on the \(kind == .agents ? "Agents" : "People") wing"
        guard panel.runModal() == .OK, let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier else { return }
        add(app: id, to: kind)
    }

    func putAllBack() {
        wing.putAllBack()
        peopleWing.putAllBack()
    }

    func forget(repo: String) {
        Prefs.repos = Prefs.repos.filter { $0 != repo }
        repos = Prefs.repos
    }

    func runDemo() {
        demoRunning = true
        Task.detached {
            LiveWallBridge.runDemo(step: 3, log: { _ in })
            await MainActor.run { self.demoRunning = false }
        }
    }

    // MARK: Menus

    /// The wing's + : recent repos, another folder, and sessions to resume.
    func showNewSessionMenu(at point: NSPoint) {
        let menu = NSMenu()
        addNewSessionItems(to: menu)
        wing.menuOpen = true
        menu.popUp(positioning: nil, at: NSPoint(x: point.x - (Prefs.side == .right ? 220 : 0), y: point.y), in: nil)
        wing.menuOpen = false
    }

    func addNewSessionItems(to menu: NSMenu) {
        let header = NSMenuItem(title: "New Claude Code session", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for repo in repos {
            menu.addItem(ActionItem(title: (repo as NSString).lastPathComponent, symbol: "folder") { [weak self] in
                self?.launch(repo: repo)
            })
        }
        menu.addItem(ActionItem(title: "Choose folder…", symbol: "folder.badge.plus") { [weak self] in
            self?.chooseRepo(andLaunch: true)
        })
        if !recent.isEmpty {
            menu.addItem(.separator())
            let resume = NSMenuItem(title: "Resume", action: nil, keyEquivalent: "")
            resume.isEnabled = false
            menu.addItem(resume)
            for s in recent {
                let when = s.updated.formatted(.relative(presentation: .named))
                menu.addItem(ActionItem(title: "\(s.title) · \(when)", symbol: "arrow.uturn.backward") { [weak self] in
                    self?.launch(repo: s.repo, resume: s)
                })
            }
        }
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(title: String, symbol: String? = nil, key: String = "", run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var model: AppModel!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var welcomeWindow: NSWindow?
    private var welcomeKeyMonitor: Any?
    private var welcomeActivationObserver: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Opened from the .dmg or Downloads: offer to move to Applications first.
        if ApplicationsMover.moveIfNeeded() { return }
        model = AppModel()
        hlog("launched, accessibility trusted=\(AppWindows.isTrusted())")
        model.onShowSettings = { [weak self] in self?.showSettings() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: Prefs.side == .right ? "sidebar.right" : "sidebar.left",
                                           accessibilityDescription: "Hangar")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateStatusIcon(paused: model.paused)
        model.onPausedChange = { [weak self] paused in self?.updateStatusIcon(paused: paused) }
        if !Prefs.defaults.bool(forKey: "welcomed") {
            showWelcome()   // asks for Accessibility on its own step
            return
        }
        showSettings()
        // Ask macOS straight away, so Hangar is already in the Accessibility
        // list with its switch ready to turn on.
        if !AppWindows.isTrusted() { model.requestAccessibility() }
    }

    // MARK: Welcome

    /// The full-screen first-run welcome (also from the menu bar).
    func showWelcome() {
        guard welcomeWindow == nil, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let view = WelcomeView(model: model,
                               onOpenSettings: { [weak self] in self?.showSettings() },
                               onFinish: { [weak self] in self?.closeWelcome() })
        let window = WelcomeWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = .statusBar
        window.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces]
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.contentView = FirstMouseHostingView(rootView: view)
        window.setFrame(screen.frame, display: true)
        window.alphaValue = 0
        welcomeWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.6; window.animator().alphaValue = 1 }
        // "Allow Accessibility" sends the user to System Settings, which opens
        // at a normal window level — behind this full-screen overlay. Drop the
        // overlay below it while another app is up front, and float it back
        // when Hangar returns, so the switch they need is actually visible.
        welcomeActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let window = self?.welcomeWindow else { return }
                if app?.bundleIdentifier == Bundle.main.bundleIdentifier {
                    window.level = .statusBar
                    window.orderFront(nil)
                } else {
                    window.level = .normal
                }
            }
        }
        // Esc, ⌘W, ⌘Q or ⌘. always gets out.
        welcomeKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let command = event.modifierFlags.contains(.command)
            let key = event.charactersIgnoringModifiers?.lowercased()
            guard event.keyCode == 53 || (command && ["q", "w", "."].contains(key)) else { return event }
            Prefs.defaults.set(true, forKey: "welcomed")
            self?.closeWelcome()
            return nil
        }
    }

    private func closeWelcome() {
        guard let window = welcomeWindow else { return }
        welcomeWindow = nil
        if let welcomeKeyMonitor { NSEvent.removeMonitor(welcomeKeyMonitor) }
        welcomeKeyMonitor = nil
        if let welcomeActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(welcomeActivationObserver)
        }
        welcomeActivationObserver = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.6; window.animator().alphaValue = 0 },
                                             completionHandler: { window.orderOut(nil) })
    }

    /// The menu bar icon: a pause badge while Hangar is paused.
    private func updateStatusIcon(paused: Bool) {
        let name = paused ? "pause.circle" : (Prefs.side == .right ? "sidebar.right" : "sidebar.left")
        statusItem.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: paused ? "Hangar (paused)" : "Hangar")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(); return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        model.addNewSessionItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(ActionItem(title: "Settings…", key: ",") { [weak self] in self?.showSettings() })
        menu.addItem(ActionItem(title: model.paused ? "Resume Hangar" : "Pause Hangar") { [weak self] in
            guard let model = self?.model else { return }
            model.setPaused(!model.paused)
        })
        menu.addItem(ActionItem(title: "Put All Windows Back") { [weak self] in self?.model.putAllBack() })
        menu.addItem(ActionItem(title: "Show Welcome…") { [weak self] in self?.showWelcome() })
        menu.addItem(.separator())
        menu.addItem(ActionItem(title: "Quit Hangar", key: "q") { NSApp.terminate(nil) })
    }

    func showSettings() {
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 812, height: 664),
                                  styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.title = "Hangar"
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(Palette.window)
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

/// Whether Hangar may control Terminal (macOS Automation permission).
enum TerminalAccess {
    case granted, denied, unknown

    static func check(ask: Bool = false) -> TerminalAccess {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.Terminal")
        // Terminal must be running to be asked about.
        if ask, NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            NSWorkspace.shared.openApplication(at: url, configuration: config)
            Thread.sleep(forTimeInterval: 1.5)
        }
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .unknown
        }
    }
}
