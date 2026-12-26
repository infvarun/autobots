import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Vision

struct ActionResult {
    let ok: Bool
    let data: [String: Any]?
    let error: String?
}

struct AnnotatedCapturePayload {
    let fullImageBase64: String
    let cropImageBase64: String
    let fullImageData: Data
    let mime: String
    let screen: String
    let activeApp: String
    let markKind: String
    let markRect: CGRect
}

enum DesktopActions {
    /// Optional hook invoked right before a UI click so the Miro-style pointer glides onto the exact button.
    static var onPointerTarget: ((String, Int, Int) -> Void)?
    /// Optional hooks invoked when an Autobot draws/clears click-through screen pins, highlights, circles, or arrows.
    static var onAnnotateScreen: (([[String: Any]], Bool, Double?) -> Int)?
    static var onClearAnnotations: (() -> Void)?

    static let allCapabilities: [String] = [
        "screenshot",
        "workspace_info",
        "inspect_ui",
        "click_element",
        "annotate_screen",
        "clear_annotations",
        "wait",
        "open_app",
        "open_url",
        "click",
        "double_click",
        "move",
        "scroll",
        "drag",
        "draw_path",
        "type_text",
        "hotkey",
        "clipboard_read",
        "clipboard_write",
        "list_files",
        "read_file",
        "write_file",
        "notify",
        "run_command",
    ]

    static func screenSizeString() -> String {
        let frame = mainScreenFrameSync()
        return "\(Int(frame.width))x\(Int(frame.height))"
    }

    static func accessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    static func screenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestAccessibilityPermission() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    static func requestScreenRecordingPermission() {
        _ = CGRequestScreenCaptureAccess()
    }

