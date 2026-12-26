import AppKit
import CoreGraphics
import SwiftUI

struct HudSettingsModel: Codable, Equatable {
    var auto_hide_window: Bool = true
    var edge_glow_enabled: Bool = true
    var edge_glow_target: String = "browser" // "browser" | "screen"
    var edge_glow_intensity: Double = 0.78
    var miro_pointer_enabled: Bool = true
    var animation_speed: String = "soothing" // "soothing" | "balanced" | "snappy"
    var show_top_pill: Bool = true
    var show_annotation_dock: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        auto_hide_window = try c.decodeIfPresent(Bool.self, forKey: .auto_hide_window) ?? true
        edge_glow_enabled = try c.decodeIfPresent(Bool.self, forKey: .edge_glow_enabled) ?? true
        edge_glow_target = try c.decodeIfPresent(String.self, forKey: .edge_glow_target) ?? "browser"
        edge_glow_intensity = try c.decodeIfPresent(Double.self, forKey: .edge_glow_intensity) ?? 0.78
        miro_pointer_enabled = try c.decodeIfPresent(Bool.self, forKey: .miro_pointer_enabled) ?? true
        animation_speed = try c.decodeIfPresent(String.self, forKey: .animation_speed) ?? "soothing"
        show_top_pill = try c.decodeIfPresent(Bool.self, forKey: .show_top_pill) ?? true
        show_annotation_dock = try c.decodeIfPresent(Bool.self, forKey: .show_annotation_dock) ?? false
    }
}

@MainActor
final class TakeoverHUDModel: ObservableObject {
    @Published var active = false
    @Published var botName = "Bumblebee"
    @Published var botColor = "pink"
    @Published var botShape = "drop"
    @Published var statusLine = "Working smoothly…"
    @Published var pointerPos = CGPoint(x: 520, y: 360)
    @Published var pointerVisible = false
    @Published var clickRippleSeq = 0
    @Published var glowPulse = false
    @Published var hud = HudSettingsModel()
    @Published var isBrowserTargeted = false

    var moveDuration: Double {
        switch hud.animation_speed {
        case "snappy": return 0.34
        case "balanced": return 0.56
        default: return 0.85 // soothing
        }
    }

    var glowCycleDuration: Double {
        switch hud.animation_speed {
        case "snappy": return 1.8
        case "balanced": return 2.5
        default: return 3.4 // soothing
        }
    }
}

/// Manages the 3 soothing click-through macOS overlay panels during Computer Use:
/// 1) Soft breathing edge glow (around active browser window or full display)
/// 2) Top-center floating Bot Pill with live status + Take Over button
/// 3) Miro-style gliding pointer with tiny Autobot name tag & click ripples
@MainActor
final class TakeoverHUDController {
    let model = TakeoverHUDModel()

    private var glowPanel: NSPanel?
    private var pillPanel: NSPanel?
    private var pointerPanel: NSPanel?
    private var hiddenMainWindows: [NSWindow] = []
    private var onTakeOver: (() -> Void)?
    var onTakeoverVisibilityChanged: ((Bool) -> Void)?
    private var demoTask: Task<Void, Never>?
    private var trackTimer: Timer?
    private var escMonitor: Any?
    private var takeoverSeq = 0

    func setTakeOverHandler(_ handler: @escaping () -> Void) {
        self.onTakeOver = handler
    }

    func updateSettings(_ settings: HudSettingsModel) {
        model.hud = settings
        if model.active {
            repositionGlowPanel()
        }
    }

    func beginTakeover(botName: String, botColor: String, botShape: String, status: String) {
        demoTask?.cancel()
        takeoverSeq += 1
        model.botName = botName
        model.botColor = botColor
        model.botShape = botShape
        model.statusLine = status
        model.active = true
        onTakeoverVisibilityChanged?(true)

        // 1. Auto-hide main Optimus Autobots window so it stays completely out of the way
        if model.hud.auto_hide_window {
            hideMainWindows()
        }

        // 2. Show Edge Glow overlay
        if model.hud.edge_glow_enabled {
            showEdgeGlowPanel()
        }

        // 3. Show Top-Center Bot Pill
        if model.hud.show_top_pill {
            showTopPillPanel()
        }

        // 4. Show Miro-Style Pointer overlay
        if model.hud.miro_pointer_enabled {
            let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            model.pointerPos = CGPoint(x: screen.width * 0.5, y: screen.height * 0.42)
            model.pointerVisible = true
            showPointerPanel()
        }

        // Start gentle browser-window tracking if targeting browser
        trackTimer?.invalidate()
        trackTimer = Timer.scheduledTimer(withTimeInterval: 0.9, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.repositionGlowPanel()
            }
        }

