import AppKit
import CoreGraphics
import SwiftUI

// MARK: - Data Models (Zero @State macros — all state is @Published on @MainActor ObservableObject)

struct UserScreenMark: Identifiable {
    let id = UUID()
    let kind: String // "pen" | "box" | "pin"
    let points: [CGPoint]
    let rect: CGRect
}

struct BotScreenAnnotation: Identifiable {
    let id = UUID()
    let kind: String // "pin" | "highlight" | "circle" | "arrow"
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
    let fromX: CGFloat
    let fromY: CGFloat
    let toX: CGFloat
    let toY: CGFloat
    let label: String
    let color: String
    let number: Int?
}

struct InlineCommentTurn: Identifiable {
    let id = UUID()
    let role: String // "user" | "bot"
    var text: String
    var streaming: Bool = false
    var tools: [ToolEventItem] = []
    var approvals: [ApprovalItem] = []
}

struct InlineCommentBubbleState {
    var anchorRect: CGRect
    var capture: AnnotatedCapturePayload?
    var turns: [InlineCommentTurn] = []
    var draftQuestion: String = ""
    var isCapturing: Bool = false
    var errorMessage: String? = nil
}

@MainActor
final class AnnotationOverlayModel: ObservableObject {
    @Published var botName: String = "Bumblebee"
    @Published var botColor: String = "pink"
    @Published var botShape: String = "drop"

    @Published var dockVisible: Bool = true
    @Published var isMarkMode: Bool = false
    @Published var activeTool: String = "pen" // "pen" | "box" | "pin"

    // Active live drawing gesture (CG top-left screen coordinates)
    @Published var currentStroke: [CGPoint] = []
    @Published var currentBox: CGRect? = nil

    // Persisted visual layers
    @Published var userMarks: [UserScreenMark] = []
    @Published var botAnnotations: [BotScreenAnnotation] = []
    @Published var commentBubble: InlineCommentBubbleState? = nil
    @Published var isRunningInline: Bool = false

    var totalVisibleMarks: Int {
        botAnnotations.count + userMarks.count
    }

    var accentColor: Color {
        BotPalette.color(for: botColor)
    }

    var accentNSColor: NSColor {
        switch botColor {
        case "black": return NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.16, alpha: 1)
        case "brown": return NSColor(calibratedRed: 0.58, green: 0.36, blue: 0.18, alpha: 1)
        case "red": return NSColor(calibratedRed: 0.94, green: 0.25, blue: 0.30, alpha: 1)
        case "orange": return NSColor(calibratedRed: 0.98, green: 0.44, blue: 0.12, alpha: 1)
        case "amber": return NSColor(calibratedRed: 0.95, green: 0.62, blue: 0.08, alpha: 1)
        case "green", "emerald": return NSColor(calibratedRed: 0.12, green: 0.72, blue: 0.42, alpha: 1)
        case "teal", "cyan": return NSColor(calibratedRed: 0.08, green: 0.70, blue: 0.60, alpha: 1)
        case "blue": return NSColor(calibratedRed: 0.14, green: 0.52, blue: 0.98, alpha: 1)
        case "violet": return NSColor(calibratedRed: 0.58, green: 0.34, blue: 0.96, alpha: 1)
        case "pink": return NSColor(calibratedRed: 0.96, green: 0.18, blue: 0.54, alpha: 1)
        default: return NSColor(calibratedRed: 0.96, green: 0.18, blue: 0.54, alpha: 1)
        }
    }
}

// MARK: - Keyable Floating NSPanel for Inline Figma/Miro Comment Bubble

final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - 60fps AppKit Mouse-Capture Surface (Top-Left Flipped Coordinates)

final class AnnotationDrawNSView: NSView {
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    var activeToolProvider: (() -> String)?
    var onStrokeChanged: (([CGPoint]) -> Void)?
    var onBoxChanged: ((CGRect?) -> Void)?
    var onMarkCompleted: ((UserScreenMark) -> Void)?
    var onCancel: (() -> Void)?