    static func openPrivacySettings(_ pane: String) {
        if pane == "Privacy_Accessibility" {
            requestAccessibilityPermission()
        } else if pane == "Privacy_ScreenCapture" {
            requestScreenRecordingPermission()
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    static func hostHelloPayload() -> [String: Any] {
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let verStr = "\(osVer.majorVersion).\(osVer.minorVersion)"
        return [
            "type": "hello",
            "hostname": Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            "os": "macOS",
            "osVersion": verStr,
            "screen": screenSizeString(),
            "accessibility": accessibilityGranted(),
            "capabilities": allCapabilities,
        ]
    }

    static func execute(action: String, params: [String: Any]) -> ActionResult {
        do {
            switch action {
            case "workspace_info":
                return ActionResult(ok: true, data: workspaceInfo(), error: nil)
            case "screenshot":
                return ActionResult(ok: true, data: try captureScreenshot(params), error: nil)
            case "inspect_ui":
                return ActionResult(ok: true, data: try inspectUI(params), error: nil)
            case "click_element":
                return ActionResult(ok: true, data: try clickElement(params), error: nil)
            case "annotate_screen":
                return ActionResult(ok: true, data: try annotateScreen(params), error: nil)
            case "clear_annotations":
                return ActionResult(ok: true, data: clearAnnotations(), error: nil)
            case "wait":
                return ActionResult(ok: true, data: waitSeconds(params), error: nil)
            case "open_app":
                return ActionResult(ok: true, data: try openApp(params), error: nil)
            case "open_url":
                return ActionResult(ok: true, data: try openURL(params), error: nil)
            case "click":
                return ActionResult(ok: true, data: try clickPoint(params), error: nil)
            case "double_click":
                return ActionResult(ok: true, data: try doubleClickPoint(params), error: nil)
            case "move":
                return ActionResult(ok: true, data: try movePointer(params), error: nil)
            case "scroll":
                return ActionResult(ok: true, data: try scrollAt(params), error: nil)
            case "drag":
                return ActionResult(ok: true, data: try dragMouse(params), error: nil)
            case "draw_path":
                return ActionResult(ok: true, data: try drawPath(params), error: nil)
            case "type_text":
                return ActionResult(ok: true, data: try typeText(params), error: nil)
            case "hotkey":
                return ActionResult(ok: true, data: try pressHotkey(params), error: nil)
            case "clipboard_read":
                return ActionResult(ok: true, data: readClipboard(), error: nil)
            case "clipboard_write":
                return ActionResult(ok: true, data: try writeClipboard(params), error: nil)
            case "list_files":
                return ActionResult(ok: true, data: try listFiles(params), error: nil)
            case "read_file":
                return ActionResult(ok: true, data: try readFile(params), error: nil)
            case "write_file":
                return ActionResult(ok: true, data: try writeFile(params), error: nil)
            case "notify":
                return ActionResult(ok: true, data: try sendNotification(params), error: nil)
            case "run_command":
                return ActionResult(ok: true, data: try runShellCommand(params), error: nil)
            default:
                return ActionResult(ok: false, data: nil, error: "Unknown desktop action '\(action)'.")
            }
        } catch {
            return ActionResult(ok: false, data: nil, error: error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private struct SimpleError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct UIElementHit {
        let label: String
        let role: String
        let x: Int
        let y: Int
        let rect: CGRect
        let source: String // "accessibility" | "vision_ocr"
        let axElement: AXUIElement?
    }

    private static func normalizeLabel(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let lowered = trimmed.lowercased()
        let alnum = lowered
            .replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Preserve pure operator/math symbols (+, -, ×, ÷, =, ., %) instead of erasing them to ""
        return alnum.isEmpty ? lowered : alnum
    }

    private static let symbolAliases: [String: Set<String>] = [
        "+": ["+", "add", "plus"],
        "add": ["+", "add", "plus"],
        "plus": ["+", "add", "plus"],
        "-": ["-", "−", "–", "subtract", "minus"],
        "−": ["-", "−", "–", "subtract", "minus"],
        "subtract": ["-", "−", "–", "subtract", "minus"],
        "minus": ["-", "−", "–", "subtract", "minus"],
        "×": ["×", "*", "x", "multiply", "times"],
        "*": ["×", "*", "x", "multiply", "times"],
        "x": ["×", "*", "x", "multiply", "times"],
        "multiply": ["×", "*", "x", "multiply", "times"],
        "÷": ["÷", "/", "divide"],
        "/": ["÷", "/", "divide"],
        "divide": ["÷", "/", "divide"],
        "=": ["=", "equals", "equal"],
        "equals": ["=", "equals", "equal"],
        "ac": ["ac", "c", "all clear", "clear"],
        "c": ["ac", "c", "all clear", "clear"],
        "clear": ["ac", "c", "all clear", "clear"],
        "all clear": ["ac", "c", "all clear", "clear"],
    ]

    private static func runProcess(_ executable: String, args: [String], timeout: TimeInterval = 15) throws -> (Int32, String, String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        let sem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in sem.signal() }
        try proc.run()

        if sem.wait(timeout: .now() + timeout) == .timedOut {
            proc.terminate()
            throw SimpleError(message: "Command timed out after \(Int(timeout))s.")
        }
        let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (proc.terminationStatus, out.trimmingCharacters(in: .whitespacesAndNewlines), err.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func escapeAppleScript(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func resolveSafePath(_ raw: String) throws -> URL {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("~/") { cleaned = String(cleaned.dropFirst(2)) }
        while cleaned.hasPrefix("/") { cleaned = String(cleaned.dropFirst()) }
        let parts = cleaned.split(separator: "/").map(String.init)
        guard let first = parts.first else {
            throw SimpleError(message: "Path cannot be empty. Start with Desktop, Downloads, or Documents.")
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let allowed: [String: URL] = [
            "desktop": home.appendingPathComponent("Desktop").standardizedFileURL,
            "downloads": home.appendingPathComponent("Downloads").standardizedFileURL,
            "documents": home.appendingPathComponent("Documents").standardizedFileURL,
        ]
        guard let root = allowed[first.lowercased()] else {
            throw SimpleError(message: "Path must start with Desktop, Downloads, or Documents.")
        }
        var target = root
        for part in parts.dropFirst() {
            target.appendPathComponent(part)
        }
        target = target.standardizedFileURL
        guard target.path == root.path || target.path.hasPrefix(root.path + "/") else {
            throw SimpleError(message: "Path escapes allowed folder.")
        }
        return target
    }

    private static func findRunningApp(named query: String?) -> NSRunningApplication? {
        if let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            let normQ = normalizeLabel(q)
            let apps = NSWorkspace.shared.runningApplications
            if let exact = apps.first(where: { normalizeLabel($0.localizedName ?? "") == normQ }) {
                return exact
            }
            if let partial = apps.first(where: { normalizeLabel($0.localizedName ?? "").contains(normQ) }) {
                return partial
            }
        }
        return NSWorkspace.shared.frontmostApplication
    }

    private static func activateAppIfRequested(_ appName: String?) {
        guard let name = appName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
        if let app = findRunningApp(named: name) {
            app.unhide()
            app.activate(options: [.activateAllWindows])
            let targetName = app.localizedName ?? name
            _ = try? runProcess("/usr/bin/osascript", args: ["-e", "tell application \"\(escapeAppleScript(targetName))\" to activate"], timeout: 5)
            Thread.sleep(forTimeInterval: 0.45)
            return
        }
        _ = try? runProcess("/usr/bin/open", args: ["-a", name], timeout: 8)
        Thread.sleep(forTimeInterval: 0.9)
    }

    // MARK: - Accessibility Tree + Apple Vision OCR

    private static func axString(_ el: AXUIElement, _ attr: String) -> String? {
        var val: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &val) == .success, let v = val else { return nil }
        if let s = v as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        return nil
    }

    private static func axFrame(_ el: AXUIElement) -> CGRect? {
        var posVal: CFTypeRef?
        var sizeVal: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &posVal) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sizeVal) == .success,
              let pv = posVal, let sv = sizeVal else { return nil }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(pv as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sv as! AXValue, .cgSize, &sz),
              sz.width > 4, sz.height > 4 else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    private static func collectAccessibilityHits(for app: NSRunningApplication, maxHits: Int = 90) -> [UIElementHit] {
        guard accessibilityGranted() else { return [] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var hits: [UIElementHit] = []
        var visited = 0

        func walk(_ el: AXUIElement, depth: Int) {
            guard depth <= 9, hits.count < maxHits, visited < 700 else { return }
            visited += 1

            let role = axString(el, kAXRoleAttribute) ?? ""
            let label = axString(el, kAXTitleAttribute)
                ?? axString(el, kAXDescriptionAttribute)
                ?? axString(el, kAXValueAttribute)
                ?? axString(el, kAXHelpAttribute)

            if let label, !label.isEmpty, label.count <= 140, let frame = axFrame(el) {
                let cx = Int(frame.midX)
                let cy = Int(frame.midY)
                if cx >= 0 && cy >= 0 {
                    hits.append(UIElementHit(
                        label: label,
                        role: role.replacingOccurrences(of: "AX", with: ""),
                        x: cx,
                        y: cy,
                        rect: frame,
                        source: "accessibility",
                        axElement: el
                    ))
                }
            }

            var childrenVal: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenVal) == .success,
               let children = childrenVal as? [AXUIElement] {
                for child in children.prefix(40) {
                    walk(child, depth: depth + 1)
                    if hits.count >= maxHits { break }
                }
            }
        }

        // Start from focused window if present, else app root
        var winVal: CFTypeRef?
        if AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &winVal) == .success,
           let win = winVal {
            walk(win as! AXUIElement, depth: 0)
        }
        if hits.isEmpty {
            var winsVal: CFTypeRef?
            if AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &winsVal) == .success,
               let wins = winsVal as? [AXUIElement], let first = wins.first {
                walk(first, depth: 0)
            }
        }
        return hits
    }

    /// Captures the live display and runs Apple Neural Engine Vision OCR (`VNRecognizeTextRequest`)
    /// returning every visible text snippet with its exact screen (x, y) center coordinate.
    private static func collectVisionOCRHits(appName: String?) -> ([UIElementHit], String?) {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("autobot-ocr-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let imgPath = tmpDir.appendingPathComponent("screen.png")
        guard let (rc, _, _) = try? runProcess("/usr/sbin/screencapture", args: ["-x", "-t", "png", imgPath.path], timeout: 8),
              rc == 0,
              let data = try? Data(contentsOf: imgPath),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return ([], "Screen capture unavailable (check Screen Recording permission).")
        }

        let screenFrame = mainScreenFrameSync()
        // If we know the target app's main window rect, prioritize hits inside it
        let appWindowRect = windowBoundsCG(forAppName: appName)

        var ocrHits: [UIElementHit] = []
        let request = VNRecognizeTextRequest { req, _ in
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            for obs in observations {
                guard let top = obs.topCandidates(1).first else { continue }
                let text = top.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                // Vision boundingBox uses bottom-left origin in [0,1]; convert to CG top-left screen points
                let rx = obs.boundingBox.minX * screenFrame.width
                let ry = (1.0 - obs.boundingBox.maxY) * screenFrame.height
                let rw = max(obs.boundingBox.width * screenFrame.width, 16)
                let rh = max(obs.boundingBox.height * screenFrame.height, 16)
                let cgRect = CGRect(x: rx, y: ry, width: rw, height: rh)
                let cx = Int(cgRect.midX)
                let cy = Int(cgRect.midY)
                if let winRect = appWindowRect {
                    let pt = CGPoint(x: CGFloat(cx), y: CGFloat(cy))
                    if !winRect.insetBy(dx: -20, dy: -20).contains(pt) {
                        continue
                    }
                }
                ocrHits.append(UIElementHit(
                    label: text,
                    role: "Text",
                    x: cx,
                    y: cy,
                    rect: cgRect,
                    source: "vision_ocr",
                    axElement: nil
                ))
            }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return (ocrHits, nil)
    }

    /// Returns the frontmost window bounds (in CG top-left screen coordinates) for a given app name.
    private static func windowBoundsCG(forAppName query: String?) -> CGRect? {
        guard let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else { return nil }
        let normQ = normalizeLabel(q)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        for win in list {
            let layer = (win[kCGWindowLayer as String] as? Int) ?? -1
            guard layer == 0 else { continue }
            guard let owner = win[kCGWindowOwnerName as String] as? String else { continue }
            let normOwner = normalizeLabel(owner)
            guard normOwner == normQ || normOwner.contains(normQ) || normQ.contains(normOwner) else { continue }
            guard let b = win[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = b["X"], let y = b["Y"], let w = b["Width"], let h = b["Height"],
                  w > 120, h > 100 else { continue }
            return CGRect(x: x, y: y, width: w, height: h)
        }
        return nil
    }

    private static var syntheticEventNumber: Int64 = 1000
    private static let eventNumberLock = NSLock()

    private static func nextEventNumber() -> Int64 {
        eventNumberLock.lock()
        defer { eventNumberLock.unlock() }
        syntheticEventNumber += 1
        return syntheticEventNumber
    }

    private static func makeHIDSource() -> CGEventSource? {
        let src = CGEventSource(stateID: .hidSystemState)
        // Crucial on macOS: prevent default 0.25s event suppression between synthetic mouse events
        src?.localEventsSuppressionInterval = 0.0
        return src
    }

    private static func stampMouseEvent(
        _ ev: CGEvent?,
        buttonNumber: Int64 = 0,
        clickState: Int64? = nil,
        pressure: Double? = nil,
        eventNumber: Int64? = nil
    ) {
        guard let ev else { return }
        ev.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
        ev.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumber)
        if let cs = clickState {
            ev.setIntegerValueField(.mouseEventClickState, value: cs)
        }
        if let p = pressure {
            ev.setDoubleValueField(.mouseEventPressure, value: p)
        }
        if let en = eventNumber {
            ev.setIntegerValueField(.mouseEventNumber, value: en)
        }
    }

    private static func performMouseClick(x: Int, y: Int, button: String = "left") throws {
        guard accessibilityGranted() else {
            throw SimpleError(message: "Accessibility permission not granted for Optimus Autobots.")
        }
        let src = makeHIDSource()
        let pt = CGPoint(x: x, y: y)
        let evNum = nextEventNumber()
        let btnLower = button.lowercased()
        let cgButton: CGMouseButton
        let downType: CGEventType
        let upType: CGEventType
        let btnNum: Int64
        switch btnLower {
        case "right":
            cgButton = .right
            downType = .rightMouseDown
            upType = .rightMouseUp
            btnNum = 1
        case "wheel", "middle":
            cgButton = .center
            downType = .otherMouseDown
            upType = .otherMouseUp
            btnNum = 2
        default:
            cgButton = .left
            downType = .leftMouseDown
            upType = .leftMouseUp
            btnNum = 0
        }

        CGAssociateMouseAndMouseCursorPosition(1)
        let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: cgButton)
        stampMouseEvent(move, buttonNumber: btnNum)
        move?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.04)

        let down = CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: pt, mouseButton: cgButton)
        stampMouseEvent(down, buttonNumber: btnNum, clickState: 1, pressure: 1.0, eventNumber: evNum)
        down?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.05)

        let up = CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: pt, mouseButton: cgButton)
        stampMouseEvent(up, buttonNumber: btnNum, clickState: 1, pressure: 0.0, eventNumber: evNum)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: - Actions

