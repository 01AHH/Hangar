import AppKit

/// Shows wing apps on every desktop (Space), as the Dock's Options → Assign
/// To → All Desktops does, so opening one from the wing never switches you
/// to the desktop its window happened to be on.
///
/// macOS keeps these assignments in com.apple.spaces "app-bindings",
/// keyed by lower-case bundle ID. Hangar only adds apps that have no
/// assignment yet, remembers which ones it added, and only ever removes
/// those, so an assignment you made yourself is left alone.
enum EveryDesktop {
    private static let domain = "com.apple.spaces" as CFString
    private static let key = "app-bindings" as CFString
    private static let oursKey = "everyDesktopApps"

    static func apply(_ bundleIDs: [String]) {
        var bindings = (CFPreferencesCopyAppValue(key, domain) as? [String: Any]) ?? [:]
        let ours = Set(Prefs.defaults.stringArray(forKey: oursKey) ?? [])
        let want = Prefs.everyDesktop ? Set(bundleIDs.map { $0.lowercased() }) : []
        var nowOurs = ours.intersection(want)
        var changed = false
        for id in want where bindings[id] == nil {
            bindings[id] = "AllSpaces"
            nowOurs.insert(id)
            changed = true
        }
        for id in ours.subtracting(want) where (bindings[id] as? String) == "AllSpaces" {
            bindings[id] = nil
            changed = true
        }
        Prefs.defaults.set(Array(nowOurs).sorted(), forKey: oursKey)
        guard changed else { return }
        CFPreferencesSetAppValue(key, bindings as CFDictionary, domain)
        CFPreferencesAppSynchronize(domain)
        // The Dock reads the assignments when it starts; restart it (a quick
        // flicker) so they take effect now.
        let dock = Process()
        dock.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        dock.arguments = ["Dock"]
        try? dock.run()
    }
}
