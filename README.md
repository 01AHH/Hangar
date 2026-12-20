# Hangar

A small native macOS agent launcher: pick a local repo, launch Claude Code in
Terminal, and see each session's live status in LiveWall's Dynamic Island.
Inspired by the UX of Wings; no Wings code.

## Run it

Needs macOS 15+ and a Swift 6 toolchain (Xcode 16+, or matching Command Line
Tools — `swift --version` should report 6.x).

    ./scripts/build-app.sh          # builds build/Hangar.app (installs nothing)
    open build/Hangar.app

To make an installer like LiveWall's (needs `brew install create-dmg`):

    ./scripts/make-dmg.sh           # dist/Hangar-<version>.dmg

The app icon is drawn by `swift scripts/make-icon.swift` (writes `Assets/`).

### Signing & Accessibility

macOS ties the Accessibility grant to the app's code signature, and an ad-hoc
signature changes on every build — so each rebuild would look like a new app and
macOS would forget you allowed it. To avoid that, `build-app.sh` signs with a
stable self-signed identity (`scripts/sign.sh`): on first build it creates a
code-signing certificate in a dedicated `hangar-signing` keychain and reuses it
after, so the signature stays constant and **you grant Accessibility once**. The
certificate is local, self-signed, and holds no secrets. Set `HANGAR_ADHOC=1` to
skip it and sign ad-hoc instead.

A build you download (rather than build yourself) is unsigned by Apple, so
Gatekeeper will block the first launch: right-click the app → **Open**, then
confirm.

Hangar lives in the menu bar (no Dock icon) and on the edge of your screen:

- **First run:** Settings opens with *One thing to allow*. Click **Allow
  Accessibility** and switch Hangar on (it slides other apps' windows). For
  Claude Code sessions it then asks once to control Terminal.
- **Agents** (Settings → Apps): the apps on the wing, Claude, ChatGPT and Warp
  to start. **Add app** offers installed agent apps or *Choose another app…*;
  hover a row to remove it. Each gets ⌃⌥⌘1, 2, 3… in order.
- **The wing:** push the pointer to the right edge (or left, per Settings). A
  black pill slides out: your agent apps, then a Claude Code session per repo,
  then **+ New**. Resting on an app opens it (launching it if it isn't running)
  and slides its window in beside the wing; leaving tucks it out and hides it.
- **New session:** click **+**, pick a repo (or *Choose folder…*, or *Resume* a
  past session). Claude Code starts in a Terminal window that slides in beside
  the wing.
- **Open / tuck:** rest on a session's icon (or click it) to slide its window in;
  move away (or click again) to tuck it back out. ⌃⌥⌘1–9 does the same.
- **People wing** (other edge): Slack, Messages and any app you add. An app
  with an unread Dock badge gets an orange ring. ⌃⌥⇧⌘1–9 opens them.
- **Rings:** a green arc turns while an agent works, orange when it needs you
  (nothing pops out). For apps this comes from the apps' own signals: Claude
  Code hooks in Warp or any terminal (via LiveWall's notification), and the Stop
  button / "Running" chat in the Claude and ChatGPT apps (via Accessibility).
- **Clicking an app** always opens it; with Accessibility allowed it also slides
  in beside the wing.
- **Lock:** click an open app to lock it: it stays out when you leave, and
  opening something on the other wing leaves it alone (Slack locked on the
  left while you work on the right). Click it again to unlock and tuck it.
- **Switching:** picking another app on the same wing slides the new one in
  over the old, which is put away once it's covered.
- **Every desktop:** wing apps are set to show on every desktop (as the Dock's
  Options → Assign To → All Desktops), so opening one never moves you to
  another desktop. Hangar only removes assignments it added. Settings →
  Behaviour turns this off.
- **Gear:** the top of each wing opens Settings.
- **Welcome:** a full-screen first-run welcome walks through Accessibility and
  the wing; replay it from the menu bar (*Show Welcome…*).
- **Settings** (menu bar icon): Apps (repos, agent, side, width), Behaviour
  (rest to open, tuck when I leave, shortcuts, put all windows back), Alerts
  (orange ring, LiveWall, test session).

From the command line:

    build/Hangar.app/Contents/MacOS/Hangar demo [seconds]   # dummy session → LiveWall
    build/Hangar.app/Contents/MacOS/Hangar launch <repo>    # via the running app
    build/Hangar.app/Contents/MacOS/Hangar status
    build/Hangar.app/Contents/MacOS/Hangar snapshot <dir>   # render Settings + wing to PNG

## How it works

- **Launch.** Opens a Terminal window (AppleScript) running
  `claude --settings <session file> --session-id <uuid>` in the repo.
  Your own settings, login and approval rules load as usual; the session file
  only *adds* hooks for that one session. Nothing global is changed.
- **Hooks → state** (all async, so they can't block Claude):
  | Claude Code hook | Session | LiveWall |
  |---|---|---|
  | UserPromptSubmit | running | running · "Working" |
  | Notification, `notification_type` = `permission_prompt` / `elicitation_dialog` | attention | attention · "Needs approval" |
  | PostToolUse (only while in attention) | running | running |
  | Stop | finished | done · "Finished, your turn" |
  | SessionEnd, wrapper exit, or the window's shell dying | ended | done · "Session ended" |
  Attention comes only from Claude's own notification type, never from
  terminal output. Idle reminders are ignored.
- **Bridge.** Posts `com.livewall.activity` (as `scripts/livewall-activity`
  does), one `id` per session (`hangar-xxxxxxxx`) so it stays one row. It sends
  only the repo folder name, a fixed status phrase, source `Claude Code` and
  `app=com.apple.Terminal`. Hook input is read only for `notification_type`;
  prompts, messages, transcripts and paths are never forwarded.
- A first message, if given, goes to Claude via a 0600 temp file that the launch
  script deletes immediately; the launch script deletes itself too.
- Session state lives in `~/Library/Application Support/Hangar/sessions/`.

## Notes

- LiveWall has no "remove" message: `done` drops the session from the resting
  island at once; the expanded list keeps it until clicked or 15 minutes pass.
- If your global Claude Code hooks also report to LiveWall
  (`livewall-claude-hook`), a Hangar session shows a second row from that hook.
- The LiveWall Dynamic Island integration is optional: without LiveWall running,
  Hangar still launches sessions and shows status on the wing.

## License

MIT — see [LICENSE](LICENSE).
