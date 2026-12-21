import AppKit
import SwiftUI

/// A wing: a slim pill on the edge of the screen. The Agents wing holds your
/// agent apps (Claude, ChatGPT, Warp…), then a Claude Code session per repo,
/// then +. The People wing, on the other edge, holds Slack, Messages and such.
/// It stays out of sight until the pointer reaches that edge. Resting on (or
/// clicking) an icon opens that app, launching it if needed, and slides its
/// window in beside the wing; leaving (or clicking again) tucks it back out.
@MainActor
final class WingController: ObservableObject {
    let kind: Prefs.Kind
    @Published private(set) var apps: [WingApp]
    /// Apps with an unread badge in the Dock.
    @Published var badged: Set<String> = []
    /// Apps with an agent working, or waiting on you (see AgentActivity).
    @Published var working: Set<String> = []
    @Published var attention: Set<String> = []
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var openID: String?
    /// The open item, locked: it stays out when the pointer leaves.
    @Published private(set) var lockedID: String?
    @Published var menuOpen = false
    /// Automations off: only the left wing answers the edge, showing just
    /// a play button.
    @Published private(set) var paused = Prefs.paused

    var onNewSession: ((NSPoint) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onTogglePause: (() -> Void)?
    /// The wing on the left edge carries the pause / play switch.
    var hostsPower: Bool { side == .left }
    /// An app needs Accessibility access before its window can move.
    var onNeedsAccess: (() -> Void)?
    /// About to slide something in; the other wing tucks its window away.
    var onWillOpen: (() -> Void)?

    var side: Prefs.Side { Prefs.side(kind) }

    private let panel: NSPanel
    private var revealed = false
    /// A locked item whose window another app has come in front of: the
    /// wing goes back off the edge instead of floating over that app, and
    /// comes back (raising the item) when the pointer pushes the edge.
    private var covered = false
    private var dockFrame: NSRect?
    private var leaveTimer: Timer?
    private var monitors: [Any] = []
    private let slideQueue = DispatchQueue(label: "hangar.slide")
    /// Each app's window while it's beside the wing, and where it was before.
    private var appWindows: [String: AXUIElement] = [:]
    private var originalFrames: [String: NSRect] = [:]

    static let width: CGFloat = 64
    static let fillet: CGFloat = 12
    static let itemHeight: CGFloat = 58
    static let dividerHeight: CGFloat = 11
    static let gearHeight: CGFloat = 30

    init(kind: Prefs.Kind) {
        self.kind = kind
        apps = Prefs.apps(kind).map(WingApp.init)
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 120),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = FirstMouseHostingView(rootView: WingView(controller: self))
        panel.alphaValue = 0

        let track: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.pointerMoved() } }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: track) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { track($0); return $0 }) { monitors.append(m) }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place(animated: false) }
        }
    }

    // MARK: Items

    func update(_ live: [Session]) {
        let ordered = live.sorted { $0.started < $1.started }
        guard ordered != sessions else { return }
        sessions = ordered
        if let openID, !openID.hasPrefix("app:"), !ordered.contains(where: { $0.id == openID }) {
            self.openID = nil; dockFrame = nil
        }
        place(animated: revealed)
    }

    func reloadApps() {
        let list = Prefs.apps(kind).map(WingApp.init)
        guard list != apps else { return }
        if let openID, openID.hasPrefix("app:"), !list.contains(where: { $0.id == openID }) { tuck(animated: false) }
        apps = list
        place(animated: revealed)
    }

    /// Shortcut number n (1-based): apps first, then sessions.
    func toggle(number n: Int) {
        guard !paused else { return }
        let i = n - 1
        if apps.indices.contains(i) { toggle(apps[i]) }
        else if kind == .agents, sessions.indices.contains(i - apps.count) { toggle(sessions[i - apps.count]) }
    }

    // MARK: Opening and tucking

    /// Click: open it; click it while open to lock it out; click it while
    /// locked to unlock and tuck it away.
    func toggle(_ session: Session) { click(session.id) { open(session) } }
    func toggle(_ app: WingApp) { click(app.id) { open(app) } }

    /// For `Hangar snapshot`: show an item as open (and locked) without moving windows.
    func previewOpen(_ id: String, locked: Bool) { openID = id; lockedID = locked ? id : nil }

    private func click(_ id: String, open: () -> Void) {
        guard openID == id else { open(); return }
        if lockedID == id { tuck() } else { lockedID = id }
    }

    /// The app whose window is docked here, if any (Terminal for a session).
    var dockedBundleID: String? {
        guard let id = openID else { return nil }
        return id.hasPrefix("app:") ? String(id.dropFirst(4)) : "com.apple.Terminal"
    }

    /// Some app came to the front. If it isn't what's docked here (or on the
    /// other wing, or Hangar), it's now over the docked window: tuck an
    /// unlocked item away; for a locked one, take the wing off the edge.
    func appActivated(_ bundleID: String?, otherDocked: String?) {
        guard !paused, let mine = dockedBundleID, dockFrame != nil else { return }
        // Brought back to the front by hand (its window, the Dock, ⌘-Tab):
        // put the wing back beside it, as if the edge had been pushed.
        if bundleID == mine {
            if covered || !revealed {
                covered = false
                revealed = true
                place(animated: true, duration: AppWindows.slideDuration)
            }
            return
        }
        guard let bundleID, bundleID != otherDocked, bundleID != Bundle.main.bundleIdentifier else { return }
        if lockedID == nil {
            tuck()
        } else if !covered {
            covered = true
            leaveTimer?.invalidate(); leaveTimer = nil
            revealed = false
            place(animated: true)
        }
    }

    /// Bring the docked window back in front (after it was covered).
    private func raiseDocked() {
        guard let id = openID, let frame = dockFrame else { return }
        if id.hasPrefix("app:") {
            let bundleID = String(id.dropFirst(4))
            let window = appWindows[bundleID]
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
            if let window { slideQueue.async { AppWindows.raise(window) } }
        } else if let windowID = SessionStore.window(for: id) {
            slideQueue.async { TerminalWindows.slide(windowID, from: frame, to: frame, show: true, steps: 1) }
        }
    }

    /// The other wing is opening something: tuck this one away, unless it's
    /// locked, so a locked app stays out on its edge (Slack locked on the
    /// left while you work in an agent on the right).
    func tuckUnlessLocked() { if lockedID == nil { tuck() } }

    /// What was open when something new was picked. It stays where it is
    /// while the new one slides in over it, and is put away after.
    struct Outgoing { let id: String; let frame: NSRect; let away: NSRect; let window: AXUIElement? }

    private func detachOpen() -> Outgoing? {
        guard let id = openID else { return nil }
        covered = false
        let out = dockFrame.map { frame in
            Outgoing(id: id, frame: frame, away: offscreen(frame),
                     window: id.hasPrefix("app:") ? appWindows[String(id.dropFirst(4))] : nil)
        }
        openID = nil
        lockedID = nil
        dockFrame = nil
        return out
    }

    /// Put away what was open before, now that the new one covers it.
    /// Call on the slide queue.
    nonisolated static func putAway(_ out: Outgoing?) {
        guard let out else { return }
        if out.id.hasPrefix("app:") {
            let bundleID = String(out.id.dropFirst(4))
            if let window = out.window { AppWindows.setFrame(window, out.away, sizeToo: false) }
            DispatchQueue.main.async {
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.hide()
            }
        } else if let windowID = SessionStore.window(for: out.id) {
            TerminalWindows.slide(windowID, from: out.frame, to: out.away, show: false, steps: 1)
        }
    }

    private func dockTarget(width desired: CGFloat? = nil) -> (NSRect, NSScreen) {
        let screen = currentScreen
        let v = screen.visibleFrame
        let w = desired ?? max(320, (v.width * Prefs.width(kind).fraction).rounded())
        let frame = side == .right
            ? NSRect(x: v.maxX - w, y: v.minY, width: w, height: v.height)
            : NSRect(x: v.minX, y: v.minY, width: w, height: v.height)
        return (frame, screen)
    }

    private func offscreen(_ r: NSRect) -> NSRect { r.offsetBy(dx: side == .right ? r.width : -r.width, dy: 0) }

    /// Where a new session's Terminal window should first appear: docked
    /// size, just past the edge, so it never shows in the middle first.
    func sessionStartFrame() -> NSRect { offscreen(dockTarget().0) }

    func open(_ session: Session) {
        guard let windowID = SessionStore.window(for: session.id) else { return }
        onWillOpen?()
        let outgoing = detachOpen()
        let (target, _) = dockTarget()
        openID = session.id
        dockFrame = target
        revealed = true
        place(animated: true, duration: AppWindows.slideDuration)
        let start = offscreen(target)
        slideQueue.async {
            TerminalWindows.slide(windowID, from: start, to: target, show: true)
            Self.putAway(outgoing)
        }
    }

    func open(_ app: WingApp) {
        // Without Accessibility access, still open the app, just not beside the wing.
        let trusted = AppWindows.isTrusted()
        hlog("open app \(app.bundleID) trusted=\(trusted)")
        guard trusted else { AppWindows.open(app); onNeedsAccess?(); return }
        onWillOpen?()
        let outgoing = detachOpen()
        let (target, _) = dockTarget()
        openID = app.id
        revealed = true
        place(animated: true)
        let side = self.side
        let park = offscreen(target)
        slideQueue.async { [weak self] in
            // Find the window and park it just off screen at the docked size,
            // before it's shown, so nothing appears mid-screen first.
            guard let (window, running, before) = AppWindows.prepareWindow(for: app, park: park) else {
                hlog("no window for \(app.bundleID)")
                Self.putAway(outgoing)
                DispatchQueue.main.async { self?.openFailed(app) }
                return
            }
            hlog("window found, before=\(String(describing: before)) target=\(target)")
            // Some apps won't go narrower than their minimum: keep the window
            // flush with the edge at whatever width it took.
            let actualWidth = AppWindows.frame(of: window)?.width ?? target.width
            let docked: NSRect = DispatchQueue.main.sync {
                MainActor.assumeIsolated { self?.dockTarget(width: actualWidth).0 ?? target }
            }
            let start = docked.offsetBy(dx: side == .right ? docked.width : -docked.width, dy: 0)
            AppWindows.setFrame(window, start, sizeToo: false)
            let stillWanted: Bool = DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    guard let self, self.openID == app.id else { return false }
                    self.appWindows[app.bundleID] = window
                    if self.originalFrames[app.bundleID] == nil, let before, before.width < docked.width * 3,
                       NSScreen.screens.contains(where: { $0.frame.intersects(before) }) {
                        self.originalFrames[app.bundleID] = before
                    }
                    // The wing rides in with the window, same time, same curve.
                    self.dockFrame = docked
                    self.place(animated: true, duration: AppWindows.slideDuration)
                    return true
                }
            }
            guard stillWanted else { Self.putAway(outgoing); return }
            running.activate()
            AppWindows.raise(window)
            AppWindows.slide(window, from: start, to: docked)
            // Settle at the exact docked frame, full height, in case the app
            // adjusted its size on the way in.
            AppWindows.setFrame(window, docked)
            // Only now, with the new window over it, put the old one away.
            Self.putAway(outgoing)
            hlog("docked: \(String(describing: AppWindows.frame(of: window)))")
        }
    }

    private func openFailed(_ app: WingApp) {
        guard openID == app.id else { return }
        openID = nil
        lockedID = nil
        dockFrame = nil
        place(animated: true)
    }

    func tuck(animated: Bool = true) {
        guard let id = openID else { return }
        lockedID = nil
        covered = false
        // Still being prepared: just let go; the slide checks openID first.
        guard let frame = dockFrame else { openID = nil; place(animated: animated); return }
        openID = nil
        dockFrame = nil
        place(animated: animated, duration: animated ? 0.22 : 0)
        let away = offscreen(frame)
        if id.hasPrefix("app:") {
            let bundleID = String(id.dropFirst(4))
            guard let window = appWindows[bundleID] else { return }
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
            slideQueue.async {
                if animated { AppWindows.slide(window, from: frame, to: away, duration: 0.22) }
                DispatchQueue.main.async { running?.hide() }
            }
        } else if let windowID = SessionStore.window(for: id) {
            slideQueue.async { TerminalWindows.slide(windowID, from: frame, to: away, show: false, steps: animated ? 6 : 1) }
        }
    }

    /// Bring every window Hangar moved back as an ordinary window.
    func putAllBack() {
        openID = nil
        lockedID = nil
        covered = false
        dockFrame = nil
        let screen = currentScreen
        let ids = sessions.compactMap { SessionStore.window(for: $0.id) }
        let windows = appWindows
        let originals = originalFrames
        appWindows = [:]
        originalFrames = [:]
        slideQueue.async {
            ids.forEach { TerminalWindows.restore($0, in: screen) }
            for (bundleID, window) in windows {
                let v = screen.visibleFrame
                let frame = originals[bundleID] ?? NSRect(x: v.midX - 500, y: v.midY - 350, width: 1000, height: 700)
                DispatchQueue.main.sync {
                    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.unhide()
                }
                AppWindows.setFrame(window, frame)
            }
        }
        hide()
    }

    // MARK: Pointer

    private var currentScreen: NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Pause: put away anything docked here and stop answering the edge
    /// (the left wing still does, with just a play button). Resume: back to normal.
    func setPaused(_ on: Bool) {
        guard on != paused else { return }
        if on {
            tuck()
            leaveTimer?.invalidate(); leaveTimer = nil
        }
        paused = on
        // The left wing stays out (now as the play pill) if the pointer is on it.
        if !(hostsPower && revealed) { revealed = false }
        place(animated: true)
    }

    private func pointerMoved() {
        guard !menuOpen else { return }
        if paused {
            guard hostsPower else { return }
        } else {
            guard Prefs.enabled(kind), !(apps.isEmpty && kind == .people) else { return }
        }
        let p = NSEvent.mouseLocation
        let screen = currentScreen
        let f = screen.frame
        let atEdge = side == .right ? p.x >= f.maxX - 2 : p.x <= f.minX + 1
        let band = panelFrame(on: screen).insetBy(dx: 0, dy: -60)

        if !revealed {
            if atEdge && p.y >= band.minY && p.y <= band.maxY { reveal() }
            return
        }
        var keep = panel.frame.insetBy(dx: -18, dy: -18)
        if let dockFrame, !covered { keep = keep.union(dockFrame) }
        if keep.contains(p) {
            leaveTimer?.invalidate(); leaveTimer = nil
        } else if leaveTimer == nil {
            leaveTimer = Timer.scheduledTimer(withTimeInterval: openID == nil ? 0.35 : 0.5, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.pointerLeft() }
            }
        }
    }

    private func pointerLeft() {
        leaveTimer = nil
        if openID != nil {
            guard Prefs.tuckOnLeave, lockedID == nil else { return }
            tuck()
        }
        hide()
    }

    private func reveal() {
        // Pushing the edge while a locked item is covered: bring it back up
        // and put the wing beside it again.
        if covered { covered = false; raiseDocked() }
        revealed = true
        place(animated: true)
    }

    private func hide() {
        guard openID == nil || covered else { return }
        revealed = false
        place(animated: true)
    }

    // MARK: Layout

    var showsDivider: Bool { kind == .agents && !apps.isEmpty }

    private var contentHeight: CGFloat {
        if paused { return Self.itemHeight + 16 + Self.fillet * 2 }
        let rows = kind == .agents ? apps.count + sessions.count + 1 : apps.count
        return Self.gearHeight + CGFloat(rows) * Self.itemHeight + (showsDivider ? Self.dividerHeight : 0) + 16 + Self.fillet * 2
    }

    /// Where the wing sits when shown: on the screen edge, or on the inner
    /// edge of a window slid in beside it.
    private func panelFrame(on screen: NSScreen) -> NSRect {
        let f = screen.frame
        let v = screen.visibleFrame
        let h = contentHeight
        let y = (v.midY - h / 2).rounded()
        let x: CGFloat
        // While covered, the wing waits on the screen edge, not the window's.
        let dock = covered ? nil : dockFrame
        switch side {
        case .right: x = (dock?.minX ?? f.maxX) - Self.width
        case .left:  x = dock?.maxX ?? f.minX
        }
        return NSRect(x: x, y: y, width: Self.width, height: h)
    }

    func place(animated: Bool, duration: TimeInterval = 0.24) {
        let screen = currentScreen
        var frame = panelFrame(on: screen)
        if !revealed { frame.origin.x += side == .right ? Self.width : -Self.width }
        if revealed { panel.orderFrontRegardless() }
        // Hidden means hidden: never catch clicks while invisible.
        panel.ignoresMouseEvents = !revealed
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animated ? duration : 0
            // Ease-out cubic, the same curve the windows slide on.
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.215, 0.61, 0.355, 1)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = revealed ? 1 : 0
        }
    }
}