    private var dragOrigin: CGPoint?
    private var strokePoints: [CGPoint] = []

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let tool = activeToolProvider?() ?? "pen"
        dragOrigin = pt
        if tool == "pin" {
            let rect = CGRect(x: pt.x, y: pt.y, width: 0, height: 0)
            onMarkCompleted?(UserScreenMark(kind: "pin", points: [pt], rect: rect))
            dragOrigin = nil
            return
        }
        if tool == "pen" {
            strokePoints = [pt]
            onStrokeChanged?(strokePoints)
        } else {
            onBoxChanged?(CGRect(origin: pt, size: .zero))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let tool = activeToolProvider?() ?? "pen"
        if tool == "pen" {
            if let last = strokePoints.last, hypot(pt.x - last.x, pt.y - last.y) < 2.5 {
                return
            }
            strokePoints.append(pt)
            onStrokeChanged?(strokePoints)
        } else if tool == "box" {
            let rect = CGRect(
                x: min(origin.x, pt.x),
                y: min(origin.y, pt.y),
                width: abs(pt.x - origin.x),
                height: abs(pt.y - origin.y)
            )
            onBoxChanged?(rect)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let origin = dragOrigin else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let tool = activeToolProvider?() ?? "pen"
        dragOrigin = nil

        if tool == "pen" {
            strokePoints.append(pt)
            let pts = strokePoints
            strokePoints = []
            onStrokeChanged?([])
            // If user barely dragged (< 6px), treat as a quick pin drop!
            let minX = pts.map(\.x).min() ?? pt.x
            let maxX = pts.map(\.x).max() ?? pt.x
            let minY = pts.map(\.y).min() ?? pt.y
            let maxY = pts.map(\.y).max() ?? pt.y
            if maxX - minX < 8 && maxY - minY < 8 {
                onMarkCompleted?(UserScreenMark(kind: "pin", points: [pt], rect: CGRect(x: pt.x, y: pt.y, width: 0, height: 0)))
            } else {
                let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                onMarkCompleted?(UserScreenMark(kind: "pen", points: pts, rect: rect))
            }
        } else if tool == "box" {
            onBoxChanged?(nil)
            let rect = CGRect(
                x: min(origin.x, pt.x),
                y: min(origin.y, pt.y),
                width: abs(pt.x - origin.x),
                height: abs(pt.y - origin.y)
            )
            if rect.width < 10 && rect.height < 10 {
                onMarkCompleted?(UserScreenMark(kind: "pin", points: [pt], rect: CGRect(x: pt.x, y: pt.y, width: 0, height: 0)))
            } else {
                onMarkCompleted?(UserScreenMark(kind: "box", points: [origin, pt], rect: rect))
            }
        }
    }
}

// MARK: - 4-Panel Native Screen Annotator Controller

@MainActor
final class ScreenAnnotatorController {
    let model = AnnotationOverlayModel()

    private var miniButtonPanel: NSPanel?
    private var displayOverlayPanel: NSPanel?
    private var drawCapturePanel: NSPanel?
    private var drawToolbarPanel: NSPanel?
    private var commentPanel: KeyablePanel?

    private var globalHotkeyMonitor: Any?
    private var localHotkeyMonitor: Any?
    private var ttlWorkItem: DispatchWorkItem?
    private var appendingExtraMark = false
    private var hiddenForTakeover = false
    private var activeCaptureToken = UUID()

    var onSubmitInlineQuestion: ((String, AnnotatedCapturePayload, [[String: String]]) -> Void)?
    var onApproveInline: ((String, Bool) -> Void)?
    var onStopInlineRun: (() -> Void)?

    // MARK: - Lifecycle & Bot Sync

    func syncBot(name: String, color: String, shape: String) {
        model.botName = name
        model.botColor = color
        model.botShape = shape
    }

    func setFloatingDockVisible(_ visible: Bool) {
        // Floating desktop chip removed — Mark Screen lives in the macOS menu bar toolbar & ⌃⇧A.
        _ = visible
        model.dockVisible = false
        miniButtonPanel?.orderOut(nil)
        miniButtonPanel = nil
        installGlobalShortcut()
    }

