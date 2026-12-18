import AppKit
import SwiftUI

/// Settings, in three tabs: Apps (repos and the agent), Behaviour, Alerts.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var tab: Tab
    @AppStorage("side", store: Prefs.defaults) private var side = Prefs.Side.right.rawValue

    init(model: AppModel, initialTab: Tab = .apps) {
        self.model = model
        _tab = State(initialValue: initialTab)
    }

    enum Tab: String, CaseIterable {
        case apps = "Apps", behaviour = "Behaviour", alerts = "Alerts"
        var icon: String {
            switch self {
            case .apps: "square.grid.2x2"
            case .behaviour: "cursorarrow.motionlines"
            case .alerts: "bell"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar.padding(.top, 10).padding(.bottom, 14)
            Stage(model: model, side: Prefs.Side(rawValue: side) ?? .right)
                .frame(height: tab == .apps ? 262 : 214)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            Group {
                switch tab {
                case .apps: AppsTab(model: model)
                case .behaviour: BehaviourTab(model: model)
                case .alerts: AlertsTab(model: model)
                }
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        }
        .frame(width: 812, height: 664)
        .background(Palette.window)
        .preferredColorScheme(.dark)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    Label(t.rawValue, systemImage: t.icon)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(tab == t ? .white : .white.opacity(0.6))
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(Capsule().fill(tab == t ? Color.white.opacity(0.12) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.05)))
    }
}

// MARK: - Apps

struct AppsTab: View {
    @ObservedObject var model: AppModel
    @AppStorage("side", store: Prefs.defaults) private var side = Prefs.Side.right.rawValue
    @AppStorage("width", store: Prefs.defaults) private var width = Prefs.Width.narrow.rawValue
    @AppStorage("peopleWidth", store: Prefs.defaults) private var peopleWidth = Prefs.Width.narrow.rawValue
    @AppStorage("peopleOn", store: Prefs.defaults) private var peopleOn = true
    @AppStorage("agentsOn", store: Prefs.defaults) private var agentsOn = true

    var body: some View {
        let agentsRight = side == Prefs.Side.right.rawValue
        HStack(alignment: .top, spacing: 16) {
            if agentsRight { peopleColumn; agentsColumn } else { agentsColumn; peopleColumn }
        }
        .onChange(of: side) { _, _ in
            model.wing.place(animated: false)
            model.peopleWing.place(animated: false)
        }
    }

    private var peopleColumn: some View {
        column(title: "People", isOn: $peopleOn, kind: .people, apps: model.people, shortcutPrefix: "⌃⌥⇧⌘",
               width: $peopleWidth) { EmptyView() }
    }

    private var agentsColumn: some View {
        column(title: "Agents", isOn: $agentsOn, kind: .agents, apps: model.apps, shortcutPrefix: "⌃⌥⌘",
               width: $width) { EmptyView() }
    }

    private func column<Extra: View>(title: String, isOn: Binding<Bool>, kind: Prefs.Kind, apps: [WingApp],
                                     shortcutPrefix: String, width: Binding<String>,
                                     @ViewBuilder extra: () -> Extra) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                Spacer()
                Toggle("", isOn: isOn).toggleStyle(.switch).tint(Palette.accent).labelsHidden().controlSize(.small)
            }
            Card(minHeight: 212) {
                ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                    AppRow(app: app, shortcut: "\(shortcutPrefix)\(index + 1)",
                           onOpen: { model.openApp(app, kind: kind) },
                           onRemove: { model.remove(app: app.bundleID, from: kind) })
                }
                AddRow(title: "Add app") { model.showAddAppMenu(for: kind) }
            }
            .opacity(isOn.wrappedValue ? 1 : 0.45)
            HStack {
                Picker2(title: "Width", options: Prefs.Width.allCases.map { ($0.rawValue, $0.title) }, selection: width)
                Spacer()
                extra()
            }
        }
    }
}

/// An app in a wing's list, like Wings: icon, name, its shortcut; a remove
/// button on hover. Clicking it opens the app.
struct AppRow: View {
    let app: WingApp
    let shortcut: String
    let onOpen: () -> Void
    let onRemove: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: app.icon).resizable().frame(width: 20, height: 20)
            Text(app.name).font(.system(size: 13.5))
            Spacer()
            if hovering {
                Text("Open").font(.system(size: 11.5)).foregroundStyle(Palette.accent)
                Button(action: onRemove) {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.white.opacity(0.5))
                }
                .buttonStyle(.plain)
                .help("Remove from the wing")
            } else {
                Text(shortcut).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(hovering ? Color.white.opacity(0.04) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onOpen)
    }
}

/// A preview of the screen: the wallpaper, the wing on its side.
struct Stage: View {
    @ObservedObject var model: AppModel
    let side: Prefs.Side