// MARK: - Views

struct WingView: View {
    @ObservedObject var controller: WingController

    var body: some View {
        let side = controller.side
        VStack(spacing: 0) {
            if controller.paused {
                PowerItem(paused: true) { controller.onTogglePause?() }
            } else {
            HStack(spacing: 2) {
                GearItem { controller.onOpenSettings?() }
                if controller.hostsPower {
                    PauseButton { controller.onTogglePause?() }
                }
            }
            .frame(height: WingController.gearHeight)
            ForEach(Array(controller.apps.enumerated()), id: \.element.id) { index, app in
                WingAppItem(app: app, shortcut: (controller.kind == .people ? "⌃⌥⇧⌘" : "⌃⌥⌘") + "\(index + 1)",
                            isOpen: controller.openID == app.id,
                            isLocked: controller.lockedID == app.id,
                            ring: controller.attention.contains(app.bundleID) && Prefs.orangeAlerts ? .attention
                                : controller.working.contains(app.bundleID) ? .working
                                : Prefs.orangeAlerts && controller.badged.contains(app.bundleID) ? .attention
                                : controller.openID == app.id ? .open : .none,
                            onActivate: { controller.toggle(app) },
                            onRest: { if Prefs.restToOpen && controller.openID != app.id { controller.open(app) } })
            }
            if controller.showsDivider {
                Rectangle().fill(.white.opacity(0.14)).frame(width: 28, height: 1)
                    .frame(height: WingController.dividerHeight)
            }
            if controller.kind == .agents {
            ForEach(Array(controller.sessions.enumerated()), id: \.element.id) { index, session in
                WingItem(session: session, number: controller.apps.count + index + 1,
                         isOpen: controller.openID == session.id,
                         isLocked: controller.lockedID == session.id,
                         onActivate: { controller.toggle(session) },
                         onRest: { if Prefs.restToOpen && controller.openID != session.id { controller.open(session) } })
            }
            NewItem { point in controller.onNewSession?(point) }
            }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: controller.paused)
        .padding(.vertical, 8 + WingController.fillet)
        .frame(width: WingController.width)
        .frame(maxHeight: .infinity)
        .background(WingShape(side: side, fillet: WingController.fillet).fill(Color.black))
    }
}

/// An app on the wing: its own icon, its name, a white ring while it's open.
struct WingAppItem: View {
    let app: WingApp
    let shortcut: String
    let isOpen: Bool
    let isLocked: Bool
    let ring: ActivityRing.Look
    let onActivate: () -> Void
    let onRest: () -> Void