    func installGlobalShortcut() {
        if globalHotkeyMonitor == nil {
            globalHotkeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                if ev.keyCode == 0 && ev.modifierFlags.contains(.control) && ev.modifierFlags.contains(.shift) {
                    Task { @MainActor in
                        self?.toggleMarkMode(hideMainWindows: false)
                    }
                }
            }
        }
        if localHotkeyMonitor == nil {
            localHotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                if ev.keyCode == 0 && ev.modifierFlags.contains(.control) && ev.modifierFlags.contains(.shift) {
                    Task { @MainActor in
                        self?.toggleMarkMode(hideMainWindows: false)
                    }
                    return nil
                }
                if ev.keyCode == 53, let self {
                    if self.model.isMarkMode {
                        Task { @MainActor in self.exitMarkMode() }
                        return nil
                    }
                    if self.model.commentBubble != nil {
                        Task { @MainActor in self.dismissCommentBubble(clearUserMarks: true) }
                        return nil
                    }
                }
                return ev
            }
        }
    }

    func setTemporarilyHiddenForTakeover(_ hidden: Bool) {
        hiddenForTakeover = hidden
        if hidden {
            commentPanel?.orderOut(nil)
            miniButtonPanel?.orderOut(nil)
        } else {
            if model.commentBubble != nil {
                commentPanel?.orderFrontRegardless()
            }
        }
    }

    // MARK: - Bot Annotations (Click-Through Overlay)

    @discardableResult
    func applyBotAnnotations(_ rawItems: [[String: Any]], replace: Bool, ttlSeconds: Double?) -> Int {
        ttlWorkItem?.cancel()
        ttlWorkItem = nil

        var mapped: [BotScreenAnnotation] = []
        for raw in rawItems {
            let kind = ((raw["kind"] as? String) ?? "pin").lowercased()
            let x = CGFloat((raw["x"] as? Int) ?? (raw["x"] as? Double).map(Int.init) ?? 0)
            let y = CGFloat((raw["y"] as? Int) ?? (raw["y"] as? Double).map(Int.init) ?? 0)
            let w = CGFloat((raw["width"] as? Int) ?? (raw["width"] as? Double).map(Int.init) ?? 140)
            let h = CGFloat((raw["height"] as? Int) ?? (raw["height"] as? Double).map(Int.init) ?? 52)
            let fx = CGFloat((raw["from_x"] as? Int) ?? (raw["from_x"] as? Double).map(Int.init) ?? Int(x))
            let fy = CGFloat((raw["from_y"] as? Int) ?? (raw["from_y"] as? Double).map(Int.init) ?? Int(y))
            let tx = CGFloat((raw["to_x"] as? Int) ?? (raw["to_x"] as? Double).map(Int.init) ?? Int(x))
            let ty = CGFloat((raw["to_y"] as? Int) ?? (raw["to_y"] as? Double).map(Int.init) ?? Int(y))
            let label = (raw["label"] as? String) ?? ""
            let color = (raw["color"] as? String) ?? model.botColor
            let number = (raw["number"] as? Int) ?? (raw["number"] as? Double).map(Int.init)

            mapped.append(BotScreenAnnotation(
                kind: kind,
                x: x, y: y, width: w, height: h,
                fromX: fx, fromY: fy, toX: tx, toY: ty,
                label: label, color: color, number: number
            ))
        }

        if replace {
            model.botAnnotations = mapped
        } else {
            model.botAnnotations.append(contentsOf: mapped)
        }

        refreshDisplayOverlay()
        refreshMiniButtonSize()

        if let ttl = ttlSeconds, ttl >= 1.0 {
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor in
                    self?.clearBotAnnotations()
                }
            }
            ttlWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + ttl, execute: item)
        }
        return model.botAnnotations.count
    }

    func clearBotAnnotations() {
        ttlWorkItem?.cancel()
        ttlWorkItem = nil
        model.botAnnotations = []
        refreshDisplayOverlay()
        refreshMiniButtonSize()
    }

    func clearAllAnnotations() {
        activeCaptureToken = UUID()
        ttlWorkItem?.cancel()
        ttlWorkItem = nil
        exitMarkMode()
        model.userMarks = []
        model.botAnnotations = []
        model.commentBubble = nil
        commentPanel?.orderOut(nil)
        commentPanel = nil
        refreshDisplayOverlay()
        refreshMiniButtonSize()
    }

    // MARK: - User Mark Mode & Inline Comment Flow

    func toggleMarkMode(hideMainWindows: Bool) {
        if model.isMarkMode {
            exitMarkMode()
        } else {
            enterMarkMode(hideMainWindows: hideMainWindows, appendToExisting: false)
        }
    }

    func enterMarkMode(hideMainWindows: Bool, appendToExisting: Bool = false) {
        activeCaptureToken = UUID()
        appendingExtraMark = appendToExisting
        if !appendToExisting {
            model.userMarks = []
            model.commentBubble = nil
            commentPanel?.orderOut(nil)
            commentPanel = nil
        } else {
            // Temporarily hide bubble while adding another mark to the same question
            commentPanel?.orderOut(nil)
        }

        if hideMainWindows {
            for w in NSApp.windows where w.isVisible && !(w is NSPanel) {
                w.orderOut(nil)
            }
        }

        model.isMarkMode = true
        model.currentStroke = []
        model.currentBox = nil
        refreshDisplayOverlay()
        showDrawCaptureOverlay()
        refreshMiniButtonSize()
    }

    func exitMarkMode() {
        model.isMarkMode = false
        model.currentStroke = []
        model.currentBox = nil
        drawCapturePanel?.orderOut(nil)
        drawCapturePanel = nil
        drawToolbarPanel?.orderOut(nil)
        drawToolbarPanel = nil
        if appendingExtraMark && model.commentBubble != nil {
            commentPanel?.orderFrontRegardless()
        }
        appendingExtraMark = false
        refreshDisplayOverlay()
        refreshMiniButtonSize()
    }

    private func handleCompletedMark(_ mark: UserScreenMark) {
        model.userMarks.append(mark)
        model.isMarkMode = false
        model.currentStroke = []
        model.currentBox = nil

        // Hide capture overlay + chrome briefly so the screenshot sees the clean target app underneath
        drawCapturePanel?.orderOut(nil)
        drawCapturePanel = nil
        drawToolbarPanel?.orderOut(nil)
        drawToolbarPanel = nil
        displayOverlayPanel?.orderOut(nil)
        miniButtonPanel?.orderOut(nil)
        commentPanel?.orderOut(nil)

        let combinedRect = combinedUserMarkRect()
        let strokes = model.userMarks.filter { $0.kind == "pen" }.map(\.points)
        let boxes = model.userMarks.filter { $0.kind == "box" }.map(\.rect)
        let pins = model.userMarks.filter { $0.kind == "pin" }.compactMap(\.points.first)
        let markKind = mark.kind
        let accent = model.accentNSColor

        // Preserve existing inline thread if user clicked "+ Mark"
        var bubble = (appendingExtraMark ? model.commentBubble : nil) ?? InlineCommentBubbleState(anchorRect: combinedRect)
        bubble.anchorRect = combinedRect
        bubble.isCapturing = true
        bubble.errorMessage = nil
        model.commentBubble = bubble
        appendingExtraMark = false

        let captureToken = UUID()
        activeCaptureToken = captureToken

        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.08) { [weak self] in
            let captureResult: Result<AnnotatedCapturePayload, Error>
            do {
                let payload = try DesktopActions.captureAnnotatedContext(
                    markRect: combinedRect,
                    strokes: strokes,
                    boxes: boxes,
                    pins: pins,
                    markKind: markKind,
                    accentNSColor: accent
                )
                captureResult = .success(payload)
            } catch {
                captureResult = .failure(error)
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                // Abort cleanly if user cancelled, cleared, started a new mark, or TakeoverHUD activated during capture
                guard captureToken == self.activeCaptureToken else { return }
                self.refreshDisplayOverlay()
                guard self.model.commentBubble != nil, !self.model.isMarkMode, !self.hiddenForTakeover else { return }
                switch captureResult {
                case .success(let payload):
                    self.model.commentBubble?.capture = payload
                    self.model.commentBubble?.isCapturing = false
                    self.model.commentBubble?.errorMessage = nil
                case .failure(let err):
                    self.model.commentBubble?.isCapturing = false
                    self.model.commentBubble?.errorMessage = err.localizedDescription
                }
                self.showCommentBubblePanel(anchorRect: combinedRect)
            }
        }
    }

    private func combinedUserMarkRect() -> CGRect {
        guard let first = model.userMarks.first else {
            return CGRect(x: 400, y: 300, width: 120, height: 80)
        }
        return model.userMarks.dropFirst().reduce(first.rect) { acc, m in
            acc.union(m.rect)
        }
    }

    func submitInlineDraft(_ overrideQuestion: String? = nil) {
        guard var bubble = model.commentBubble, !model.isRunningInline else { return }
        let q = (overrideQuestion ?? bubble.draftQuestion).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        guard let capture = bubble.capture else {
            bubble.errorMessage = "Screen capture not ready. Check Screen Recording permission."
            model.commentBubble = bubble
            return
        }

        let priorHistory: [[String: String]] = bubble.turns.map { ["role": $0.role, "text": $0.text] }
        bubble.draftQuestion = ""
        bubble.errorMessage = nil
        bubble.turns.append(InlineCommentTurn(role: "user", text: q))
        bubble.turns.append(InlineCommentTurn(role: "bot", text: "", streaming: true))
        model.commentBubble = bubble
        model.isRunningInline = true

        onSubmitInlineQuestion?(q, capture, priorHistory)
    }

    // MARK: - Inline Streaming Mutators

    func appendInlineDelta(_ chunk: String) {
        guard var bubble = model.commentBubble, let idx = bubble.turns.indices.last else { return }
        bubble.turns[idx].text += chunk
        model.commentBubble = bubble
    }

    func setInlineFinalText(_ text: String) {
        guard var bubble = model.commentBubble, let idx = bubble.turns.indices.last else { return }
        if !text.isEmpty { bubble.turns[idx].text = text }
        model.commentBubble = bubble
    }

    func addInlineToolEvent(id: String, name: String) {
        guard var bubble = model.commentBubble, let idx = bubble.turns.indices.last else { return }
        bubble.turns[idx].tools.append(ToolEventItem(id: id, name: name, status: "running", detail: "Running…"))
        model.commentBubble = bubble
    }

    func finishInlineToolEvent(id: String, ok: Bool, detail: String) {
        guard var bubble = model.commentBubble, let idx = bubble.turns.indices.last else { return }
        if let ti = bubble.turns[idx].tools.firstIndex(where: { $0.id == id }) {
            bubble.turns[idx].tools[ti].status = ok ? "ok" : "error"
            bubble.turns[idx].tools[ti].detail = detail
        }
        model.commentBubble = bubble
    }

    func addInlineApproval(_ item: ApprovalItem) {
        guard var bubble = model.commentBubble, let idx = bubble.turns.indices.last else { return }
        bubble.turns[idx].approvals.append(item)
        model.commentBubble = bubble
        commentPanel?.orderFrontRegardless()
    }

    func resolveInlineApproval(id: String, approved: Bool) {
        guard var bubble = model.commentBubble, let idx = bubble.turns.indices.last else { return }
        if let ai = bubble.turns[idx].approvals.firstIndex(where: { $0.id == id }) {
            bubble.turns[idx].approvals[ai].state = approved ? "approved" : "rejected"
        }
        model.commentBubble = bubble
        if approved && hiddenForTakeover {
            commentPanel?.orderOut(nil)
        }
    }

    func finishInlineRun(errorMessage: String? = nil) {
        if var bubble = model.commentBubble, let idx = bubble.turns.indices.last {
            bubble.turns[idx].streaming = false
            if let err = errorMessage, !err.isEmpty {
                bubble.turns[idx].text = bubble.turns[idx].text.isEmpty ? "Error: \(err)" : "\(bubble.turns[idx].text)\n\nError: \(err)"
            }
            model.commentBubble = bubble
        }
        model.isRunningInline = false
    }

    func dismissCommentBubble(clearUserMarks: Bool = true) {
        activeCaptureToken = UUID()
        if model.isRunningInline {
            onStopInlineRun?()
        }
        model.commentBubble = nil
        commentPanel?.orderOut(nil)
        commentPanel = nil
        if clearUserMarks {
            model.userMarks = []
            refreshDisplayOverlay()
            refreshMiniButtonSize()
        }
    }

    // MARK: - NSPanel Management

    private func makeTransparentPanel(frame: CGRect, level: NSWindow.Level, clickThrough: Bool) -> NSPanel {
        let p = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = level
        p.ignoresMouseEvents = clickThrough
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return p
    }

    private func showMiniButtonPanel() {
        if let existing = miniButtonPanel {
            existing.orderFrontRegardless()
            return
        }
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
        let size = miniButtonSize()
        let rect = CGRect(
            x: screen.maxX - size.width - 16,
            y: screen.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        let panel = makeTransparentPanel(frame: rect, level: .floating, clickThrough: false)
        panel.isMovableByWindowBackground = true
        panel.hasShadow = false
        panel.contentView = NSHostingView(
            rootView: FloatingMiniDockView(
                model: model,
                onToggleMark: { [weak self] in self?.toggleMarkMode(hideMainWindows: false) },
                onClearAll: { [weak self] in self?.clearAllAnnotations() }
            )
        )
        panel.orderFrontRegardless()
        self.miniButtonPanel = panel
    }

    private func miniButtonSize() -> CGSize {
        let hasMarks = model.totalVisibleMarks > 0
        return CGSize(width: hasMarks ? 196 : 112, height: 44)
    }

    private func refreshMiniButtonSize() {
        guard let panel = miniButtonPanel else { return }
        let target = miniButtonSize()
        let old = panel.frame
        if abs(old.width - target.width) > 2 {
            // Keep right edge pinned when expanding/shrinking for pin count chip
            let newX = max(12, old.maxX - target.width)
            panel.setFrame(CGRect(x: newX, y: old.minY, width: target.width, height: target.height), display: true, animate: true)
        }
    }

    private func refreshDisplayOverlay() {
        let needsDisplay = !model.botAnnotations.isEmpty || !model.userMarks.isEmpty || !model.currentStroke.isEmpty || model.currentBox != nil
        if !needsDisplay {
            displayOverlayPanel?.orderOut(nil)
            displayOverlayPanel = nil
            return
        }
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)
        if let existing = displayOverlayPanel {
            if existing.frame != screen {
                existing.setFrame(screen, display: true)
            }
            existing.orderFrontRegardless()
            return
        }
        let panel = makeTransparentPanel(frame: screen, level: .floating, clickThrough: true)
        panel.contentView = NSHostingView(rootView: ScreenAnnotationsDisplayView(model: model))
        panel.orderFrontRegardless()
        self.displayOverlayPanel = panel
    }

    private func showDrawCaptureOverlay() {
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)
        let panel = KeyablePanel(
            contentRect: screen,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.03)
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        let drawView = AnnotationDrawNSView(frame: CGRect(origin: .zero, size: screen.size))
        drawView.activeToolProvider = { [weak self] in self?.model.activeTool ?? "pen" }
        drawView.onStrokeChanged = { [weak self] pts in
            Task { @MainActor in
                self?.model.currentStroke = pts
                self?.refreshDisplayOverlay()
            }
        }
        drawView.onBoxChanged = { [weak self] box in
            Task { @MainActor in
                self?.model.currentBox = box
                self?.refreshDisplayOverlay()
            }
        }
        drawView.onMarkCompleted = { [weak self] mark in
            Task { @MainActor in
                self?.handleCompletedMark(mark)
            }
        }
        drawView.onCancel = { [weak self] in
            Task { @MainActor in
                self?.exitMarkMode()
            }
        }
        panel.contentView = drawView
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(drawView)
        self.drawCapturePanel = panel

        // Floating top-center Mark Mode toolbar above the capture view
        let vis = NSScreen.main?.visibleFrame ?? screen
        let tbW: CGFloat = 340
        let tbH: CGFloat = 46
        let tbRect = CGRect(x: vis.midX - tbW / 2, y: vis.maxY - tbH - 12, width: tbW, height: tbH)
        let tbPanel = makeTransparentPanel(frame: tbRect, level: .screenSaver, clickThrough: false)
        tbPanel.contentView = NSHostingView(
            rootView: DrawCaptureToolbarView(
                model: model,
                onClear: { [weak self] in
                    self?.model.userMarks = []
                    self?.refreshDisplayOverlay()
                },
                onCancel: { [weak self] in
                    self?.exitMarkMode()
                }
            )
        )
        tbPanel.orderFrontRegardless()
        self.drawToolbarPanel = tbPanel
    }

    private func showCommentBubblePanel(anchorRect: CGRect) {
        let full = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)
        let vis = NSScreen.main?.visibleFrame ?? full
        let bubbleW: CGFloat = 356
        let bubbleH: CGFloat = 330

        // Respect left/right/bottom Dock (`vis`) AND multi-display screen origin (`full.minX/minY`)
        let visLeft = vis.minX - full.minX
        let visRight = vis.maxX - full.minX
        let visTopCG = full.maxY - vis.maxY
        let visBottomCG = full.maxY - vis.minY

        var cgX = anchorRect.maxX + 18
        if cgX + bubbleW > visRight - 14 {
            cgX = anchorRect.minX - bubbleW - 18
        }
        cgX = min(max(cgX, visLeft + 14), max(visLeft + 14, visRight - bubbleW - 14))

        var cgY = anchorRect.minY - 8
        if cgY + bubbleH > visBottomCG - 14 {
            cgY = visBottomCG - bubbleH - 14
        }
        cgY = max(visTopCG + 14, cgY)

        // Convert CG top-left (relative to display) -> AppKit global screen coordinates
        let appKitX = full.minX + cgX
        let appKitY = full.minY + (full.height - cgY - bubbleH)
        let frame = CGRect(x: appKitX, y: appKitY, width: bubbleW, height: bubbleH)

        if let existing = commentPanel {
            existing.setFrame(frame, display: true, animate: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        // Non-activating keyable panel so ONLY this floating comment bubble takes typing focus — never pulls the main window forward!
        let panel = KeyablePanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(
            rootView: InlineCommentBubbleView(
                model: model,
                onSubmit: { [weak self] q in self?.submitInlineDraft(q) },
                onAddAnotherMark: { [weak self] in self?.enterMarkMode(hideMainWindows: false, appendToExisting: true) },
                onApprove: { [weak self] aid, ok in self?.onApproveInline?(aid, ok) },
                onStop: { [weak self] in self?.onStopInlineRun?() },
                onClose: { [weak self] in self?.dismissCommentBubble(clearUserMarks: true) }
            )
        )
        panel.makeKeyAndOrderFront(nil)
        self.commentPanel = panel
    }
}

