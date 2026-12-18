import AppKit
import SwiftUI

/// The first-run welcome, in the spirit of LiveWall's: big quiet type on
/// black under a drifting amber glow, then three short steps (allow
/// Accessibility, see the wing, done) before it dissolves into the desktop.
struct WelcomeView: View {
    @ObservedObject var model: AppModel
    let onOpenSettings: () -> Void
    let onFinish: () -> Void

    enum Step: Int, CaseIterable { case welcome, access, wing, done }

    @State private var step: Step = .welcome
    @State private var titleProgress: Double = 0
    @State private var showSecondLine = false
    @State private var showBegin = false
    @State private var glowing = false
    @State private var leaving = false

    var body: some View {
        ZStack {
            Color.black
            GlowBands()
                .opacity(glowing ? (step == .welcome || step == .done ? 1 : 0.45) : 0)
                .animation(.easeInOut(duration: 2.4), value: glowing)
                .animation(.easeInOut(duration: 1.2), value: step)
            LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0.15), .black.opacity(0.7)],
                           startPoint: .top, endPoint: .bottom)
            VStack(spacing: 0) {
                topBar.opacity(leaving ? 0 : 1)
                Spacer(minLength: 0)
                content
                    .opacity(leaving ? 0 : 1)
                    .blur(radius: leaving ? 12 : 0)
                    .frame(maxWidth: 980)
                    .padding(.horizontal, 48)
                    .id(step)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 24)).combined(with: .scale(scale: 0.98)),
                        removal: .opacity.combined(with: .offset(y: -16))))
                Spacer(minLength: 0)
                progressDots.padding(.bottom, 40).opacity(leaving ? 0 : 1)
            }
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .task { await runOpening() }
    }

    private var topBar: some View {
        HStack {
            if step != .welcome && step != .done {
                Button { go(Step(rawValue: step.rawValue - 1) ?? .welcome) } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
            }
            Spacer()
            Button(step == .done ? "Close" : "Skip") { finish() }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.6))
                .help("Close the welcome (Esc)")
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 40)
        .padding(.top, 36)
        .frame(height: 80)
    }

    private var progressDots: some View {
        HStack(spacing: 8) {
            ForEach(Step.allCases, id: \.self) { s in
                Capsule()
                    .fill(s == step ? Color.white : .white.opacity(0.25))
                    .frame(width: s == step ? 22 : 6, height: 6)
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.82), value: step)
        .opacity(step == .welcome && !showBegin ? 0 : 1)
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .welcome: welcome
        case .access:  accessStep
        case .wing:    wingStep
        case .done:    doneStep
        }
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 112, height: 112)
                .opacity(titleProgress > 0 ? 1 : 0)
                .scaleEffect(titleProgress > 0 ? 1 : 0.85)
                .animation(.spring(response: 0.9, dampingFraction: 0.7), value: titleProgress > 0)
            Text("Welcome to Hangar.")
                .font(.system(size: 64, weight: .semibold))
                .tracking(-1.5)
                .foregroundStyle(.white)
                .textRenderer(BlurRevealRenderer(progress: titleProgress))
            Text("Your agents and your people, one push of the pointer away.")
                .font(.system(size: 24))
                .foregroundStyle(.white.opacity(0.62))
                .opacity(showSecondLine ? 1 : 0)
                .offset(y: showSecondLine ? 0 : 14)
                .blur(radius: showSecondLine ? 0 : 6)
            primaryButton("Let's begin") { go(.access) }
                .padding(.top, 30)
                .opacity(showBegin ? 1 : 0)
                .scaleEffect(showBegin ? 1 : 0.94)
        }
        .multilineTextAlignment(.center)
    }

    private var accessStep: some View {
        VStack(spacing: 30) {
            heading("One thing to allow",
                    "Hangar slides your apps' windows in beside the wing. macOS calls that Accessibility. Switch Hangar on in the list that opens.")
            HStack(spacing: 14) {
                Image(systemName: model.accessibility ? "checkmark.circle.fill" : "hand.raised.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(model.accessibility ? Palette.working : Palette.accent)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.accessibility ? "Accessibility allowed" : "Waiting for Accessibility")
                        .font(.system(size: 15, weight: .semibold))
                    Text(model.accessibility ? "Hangar can slide windows in and out." : "This updates as soon as you switch it on.")
                        .font(.system(size: 12)).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .frame(maxWidth: 460)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(model.accessibility ? Palette.working.opacity(0.5) : .white.opacity(0.1)))
            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: model.accessibility)
            HStack(spacing: 14) {
                if model.accessibility {
                    primaryButton("Continue") { go(.wing) }
                } else {
                    secondaryButton("Later") { go(.wing) }
                    primaryButton("Allow Accessibility") { model.requestAccessibility() }
                }
            }
        }
    }

    private var wingStep: some View {
        VStack(spacing: 30) {
            heading("Push to the edge",
                    "Your agents wait on one side, your people on the other. Click an app and it slides in. Click it again to lock it there.")
            WingDemo()
                .frame(width: 640, height: 360)
            primaryButton("Continue") { go(.done) }
        }
    }

    private var doneStep: some View {
        VStack(spacing: 22) {
            Text("You're all set.")
                .font(.system(size: 60, weight: .semibold))
                .tracking(-1.5)
                .foregroundStyle(.white)
            Text("Hangar lives in your menu bar and on the edges of your screen. The gear at the top of the wing opens Settings.")
                .font(.system(size: 18))
                .foregroundStyle(.white.opacity(0.65))
                .frame(maxWidth: 620)
            HStack(spacing: 14) {
                secondaryButton("Open Settings") { finish(then: onOpenSettings) }
                primaryButton("Start using Hangar") { finish() }
            }
            .padding(.top, 18)
        }
        .multilineTextAlignment(.center)
    }

    // MARK: Building blocks

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 12) {
            Text(title)
                .font(.system(size: 44, weight: .semibold))
                .tracking(-1)
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.system(size: 17))
                .foregroundStyle(.white.opacity(0.62))
                .frame(maxWidth: 620)
        }
        .multilineTextAlignment(.center)
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 28).padding(.vertical, 13)
                .background(.white, in: .capsule)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 24).padding(.vertical, 13)
                .background(.white.opacity(0.1), in: .capsule)
                .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
        }
        .buttonStyle(.plain)
    }

    // MARK: Flow

    /// The icon settles, the title sharpens in letter by letter, then the
    /// second line rises, then the button.
    private func runOpening() async {
        glowing = true
        try? await Task.sleep(for: .milliseconds(500))
        withAnimation(.easeOut(duration: 1.6)) { titleProgress = 1 }
        try? await Task.sleep(for: .milliseconds(1700))
        withAnimation(.easeOut(duration: 1.0)) { showSecondLine = true }
        try? await Task.sleep(for: .milliseconds(1100))
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { showBegin = true }
    }

    func go(_ next: Step) {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) { step = next }
    }

    func finish(then after: (() -> Void)? = nil) {
        guard !leaving else { return }
        Prefs.defaults.set(true, forKey: "welcomed")
        withAnimation(.easeInOut(duration: 0.8)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            onFinish()
            after?()
        }
    }
}