        // Allow Ctrl+Esc anywhere to take over cleanly (never plain Esc, since Autobots press Esc inside apps like Freeform/Calculator!)
        if escMonitor == nil {
            escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                if ev.keyCode == 53 && ev.modifierFlags.contains(.control) {
                    Task { @MainActor in
                        self?.triggerTakeOver()
                    }
                }
            }
        }

        withAnimation(.easeInOut(duration: model.glowCycleDuration).repeatForever(autoreverses: true)) {
            model.glowPulse = true
        }
    }

    func updateAction(label: String, action: String, x: Double? = nil, y: Double? = nil) {
        model.statusLine = label
        repositionGlowPanel()
        guard model.hud.miro_pointer_enabled else { return }

        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let target: CGPoint
        if let x, let y {
            target = CGPoint(x: min(max(x, 24), screen.width - 120), y: min(max(y, 24), screen.height - 60))
        } else {
            // Smoothly glide toward an organic focus point inside the target browser/screen area
            let box = activeBrowserRectOnScreen() ?? screen
            let relX = box.origin.x - screen.origin.x + box.width * CGFloat.random(in: 0.30...0.68)
            let relY = screen.height - (box.origin.y - screen.origin.y + box.height * CGFloat.random(in: 0.32...0.65))
            target = CGPoint(x: min(max(relX, 60), screen.width - 140), y: min(max(relY, 80), screen.height - 90))
        }

        // If the bot is clicking/dragging near the top-center HUD pill, make the pill click-through & subtly translucent so it never blocks app toolbars!
        if let pill = pillPanel, let x, let y {
            let screenH = screen.height
            let nearTopCenter = y < 110 && abs(x - Double(screen.width / 2.0)) < 250
            pill.ignoresMouseEvents = nearTopCenter
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                pill.animator().alphaValue = nearTopCenter ? 0.22 : 1.0
            }
            _ = screenH
        }

        withAnimation(.easeInOut(duration: model.moveDuration)) {
            model.pointerPos = target
            model.pointerVisible = true
        }

        if action == "click" || action == "open_url" || action == "open_app" {
            DispatchQueue.main.asyncAfter(deadline: .now() + model.moveDuration * 0.92) { [weak self] in
                self?.model.clickRippleSeq += 1
            }
        }
    }

    func endTakeover(restoreWindow: Bool = true) {
        demoTask?.cancel()
        trackTimer?.invalidate()
        trackTimer = nil
        if let mon = escMonitor {
            NSEvent.removeMonitor(mon)
            escMonitor = nil
        }
        model.active = false
        model.pointerVisible = false
        model.glowPulse = false

        let seq = takeoverSeq
        let panels = [glowPanel, pillPanel, pointerPanel].compactMap { $0 }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            for p in panels { p.animator().alphaValue = 0 }
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                for p in panels { p.orderOut(nil) }
                guard let self, self.takeoverSeq == seq, !self.model.active else { return }
                self.glowPanel = nil
                self.pillPanel = nil
                self.pointerPanel = nil
                if restoreWindow {
                    self.restoreMainWindows()
                }
                self.onTakeoverVisibilityChanged?(false)
            }
        })
    }

    func triggerTakeOver() {
        endTakeover(restoreWindow: true)
        onTakeOver?()
    }

    /// 5.5-second soothing live choreography preview so users can experience & tune the HUD immediately.
    func runDemoPreview(botName: String, botColor: String, botShape: String) {
        beginTakeover(botName: botName, botColor: botColor, botShape: botShape, status: "Scanning active browser…")
        demoTask?.cancel()
        demoTask = Task {
            let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let steps: [(String, String, CGFloat, CGFloat, UInt64)] = [
                ("Inspecting ServiceNow queue…", "inspect", screen.width * 0.36, screen.height * 0.34, 1_100_000_000),
                ("Clicking incident INC0104521…", "click", screen.width * 0.56, screen.height * 0.48, 1_400_000_000),
                ("Checking Dynatrace latency spike…", "click", screen.width * 0.64, screen.height * 0.38, 1_400_000_000),
                ("Drafting resolution summary…", "type_text", screen.width * 0.48, screen.height * 0.62, 1_200_000_000),
            ]
            for (label, act, x, y, waitNs) in steps {
                if Task.isCancelled { return }
                updateAction(label: label, action: act, x: x, y: y)
                try? await Task.sleep(nanoseconds: waitNs)
            }
            if !Task.isCancelled {
                endTakeover(restoreWindow: true)
            }
        }
    }

    // MARK: - Window Management

    private func hideMainWindows() {
        hiddenMainWindows = NSApp.windows.filter { win in
            win.isVisible && win !== glowPanel && win !== pillPanel && win !== pointerPanel && !(win is NSPanel)
        }
        for w in hiddenMainWindows {
            w.orderOut(nil)
        }
    }

    private func restoreMainWindows() {
        for w in hiddenMainWindows {
            w.makeKeyAndOrderFront(nil)
        }
        if !hiddenMainWindows.isEmpty {
            NSApp.activate(ignoringOtherApps: true)
        }
        hiddenMainWindows = []
    }

    private func makeOverlayPanel(frame: CGRect, level: NSWindow.Level, clickThrough: Bool) -> NSPanel {
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = level
        panel.ignoresMouseEvents = clickThrough
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.alphaValue = 0
        return panel
    }

    private func showEdgeGlowPanel() {
        let frame = targetGlowFrame()
        let panel = makeOverlayPanel(frame: frame, level: .floating, clickThrough: true)
        panel.contentView = NSHostingView(rootView: EdgeGlowOverlayView(model: model))
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.35
            panel.animator().alphaValue = 1
        }
        self.glowPanel = panel
    }

    private func repositionGlowPanel() {
        guard let panel = glowPanel else { return }
        let frame = targetGlowFrame()
        if abs(panel.frame.origin.x - frame.origin.x) > 2 ||
            abs(panel.frame.origin.y - frame.origin.y) > 2 ||
            abs(panel.frame.width - frame.width) > 2 ||
            abs(panel.frame.height - frame.height) > 2 {
            panel.setFrame(frame, display: true, animate: true)
        }
    }

    private func targetGlowFrame() -> CGRect {
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        if model.hud.edge_glow_target == "browser", let browser = activeBrowserRectOnScreen() {
            model.isBrowserTargeted = true
            return browser.insetBy(dx: -6, dy: -6)
        }
        model.isBrowserTargeted = false
        return screen
    }

    /// Finds the frontmost visible app window's bounds (browser or controlled app) in AppKit screen coordinates.
    private func activeBrowserRectOnScreen() -> CGRect? {
        guard let screen = NSScreen.main else { return nil }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        let ignoredOwners: Set<String> = ["Optimus Autobots", "Window Server", "Dock", "Control Center", "SystemUIServer"]
        for win in list {
            let layer = (win[kCGWindowLayer as String] as? Int) ?? -1
            guard layer == 0 else { continue }
            guard let owner = win[kCGWindowOwnerName as String] as? String,
                  !ignoredOwners.contains(owner) else { continue }
            guard let b = win[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let w = b["Width"], let h = b["Height"],
                  w > 240, h > 200 else { continue }
            let appKitY = screen.frame.maxY - y - h
            return CGRect(x: x, y: appKitY, width: w, height: h)
        }
        return nil
    }

    private func showTopPillPanel() {
        let fullScreen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let pillW: CGFloat = 330
        let pillH: CGFloat = 44
        // Tuck sleekly at the very top edge (menu bar strip) so app toolbars below stay completely unobstructed
        let endRect = CGRect(
            x: fullScreen.midX - pillW / 2,
            y: fullScreen.maxY - pillH - 2,
            width: pillW,
            height: pillH
        )
        let startRect = endRect.offsetBy(dx: 0, dy: 20)
        let panel = makeOverlayPanel(frame: startRect, level: .statusBar, clickThrough: false)
        panel.contentView = NSHostingView(
            rootView: TopCenterBotPillView(model: model, onTakeOver: { [weak self] in
                self?.triggerTakeOver()
            })
        )
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.36
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(endRect, display: true)
        }
        self.pillPanel = panel
    }

    private func showPointerPanel() {
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = makeOverlayPanel(frame: screen, level: .screenSaver, clickThrough: true)
        panel.contentView = NSHostingView(rootView: MiroPointerOverlayView(model: model))
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.30
            panel.animator().alphaValue = 1
        }
        self.pointerPanel = panel
    }
}