// MARK: - Panel 1: Draggable Floating Mini-Button

struct FloatingMiniDockView: View {
    @ObservedObject var model: AnnotationOverlayModel
    let onToggleMark: () -> Void
    let onClearAll: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onToggleMark) {
                HStack(spacing: 7) {
                    BotAvatarView(shape: model.botShape, colorId: model.botColor, size: 22, active: model.isMarkMode || model.isRunningInline)
                    Text(model.isMarkMode ? "Cancel" : "Mark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(model.isMarkMode ? model.accentColor : .primary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    Capsule(style: .continuous)
                        .fill(model.isMarkMode ? model.accentColor.opacity(0.14) : Color.clear)
                )
            }
            .buttonStyle(.plain)
            .help("Draw on screen & ask \(model.botName) inline (⌃⇧A)")

            if model.totalVisibleMarks > 0 {
                Divider().frame(height: 18).opacity(0.35)
                Button(action: onClearAll) {
                    HStack(spacing: 4) {
                        Text("\(model.totalVisibleMarks)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(model.accentColor))
                        Text("Clear")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 8)
                }
                .buttonStyle(.plain)
                .help("Clear all pins, highlights, and marks on screen")
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: Color.black.opacity(0.18), radius: 10, y: 4)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(model.accentColor.opacity(model.isMarkMode ? 0.8 : 0.38), lineWidth: 1.3)
        )
        .padding(3)
    }
}