/// A little desktop that plays the wing on a loop: the pointer pushes the
/// right edge, the wing slides out, an app slides in beside it and locks.
private struct WingDemo: View {
    private let period = 6.0

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period)
            GeometryReader { geo in
                let w = geo.size.width, h = geo.size.height
                let panelW = w * 0.24
                // 0…1 progress of each beat, eased.
                let wingIn = ease((t - 0.9) / 0.35), appIn = ease((t - 1.9) / 0.4)
                let out = ease((t - 5.2) / 0.4)
                let shown = wingIn * (1 - out), docked = appIn * (1 - out)
                let locked = t > 3.0 && t < 5.2
                ZStack(alignment: .topLeading) {
                    LinearGradient(colors: [Color(red: 0.16, green: 0.18, blue: 0.24), Color(red: 0.07, green: 0.07, blue: 0.09)],
                                   startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [Palette.accent.opacity(0.25), .clear], center: .bottom, startRadius: 0, endRadius: h)
                    // An ordinary window in the middle.
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(white: 0.16))
                        .overlay(alignment: .top) { titleBar }
                        .frame(width: w * 0.46, height: h * 0.56)
                        .offset(x: w * 0.12, y: h * 0.2)
                    // The app sliding in from the right edge.
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(white: 0.2))
                        .overlay(alignment: .top) { titleBar }
                        .overlay {
                            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44).opacity(0.9)
                        }
                        .frame(width: panelW, height: h)
                        .offset(x: w - panelW * docked, y: 0)
                        .shadow(color: .black.opacity(0.5), radius: 16)
                    // The wing.
                    VStack(spacing: 10) {
                        ForEach(0..<3) { i in
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill([Palette.accent, Color(white: 0.85), Color(red: 0.4, green: 0.6, blue: 1)][i])
                                .frame(width: 22, height: 22)
                                .overlay {
                                    if i == 0 && docked > 0.5 {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(.white, lineWidth: 1.5).padding(-3)
                                    }
                                }
                                .overlay(alignment: .bottomTrailing) {
                                    if i == 0 && locked {
                                        Image(systemName: "lock.fill").font(.system(size: 6, weight: .bold))
                                            .foregroundStyle(.black).frame(width: 11, height: 11)
                                            .background(Circle().fill(Palette.accent)).offset(x: 4, y: 4)
                                            .transition(.scale.combined(with: .opacity))
                                    }
                                }
                        }
                    }
                    .padding(.vertical, 14)
                    .frame(width: 40)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12).fill(.black))
                    .offset(x: w - panelW * docked - 40 * shown, y: h / 2 - 60)
                    // The pointer.
                    Image(systemName: "cursorarrow")
                        .font(.system(size: 18))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .offset(pointer(t: t, w: w, h: h, panelW: panelW))
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: locked)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12)))
            .shadow(color: .black.opacity(0.5), radius: 30, y: 16)
        }
    }

    private var titleBar: some View {
        HStack(spacing: 5) {
            ForEach(0..<3) { _ in Circle().fill(.white.opacity(0.25)).frame(width: 7, height: 7) }
            Spacer()
        }
        .padding(8)
    }

    /// Pointer path: drift to the edge, back onto the first icon, click,
    /// click again (lock), then away.
    private func pointer(t: Double, w: CGFloat, h: CGFloat, panelW: CGFloat) -> CGSize {
        let rest = CGPoint(x: w * 0.4, y: h * 0.6)
        let edge = CGPoint(x: w - 12, y: h / 2 - 40)
        let iconAtEdge = CGPoint(x: w - 30, y: h / 2 - 48)
        let iconDocked = CGPoint(x: w - panelW - 30, y: h / 2 - 48)
        func mix(_ a: CGPoint, _ b: CGPoint, _ p: Double) -> CGSize {
            let e = CGFloat(ease(p))
            return CGSize(width: a.x + (b.x - a.x) * e, height: a.y + (b.y - a.y) * e)
        }
        switch t {
        case ..<0.9: return mix(rest, edge, t / 0.9)
        case ..<1.6: return mix(edge, iconAtEdge, (t - 0.9) / 0.7)
        case ..<1.9: return mix(iconAtEdge, iconAtEdge, 1)
        case ..<2.3: return mix(iconAtEdge, iconDocked, (t - 1.9) / 0.4)
        case ..<4.4: return mix(iconDocked, iconDocked, 1)
        case ..<5.2: return mix(iconDocked, rest, (t - 4.4) / 0.8)
        default:     return mix(rest, rest, 1)
        }
    }

    private func ease(_ p: Double) -> Double {
        let c = min(max(p, 0), 1)
        return 1 - pow(1 - c, 3)
    }
}