    @State private var hovering = false
    @State private var restTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: app.icon)
                .resizable()
                .frame(width: 34, height: 34)
                // App icons are rounded squares: the ring follows that shape,
                // hugging the icon's artwork (inset ~10% inside the image).
                .overlay(ActivityRing(state: ring, square: true).padding(-0.5))
                .overlay(alignment: .bottomTrailing) { if isLocked { LockBadge().offset(x: 5, y: 5) } }
                .scaleEffect(hovering ? 1.08 : 1)
            Text(app.name)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(hovering || isOpen ? 1 : 0.75))
                .lineLimit(1)
                .frame(maxWidth: WingController.width - 8)
        }
        .frame(height: WingController.itemHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: onActivate)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovering = inside }
            restTask?.cancel()
            if inside {
                restTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    if !Task.isCancelled { onRest() }
                }
            }
        }
        .help(isLocked ? "\(app.name) · locked, click to unlock and tuck away"
                       : isOpen ? "\(app.name) · click to lock open" : "\(app.name) · \(shortcut)")
    }
}

/// A pill flush with the screen edge, rounded on its inner side, with
/// concave fillets where it meets the edge.
struct WingShape: Shape {
    let side: Prefs.Side
    let fillet: CGFloat

    func path(in rect: CGRect) -> Path {
        let body = CGRect(x: rect.minX, y: rect.minY + fillet, width: rect.width, height: rect.height - 2 * fillet)
        let r: CGFloat = 16
        var path = Path(roundedRect: body, cornerRadii: side == .right
                        ? RectangleCornerRadii(topLeading: r, bottomLeading: r, bottomTrailing: 0, topTrailing: 0)
                        : RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: r, topTrailing: r))
        let edgeX = side == .right ? rect.maxX - fillet : rect.minX
        for (squareY, centerY) in [(rect.minY, rect.minY), (body.maxY, rect.maxY)] {
            let square = CGPath(rect: CGRect(x: edgeX, y: squareY, width: fillet, height: fillet), transform: nil)
            let centerX = side == .right ? edgeX : edgeX + fillet
            let circle = CGPath(ellipseIn: CGRect(x: centerX - fillet, y: centerY - fillet, width: 2 * fillet, height: 2 * fillet), transform: nil)
            path.addPath(Path(square.subtracting(circle)))
        }
        return path
    }
}