// MARK: - Panel 3: Mark Mode Floating Toolbar

struct DrawCaptureToolbarView: View {
    @ObservedObject var model: AnnotationOverlayModel
    let onClear: () -> Void
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            toolBtn(id: "pen", icon: "pencil.tip", label: "Draw")
            toolBtn(id: "box", icon: "rectangle.dashed", label: "Box")
            toolBtn(id: "pin", icon: "mappin.and.ellipse", label: "Pin")
            Divider().frame(height: 18).opacity(0.35)
            Button("Clear", action: onClear)
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            Button("Esc", action: onCancel)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.22), radius: 14, y: 5)
        )
        .overlay(Capsule().strokeBorder(model.accentColor.opacity(0.55), lineWidth: 1.4))
    }

    private func toolBtn(id: String, icon: String, label: String) -> some View {
        let active = model.activeTool == id
        return Button {
            model.activeTool = id
        } label: {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11.5, weight: .semibold))
                Text(label).font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(active ? .white : .primary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Capsule().fill(active ? model.accentColor : Color.clear))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Panel 2: Click-Through Display Layer (Bot Pins, Highlights, Circles, Arrows + User Marks)

struct ScreenAnnotationsDisplayView: View {
    @ObservedObject var model: AnnotationOverlayModel

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .topLeading) {
                // Vector Canvas for smooth strokes, highlights, circles, and curved arrows
                Canvas { context, _ in
                    // 1. User completed marks
                    let userAccent = model.accentColor
                    for mark in model.userMarks {
                        drawUserMark(mark, color: userAccent, in: &context)
                    }
                    // 2. Live drawing preview
                    if model.currentStroke.count >= 2 {
                        var p = Path()
                        p.move(to: model.currentStroke[0])
                        for pt in model.currentStroke.dropFirst() { p.addLine(to: pt) }
                        context.stroke(p, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 7.5, lineCap: .round, lineJoin: .round))
                        context.stroke(p, with: .color(userAccent), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    }
                    if let box = model.currentBox, box.width > 2 && box.height > 2 {
                        let rr = Path(roundedRect: box, cornerRadius: 10)
                        context.fill(rr, with: .color(userAccent.opacity(0.14)))
                        context.stroke(rr, with: .color(.white.opacity(0.85)), lineWidth: 5.5)
                        context.stroke(rr, with: .color(userAccent), lineWidth: 3)
                    }
                    // 3. Bot highlights, circles, and arrows
                    for ann in model.botAnnotations {
                        let c = BotPalette.color(for: ann.color)
                        switch ann.kind {
                        case "highlight":
                            let rect = CGRect(x: ann.x, y: ann.y, width: ann.width, height: ann.height)
                            let rr = Path(roundedRect: rect, cornerRadius: 10)
                            context.fill(rr, with: .color(c.opacity(0.16)))
                            context.stroke(rr, with: .color(.white.opacity(0.9)), lineWidth: 5)
                            context.stroke(rr, with: .color(c), lineWidth: 3)
                        case "circle":
                            let rect = CGRect(x: ann.x, y: ann.y, width: ann.width, height: ann.height)
                            let oval = Path(ellipseIn: rect)
                            context.fill(oval, with: .color(c.opacity(0.10)))
                            context.stroke(oval, with: .color(.white.opacity(0.9)), lineWidth: 6)
                            context.stroke(oval, with: .color(c), lineWidth: 3.5)
                        case "arrow":
                            drawCurvedArrow(from: CGPoint(x: ann.fromX, y: ann.fromY), to: CGPoint(x: ann.toX, y: ann.toY), color: c, in: &context)
                        case "pin":
                            // Crisp glowing anchor dot directly on the exact target coordinate (x, y)
                            let outer = Path(ellipseIn: CGRect(x: ann.x - 10, y: ann.y - 10, width: 20, height: 20))
                            context.fill(outer, with: .color(c.opacity(0.28)))
                            context.stroke(outer, with: .color(.white.opacity(0.95)), lineWidth: 2.2)
                            let inner = Path(ellipseIn: CGRect(x: ann.x - 4, y: ann.y - 4, width: 8, height: 8))
                            context.fill(inner, with: .color(c))
                        default:
                            break
                        }
                    }
                }

                // 4. Crisp SwiftUI badges & Miro-style pins + floating labels
                GeometryReader { geo in
                    ForEach(model.botAnnotations) { ann in
                        let c = BotPalette.color(for: ann.color)
                        if ann.kind == "pin" {
                            let pinX = min(max(ann.x + 74, 96), max(96, geo.size.width - 96))
                            let pinY = max(24, ann.y - 18)
                            BotMiroPinView(number: ann.number, label: ann.label, color: c)
                                .position(x: pinX, y: pinY)
                        } else if (ann.kind == "highlight" || ann.kind == "circle") && !ann.label.isEmpty {
                            let tagX = min(max(ann.x + min(ann.width / 2, 120), 80), max(80, geo.size.width - 80))
                            BotFloatingTagView(label: ann.label, color: c)
                                .position(x: tagX, y: max(22, ann.y - 16))
                        } else if ann.kind == "arrow" && !ann.label.isEmpty {
                            let tagX = min(max(ann.fromX, 80), max(80, geo.size.width - 80))
                            BotFloatingTagView(label: ann.label, color: c)
                                .position(x: tagX, y: max(22, ann.fromY - 18))
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func drawUserMark(_ mark: UserScreenMark, color: Color, in ctx: inout GraphicsContext) {
        if mark.kind == "pen", mark.points.count >= 2 {
            var p = Path()
            p.move(to: mark.points[0])
            for pt in mark.points.dropFirst() { p.addLine(to: pt) }
            ctx.stroke(p, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 7.5, lineCap: .round, lineJoin: .round))
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        } else if mark.kind == "box", mark.rect.width > 3, mark.rect.height > 3 {
            let rr = Path(roundedRect: mark.rect, cornerRadius: 10)
            ctx.fill(rr, with: .color(color.opacity(0.14)))
            ctx.stroke(rr, with: .color(.white.opacity(0.9)), lineWidth: 5.5)
            ctx.stroke(rr, with: .color(color), lineWidth: 3)
        } else if mark.kind == "pin", let pt = mark.points.first {
            let ring = Path(ellipseIn: CGRect(x: pt.x - 14, y: pt.y - 14, width: 28, height: 28))
            ctx.fill(ring, with: .color(color.opacity(0.24)))
            ctx.stroke(ring, with: .color(.white), lineWidth: 4)
            ctx.stroke(ring, with: .color(color), lineWidth: 2.5)
            let dot = Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8))
            ctx.fill(dot, with: .color(color))
        }
    }

    private func drawCurvedArrow(from: CGPoint, to: CGPoint, color: Color, in ctx: inout GraphicsContext) {
        let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let dx = to.x - from.x
        let dy = to.y - from.y
        let len = max(hypot(dx, dy), 1)
        let curveAmt = min(len * 0.14, 34)
        let ctrl = CGPoint(x: mid.x - dy / len * curveAmt, y: mid.y + dx / len * curveAmt)

        var shaft = Path()
        shaft.move(to: from)
        shaft.addQuadCurve(to: to, control: ctrl)
        ctx.stroke(shaft, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 7.5, lineCap: .round))
        ctx.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: 4, lineCap: .round))

        // Arrowhead aligned with end tangent (to - ctrl)
        let angle = atan2(to.y - ctrl.y, to.x - ctrl.x)
        let headLen: CGFloat = 15
        let spread: CGFloat = .pi / 6.5
        let p1 = CGPoint(x: to.x - headLen * cos(angle - spread), y: to.y - headLen * sin(angle - spread))
        let p2 = CGPoint(x: to.x - headLen * cos(angle + spread), y: to.y - headLen * sin(angle + spread))
        var head = Path()
        head.move(to: to)
        head.addLine(to: p1)
        head.addLine(to: p2)
        head.closeSubpath()
        ctx.fill(head, with: .color(color))
        ctx.stroke(head, with: .color(.white), lineWidth: 1.5)
    }
}