/// A borderless window that can still take keyboard focus.
final class WelcomeWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Effects (shared look with LiveWall)

/// Soft amber bands lying diagonally across black, drifting slowly and
/// fading towards the edges: LiveWall's welcome backdrop.
struct GlowBands: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let phase = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 18) / 18
            GlowBandsCanvas(phase: phase)
        }
    }
}

struct GlowBandsCanvas: View {
    var phase: Double

    private static let stops: [Gradient.Stop] = [
        .init(color: .clear, location: 0),
        .init(color: Color(red: 0.96, green: 0.62, blue: 0.22).opacity(0.85), location: 0.25),
        .init(color: Color(red: 1.0, green: 0.77, blue: 0.43).opacity(0.95), location: 0.44),
        .init(color: Color(red: 0.84, green: 0.36, blue: 0.12).opacity(0.8), location: 0.66),
        .init(color: .clear, location: 1),
    ]

    var body: some View {
        Canvas { ctx, size in
            let period = max(size.width, size.height) * 0.21
            let reach = hypot(size.width, size.height)
            ctx.addFilter(.blur(radius: period * 0.09))
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.rotate(by: .degrees(45))
            let shift = CGFloat(phase) * period
            var x = -reach / 2 - period + shift
            while x < reach / 2 + period {
                let band = CGRect(x: x + period * 0.233, y: -reach / 2, width: period * 0.533, height: reach)
                ctx.fill(Path(band), with: .linearGradient(
                    Gradient(stops: Self.stops),
                    startPoint: CGPoint(x: band.minX, y: 0), endPoint: CGPoint(x: band.maxX, y: 0)))
                x += period
            }
        }
        .mask(EllipticalGradient(stops: [.init(color: .black, location: 0.3), .init(color: .clear, location: 0.75)],
                                 center: UnitPoint(x: 0.5, y: 0.45), endRadiusFraction: 0.6))
        .saturation(1.2)
        .allowsHitTesting(false)
    }
}