struct WingItem: View {
    let session: Session
    let number: Int
    let isOpen: Bool
    let isLocked: Bool
    let onActivate: () -> Void
    let onRest: () -> Void

    @State private var hovering = false
    @State private var restTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(isOpen ? Color.white : Color.white.opacity(hovering ? 0.16 : 0.08))
                Text(initials)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(isOpen ? Color.black : Color.white)
                StatusRing(status: session.status)
            }
            .frame(width: 36, height: 36)
            .overlay(alignment: .bottomTrailing) { if isLocked { LockBadge().offset(x: 4, y: 4) } }
            .scaleEffect(hovering ? 1.07 : 1)
            Text(session.title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(hovering || isOpen ? 1 : 0.75))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: WingController.width - 8)
        }
        .frame(height: WingController.itemHeight)
        .contentShape(Rectangle())
        .onTapGesture(perform: onActivate)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovering = inside }
            restTask?.cancel()
            if inside {
                restTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    if !Task.isCancelled { onRest() }
                }
            }
        }
        .help("\(session.title) · \(session.detail) · ⌃⌥⌘\(number)")
    }

    private var initials: String {
        let words = session.title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let letters = words.count > 1 ? words.prefix(2).compactMap(\.first).map(String.init).joined()
                                      : String(session.title.prefix(2))
        return letters.isEmpty ? "?" : letters.prefix(1).uppercased() + letters.dropFirst().lowercased()
    }
}