// MARK: - Overlay SwiftUI Views

struct EdgeGlowOverlayView: View {
    @ObservedObject var model: TakeoverHUDModel

    private var accent: Color { BotPalette.color(for: model.botColor) }

    var body: some View {
        let corner: CGFloat = model.isBrowserTargeted ? 18 : 14
        let intensity = model.hud.edge_glow_intensity
        ZStack {
            // Outer soft soothing aura along the window/screen border
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    AngularGradient(
                        colors: [
                            accent.opacity(0.85 * intensity),
                            accent.opacity(0.35 * intensity),
                            Color.cyan.opacity(0.55 * intensity),
                            accent.opacity(0.90 * intensity),
                        ],
                        center: .center
                    ),
                    lineWidth: model.glowPulse ? 11 : 7
                )
                .blur(radius: model.glowPulse ? 14 : 9)
                .opacity(model.glowPulse ? 0.92 : 0.55)
                .padding(4)

            // Crisp luminous inner edge
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [accent.opacity(0.92 * intensity), accent.opacity(0.50 * intensity), accent.opacity(0.88 * intensity)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2.5
                )
                .padding(5)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct TopCenterBotPillView: View {
    @ObservedObject var model: TakeoverHUDModel
    let onTakeOver: () -> Void

    private var accent: Color { BotPalette.color(for: model.botColor) }

    var body: some View {
        HStack(spacing: 9) {
            BotAvatarView(shape: model.botShape, colorId: model.botColor, size: 24, active: true)
                .scaleEffect(model.glowPulse ? 1.05 : 0.97)
                .animation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true), value: model.glowPulse)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Text(model.botName)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.primary)
                    Circle()
                        .fill(accent)
                        .frame(width: 5, height: 5)
                        .opacity(model.glowPulse ? 1 : 0.35)
                }
                Text(model.statusLine)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button(action: onTakeOver) {
                Text("Take over")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.09)))
            }
            .buttonStyle(.plain)
            .help("Pause Autobot and return control (⌃Esc)")
        }
        .padding(.leading, 8)
        .padding(.trailing, 9)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: accent.opacity(0.24), radius: 16, y: 6)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(accent.opacity(0.45), lineWidth: 1.4)
        )
        .padding(4)
    }
}