    private static func inspectUI(_ params: [String: Any]) throws -> [String: Any] {
        let appName = params["app_name"] as? String
        activateAppIfRequested(appName)

        let targetApp = findRunningApp(named: appName)
        let resolvedName = targetApp?.localizedName ?? appName ?? "Unknown"

        var axHits: [UIElementHit] = []
        if let app = targetApp {
            axHits = collectAccessibilityHits(for: app)
        }
        let (ocrHits, ocrNote) = collectVisionOCRHits(appName: resolvedName)

        // Merge deduplicated items (AX elements first, then Vision OCR text)
        var seen = Set<String>()
        var elements: [[String: Any]] = []
        for h in axHits + ocrHits {
            let key = "\(normalizeLabel(h.label))_\(h.x / 24)_\(h.y / 24)"
            if seen.contains(key) { continue }
            seen.insert(key)
            elements.append([
                "label": h.label,
                "role": h.role,
                "x": h.x,
                "y": h.y,
                "source": h.source,
            ])
            if elements.count >= 80 { break }
        }

        var res: [String: Any] = [
            "app": resolvedName,
            "screen": screenSizeString(),
            "accessibility": accessibilityGranted(),
            "elementCount": elements.count,
            "elements": elements,
            "visibleText": elements.prefix(50).compactMap { $0["label"] as? String },
        ]
        if let ocrNote { res["ocrNote"] = ocrNote }
        return res
    }