/// A Claude Code session's ring: green and turning while Claude works,
/// orange when it needs your approval (nothing pops out), quiet otherwise.
struct StatusRing: View {
    let status: Session.Status

    var body: some View {
        switch status {
        case .attention where Prefs.orangeAlerts: ActivityRing(state: .attention)
        case .running: ActivityRing(state: .working)
        default: Circle().strokeBorder(.white.opacity(0.22), lineWidth: 1)
        }
    }
}

/// The ring around a wing icon, as in Wings: a green arc that turns while an
/// agent works, solid orange when something waits on you, white while open.
struct ActivityRing: View {
    enum Look { case none, open, working, attention }
    let state: Look
    /// A rounded square (for app icons) rather than a circle.
    var square = false
    @State private var spin = false

    var body: some View {
        let shape = RingShape(square: square)
        ZStack {
            switch state {
            case .none:
                EmptyView()
            case .open:
                shape.strokeBorder(.white, lineWidth: 2)
            case .attention:
                shape.strokeBorder(Palette.accent, lineWidth: 2.5)
            case .working:
                shape.strokeBorder(.white.opacity(0.14), lineWidth: 2.5)
                shape.inset(by: 1.25).trim(from: 0, to: 0.7)
                    .stroke(Palette.working, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(square ? 0 : (spin ? 360 : 0)))
                    .modifier(TrimChase(active: square))
                    .animation(.linear(duration: 1.4).repeatForever(autoreverses: false), value: spin)
                    .onAppear { spin = true }
            }
        }
    }
}

