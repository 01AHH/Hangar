import AppKit
import SwiftUI

/// Settings shared by the app and the hook processes it starts.
enum Prefs {
    static let defaults = UserDefaults(suiteName: "local.hangar.prefs")!

    enum Side: String, CaseIterable {
        case left, right
        var opposite: Side { self == .left ? .right : .left }
    }
    /// The two wings, as in Wings: Agents on one edge, People on the other.
    enum Kind: String { case agents, people }
    enum Width: String, CaseIterable {
        case narrow, medium, wide
        var fraction: CGFloat { switch self { case .narrow: 0.2; case .medium: 0.3; case .wide: 0.4 } }
        var title: String { rawValue.capitalized }
    }

    /// The Agents wing's edge; People take the other one.
    static var side: Side { Side(rawValue: defaults.string(forKey: "side") ?? "") ?? .right }
    static func side(_ kind: Kind) -> Side { kind == .agents ? side : side.opposite }
    static func width(_ kind: Kind) -> Width {
        Width(rawValue: defaults.string(forKey: kind == .agents ? "width" : "peopleWidth") ?? "") ?? .narrow
    }
    static func enabled(_ kind: Kind) -> Bool { bool(kind == .agents ? "agentsOn" : "peopleOn") }
    static func apps(_ kind: Kind) -> [String] { kind == .agents ? apps : people }
    static func setApps(_ list: [String], _ kind: Kind) { if kind == .agents { apps = list } else { people = list } }
    /// Hangar's automations are switched off (the play button on the left
    /// wing switches them back on). Kept across restarts.
    static var paused: Bool {
        get { defaults.object(forKey: "paused") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "paused") }
    }
    static var restToOpen: Bool { defaults.object(forKey: "restToOpen") as? Bool ?? false }
    static var tuckOnLeave: Bool { bool("tuckOnLeave") }
    /// Wing apps are set to show on every desktop (Space), so opening one
    /// never pulls you to another desktop.
    static var everyDesktop: Bool { bool("everyDesktop") }
    static var shortcuts: Bool { bool("shortcuts") }
    static var orangeAlerts: Bool { bool("orangeAlerts") }
    static var liveWall: Bool { bool("liveWall") }

    static var repos: [String] {
        get { defaults.stringArray(forKey: "repos") ?? [] }
        set { defaults.set(Array(newValue.prefix(12)), forKey: "repos") }
    }

    /// Apps on the wing, top to bottom. Starts with whichever of Claude,
    /// ChatGPT and Warp are installed.
    static var apps: [String] {
        get {
            if let saved = defaults.stringArray(forKey: "apps") { return saved }
            return ["com.anthropic.claudefordesktop", "com.openai.chat", "com.openai.codex", "dev.warp.Warp-Stable"]
                .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        }
        set { defaults.set(newValue, forKey: "apps") }
    }

    /// Apps on the People wing. Starts with Slack and Messages, if installed.
    static var people: [String] {
        get {
            if let saved = defaults.stringArray(forKey: "people") { return saved }
            return ["com.tinyspeck.slackmacgap", "com.apple.MobileSMS"]
                .filter { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        }
        set { defaults.set(newValue, forKey: "people") }
    }

    static func remember(repo path: String) {
        repos = [path] + repos.filter { $0 != path }
    }

    /// Everything defaults to on.
    private static func bool(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }
}

/// The dark, orange-accented look.
enum Palette {
    static let accent = Color(red: 0.98, green: 0.58, blue: 0.27)
    static let window = Color(red: 0.105, green: 0.105, blue: 0.115)
    static let card = Color(white: 0.145)
    static let stroke = Color.white.opacity(0.08)
    /// The ring that turns while an agent works.
    static let working = Color(red: 0.30, green: 0.84, blue: 0.47)
}