    var body: some View {
        ZStack {
            if let image = model.wallpaper {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [Color(red: 0.13, green: 0.14, blue: 0.17), Color(red: 0.07, green: 0.07, blue: 0.08)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Palette.accent.opacity(0.22), .clear], center: .bottom, startRadius: 0, endRadius: 420)
            }
            Color.black.opacity(0.18)
            if !model.accessibility {
                VStack(spacing: 6) {
                    Text("One thing to allow").font(.system(size: 20, weight: .bold))
                    Text("Hangar needs Accessibility access to slide your apps' windows in and out. Switch Hangar on in the list that opens.")
                        .font(.system(size: 12.5)).opacity(0.9).multilineTextAlignment(.center).frame(maxWidth: 440)
                    Button("Allow Accessibility") { model.requestAccessibility() }
                        .buttonStyle(AccentButton())
                        .padding(.top, 6)
                }
                .foregroundStyle(.white)
            } else if model.terminalAccess != .granted && !model.repos.isEmpty {
                VStack(spacing: 6) {
                    Text("One thing to allow").font(.system(size: 20, weight: .bold))
                    Text(model.terminalAccess == .denied
                         ? "Hangar can't control Terminal. Switch it on under Privacy & Security → Automation."
                         : "Hangar opens each session in its own Terminal window and slides it in beside the wing. macOS asks once.")
                        .font(.system(size: 12.5)).opacity(0.9).multilineTextAlignment(.center).frame(maxWidth: 420)
                    Button(model.terminalAccess == .denied ? "Open System Settings" : "Allow Terminal access") {
                        model.requestTerminalAccess()
                    }
                    .buttonStyle(AccentButton())
                    .padding(.top, 6)
                }
                .foregroundStyle(.white)
            } else {
                VStack(spacing: 4) {
                    Text("The stage is yours.").font(.system(size: 20, weight: .bold))
                    Text(model.lastError ?? "Push the pointer to either edge, then click an icon.")
                        .font(.system(size: 12.5)).opacity(0.9)
                        .foregroundStyle(model.lastError == nil ? Color.white : Palette.accent)
                    HStack(spacing: 8) {
                        AllowedBadge(title: "Accessibility allowed")
                        if model.terminalAccess == .granted { AllowedBadge(title: "Terminal allowed") }
                    }
                    .padding(.top, 8)
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 6)
            }

            HStack {
                let agents = MiniWing(apps: model.apps, titles: model.liveSessions.map(\.title), side: side, plus: true)
                let people = MiniWing(apps: model.people, titles: [], side: side.opposite, plus: false)
                if side == .right { people; Spacer(); agents } else { agents; Spacer(); people }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.stroke))
    }
}

struct MiniWing: View {
    let apps: [WingApp]
    let titles: [String]
    let side: Prefs.Side
    var plus = true

    var body: some View {
        VStack(spacing: 6) {
            ForEach(apps.prefix(4)) { app in
                VStack(spacing: 2) {
                    Image(nsImage: app.icon).resizable().frame(width: 18, height: 18)
                    Text(app.name).font(.system(size: 6.5)).lineLimit(1).frame(maxWidth: 30)
                }
            }
            if !apps.isEmpty && plus { Rectangle().fill(.white.opacity(0.2)).frame(width: 14, height: 0.5) }
            ForEach(Array(titles.prefix(3).enumerated()), id: \.offset) { _, title in
                VStack(spacing: 2) {
                    Circle().strokeBorder(.white.opacity(0.5), lineWidth: 1)
                        .frame(width: 18, height: 18)
                        .overlay(Text(String(title.prefix(1)).uppercased()).font(.system(size: 8, weight: .bold)))
                    Text(title).font(.system(size: 6.5)).lineLimit(1).frame(maxWidth: 30)
                }
            }
            if plus {
                Image(systemName: "plus").font(.system(size: 8, weight: .bold)).frame(width: 18, height: 18)
                    .background(Circle().fill(.white.opacity(0.1)))
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 8 + 7)
        .frame(width: 34)
        .background(WingShape(side: side, fillet: 7).fill(.black))
    }
}

// MARK: - Behaviour

struct BehaviourTab: View {
    @ObservedObject var model: AppModel
    @AppStorage("side", store: Prefs.defaults) private var side = Prefs.Side.right.rawValue
    @AppStorage("restToOpen", store: Prefs.defaults) private var restToOpen = false
    @AppStorage("tuckOnLeave", store: Prefs.defaults) private var tuckOnLeave = true
    @AppStorage("everyDesktop", store: Prefs.defaults) private var everyDesktop = true
    @AppStorage("shortcuts", store: Prefs.defaults) private var shortcuts = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                HStack {
                    Text("Sides").font(.system(size: 13.5))
                    Spacer()
                    Picker2(title: "", options: [("right", "People left, Agents right"), ("left", "Agents left, People right")],
                            selection: $side)
                }
                .padding(12)
                Divider().overlay(Palette.stroke)
                ToggleRow(title: "Open when I rest on an icon", detail: "Otherwise, click it.", isOn: $restToOpen)
                Divider().overlay(Palette.stroke)
                ToggleRow(title: "Tuck away when I leave", detail: "Click an open app to lock it out; click again to unlock.", isOn: $tuckOnLeave)
                Divider().overlay(Palette.stroke)
                ToggleRow(title: "Show wing apps on every desktop",
                          detail: "Opening one never moves you to another desktop. Same as the Dock's Options → Assign To → All Desktops.",
                          isOn: Binding(get: { everyDesktop }, set: { on in
                              everyDesktop = on
                              EveryDesktop.apply(Prefs.apps(.agents) + Prefs.apps(.people))
                          }))
                Divider().overlay(Palette.stroke)
                ToggleRow(title: "⌃⌥⌘ then a number opens that agent, ⌃⌥⇧⌘ that person",
                          detail: model.hotKeysTaken > 0
                            ? "\(model.hotKeysTaken) of these are taken by another app."
                            : "Numbered top to bottom on each wing.",
                          isOn: $shortcuts)
            }
            Card {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Claude Code repos").font(.system(size: 13.5))
                        Text(model.repos.isEmpty ? "Repos you start sessions in show up under + on the Agents wing."
                             : model.repos.prefix(4).map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
                            .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                    }
                    Spacer()
                    Button("Add repo…") { model.chooseRepo(andLaunch: false) }
                }
                .padding(12)
                Divider().overlay(Palette.stroke)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Put all windows back").font(.system(size: 13.5))
                        Text("Brings every session's Terminal window back as an ordinary window.")
                            .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45))
                    }
                    Spacer()
                    Button("Put back") { model.putAllBack() }
                }
                .padding(12)
            }
        }
        .onChange(of: shortcuts) { _, on in model.setShortcuts(on) }
        .onChange(of: side) { _, _ in
            model.wing.place(animated: false)
            model.peopleWing.place(animated: false)
        }
    }
}