/// Reveals text glyph by glyph: each one rises, sharpens out of a blur and
/// fades in, staggered left to right. Animate `progress` from 0 to 1.
struct BlurRevealRenderer: TextRenderer, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        let slices = layout.flatMap { line in line.flatMap { run in run.map { $0 } } }
        let count = Double(max(slices.count, 1))
        for (i, slice) in slices.enumerated() {
            let start = Double(i) / count * 0.55
            let p = min(max((progress - start) / 0.45, 0), 1)
            let eased = 1 - pow(1 - p, 3)
            var copy = ctx
            copy.opacity = eased
            copy.addFilter(.blur(radius: (1 - eased) * 12))
            copy.translateBy(x: 0, y: (1 - eased) * 18)
            copy.draw(slice)
        }
    }
}

// MARK: - Move to Applications

/// Offers to move Hangar into /Applications when it's opened straight from
/// the .dmg or from Downloads, copies it, relaunches the copy and ejects the
/// installer disk. Returns true when a relaunch is under way.
@MainActor
enum ApplicationsMover {
    static func moveIfNeeded() -> Bool {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let path = bundle.path
        let fromInstaller = path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
            || path.hasPrefix(NSHomeDirectory() + "/Downloads/")
        guard fromInstaller else { return false }

        let alert = NSAlert()
        alert.messageText = "Move Hangar to Applications?"
        alert.informativeText = "Hangar works best from your Applications folder. It'll reopen from there."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        alert.icon = NSApp.applicationIconImage
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        let destination = URL(fileURLWithPath: "/Applications/Hangar.app")
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destination.path) { try fm.trashItem(at: destination, resultingItemURL: nil) }
            try fm.copyItem(at: bundle, to: destination)
            let strip = Process()
            strip.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            strip.arguments = ["-dr", "com.apple.quarantine", destination.path]
            try? strip.run()
            strip.waitUntilExit()
        } catch {
            let failure = NSAlert()
            failure.messageText = "Couldn't move Hangar"
            failure.informativeText = "Drag Hangar into Applications yourself. (\(error.localizedDescription))"
            failure.runModal()
            return false
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                let volumes = (try? FileManager.default.contentsOfDirectory(atPath: "/Volumes")) ?? []
                for volume in volumes where volume.hasPrefix("Hangar") {
                    let eject = Process()
                    eject.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
                    eject.arguments = ["detach", "/Volumes/\(volume)", "-quiet"]
                    try? eject.run()
                }
                NSApp.terminate(nil)
            }
        }
        return true
    }
}