/// Miro-style sleek cursor arrow with tiny floating Autobot name pill + soothing click ripple.
struct MiroCursorArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 2, y: 2))
        p.addLine(to: CGPoint(x: 2, y: 21))
        p.addLine(to: CGPoint(x: 7.4, y: 16.2))
        p.addLine(to: CGPoint(x: 11.2, y: 23))
        p.addLine(to: CGPoint(x: 14.2, y: 21.4))
        p.addLine(to: CGPoint(x: 10.5, y: 14.6))
        p.addLine(to: CGPoint(x: 17.5, y: 14.2))
        p.closeSubpath()
        return p
    }
}

struct MiroPointerOverlayView: View {
    @ObservedObject var model: TakeoverHUDModel

    private var accent: Color { BotPalette.color(for: model.botColor) }

    var body: some View {
        GeometryReader { _ in
            if model.pointerVisible {
                ZStack(alignment: .topLeading) {
                    // Expanding gentle click ripple at cursor tip
                    ClickRippleView(accent: accent, seq: model.clickRippleSeq)
                        .position(x: model.pointerPos.x + 2, y: model.pointerPos.y + 2)

                    // Miro-style colored pointer + tiny Autobot name badge
                    ZStack(alignment: .topLeading) {
                        MiroCursorArrow()
                            .fill(accent)
                            .overlay(MiroCursorArrow().stroke(Color.white, lineWidth: 1.8))
                            .frame(width: 20, height: 25)
                            .shadow(color: .black.opacity(0.24), radius: 4, y: 2)

                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.white.opacity(0.9))
                                .frame(width: 5, height: 5)
                            Text(model.botName)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(accent))
                        .overlay(Capsule().stroke(Color.white.opacity(0.9), lineWidth: 1.2))
                        .shadow(color: accent.opacity(0.32), radius: 6, y: 2)
                        .offset(x: 15, y: 18)
                    }
                    .offset(x: model.pointerPos.x, y: model.pointerPos.y)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

struct ClickRippleView: View {
    let accent: Color
    let seq: Int

    var body: some View {
        ZStack {
            if seq > 0 {
                RippleRing(accent: accent)
                    .id(seq)
            }
        }
    }
}

/// Self-animating ripple ring without @State macros (drives via TimelineView).
struct RippleRing: View {
    let accent: Color
    private let start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(start)
            let dur = 0.72
            let t = min(max(elapsed / dur, 0), 1)
            let eased = 1 - pow(1 - t, 3)
            if t < 1 {
                ZStack {
                    Circle()
                        .stroke(accent.opacity((1 - eased) * 0.75), lineWidth: 2.5)
                        .frame(width: 14 + eased * 44, height: 14 + eased * 44)
                    Circle()
                        .fill(accent.opacity((1 - eased) * 0.22))
                        .frame(width: 10 + eased * 26, height: 10 + eased * 26)
                }
            }
        }
    }
}
