import AppKit
import SwiftUI

/// `Hangar snapshot <folder>`: renders Settings and the wing to PNGs offscreen,
/// for checking the look without needing the screen.
@MainActor
enum Snapshot {
    static func run(into folder: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = AppModel()
        for tab in SettingsView.Tab.allCases {
            render(SettingsView(model: model, initialTab: tab), size: NSSize(width: 812, height: 664),
                   to: folder.appendingPathComponent("settings-\(tab.rawValue.lowercased()).png"))
        }
        let now = Date()
        func sample(_ title: String, _ status: Session.Status, _ minutes: Double) -> Session {
            Session(id: "sample-\(title)", repo: "/tmp/\(title)", title: title, agent: "Claude Code", status: status,
                    pid: nil, claudeSession: nil, used: true, started: now.addingTimeInterval(-minutes * 60), updated: now)
        }
        let wing = WingController(kind: .agents)
        wing.update([sample("LiveWall", .running, 30), sample("sales-quota", .attention, 20),
                     sample("Hangar", .finished, 10)])
        wing.working = ["dev.warp.Warp-Stable"]
        wing.attention = ["com.openai.codex", "com.openai.chat"]
        if let first = wing.apps.first { wing.previewOpen(first.id, locked: true) }
        let height = WingController.gearHeight + CGFloat(wing.apps.count + 4) * WingController.itemHeight + WingController.dividerHeight + 16 + WingController.fillet * 2
        render(WingView(controller: wing).frame(width: WingController.width, height: height)
                   .padding(.leading, 30).padding(.vertical, 10).background(Color(white: 0.55)),
               size: NSSize(width: WingController.width + 30, height: height + 20),
               to: folder.appendingPathComponent("wing.png"))
        let people = WingController(kind: .people)
        people.badged = Set(people.apps.prefix(1).map(\.bundleID))
        let peopleHeight = WingController.gearHeight + CGFloat(people.apps.count) * WingController.itemHeight + 16 + WingController.fillet * 2
        render(WingView(controller: people).frame(width: WingController.width, height: peopleHeight)
                   .padding(.trailing, 30).padding(.vertical, 10).background(Color(white: 0.55)),
               size: NSSize(width: WingController.width + 30, height: peopleHeight + 20),
               to: folder.appendingPathComponent("wing-people.png"))
        let paused = WingController(kind: .people)
        paused.setPaused(true)
        let pausedHeight = WingController.itemHeight + 16 + WingController.fillet * 2
        render(WingView(controller: paused).frame(width: WingController.width, height: pausedHeight)
                   .padding(.trailing, 30).padding(.vertical, 10).background(Color(white: 0.55)),
               size: NSSize(width: WingController.width + 30, height: pausedHeight + 20),
               to: folder.appendingPathComponent("wing-paused.png"))
    }

    static func render<V: View>(_ view: V, size: NSSize, to url: URL) {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        print(url.path)
    }
}
