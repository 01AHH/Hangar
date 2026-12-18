import AppKit

// One binary:
//   Hangar                          the menu-bar app and its edge wing
//   Hangar demo [seconds]           a dummy session, to prove the LiveWall bridge
//   Hangar launch <repo> [prompt]   launch Claude Code from the command line
//   Hangar hook <event> <id> ...    called by the session's Claude Code hooks
let args = Array(CommandLine.arguments.dropFirst())

switch args.first {
case "hook" where args.count >= 3:
    HookHandler.handle(event: args[1], id: args[2], extra: Array(args.dropFirst(3)))
    exit(0)   // never fail a hook
case "demo":
    LiveWallBridge.runDemo(step: args.dropFirst().first.flatMap(Double.init) ?? 4)
    exit(0)
case "launch" where args.count >= 2:
    let repo = URL(fileURLWithPath: args[1]).standardizedFileURL.path
    // If the app is running, let it launch: macOS then asks once, for Hangar,
    // to control Terminal, and the wing sees the new window at once.
    if !NSRunningApplication.runningApplications(withBundleIdentifier: "local.hangar.launcher").isEmpty,
       args.count == 2, Prefs.repos.contains(repo) {
        DistributedNotificationCenter.default().postNotificationName(AppModel.launchRequest, object: nil,
                                                                     userInfo: ["repo": repo], deliverImmediately: true)
        print("asked Hangar to launch a session in \(repo)")
        exit(0)
    }
    do {
        let s = try Launcher.launch(repo: URL(fileURLWithPath: args[1]).standardizedFileURL,
                                    prompt: args.count > 2 ? args[2] : nil)
        print("launched \(s.id) in \(s.repo)")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
        exit(1)
    }
case "snapshot" where args.count >= 2:
    MainActor.assumeIsolated { Snapshot.run(into: URL(fileURLWithPath: args[1])) }
    exit(0)
case "status":
    for s in SessionStore.all() {
        print("\(s.id)  \(s.status.rawValue.padding(toLength: 9, withPad: " ", startingAt: 0))  \(s.title)  pid=\(s.pid.map(String.init) ?? "-")")
    }
    exit(0)
default:
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    app.delegate = delegate
    app.run()
}