/// A square ring can't spin (its corners would swing out), so the arc
/// chases round it instead: a dash that travels along the outline.
private struct TrimChase: ViewModifier {
    let active: Bool
    @State private var phase: CGFloat = 0
    func body(content: Content) -> some View {
        if active {
            content.hidden().overlay(
                RingShape(square: true).inset(by: 1.25)
                    .stroke(Palette.working, style: StrokeStyle(lineWidth: 2.5, lineCap: .round,
                                                                dash: [36, 79], dashPhase: phase))
                    .onAppear {
                        withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = -115 }
                    })
        } else {
            content
        }
    }
}

/// A circle, or a continuous rounded square shaped like a macOS app icon.
struct RingShape: InsettableShape {
    var square: Bool
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        return square
            ? RoundedRectangle(cornerRadius: r.width * 0.27, style: .continuous).path(in: r)
            : Circle().path(in: r)
    }

    func inset(by amount: CGFloat) -> RingShape { var s = self; s.insetAmount += amount; return s }
}

/// Shown on an item that's locked open.
struct LockBadge: View {
    var body: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(.black)
            .frame(width: 15, height: 15)
            .background(Circle().fill(Palette.accent))
            .overlay(Circle().strokeBorder(.black, lineWidth: 1.5))
    }
}

/// The gear at the top of the wing: opens Hangar's Settings.
struct GearItem: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Image(systemName: "gearshape.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.5))
            .frame(width: 26, height: 26)
            .background(Circle().fill(.white.opacity(hovering ? 0.14 : 0)))
            .frame(height: WingController.gearHeight)
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
            .onTapGesture(perform: action)
            .help("Hangar Settings")
    }
}