    private static func clickElement(_ params: [String: Any]) throws -> [String: Any] {
        guard let label = (params["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty else {
            throw SimpleError(message: "label is required (e.g. 'Quick Connect')")
        }
        let appName = params["app_name"] as? String
        activateAppIfRequested(appName)

        let targetApp = findRunningApp(named: appName)
        let resolvedName = targetApp?.localizedName ?? appName ?? "Unknown"
        let needleRaw = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let needle = normalizeLabel(label)
        let needleAliases = symbolAliases[needleRaw] ?? symbolAliases[needle] ?? [needle]
        let needleWords = needle.split(separator: " ").map(String.init)
        let isShortNumeric = needle.count <= 2 && needle.allSatisfy { $0.isNumber }

        var candidates: [UIElementHit] = []
        if let app = targetApp {
            candidates.append(contentsOf: collectAccessibilityHits(for: app, maxHits: 120))
        }
        let (ocrHits, _) = collectVisionOCRHits(appName: resolvedName)
        candidates.append(contentsOf: ocrHits)

        func score(_ h: UIElementHit) -> Int {
            let hayRaw = h.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let hay = normalizeLabel(h.label)
            if hay.isEmpty || needle.isEmpty { return 0 }
            var s = 0
            if hayRaw == needleRaw || hay == needle {
                s += 120
            } else if needleAliases.contains(hayRaw) || needleAliases.contains(hay) {
                s += 110
            } else if isShortNumeric {
                // Prevent clicking "42" or "14" when asked to click digit "4"
                return 0
            } else if hay.contains(needle) && needle.count >= 2 {
                s += 75
            } else if !needleWords.isEmpty && needleWords.count >= 2 && needleWords.allSatisfy({ hay.contains($0) }) {
                s += 60
            } else {
                return 0
            }

            let roleLower = h.role.lowercased()
            if roleLower.contains("button") || roleLower.contains("link") || roleLower.contains("checkbox") || roleLower.contains("menuitem") {
                s += 30
            }
            if h.source == "accessibility" { s += 10 }
            return s
        }

        let best = candidates
            .map { ($0, score($0)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .first?.0

        guard let hit = best else {
            let sample = Array(Set(candidates.prefix(25).map { $0.label })).prefix(18)
            throw SimpleError(
                message: "Could not find UI element matching '\(label)' in \(resolvedName). Visible labels: \(sample.joined(separator: ", "))"
            )
        }

        // Glide Miro-style pointer smoothly onto the exact button before clicking
        onPointerTarget?("Clicking \(hit.label)…", hit.x, hit.y)
        Thread.sleep(forTimeInterval: 0.48)

        // Re-focus app, then perform AXPress if available + real CGEvent click at exact (x, y)
        targetApp?.activate()
        Thread.sleep(forTimeInterval: 0.15)

        var axPressed = false
        if let axEl = hit.axElement {
            axPressed = AXUIElementPerformAction(axEl, kAXPressAction as CFString) == .success
        }
        if !axPressed || hit.source == "vision_ocr" {
            try performMouseClick(x: hit.x, y: hit.y)
        }

        return [
            "clicked": true,
            "app": resolvedName,
            "matchedLabel": hit.label,
            "role": hit.role,
            "method": axPressed ? "accessibility_press" : hit.source,
            "x": hit.x,
            "y": hit.y,
        ]
    }

    private static func waitSeconds(_ params: [String: Any]) -> [String: Any] {
        let raw = (params["seconds"] as? Double) ?? (params["seconds"] as? Int).map(Double.init) ?? 2.0
        let clamped = min(max(raw, 0.5), 15.0)
        Thread.sleep(forTimeInterval: clamped)
        return ["waitedSeconds": clamped]
    }

    private static func workspaceInfo() -> [String: Any] {
        var frontApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
        var openApps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { $0.localizedName }
        var frontWindow: String? = nil

        let script = """
        tell application "System Events"
            set fa to name of first application process whose frontmost is true
            set winTitle to ""
            try
                set winTitle to name of front window of application process fa
            end try
            return fa & "|||" & winTitle
        end tell
        """
        if let (rc, out, _) = try? runProcess("/usr/bin/osascript", args: ["-e", script], timeout: 4),
           rc == 0, out.contains("|||") {
            let parts = out.components(separatedBy: "|||")
            if !parts[0].isEmpty { frontApp = parts[0] }
            if parts.count > 1 && !parts[1].isEmpty { frontWindow = parts[1] }
        }

        var battery: String? = nil
        if let (rc, out, _) = try? runProcess("/usr/bin/pmset", args: ["-g", "batt"], timeout: 4), rc == 0 {
            battery = out.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) }
        }

        if openApps.isEmpty { openApps = [frontApp] }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var result: [String: Any] = [
            "hostname": Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
            "activeApp": frontApp,
            "openApps": Array(openApps.prefix(25)),
            "screen": screenSizeString(),
            "localTime": df.string(from: Date()),
        ]
        if let fw = frontWindow { result["activeWindow"] = fw }
        if let b = battery { result["battery"] = b }
        return result
    }

    private static func captureScreenshot(_ params: [String: Any] = [:]) throws -> [String: Any] {
        guard screenRecordingGranted() else {
            throw SimpleError(
                message: "Screen Recording permission is OFF for Optimus Autobots (macOS hides all app windows without it). Enable Optimus Autobots in System Settings -> Privacy & Security -> Screen & System Audio Recording."
            )
        }
        let exactLogical = (params["exact_logical"] as? Bool) ?? false
        let skipOCR = (params["skip_ocr"] as? Bool) ?? exactLogical
        let info = workspaceInfo()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("autobot-shot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let rawPng = tmpDir.appendingPathComponent("raw.png")
        let outJpg = tmpDir.appendingPathComponent("screen.jpg")

        let (rc, _, err) = try runProcess("/usr/sbin/screencapture", args: ["-x", "-t", "png", rawPng.path], timeout: 10)
        guard rc == 0, FileManager.default.fileExists(atPath: rawPng.path) else {
            throw SimpleError(message: "Screen capture failed (\(err.isEmpty ? "permission denied" : err)). Enable Screen Recording for Optimus Autobots in System Settings -> Privacy & Security.")
        }

        if exactLogical {
            // 1:1 logical display pixels (e.g. 1512x982) so native Computer Use models map pixel (x,y) == screen (x,y)
            let frame = mainScreenFrameSync()
            let lw = max(Int(frame.width), 320)
            let lh = max(Int(frame.height), 240)
            _ = try? runProcess(
                "/usr/bin/sips",
                args: ["-z", "\(lh)", "\(lw)", "-s", "format", "jpeg", "-s", "formatOptions", "86", rawPng.path, "--out", outJpg.path],
                timeout: 10
            )
        } else {
            _ = try? runProcess(
                "/usr/bin/sips",
                args: ["-Z", "1100", "-s", "format", "jpeg", "-s", "formatOptions", "72", rawPng.path, "--out", outJpg.path],
                timeout: 10
            )
        }

        let useJpg = FileManager.default.fileExists(atPath: outJpg.path)
        let target = useJpg ? outJpg : rawPng
        let mime = useJpg ? "image/jpeg" : "image/png"
        let bytes = try Data(contentsOf: target)

        var width: Int? = nil
        var height: Int? = nil
        if let src = CGImageSourceCreateWithData(bytes as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            width = props[kCGImagePropertyPixelWidth] as? Int
            height = props[kCGImagePropertyPixelHeight] as? Int
        } else if let img = NSImage(data: bytes) {
            width = Int(img.size.width)
            height = Int(img.size.height)
        }

        let visibleText: [String]
        if skipOCR {
            visibleText = []
        } else {
            let (ocrHits, _) = collectVisionOCRHits(appName: info["activeApp"] as? String)
            visibleText = Array(ocrHits.prefix(35).map { $0.label })
        }

        var res: [String: Any] = [
            "captured": true,
            "mime": mime,
            "imageBase64": bytes.base64EncodedString(),
            "activeApp": info["activeApp"] ?? "Unknown",
            "openApps": info["openApps"] ?? [],
            "screen": info["screen"] ?? "unknown",
            "visibleText": visibleText,
        ]
        if let w = width { res["width"] = w }
        if let h = height { res["height"] = h }
        if let aw = info["activeWindow"] { res["activeWindow"] = aw }
        return res
    }

    private static func openApp(_ params: [String: Any]) throws -> [String: Any] {
        guard let name = (params["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            throw SimpleError(message: "app_name is required")
        }
        let normTarget = normalizeLabel(name)
        var alreadyRunning = false
        var resolvedName = name

        if let running = findRunningApp(named: name) {
            alreadyRunning = true
            resolvedName = running.localizedName ?? name
            running.unhide()
            running.activate(options: [.activateAllWindows])
            // AppleEvent activate reliably switches macOS Spaces & raises windows from a hidden background process while preserving Fullscreen
            _ = try? runProcess(
                "/usr/bin/osascript",
                args: ["-e", "tell application \"\(escapeAppleScript(resolvedName))\" to activate"],
                timeout: 6
            )
            Thread.sleep(forTimeInterval: 0.55)
        } else {
            let (rc, _, err) = try runProcess("/usr/bin/open", args: ["-a", name], timeout: 10)
            guard rc == 0 else {
                throw SimpleError(message: "Could not open app '\(name)': \(err)")
            }
            Thread.sleep(forTimeInterval: 1.0)
            _ = try? runProcess(
                "/usr/bin/osascript",
                args: ["-e", "tell application \"\(escapeAppleScript(name))\" to activate"],
                timeout: 6
            )
            Thread.sleep(forTimeInterval: 0.35)
        }

        // Verify the requested app actually became frontmost; if not (e.g. had no visible window), fall back to `open -a`
        var frontName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
        var focused = normalizeLabel(frontName).contains(normTarget) || normTarget.contains(normalizeLabel(frontName))
        if !focused {
            _ = try? runProcess("/usr/bin/open", args: ["-a", resolvedName], timeout: 10)
            Thread.sleep(forTimeInterval: 0.75)
            _ = try? runProcess(
                "/usr/bin/osascript",
                args: ["-e", "tell application \"\(escapeAppleScript(resolvedName))\" to activate"],
                timeout: 6
            )
            Thread.sleep(forTimeInterval: 0.35)
            frontName = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Unknown"
            focused = normalizeLabel(frontName).contains(normTarget) || normTarget.contains(normalizeLabel(frontName))
        }

        var maximized = false
        if (params["maximize"] as? Bool) == true, focused, accessibilityGranted(),
           let app = findRunningApp(named: resolvedName),
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            // Read NSScreen geometry safely on the main thread (never touch AppKit UI from a worker thread)
            var screenRect: (CGFloat, CGFloat, CGFloat, CGFloat)? = nil
            DispatchQueue.main.sync {
                if let screen = NSScreen.main {
                    let vis = screen.visibleFrame
                    let cgOriginY = screen.frame.maxY - vis.maxY
                    screenRect = (vis.minX, cgOriginY, vis.width, vis.height)
                }
            }
            if let (sx, sy, sw, sh) = screenRect {
                let axApp = AXUIElementCreateApplication(app.processIdentifier)
                var winRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
                   let win = winRef {
                    let axWin = win as! AXUIElement
                    var pos = CGPoint(x: sx, y: sy)
                    var size = CGSize(width: sw, height: sh)
                    if let posVal = AXValueCreate(.cgPoint, &pos), let sizeVal = AXValueCreate(.cgSize, &size) {
                        let r1 = AXUIElementSetAttributeValue(axWin, kAXPositionAttribute as CFString, posVal)
                        let r2 = AXUIElementSetAttributeValue(axWin, kAXSizeAttribute as CFString, sizeVal)
                        maximized = (r1 == .success || r2 == .success)
                        Thread.sleep(forTimeInterval: 0.25)
                    }
                }
            }
        }

        return [
            "opened": true,
            "app": resolvedName,
            "alreadyRunning": alreadyRunning,
            "activeApp": frontName,
            "focused": focused,
            "maximized": maximized,
        ]
    }

    private static func openURL(_ params: [String: Any]) throws -> [String: Any] {
        guard let raw = (params["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            throw SimpleError(message: "Only valid http:// or https:// URLs are allowed.")
        }
        let ok = NSWorkspace.shared.open(url)
        guard ok else { throw SimpleError(message: "Failed to open URL \(raw)") }
        return ["opened": true, "url": raw]
    }

    private static func clickPoint(_ params: [String: Any]) throws -> [String: Any] {
        guard let x = params["x"] as? Int ?? (params["x"] as? Double).map(Int.init),
              let y = params["y"] as? Int ?? (params["y"] as? Double).map(Int.init) else {
            throw SimpleError(message: "Numeric x and y coordinates are required.")
        }
        let button = (params["button"] as? String) ?? "left"
        onPointerTarget?("Clicking (\(x), \(y))…", x, y)
        Thread.sleep(forTimeInterval: 0.16)
        try performMouseClick(x: x, y: y, button: button)
        return ["clicked": true, "x": x, "y": y, "button": button]
    }

    private static func movePointer(_ params: [String: Any]) throws -> [String: Any] {
        guard let x = params["x"] as? Int ?? (params["x"] as? Double).map(Int.init),
              let y = params["y"] as? Int ?? (params["y"] as? Double).map(Int.init) else {
            throw SimpleError(message: "Numeric x and y coordinates are required.")
        }
        guard accessibilityGranted() else {
            throw SimpleError(message: "Accessibility permission not granted for Optimus Autobots.")
        }
        onPointerTarget?("Moving to (\(x), \(y))…", x, y)
        let src = makeHIDSource()
        let pt = CGPoint(x: x, y: y)
        CGAssociateMouseAndMouseCursorPosition(1)
        let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)
        stampMouseEvent(move, buttonNumber: 0)
        move?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.04)
        return ["moved": true, "x": x, "y": y]
    }

    private static func scrollAt(_ params: [String: Any]) throws -> [String: Any] {
        guard accessibilityGranted() else {
            throw SimpleError(message: "Accessibility permission not granted for Optimus Autobots.")
        }
        let x = params["x"] as? Int ?? (params["x"] as? Double).map(Int.init)
        let y = params["y"] as? Int ?? (params["y"] as? Double).map(Int.init)
        let sx = params["scroll_x"] as? Int ?? (params["scroll_x"] as? Double).map(Int.init) ?? 0
        let sy = params["scroll_y"] as? Int ?? (params["scroll_y"] as? Double).map(Int.init) ?? 0
        let src = makeHIDSource()
        if let x, let y {
            onPointerTarget?("Scrolling…", x, y)
            let pt = CGPoint(x: x, y: y)
            let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)
            stampMouseEvent(move, buttonNumber: 0)
            move?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.04)
        }
        // In OpenAI CUA, positive scroll_y scrolls down; in Quartz pixel scroll events, negative wheel1 scrolls down
        let steps = 4
        let stepY = Int32(-sy / steps)
        let stepX = Int32(-sx / steps)
        for _ in 0..<steps {
            if let ev = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: stepY, wheel2: stepX, wheel3: 0) {
                ev.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
                ev.post(tap: .cghidEventTap)
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
        return ["scrolled": true, "scroll_x": sx, "scroll_y": sy]
    }