// MARK: - Alerts

struct AlertsTab: View {
    @ObservedObject var model: AppModel
    @AppStorage("orangeAlerts", store: Prefs.defaults) private var orangeAlerts = true
    @AppStorage("liveWall", store: Prefs.defaults) private var liveWall = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                ToggleRow(title: "When an app has a badge, or an agent needs you",
                          detail: "Its ring turns orange. Nothing pops out. While an agent works, a green ring turns.",
                          isOn: $orangeAlerts)
            }
            Card {
                ToggleRow(title: "LiveWall's Dynamic Island",
                          detail: "Shows each session as working, needs you or finished. Only the repo's name is sent.",
                          isOn: $liveWall)
                Divider().overlay(Palette.stroke)
                HStack {
                    Circle().fill(model.liveWallRunning ? Color.green : Color.white.opacity(0.3)).frame(width: 7, height: 7)
                    Text(model.liveWallRunning ? "LiveWall is running" : "LiveWall isn't running")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button(model.demoRunning ? "Sending…" : "Send test session") { model.runDemo() }
                        .disabled(model.demoRunning)
                }
                .padding(12)
            }
        }
    }
}

// MARK: - Pieces

struct Card<Content: View>: View {
    var minHeight: CGFloat = 0
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.stroke))
    }
}

struct Row: View {
    let icon: Image
    let iconColor: Color
    let title: String
    let trailing: String
    let action: (() -> Void)?
    @State private var hovering = false

    init(icon: Image, iconColor: Color, title: String, trailing: String, action: (() -> Void)?) {
        self.icon = icon; self.iconColor = iconColor; self.title = title; self.trailing = trailing; self.action = action
    }

    var body: some View {
        HStack(spacing: 10) {
            icon.font(.system(size: 13)).foregroundStyle(iconColor).frame(width: 20)
            Text(title).font(.system(size: 13.5))
            Spacer()
            Text(hovering && action != nil ? "Launch" : trailing)
                .font(.system(size: 11.5)).foregroundStyle(hovering && action != nil ? Palette.accent : .white.opacity(0.4))
                .lineLimit(1).truncationMode(.head)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(hovering && action != nil ? Color.white.opacity(0.04) : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { action?() }
    }
}

struct AddRow: View {
    let title: String
    let action: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 20).background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.08)))
            Text(title).font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.7))
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }
}

struct ToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45))
            }
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).tint(Palette.accent).labelsHidden()
        }
        .padding(12)
    }
}

/// A small segmented control in the house style: "Width  Narrow | Medium | Wide".
struct Picker2: View {
    let title: String
    let options: [(String, String)]
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 0) {
                ForEach(options, id: \.0) { value, label in
                    Text(label).font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(selection == value ? Color.white : .white.opacity(0.75))
                        .padding(.horizontal, 12).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 5).fill(selection == value ? Palette.accent : .clear))
                        .contentShape(Rectangle())
                        .onTapGesture { selection = value }
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 7).fill(Palette.card))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.stroke))
        }
    }
}

struct AccentButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(Capsule().fill(Palette.accent.opacity(configuration.isPressed ? 0.8 : 1)))
    }
}

/// A green "allowed" pill, so it's plain which permissions Hangar has.
struct AllowedBadge: View {
    let title: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.working)
            Text(title).font(.system(size: 11.5, weight: .semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(Palette.working.opacity(0.5)))
    }
}