/// Beside the gear on the left wing: pauses Hangar's automations.
struct PauseButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Image(systemName: "pause.fill")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.5))
            .frame(width: 26, height: 26)
            .background(Circle().fill(.white.opacity(hovering ? 0.14 : 0)))
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
            .onTapGesture(perform: action)
            .help("Pause Hangar: the wings and shortcuts stop until you press play")
    }
}

/// All the left wing shows while Hangar is paused: a play button.
struct PowerItem: View {
    let paused: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "play.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 36, height: 36)
                .background(Circle().fill(Palette.working.opacity(hovering ? 1 : 0.85)))
                .scaleEffect(hovering ? 1.08 : 1)
            Text("Paused").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white.opacity(0.7))
        }
        .frame(height: WingController.itemHeight)
        .contentShape(Rectangle())
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovering = inside } }
        .onTapGesture(perform: action)
        .help("Resume Hangar")
    }
}

struct NewItem: View {
    let action: (NSPoint) -> Void
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 1 : 0.7))
                .frame(width: 36, height: 36)
                .background(Circle().fill(.white.opacity(hovering ? 0.16 : 0.06)))
            Text("New").font(.system(size: 9.5, weight: .medium)).foregroundStyle(.white.opacity(0.6))
        }
        .frame(height: 58)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { action(NSEvent.mouseLocation) }
    }
}

/// Takes the first click even though the wing never becomes the active window,
/// so one click on an icon opens it.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

import os
private let hangarLog = Logger(subsystem: "local.hangar.launcher", category: "wing")
func hlog(_ s: String) { hangarLog.notice("\(s, privacy: .public)") }
