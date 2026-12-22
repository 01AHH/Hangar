import AppKit

/// Earlier versions of Hangar assigned wing apps to every desktop (the
/// Dock's Options → Assign To → All Desktops). That setting lives in macOS,
/// outlives Hangar, and left those apps' windows following you onto every
/// desktop and landing on top of other apps. Hangar no longer does it; this
/// takes back any assignment an earlier version made, once, at launch.
///
/// Only the apps Hangar recorded as its own are touched, so an assignment
/// you made yourself is left alone.
enum EveryDesktop {
    private static let domain = "com.apple.spaces" as CFString
    private static let key = "app-bindings" as CFString
    private static let oursKey = "everyDesktopApps"

    static func releaseLeftovers() {
        let ours = Prefs.defaults.stringArray(forKey: oursKey) ?? []
        Prefs.defaults.removeObject(forKey: oursKey)
        Prefs.defaults.removeObject(forKey: "everyDesktop")
        guard !ours.isEmpty else { return }
        var bindings = (CFPreferencesCopyAppValue(key, domain) as? [String: Any]) ?? [:]
        var changed = false
        for id in ours where (bindings[id] as? String) == "AllSpaces" {
            bindings[id] = nil
            changed = true
        }
        guard changed else { return }
        CFPreferencesSetAppValue(key, bindings.isEmpty ? nil : bindings as CFDictionary, domain)
        CFPreferencesAppSynchronize(domain)
        // The Dock reads the assignments when it starts.
        let dock = Process()
        dock.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        dock.arguments = ["Dock"]
        try? dock.run()
    }
}