    private static func doubleClickPoint(_ params: [String: Any]) throws -> [String: Any] {
        guard let x = params["x"] as? Int ?? (params["x"] as? Double).map(Int.init),
              let y = params["y"] as? Int ?? (params["y"] as? Double).map(Int.init) else {
            throw SimpleError(message: "Numeric x and y coordinates are required.")
        }
        guard accessibilityGranted() else {
            throw SimpleError(message: "Accessibility permission not granted for Optimus Autobots.")
        }
        onPointerTarget?("Double-clicking (\(x), \(y))…", x, y)
        Thread.sleep(forTimeInterval: 0.14)
        let src = makeHIDSource()
        let pt = CGPoint(x: x, y: y)
        let evNum = nextEventNumber()
        CGAssociateMouseAndMouseCursorPosition(1)
        let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pt, mouseButton: .left)
        stampMouseEvent(move, buttonNumber: 0)
        move?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.04)
        for clickState in [Int64(1), Int64(2)] {
            let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)
            let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)
            stampMouseEvent(down, buttonNumber: 0, clickState: clickState, pressure: 1.0, eventNumber: evNum)
            stampMouseEvent(up, buttonNumber: 0, clickState: clickState, pressure: 0.0, eventNumber: evNum)
            down?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.035)
            up?.post(tap: .cghidEventTap)
            Thread.sleep(forTimeInterval: 0.04)
        }
        return ["doubleClicked": true, "x": x, "y": y]
    }

    private static func parsePointList(_ raw: Any?) -> [CGPoint] {
        var pts: [CGPoint] = []
        if let dicts = raw as? [[String: Any]] {
            for d in dicts {
                if let x = (d["x"] as? Double) ?? (d["x"] as? Int).map(Double.init),
                   let y = (d["y"] as? Double) ?? (d["y"] as? Int).map(Double.init) {
                    pts.append(CGPoint(x: x, y: y))
                }
            }
        } else if let pairs = raw as? [[Any]] {
            for pair in pairs {
                if pair.count >= 2,
                   let x = (pair[0] as? Double) ?? (pair[0] as? Int).map(Double.init),
                   let y = (pair[1] as? Double) ?? (pair[1] as? Int).map(Double.init) {
                    pts.append(CGPoint(x: x, y: y))
                }
            }
        }
        return pts
    }

    /// Executes a reliable macOS AppKit + Mac Catalyst drag along a sequence of points.
    /// Avoids mid-drag CGWarpMouseCursorPosition calls (which break Catalyst UIPanGestureRecognizer),
    /// disables localEventsSuppressionInterval, and preserves one monotonic mouseEventNumber across down->drag->up.
    private static func performCatalystDrag(points: [CGPoint], label: String) throws {
        guard accessibilityGranted() else {
            throw SimpleError(message: "Accessibility permission not granted for Optimus Autobots.")
        }
        guard points.count >= 2 else {
            throw SimpleError(message: "Drag requires at least 2 points.")
        }
        let src = makeHIDSource()
        let evNum = nextEventNumber()
        let first = points[0]
        let last = points[points.count - 1]

        onPointerTarget?(label, Int(first.x), Int(first.y))
        Thread.sleep(forTimeInterval: 0.14)

        CGAssociateMouseAndMouseCursorPosition(1)
        let preMove = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: first, mouseButton: .left)
        stampMouseEvent(preMove, buttonNumber: 0)
        preMove?.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.05)

        let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: first, mouseButton: .left)
        stampMouseEvent(down, buttonNumber: 0, clickState: 1, pressure: 1.0, eventNumber: evNum)
        down?.post(tap: .cghidEventTap)
        // Brief hold so Catalyst UIKit registers touch-down & hit-tests the element before pan starts
        Thread.sleep(forTimeInterval: 0.09)

        onPointerTarget?(label, Int(last.x), Int(last.y))
        var prev = first
        for segIdx in 0..<(points.count - 1) {
            let a = points[segIdx]
            let b = points[segIdx + 1]
            let dist = hypot(b.x - a.x, b.y - a.y)
            let subSteps = max(4, min(Int((dist / 12.0).rounded(.up)), 24))
            for i in 1...subSteps {
                let t = CGFloat(i) / CGFloat(subSteps)
                let cur = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                let dx = Int64((cur.x - prev.x).rounded())
                let dy = Int64((cur.y - prev.y).rounded())
                let drag = CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: cur, mouseButton: .left)
                stampMouseEvent(drag, buttonNumber: 0, clickState: 1, pressure: 1.0, eventNumber: evNum)
                drag?.setIntegerValueField(.mouseEventDeltaX, value: dx)
                drag?.setIntegerValueField(.mouseEventDeltaY, value: dy)
                drag?.post(tap: .cghidEventTap)
                prev = cur
                Thread.sleep(forTimeInterval: 0.012)
            }
        }
        // Let destination settle before releasing
        Thread.sleep(forTimeInterval: 0.06)
        let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: last, mouseButton: .left)
        stampMouseEvent(up, buttonNumber: 0, clickState: 1, pressure: 0.0, eventNumber: evNum)
        up?.post(tap: .cghidEventTap)
    }

    private static func dragMouse(_ params: [String: Any]) throws -> [String: Any] {
        // Support both native CUA `path: [{x, y}, ...]` and explicit `from_x/from_y -> to_x/to_y`
        var pts = parsePointList(params["path"])
        if pts.count < 2 {
            guard let fx = params["from_x"] as? Int ?? (params["from_x"] as? Double).map(Int.init),
                  let fy = params["from_y"] as? Int ?? (params["from_y"] as? Double).map(Int.init),
                  let tx = params["to_x"] as? Int ?? (params["to_x"] as? Double).map(Int.init),
                  let ty = params["to_y"] as? Int ?? (params["to_y"] as? Double).map(Int.init) else {
                throw SimpleError(message: "path (2+ points) or from_x, from_y, to_x, to_y are required.")
            }
            pts = [CGPoint(x: fx, y: fy), CGPoint(x: tx, y: ty)]
        }
        try performCatalystDrag(points: pts, label: "Dragging…")
        let first = pts[0]
        let last = pts[pts.count - 1]
        return ["dragged": true, "from": [Int(first.x), Int(first.y)], "to": [Int(last.x), Int(last.y)], "points": pts.count]
    }

    private static func drawPath(_ params: [String: Any]) throws -> [String: Any] {
        var pts = parsePointList(params["points"] ?? params["path"])
        guard pts.count >= 2 else {
            throw SimpleError(message: "points must be a list of at least two [x, y] pairs.")
        }
        if (params["close"] as? Bool) == true, let first = pts.first {
            pts.append(first)
        }
        try performCatalystDrag(points: pts, label: "Drawing…")
        return ["drawn": true, "points": pts.count]
    }

    private static let ansiKeyCodes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "equal": 24, "equals": 24,
        "9": 25, "7": 26, "-": 27, "minus": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32,
        "[": 33, "i": 34, "p": 35,
        "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42,
        ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, " ": 49, "`": 50,
        "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "home": 115, "pageup": 116, "forwarddelete": 117, "end": 119, "pagedown": 121,
        "left": 123, "arrowleft": 123, "right": 124, "arrowright": 124,
        "down": 125, "arrowdown": 125, "up": 126, "arrowup": 126,
    ]

    /// Maps shifted US-ANSI printable symbols to their physical base keycode.
    private static let shiftedAnsiKeyCodes: [Character: CGKeyCode] = [
        "!": 18, "@": 19, "#": 20, "$": 21, "%": 23, "^": 22, "&": 26, "*": 28, "(": 25, ")": 29,
        "_": 27, "+": 24, "{": 33, "}": 30, "|": 42, ":": 41, "\"": 39, "<": 43, ">": 47, "?": 44, "~": 50,
    ]

    private static let modifierKeyCodes: [(CGEventFlags, CGKeyCode)] = [
        (.maskCommand, 55),
        (.maskShift, 56),
        (.maskAlternate, 58),
        (.maskControl, 59),
    ]

    /// Posts physical modifier keyDown -> main keyDown -> main keyUp -> physical modifier keyUp.
    /// Required so Mac Catalyst / UIKit apps (like Freeform) honor shortcuts (Cmd+N, Cmd+-, Cmd+Z) and Shift characters.
    private static func postKeyCode(_ code: CGKeyCode, flags: CGEventFlags = [], src: CGEventSource?) {
        var pressedMods: [(CGEventFlags, CGKeyCode)] = []
        var runningFlags: CGEventFlags = []
        for (flag, modCode) in modifierKeyCodes where flags.contains(flag) {
            runningFlags.insert(flag)
            pressedMods.append((flag, modCode))
            if let modDown = CGEvent(keyboardEventSource: src, virtualKey: modCode, keyDown: true) {
                modDown.flags = runningFlags
                modDown.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
                modDown.post(tap: .cghidEventTap)
            }
            Thread.sleep(forTimeInterval: 0.008)
        }

        if let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true) {
            down.flags = flags
            down.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
            down.post(tap: .cghidEventTap)
        }
        Thread.sleep(forTimeInterval: 0.016)
        if let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false) {
            up.flags = flags
            up.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
            up.post(tap: .cghidEventTap)
        }

        if !pressedMods.isEmpty {
            Thread.sleep(forTimeInterval: 0.008)
            for (flag, modCode) in pressedMods.reversed() {
                runningFlags.remove(flag)
                if let modUp = CGEvent(keyboardEventSource: src, virtualKey: modCode, keyDown: false) {
                    modUp.flags = runningFlags
                    modUp.timestamp = CGEventTimestamp(DispatchTime.now().uptimeNanoseconds)
                    modUp.post(tap: .cghidEventTap)
                }
                Thread.sleep(forTimeInterval: 0.006)
            }
        }
    }

    private static func pasteUnicodeSnippet(_ snippet: String, src: CGEventSource?) {
        let pb = NSPasteboard.general
        let prev = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(snippet, forType: .string)
        Thread.sleep(forTimeInterval: 0.02)
        postKeyCode(9, flags: .maskCommand, src: src) // Cmd+V
        Thread.sleep(forTimeInterval: 0.05)
        if let prev {
            pb.clearContents()
            pb.setString(prev, forType: .string)
        }
    }

    private static func typeText(_ params: [String: Any]) throws -> [String: Any] {
        guard let text = params["text"] as? String, !text.isEmpty else {
            throw SimpleError(message: "text is required")
        }
        guard accessibilityGranted() else {
            throw SimpleError(message: "Accessibility permission not granted for Optimus Autobots.")
        }
        let src = makeHIDSource()
        for ch in text {
            if ch == "\n" || ch == "\r" {
                postKeyCode(36, src: src)
            } else if ch == "\t" {
                postKeyCode(48, src: src)
            } else if let shiftedCode = shiftedAnsiKeyCodes[ch] {
                postKeyCode(shiftedCode, flags: .maskShift, src: src)
            } else if ch.isASCII, ch.isUppercase, let code = ansiKeyCodes[String(ch).lowercased()] {
                postKeyCode(code, flags: .maskShift, src: src)
            } else if let code = ansiKeyCodes[String(ch)] {
                postKeyCode(code, flags: [], src: src)
            } else {
                // Non-ASCII Unicode fallback via clipboard Cmd+V (works cleanly in Mac Catalyst & AppKit)
                pasteUnicodeSnippet(String(ch), src: src)
            }
            Thread.sleep(forTimeInterval: 0.008)
        }
        return ["typed": true, "chars": text.count]
    }

    private static func pressHotkey(_ params: [String: Any]) throws -> [String: Any] {
        guard let rawKeys = params["keys"] as? [String], !rawKeys.isEmpty else {
            throw SimpleError(message: "keys list is required")
        }
        guard accessibilityGranted() else {
            throw SimpleError(message: "Accessibility permission not granted for Optimus Autobots.")
        }
        var flags: CGEventFlags = []
        var mains: [String] = []
        var lastModCode: CGKeyCode? = nil
        for raw in rawKeys {
            let k = raw.trimmingCharacters(in: .whitespaces).lowercased()
            if k.isEmpty { continue }
            switch k {
            case "cmd", "command", "meta", "super":
                flags.insert(.maskCommand)
                lastModCode = 55
            case "ctrl", "control":
                flags.insert(.maskControl)
                lastModCode = 59
            case "opt", "option", "alt":
                flags.insert(.maskAlternate)
                lastModCode = 58
            case "shift":
                flags.insert(.maskShift)
                lastModCode = 56
            case "+", "plus":
                flags.insert(.maskShift)
                mains.append("=")
            default:
                mains.append(k)
            }
        }
        let src = makeHIDSource()
        // Support tapping a lone modifier key (e.g. ['ALT'] or ['CMD']) without throwing an error
        guard let main = mains.last else {
            if let modCode = lastModCode {
                postKeyCode(modCode, flags: [], src: src)
                return ["pressed": rawKeys]
            }
            throw SimpleError(message: "Provide at least one key (e.g. ['command', 'c']).")
        }
        if let code = ansiKeyCodes[main] {
            postKeyCode(code, flags: flags, src: src)
            return ["pressed": rawKeys]
        }
        if main.count == 1, let ch = main.first, let shiftedCode = shiftedAnsiKeyCodes[ch] {
            var f = flags
            f.insert(.maskShift)
            postKeyCode(shiftedCode, flags: f, src: src)
            return ["pressed": rawKeys]
        }
        throw SimpleError(message: "Unsupported key '\(main)'")
    }

    private static func readClipboard() -> [String: Any] {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        let truncated = text.count > 8000
        return [
            "text": String(text.prefix(8000)),
            "chars": text.count,
            "truncated": truncated,
        ]
    }

    private static func writeClipboard(_ params: [String: Any]) throws -> [String: Any] {
        let text = params["text"] as? String ?? ""
        let pb = NSPasteboard.general
        pb.clearContents()
        guard pb.setString(text, forType: .string) else {
            throw SimpleError(message: "Could not write to macOS clipboard.")
        }
        return ["copied": true, "chars": text.count]
    }

    private static func listFiles(_ params: [String: Any]) throws -> [String: Any] {
        let folder = (params["folder"] as? String) ?? "Desktop"
        let limit = min(max((params["limit"] as? Int) ?? 30, 1), 100)
        let target = try resolveSafePath(folder)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue else {
            throw SimpleError(message: "Folder '~/\(folder)' does not exist.")
        }
        let urls = try FileManager.default.contentsOfDirectory(
            at: target,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        let df = ISO8601DateFormatter()
        var items: [(Date, [String: Any])] = []
        for u in urls {
            let rv = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let mdate = rv?.contentModificationDate ?? .distantPast
            items.append((mdate, [
                "name": u.lastPathComponent,
                "kind": (rv?.isDirectory == true) ? "dir" : "file",
                "bytes": rv?.fileSize ?? 0,
                "modified": df.string(from: mdate),
            ]))
        }
        items.sort { $0.0 > $1.0 }
        return [
            "folder": "~/\(folder)",
            "count": items.count,
            "items": items.prefix(limit).map { $0.1 },
        ]
    }

    private static func readFile(_ params: [String: Any]) throws -> [String: Any] {
        let rel = (params["path"] as? String) ?? ""
        let target = try resolveSafePath(rel)
        let data = try Data(contentsOf: target)
        let truncated = data.count > 32_000
        let slice = truncated ? data.prefix(32_000) : data
        let content = String(decoding: slice, as: UTF8.self)
        return [
            "path": "~/\(rel)",
            "bytes": data.count,
            "truncated": truncated,
            "content": content,
        ]
    }

    private static func writeFile(_ params: [String: Any]) throws -> [String: Any] {
        let rel = (params["path"] as? String) ?? ""
        let content = (params["content"] as? String) ?? ""
        let target = try resolveSafePath(rel)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data(content.utf8)
        try data.write(to: target, options: .atomic)
        return ["written": true, "path": "~/\(rel)", "bytes": data.count]
    }

    private static func sendNotification(_ params: [String: Any]) throws -> [String: Any] {
        let title = escapeAppleScript((params["title"] as? String) ?? "Optimus Autobot")
        let message = escapeAppleScript((params["message"] as? String) ?? "")
        let script = "display notification \"\(message)\" with title \"\(title)\" subtitle \"Optimus Autobots\""
        let (rc, _, err) = try runProcess("/usr/bin/osascript", args: ["-e", script], timeout: 6)
        guard rc == 0 else {
            throw SimpleError(message: "Notification failed: \(err)")
        }
        return ["notified": true, "title": title, "message": message]
    }

    private static func runShellCommand(_ params: [String: Any]) throws -> [String: Any] {
        guard let cmd = (params["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !cmd.isEmpty else {
            throw SimpleError(message: "command is required")
        }
        let (rc, out, err) = try runProcess("/bin/zsh", args: ["-lc", cmd], timeout: 20)
        return [
            "exitCode": Int(rc),
            "stdout": String(out.prefix(3500)),
            "stderr": String(err.prefix(1500)),
        ]
    }

    // MARK: - Phase 2: Live Screen Annotations & Annotated Mark Capture

    /// Resolves a visible UI element's exact screen bounding rect from pre-collected AX + Vision OCR hits (avoids repeated OCR per batch).
    private static func matchElementRect(label: String, in candidates: [UIElementHit]) -> CGRect? {
        let needleRaw = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let needle = normalizeLabel(label)
        guard !needle.isEmpty else { return nil }
        let needleAliases = symbolAliases[needleRaw] ?? symbolAliases[needle] ?? [needle]
        let needleWords = needle.split(separator: " ").map(String.init)
        let isShortNumeric = needle.count <= 2 && needle.allSatisfy { $0.isNumber }

        func score(_ h: UIElementHit) -> Int {
            let hayRaw = h.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let hay = normalizeLabel(h.label)
            if hay.isEmpty { return 0 }
            var s = 0
            if hayRaw == needleRaw || hay == needle {
                s += 120
            } else if needleAliases.contains(hayRaw) || needleAliases.contains(hay) {
                s += 110
            } else if isShortNumeric {
                return 0
            } else if hay.contains(needle) && needle.count >= 2 {
                s += 75
            } else if needleWords.count >= 2 && needleWords.allSatisfy({ hay.contains($0) }) {
                s += 60
            } else {
                return 0
            }
            let roleLower = h.role.lowercased()
            if roleLower.contains("button") || roleLower.contains("link") || roleLower.contains("menuitem") || roleLower.contains("checkbox") {
                s += 25
            }
            if h.source == "accessibility" { s += 10 }
            return s
        }

        return candidates
            .map { ($0, score($0)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .first?.0.rect
    }

    static func resolveElementRect(label: String, appName: String?) -> CGRect? {
        let targetApp = findRunningApp(named: appName)
        let resolvedName = targetApp?.localizedName ?? appName
        var candidates: [UIElementHit] = []
        if let app = targetApp {
            candidates.append(contentsOf: collectAccessibilityHits(for: app, maxHits: 120))
        }
        let (ocrHits, _) = collectVisionOCRHits(appName: resolvedName)
        candidates.append(contentsOf: ocrHits)
        return matchElementRect(label: label, in: candidates)
    }

    private static func mainScreenFrameSync() -> CGRect {
        if Thread.isMainThread {
            return NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1512, height: 982)
        }
        var frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        DispatchQueue.main.sync {
            if let f = NSScreen.main?.frame { frame = f }
        }
        return frame
    }

    private static func annotateScreen(_ params: [String: Any]) throws -> [String: Any] {
        guard let rawItems = params["items"] as? [[String: Any]], !rawItems.isEmpty else {
            throw SimpleError(message: "items array with at least one annotation is required.")
        }
        let replace = (params["replace"] as? Bool) ?? true
        let ttl = (params["ttl_seconds"] as? Double) ?? (params["ttl_seconds"] as? Int).map(Double.init)
        let screenFrame = mainScreenFrameSync()
        let sw = Int(screenFrame.width)
        let sh = Int(screenFrame.height)

        // Cache AX + Vision OCR hits per appName so multi-item batches only capture/OCR the screen ONCE
        var cachedCandidates: [String: [UIElementHit]] = [:]
        func candidatesFor(appName: String?) -> [UIElementHit] {
            let key = appName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "__front__"
            if let hitList = cachedCandidates[key] { return hitList }
            let targetApp = findRunningApp(named: appName)
            let resolvedName = targetApp?.localizedName ?? appName
            var list: [UIElementHit] = []
            if let app = targetApp {
                list.append(contentsOf: collectAccessibilityHits(for: app, maxHits: 120))
            }
            let (ocrHits, _) = collectVisionOCRHits(appName: resolvedName)
            list.append(contentsOf: ocrHits)
            cachedCandidates[key] = list
            return list
        }

        func parseInt(_ v: Any?) -> Int? {
            if let n = v as? Int { return n }
            if let d = v as? Double { return Int(d) }
            return nil
        }
        func clampX(_ v: Any?) -> Int? {
            guard let n = parseInt(v) else { return nil }
            return min(max(n, 4), max(sw - 4, 4))
        }
        func clampY(_ v: Any?) -> Int? {
            guard let n = parseInt(v) else { return nil }
            return min(max(n, 4), max(sh - 4, 4))
        }

        var resolvedItems: [[String: Any]] = []
        var unresolved: [String] = []
        var autoPinNumber = 1

        for raw in rawItems.prefix(12) {
            var item = raw
            let kind = ((raw["kind"] as? String) ?? "pin").lowercased()
            item["kind"] = kind

            if let targetText = (raw["target_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !targetText.isEmpty {
                let appName = raw["app_name"] as? String
                if let rect = matchElementRect(label: targetText, in: candidatesFor(appName: appName)) {
                    if kind == "pin" {
                        item["x"] = Int(rect.midX)
                        item["y"] = Int(rect.midY)
                    } else if kind == "highlight" || kind == "circle" {
                        let padded = rect.insetBy(dx: -8, dy: -6)
                        item["x"] = max(0, Int(padded.minX))
                        item["y"] = max(0, Int(padded.minY))
                        item["width"] = max(28, Int(padded.width))
                        item["height"] = max(24, Int(padded.height))
                    } else if kind == "arrow" {
                        item["to_x"] = Int(rect.midX)
                        item["to_y"] = Int(rect.midY)
                        if parseInt(item["from_x"]) == nil || parseInt(item["from_y"]) == nil {
                            item["from_x"] = max(40, Int(rect.midX) - 90)
                            item["from_y"] = max(40, Int(rect.midY) - 65)
                        }
                    }
                    if (item["label"] as? String)?.isEmpty ?? true {
                        item["label"] = targetText
                    }
                } else {
                    let hasValidFallback: Bool
                    if kind == "arrow" {
                        hasValidFallback = parseInt(raw["from_x"]) != nil && parseInt(raw["from_y"]) != nil && parseInt(raw["to_x"]) != nil && parseInt(raw["to_y"]) != nil
                    } else {
                        hasValidFallback = parseInt(raw["x"]) != nil && parseInt(raw["y"]) != nil
                    }
                    if !hasValidFallback {
                        unresolved.append(targetText)
                        continue
                    }
                }
            }

            if kind == "arrow" {
                guard let fx = clampX(item["from_x"]), let fy = clampY(item["from_y"]),
                      let tx = clampX(item["to_x"]), let ty = clampY(item["to_y"]) else {
                    if let t = raw["target_text"] as? String, !t.isEmpty { unresolved.append(t) }
                    continue
                }
                item["from_x"] = fx; item["from_y"] = fy
                item["to_x"] = tx; item["to_y"] = ty
            } else {
                guard let x = clampX(item["x"]), let y = clampY(item["y"]) else {
                    if let t = raw["target_text"] as? String, !t.isEmpty { unresolved.append(t) }
                    continue
                }
                item["x"] = x; item["y"] = y
                if kind == "highlight" || kind == "circle" {
                    let w = max(24, min(parseInt(item["width"]) ?? 140, sw))
                    let h = max(20, min(parseInt(item["height"]) ?? 56, sh))
                    item["width"] = w
                    item["height"] = h
                }
                if kind == "pin" {
                    if parseInt(item["number"]) == nil {
                        item["number"] = autoPinNumber
                    }
                    autoPinNumber += 1
                }
            }

            resolvedItems.append(item)
        }

        // Never wipe existing annotations on screen if every item in this batch failed to resolve!
        var count = 0
        if !resolvedItems.isEmpty, let hook = onAnnotateScreen {
            if Thread.isMainThread {
                count = hook(resolvedItems, replace, ttl)
            } else {
                DispatchQueue.main.sync {
                    count = hook(resolvedItems, replace, ttl)
                }
            }
        }
        return [
            "annotated": !resolvedItems.isEmpty,
            "count": count,
            "added": resolvedItems.count,
            "unresolved": unresolved,
        ]
    }

    private static func clearAnnotations() -> [String: Any] {
        if let hook = onClearAnnotations {
            if Thread.isMainThread {
                hook()
            } else {
                DispatchQueue.main.sync {
                    hook()
                }
            }
        }
        return ["cleared": true]
    }

    /// Captures a 1:1 logical display screenshot with the user's drawn marks composited onto it,
    /// PLUS a tight padded crop around `markRect` (minimum 320x220 so even a 0x0 single-click pin works cleanly).
    static func captureAnnotatedContext(
        markRect: CGRect,
        strokes: [[CGPoint]],
        boxes: [CGRect],
        pins: [CGPoint],
        markKind: String,
        accentNSColor: NSColor
    ) throws -> AnnotatedCapturePayload {
        guard screenRecordingGranted() else {
            throw SimpleError(
                message: "Screen Recording permission is OFF for Optimus Autobots. Enable it in System Settings -> Privacy & Security -> Screen & System Audio Recording."
            )
        }
        let info = workspaceInfo()
        let screenFrame = mainScreenFrameSync()
        let lw = max(Int(screenFrame.width), 320)
        let lh = max(Int(screenFrame.height), 240)

        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("autobot-mark-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let rawPng = tmpDir.appendingPathComponent("raw.png")
        let (rc, _, err) = try runProcess("/usr/sbin/screencapture", args: ["-x", "-t", "png", rawPng.path], timeout: 10)
        guard rc == 0,
              let rawData = try? Data(contentsOf: rawPng),
              let src = CGImageSourceCreateWithData(rawData as CFData, nil),
              let rawCG = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw SimpleError(message: "Could not capture screen for inline question (\(err)).")
        }

        // Render 1:1 logical display bitmap and composite user's drawn marks cleanly on top
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: lw,
            height: lh,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw SimpleError(message: "Could not allocate graphics context for annotated screenshot.")
        }
        ctx.interpolationQuality = .high
        ctx.draw(rawCG, in: CGRect(x: 0, y: 0, width: lw, height: lh))

        // Flip helper: screen CG top-left (y downward) -> CGContext bottom-left (y upward)
        func toCtx(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x, y: CGFloat(lh) - p.y)
        }
        func toCtxRect(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX, y: CGFloat(lh) - r.maxY, width: r.width, height: r.height)
        }

        let accentCG = accentNSColor.cgColor
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // Draw freehand strokes with white halo + vivid accent stroke
        for pts in strokes where pts.count >= 2 {
            for (color, width) in [(NSColor.white.withAlphaComponent(0.9).cgColor, CGFloat(8.0)), (accentCG, CGFloat(4.5))] {
                ctx.beginPath()
                ctx.move(to: toCtx(pts[0]))
                for p in pts.dropFirst() { ctx.addLine(to: toCtx(p)) }
                ctx.setStrokeColor(color)
                ctx.setLineWidth(width)
                ctx.strokePath()
            }
        }
        // Draw highlighted boxes
        for box in boxes where box.width > 4 && box.height > 4 {
            let cr = toCtxRect(box)
            ctx.setFillColor(accentNSColor.withAlphaComponent(0.14).cgColor)
            ctx.fill(cr)
            ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(6.5)
            ctx.stroke(cr)
            ctx.setStrokeColor(accentCG)
            ctx.setLineWidth(3.5)
            ctx.stroke(cr)
        }
        // Draw single-click pins
        for pin in pins {
            let cp = toCtx(pin)
            let outer = CGRect(x: cp.x - 16, y: cp.y - 16, width: 32, height: 32)
            ctx.setFillColor(accentNSColor.withAlphaComponent(0.24).cgColor)
            ctx.fillEllipse(in: outer)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(4.5)
            ctx.strokeEllipse(in: outer)
            ctx.setStrokeColor(accentCG)
            ctx.setLineWidth(2.8)
            ctx.strokeEllipse(in: outer)
            let dot = CGRect(x: cp.x - 4, y: cp.y - 4, width: 8, height: 8)
            ctx.setFillColor(accentCG)
            ctx.fillEllipse(in: dot)
        }

        guard let annotatedCG = ctx.makeImage() else {
            throw SimpleError(message: "Could not render annotated screenshot.")
        }

        func encodeJPEG(_ image: CGImage, quality: CGFloat) throws -> Data {
            let rep = NSBitmapImageRep(cgImage: image)
            guard let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
                throw SimpleError(message: "JPEG encoding failed.")
            }
            return jpg
        }

        let fullJpg = try encodeJPEG(annotatedCG, quality: 0.84)

        // Build tight padded crop (min 320x220 so even a 0x0 pin yields a sharp readable crop!)
        let minW: CGFloat = 320
        let minH: CGFloat = 220
        let targetW = max(markRect.width + 160, minW)
        let targetH = max(markRect.height + 140, minH)
        var cropX = markRect.midX - targetW / 2.0
        var cropY = markRect.midY - targetH / 2.0
        cropX = min(max(cropX, 0), max(0, CGFloat(lw) - targetW))
        cropY = min(max(cropY, 0), max(0, CGFloat(lh) - targetH))
        let clampedW = min(targetW, CGFloat(lw) - cropX)
        let clampedH = min(targetH, CGFloat(lh) - cropY)
        // CGImage.cropping(to:) uses top-left pixel coordinates matching our 1:1 annotatedCG
        let cropRect = CGRect(x: cropX, y: cropY, width: max(clampedW, 64), height: max(clampedH, 64)).integral
        let croppedCG = annotatedCG.cropping(to: cropRect) ?? annotatedCG
        let cropJpg = try encodeJPEG(croppedCG, quality: 0.88)

        return AnnotatedCapturePayload(
            fullImageBase64: fullJpg.base64EncodedString(),
            cropImageBase64: cropJpg.base64EncodedString(),
            fullImageData: fullJpg,
            mime: "image/jpeg",
            screen: "\(lw)x\(lh)",
            activeApp: (info["activeApp"] as? String) ?? "Unknown",
            markKind: markKind,
            markRect: markRect
        )
    }
}