struct BotMiroPinView: View {
    let number: Int?
    let label: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                    .shadow(color: color.opacity(0.45), radius: 5, y: 2)
                if let n = number {
                    Text("\(n)")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Image(systemName: "mappin")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                }
            }

            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(nsColor: NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.16, alpha: 0.92)))
                            .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                    )
                    .overlay(Capsule().strokeBorder(color.opacity(0.8), lineWidth: 1.3))
            }
            Spacer(minLength: 0)
        }
        .frame(width: 170, alignment: .leading)
    }
}

struct BotFloatingTagView: View {
    let label: String
    let color: Color

    var body: some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(color))
            .overlay(Capsule().stroke(.white.opacity(0.9), lineWidth: 1.2))
            .shadow(color: color.opacity(0.35), radius: 6, y: 2)
    }
}

// MARK: - Panel 4: Figma/Miro-Style Inline Comment Bubble

struct InlineCommentBubbleView: View {
    @ObservedObject var model: AnnotationOverlayModel
    let onSubmit: (String?) -> Void
    let onAddAnotherMark: () -> Void
    let onApprove: (String, Bool) -> Void
    let onStop: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                BotAvatarView(shape: model.botShape, colorId: model.botColor, size: 22, active: model.isRunningInline)
                Text(model.botName)
                    .font(.system(size: 12.5, weight: .bold))
                Text("Inline Mark")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(model.accentColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(model.accentColor.opacity(0.12)))
                Spacer()
                Button(action: onAddAnotherMark) {
                    Label("Mark", systemImage: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .disabled(model.isRunningInline)
                .help("Add another circle, box, or pin to this question")

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .help("Close & clear mark (Esc)")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.4)

            // Inline Q&A Thread
            if let bubble = model.commentBubble {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if bubble.isCapturing {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Capturing marked region…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 8)
                            } else if let err = bubble.errorMessage {
                                Text(err)
                                    .font(.caption)
                                    .foregroundStyle(.red)
                                    .padding(8)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.08)))
                            }

                            if bubble.turns.isEmpty && !bubble.isCapturing {
                                Text("Ask anything about what you marked on screen:")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 6) {
                                    quickChip("Explain this")
                                    quickChip("What's wrong?")
                                    quickChip("Pin next step")
                                }
                            }

                            ForEach(bubble.turns) { turn in
                                inlineTurnView(turn)
                            }
                            Color.clear.frame(height: 1).id("inline-bottom")
                        }
                        .padding(12)
                    }
                    .onChange(of: bubble.turns.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("inline-bottom", anchor: .bottom) }
                    }
                    .onChange(of: bubble.turns.last?.text ?? "") { _, _ in
                        proxy.scrollTo("inline-bottom", anchor: .bottom)
                    }
                }
            }

            Divider().opacity(0.4)

            // Composer footer
            HStack(spacing: 8) {
                TextField(
                    "Ask \(model.botName) about this mark…",
                    text: Binding(
                        get: { model.commentBubble?.draftQuestion ?? "" },
                        set: { model.commentBubble?.draftQuestion = $0 }
                    )
                )
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .onSubmit { onSubmit(nil) }
                .disabled(model.isRunningInline || (model.commentBubble?.isCapturing ?? true))

                if model.isRunningInline {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.red))
                    }
                    .buttonStyle(.plain)
                } else {
                    let canSend = !(model.commentBubble?.draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                        && (model.commentBubble?.capture != nil)
                    Button { onSubmit(nil) } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(canSend ? model.accentColor : model.accentColor.opacity(0.3)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(model.accentColor.opacity(0.45), lineWidth: 1.4)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func quickChip(_ text: String) -> some View {
        Button {
            onSubmit(text)
        } label: {
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(model.accentColor.opacity(0.10)))
                .foregroundStyle(model.accentColor)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func inlineTurnView(_ turn: InlineCommentTurn) -> some View {
        if turn.role == "user" {
            HStack {
                Spacer(minLength: 28)
                Text(turn.text)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(model.accentColor))
                    .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !turn.tools.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: turn.tools.contains(where: { $0.status == "running" }) ? "sparkles" : "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(model.accentColor)
                        Text("\(turn.tools.count) action\(turn.tools.count == 1 ? "" : "s")")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(turn.approvals) { apr in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(apr.summary)
                            .font(.system(size: 11.5, weight: .semibold))
                        if apr.state == "pending" {
                            HStack(spacing: 6) {
                                Button("Approve") { onApprove(apr.id, true) }
                                    .buttonStyle(.borderedProminent)
                                    .tint(model.accentColor)
                                    .controlSize(.mini)
                                Button("Reject") { onApprove(apr.id, false) }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        } else {
                            Text(apr.state == "approved" ? "Approved" : "Rejected")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(apr.state == "approved" ? .green : .secondary)
                        }
                    }
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
                }

                if turn.streaming && turn.text.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Inspecting your mark…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if !turn.text.isEmpty {
                    RichMarkdownView(text: turn.text, accent: model.accentColor, compact: true)
                        .padding(.horizontal, 2)
                        .padding(.vertical, 2)
                }
            }
        }
    }
}
