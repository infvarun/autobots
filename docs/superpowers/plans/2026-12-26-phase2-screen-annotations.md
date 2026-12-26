# Phase 2: Live Screen Annotations, Inline Comments & Guided Pins Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a native macOS click-through screen annotation & Figma/Miro-style inline "Mark & Ask" comment overlay (`ScreenAnnotator.swift`) wired to Harness annotation tools (`desktop_annotate_screen`, `desktop_clear_annotations`) and multimodal inline context grounding across OpenAI (`GPT-6.3 Astra`, `GPT-5.4`, `GPT-5.5`) and local Ollama (`qwen3.5:9b`, `qwen3-vl:8b`).

**Architecture:** Extend `Optimus Autobots.app` with a 4-panel native SwiftUI/AppKit `ScreenAnnotatorController` (draggable floating mini-button, click-through bot annotation display layer, on-demand interactive AppKit drawing canvas, and a `KeyablePanel` inline Figma/Miro comment bubble). Extend Optimus Harness so `POST /api/autobots/{bot_id}/run` accepts dual annotated screenshots (`fullImageBase64` + padded `cropImageBase64` + `threadHistory`) and exposes non-mutating `desktop_annotate_screen` / `desktop_clear_annotations` tools with Accessibility + Apple Vision OCR `target_text` snapping.

**Tech Stack:** Swift 6.4.2 (SwiftUI + AppKit + CoreGraphics + Vision + ApplicationServices, macOS arm64 via `swiftc`), Python 3.12 + FastAPI + Pydantic v2 + httpx + Pillow + pytest.

**Spec:** `docs/superpowers/specs/2026-12-26-phase2-screen-annotations-design.md`

## Global Constraints

- **Zero `@State` SwiftUI macros:** Command Line Tools (`Swift 6.4.2`) lacks `SwiftUIMacros`; all SwiftUI state MUST live as `@Published` properties on `@MainActor ObservableObject` classes.
- **Main-thread AppKit safety:** Every `NSPanel`, `NSScreen`, `NSWindow`, and `@Published` mutation MUST execute on `@MainActor` / `DispatchQueue.main` (never from `DispatchQueue.global`).
- **Click-through guarantee:** Bot display overlays (`displayOverlayPanel`) MUST keep `ignoresMouseEvents = true`; interactive capture (`drawCapturePanel`) is ONLY visible while `isMarkMode == true`.
- **No approval gates or Takeover HUD for pure visual overlays:** `annotate_screen` and `clear_annotations` are read-only visual overlays — never prompt for approval and never engage `TakeoverHUD`.
- **Single-active-run lock:** Inline bubble runs and main chat runs share `AutobotBridge.runningBotId` so they never race on the desktop.
- **No SQLite schema migration:** Inline turns persist text + tools into existing `chat_messages` table in `optimus.db`; annotated screenshot thumbnails stay live in-session inside `messagesByBot`.
- **No secrets printed:** Never echo `LLM_API_KEY` from `harness/.env`.

## Review Focus

1. **Zero-area single-click pin crop:** When the user uses the `Pin` tool (a single point `width = 0, height = 0`), `captureAnnotatedContext` must still expand to a minimum padded crop (e.g. `320×220` centered on the pin, clamped inside screen bounds) instead of crashing CoreGraphics `cropping(to:)` on an empty rect.
2. **Off-screen / edge-clipped comment bubble:** When the user marks near the far right (`x > screenW - 380`) or bottom (`y > screenH - 360`) edge, `commentPanel` must automatically flip left/up and clamp inside `NSScreen.main.visibleFrame` so the input field and reply never clip off-screen.
3. **Unresolved `target_text` with missing coordinates:** If an Autobot calls `desktop_annotate_screen` with `target_text: "Nonexistent Button"` and omits `x`/`y`, `annotateScreen` must skip or report that unresolved item cleanly without crashing or dropping other valid items in the same batch.
4. **Follow-up inline turn losing visual context:** When the user asks a 2nd question inside the same inline bubble, `AutobotRunBody.annotation` must pass `fullImageBase64`, `cropImageBase64`, AND `threadHistory` into Turn 1 of both OpenAI (`input_image`) and Ollama (`images`) loops so the follow-up still sees the marked object and prior answer.
5. **Inline run triggering a guarded desktop action:** If the user asks *"click that button for me"* from the inline bubble under `auto_readonly`, `approval_required` must render compact Approve/Reject buttons inside `commentPanel` (not trap the user waiting 180s on a hidden main window), and if `TakeoverHUD` activates, `commentPanel` must temporarily hide and restore cleanly afterward.

---

### Task 1: Harness Annotation Payload, Tools & Multimodal Inline Grounding

**Files:**
- Modify: `harness/optimus_harness/app.py:40-44`, `harness/optimus_harness/app.py:290-305`
- Modify: `harness/optimus_harness/autobot_engine.py:110-140`, `harness/optimus_harness/autobot_engine.py:450-520`, `harness/optimus_harness/autobot_engine.py:660-720`
- Modify: `harness/optimus_harness/autobots.py:72-95`, `harness/optimus_harness/autobots.py:155-168`, `harness/optimus_harness/autobots.py:1060-1120`, `harness/optimus_harness/autobots.py:1460-1850`
- Test: `harness/tests/test_autobots.py`

**Interfaces:**
- Consumes: Existing `DesktopBridge.call_action`, `run_direct_multimodal_loop`, `run_ollama_multimodal_loop`, `AutobotChatDB`.
- Produces:
  - `AutobotAnnotationPayload(BaseModel)` in `app.py` / `autobots.py` accepted on `POST /api/autobots/{bot_id}/run` as `annotation: AutobotAnnotationPayload | None = None` (`fullImageBase64`, `cropImageBase64`, `mime`, `markKind`, `markRect`, `activeApp`, `screen`, `threadHistory`).
  - `HudSettings.show_annotation_dock: bool = True` in `autobots.py`.
  - Tools `desktop_annotate_screen(items: list[dict], replace: bool = True, ttl_seconds: float | None = None)` and `desktop_clear_annotations()` in `build_direct_tool_schemas` (for BOTH `native_computer=True` and `False`) and in `_build_tools` (Copilot SDK fallback).
  - `"annotate_screen"` and `"clear_annotations"` inside `READ_ONLY_DESKTOP_ACTIONS` (never gated by approvals, never in `COMPUTER_USE_ACTIONS` so Takeover HUD never hijacks the screen).
  - `initial_images: list[dict[str, str]] | None = None` parameter on `run_direct_multimodal_loop` and `run_ollama_multimodal_loop`.

- [ ] **Step 1: Write failing tests in `harness/tests/test_autobots.py`**

Add `test_phase2_screen_annotations_and_inline_grounding(tmp_path, monkeypatch)` verifying:
1. `HudSettings` exposes `show_annotation_dock: True` and round-trips via `PUT /api/autobots/hud`.
2. `desktop_annotate_screen` and `desktop_clear_annotations` exist in BOTH `build_direct_tool_schemas(caps, native_computer=True)` and `to_ollama_tools(build_direct_tool_schemas(caps, native_computer=False))`.
3. `mgr._needs_approval(bot, "annotate_screen") is False` and `mgr._needs_approval(bot, "clear_annotations") is False` under `auto_readonly`, and neither is in `COMPUTER_USE_ACTIONS`.
4. `run_direct_multimodal_loop(..., initial_images=[{"base64": "ZnVsbA==", "mime": "image/jpeg", "detail": "original"}, {"base64": "Y3JvcA==", "mime": "image/jpeg", "detail": "high"}])` sends `input` as a user message list containing `input_text` + both `input_image` blocks on Turn 1.
5. `run_ollama_multimodal_loop(..., initial_images=[...])` sends both raw base64 images inside the initial user message's `images` array on Turn 1.
6. `POST /api/autobots/bot-scout/run` accepts `{"prompt": "What is this error?", "annotation": {"fullImageBase64": "...", "cropImageBase64": "...", "markKind": "box", "markRect": {"x": 100, "y": 100, "width": 200, "height": 80}, "threadHistory": [{"role": "user", "text": "Prev"}, {"role": "bot", "text": "Ans"}]}}` with status 200.

- [ ] **Step 2: Run test to verify it fails**

Run: `cd /Users/varun/POC/Optimus-AI/optimus-ai/harness && .venv/bin/pytest tests/test_autobots.py::test_phase2_screen_annotations_and_inline_grounding -v`
Expected: FAIL (`show_annotation_dock` / `desktop_annotate_screen` / `initial_images` not implemented yet).

- [ ] **Step 3: Implement Harness annotation schemas, tools, and `initial_images` support**

1. In `harness/optimus_harness/autobot_engine.py`:
   - In `build_direct_tool_schemas(caps, *, native_computer=False)`: when `caps.screen_vision` is true, always register `desktop_annotate_screen` (`items` array supporting `kind: pin | highlight | circle | arrow`, optional `target_text`, `x`, `y`, `width`, `height`, `from_x`, `from_y`, `to_x`, `to_y`, `label`, `color`, `number`; `replace: bool = True`; `ttl_seconds: number`) and `desktop_clear_annotations`.
   - In `run_direct_multimodal_loop`: add `initial_images: list[dict[str, str]] | None = None`; when provided, format Turn 1 `next_input` as `[{"role": "user", "content": [{"type": "input_text", "text": user_prompt}, ...input_image blocks...]}]`.
   - In `run_ollama_multimodal_loop`: add `initial_images: list[dict[str, str]] | None = None`; when provided, attach `"images": [img["base64"] for img in initial_images]` to the Turn 1 user message.
2. In `harness/optimus_harness/autobots.py`:
   - Add `"annotate_screen"` and `"clear_annotations"` to `READ_ONLY_DESKTOP_ACTIONS` (keep them OUT of `COMPUTER_USE_ACTIONS`).
   - Add `show_annotation_dock: bool = True` to `HudSettings`.
   - Add `AnnotationContext(BaseModel)` (`fullImageBase64`, `cropImageBase64`, `mime`, `markKind`, `markRect`, `activeApp`, `screen`, `threadHistory`).
   - Update `run_bot(bot_id, prompt, annotation=None)` and `_run_direct_openai(..., annotation=None)` to build `initial_images` and prepend compact inline thread context + mark coordinates to `effective_prompt`, while saving clean `[Screen Mark] <prompt>` text into `chat_db`.
   - Wire `desktop_annotate_screen` and `desktop_clear_annotations` in BOTH `_run_direct_openai`'s `action_map` (passing straight to `bridge.call_action` without engaging Takeover HUD) AND `_build_tools` (Copilot SDK fallback).
   - Update `_build_system_prompt` with concise guidance to use `desktop_annotate_screen` whenever the user asks to find, highlight, mark, pin, or guide them on screen, and to keep inline-bubble answers crisp (2–5 sentences).
3. In `harness/optimus_harness/app.py`:
   - Add `annotation: AnnotationContext | None = None` to `AutobotRunBody` and pass `annotation=body.annotation` to `autobots.run_bot(...)`.

- [ ] **Step 4: Run Harness pytest suite to verify Task 1 passes**

Run: `cd /Users/varun/POC/Optimus-AI/optimus-ai/harness && .venv/bin/pytest -v`
Expected: `31 passed`, `0` failures.

---

### Task 2: macOS Element Rect Lookup, Annotated Screen Capture & Overlay RPC in `DesktopActions.swift`

**Files:**
- Modify: `autobot-desktop/macos-app/Sources/DesktopActions.swift`

**Interfaces:**
- Consumes: `ScreenAnnotatorController.shared` (Task 3) via static callback hooks `onAnnotateScreen: (([[String: Any]], Bool, Double?) -> Int)?` and `onClearAnnotations: (() -> Void)?` (keeps `DesktopActions.swift` cleanly decoupled!).
- Produces:
  - Capabilities `"annotate_screen"` and `"clear_annotations"` in `allCapabilities` and `execute(action:params:)`.
  - `DesktopActions.resolveElementRect(label: String, appName: String?) -> CGRect?` returning exact AX frame or Vision OCR bounding box in CG top-left screen points.
  - `DesktopActions.captureAnnotatedContext(markRect: CGRect, strokePoints: [CGPoint], markKind: String, accentColor: NSColor) throws -> AnnotatedCapturePayload` returning `{fullImageBase64, cropImageBase64, mime, screen, activeApp, markRect}` with a minimum `320×220` padded crop clamped inside screen bounds (Review Focus #1).
  - `annotateScreen(_ params)` resolving any item's `target_text` via `resolveElementRect`, skipping unresolved items cleanly without failing the batch (Review Focus #3), clamping coordinates to screen bounds, and returning `{"annotated": true, "count": N, "resolved": [...], "unresolved": [...]}`.

- [ ] **Step 1: Add `rect: CGRect` to `UIElementHit` and implement `resolveElementRect(label:appName:)` in `DesktopActions.swift`**

Preserve full `axFrame(el)` on Accessibility hits and full `VNRecognizedTextObservation.boundingBox` converted to CG top-left `CGRect` on Vision OCR hits so `resolveElementRect` returns both center `(x, y)` and bounding `(width, height)`.

- [ ] **Step 2: Implement `AnnotatedCapturePayload` and `captureAnnotatedContext(...)` in `DesktopActions.swift`**

Use `screencapture -x -t png`, render a 1:1 logical display bitmap (`NSBitmapImageRep` / `CGContext` at exact `NSScreen.main.frame` size read on `DispatchQueue.main.sync`), composite the user's drawn stroke/box/pin onto the full-screen image in bright coral/pink with a crisp white halo, encode JPEG (quality 0.84), and crop a padded region (`max(markRect.width + 160, 320) × max(markRect.height + 140, 220)` clamped to screen bounds) into `cropImageBase64` (quality 0.88).

- [ ] **Step 3: Implement `annotateScreen(_ params)` and `clearAnnotations()` in `DesktopActions.swift`**

Add `"annotate_screen"` and `"clear_annotations"` to `allCapabilities` and `execute(...)`. For each item in `params["items"]`, resolve optional `target_text` via `resolveElementRect`; skip unresolved items without coordinates into `unresolved` list instead of failing the batch; invoke `onAnnotateScreen` / `onClearAnnotations` safely on `@MainActor`.

---

### Task 3: Native macOS 4-Panel Overlay Suite (`ScreenAnnotator.swift`)

**Files:**
- Create: `autobot-desktop/macos-app/Sources/ScreenAnnotator.swift`

**Interfaces:**
- Consumes: `BotAvatarView`, `BotPalette`, `ApprovalItem`, `DesktopActions.captureAnnotatedContext`.
- Produces:
  - `@MainActor final class AnnotationOverlayModel: ObservableObject` (ZERO `@State` macros!).
  - `@MainActor final class ScreenAnnotatorController` (`shared` singleton or owned by `AutobotBridge`) with:
    - `startFloatingDock(enabled: Bool)` / `setFloatingDockVisible(_ visible: Bool)`
    - `syncBot(name: String, color: String, shape: String)`
    - `enterMarkMode(hideMainWindows: Bool)` / `exitMarkMode()`
    - `applyBotAnnotations(_ rawItems: [[String: Any]], replace: Bool, ttlSeconds: Double?) -> Int`
    - `clearAllAnnotations()` / `clearBotAnnotations()`
    - `setTemporarilyHiddenForTakeover(_ hidden: Bool)` (Review Focus #5)
    - Callbacks: `onSubmitInlineQuestion: ((String, AnnotatedCapturePayload, [[String: String]]) -> Void)?`, `onApproveInline: ((String, Bool) -> Void)?`, `onStopInlineRun: (() -> Void)?`.
    - Live streaming update methods: `appendInlineDelta(_:)`, `setInlineFinalText(_:)`, `addInlineToolEvent(id:name:)`, `finishInlineToolEvent(id:ok:)`, `addInlineApproval(_:)`, `resolveInlineApproval(id:approved:)`, `finishInlineRun()`.

- [ ] **Step 1: Define models (`UserScreenMark`, `BotScreenAnnotation`, `InlineCommentTurn`, `InlineCommentBubbleState`, `AnnotationOverlayModel`) in `ScreenAnnotator.swift`**

Strictly `@Published` on `@MainActor ObservableObject` (zero `@State` macros).

- [ ] **Step 2: Implement `KeyablePanel` and `AnnotationDrawNSView` (AppKit 60fps capture)**

- `KeyablePanel: NSPanel` overrides `canBecomeKey` and `canBecomeMain` returning `true` for the inline comment bubble so keyboard typing works cleanly without activating the main app window.
- `AnnotationDrawNSView: NSView` handles `mouseDown` / `mouseDragged` / `mouseUp` (converting AppKit bottom-left view coords to CG top-left screen coords cleanly), drawing live preview via `@MainActor` model updates, and handling `Esc` (`keyDown` keyCode 53) to cancel cleanly.

- [ ] **Step 3: Implement the 4 `NSPanel` overlays & SwiftUI views in `ScreenAnnotator.swift`**

1. **Panel 1 (`FloatingMiniButtonView` + `DraggableMiniDockView`):** Draggable floating pill (`.nonactivatingPanel`, `.floating`, `.canJoinAllSpaces`), showing active Autobot orb + `"Mark"` / `"Cancel"` button + live `"N pins ×"` clear chip when annotations exist + global `⌃⇧A` hotkey monitor.
2. **Panel 2 (`ScreenAnnotationsDisplayView`):** Full-screen click-through (`ignoresMouseEvents = true`) `Canvas` + SwiftUI overlay rendering:
   - Glowing rounded `highlight` boxes with optional tag pills,
   - Smooth glowing `circle` ovals with optional labels,
   - Quadratic curved `arrow` vectors with arrowheads & optional callouts,
   - Numbered Miro-style `pin` teardrops (`1`, `2`, `3`…) + high-contrast label pills (`1 · Rollback Pool`),
   - Active user marks (`userMarks`) while marking or commenting.
3. **Panel 3 (`DrawCaptureToolbarView` + `AnnotationDrawNSView`):** Shown only during `isMarkMode == true`. Floating top-center pill with `Pen`, `Box`, `Pin`, `Clear`, `Esc`. On `mouseUp`, immediately exits capture mode, hides HUD chrome briefly, captures `AnnotatedCapturePayload` (full annotated screen + padded crop), and opens Panel 4!
4. **Panel 4 (`InlineCommentBubbleView`):** 340pt Figma/Miro frosted comment card positioned cleanly beside the mark's bounding rect (auto-flipped left/up & clamped inside `NSScreen.main.visibleFrame` — Review Focus #2). Includes active Autobot header, `+ Mark` button (re-enters Mark Mode appending to existing `userMarks`), `Clear & Close ×`, scrollable Q&A turns with streaming indicator + compact **Approve / Reject** buttons (Review Focus #5), quick-ask chips (`Explain this`, `What's wrong?`, `Pin next step`), and inline follow-up `TextField` (`Return` sends, `Esc` dismisses).

---

### Task 4: Wire `ScreenAnnotator` into Mac App, Build Script & Roadmap

**Files:**
- Modify: `autobot-desktop/macos-app/Sources/TakeoverHUD.swift`
- Modify: `autobot-desktop/macos-app/Sources/AutobotBridge.swift`
- Modify: `autobot-desktop/macos-app/Sources/OptimusAutobotsApp.swift`
- Modify: `autobot-desktop/macos-app/build_app.sh`
- Modify: `roadmap.md`

**Interfaces:**
- Consumes: `ScreenAnnotatorController` (Task 3), `DesktopActions` hooks (Task 2), Harness `annotation` run body (Task 1).
- Produces: End-to-end connected Mac app binary + updated `roadmap.md`.

- [ ] **Step 1: Update `TakeoverHUD.swift`**

Add `var show_annotation_dock: Bool = true` (with backward-compatible `init(from decoder:)` defaulting missing key to `true`) to `HudSettingsModel`, and add `onTakeoverVisibilityChanged: ((Bool) -> Void)?` callback so `ScreenAnnotatorController` temporarily hides `commentPanel` while Takeover HUD is active and restores it on `endTakeover`.

- [ ] **Step 2: Wire `ScreenAnnotatorController` in `AutobotBridge.swift`**

- Instantiate `let annotator = ScreenAnnotatorController()` and wire `DesktopActions.onAnnotateScreen`, `DesktopActions.onClearAnnotations`, `annotator.onSubmitInlineQuestion`, `annotator.onApproveInline`, and `annotator.onStopInlineRun`.
- Sync `annotator.syncBot(...)` whenever `selectedBot` changes and toggle floating dock from `hudSettings.show_annotation_dock`.
- Implement `startMarkScreen(hideMainWindow: Bool)` and `sendInlineAnnotationPrompt(question:capture:history:)` reusing `runningBotId` lock, posting `POST /api/autobots/{bot.id}/run` with `annotation` payload, streaming deltas/tools/approvals into BOTH `annotator` inline bubble AND `messagesByBot[bot.id]` (with live screenshot thumbnail!).

- [ ] **Step 3: Add `"Mark Screen"` top-bar button & HUD toggle in `OptimusAutobotsApp.swift`**

- Add a sleek `"Mark"` (`pencil.tip.crop.circle`) button in `CenterChatCanvas` top bar (calls `bridge.startMarkScreen(hideMainWindow: true)`).
- Add a **"Floating Mark & Ask button (⌃⇧A)"** toggle inside `Config -> Computer Use HUD` bound to `$bridge.hudSettings.show_annotation_dock`.
- Add `"Mark Screen (⌃⇧A)"` & `"Clear Screen Pins"` quick actions in `AutobotMenuPopover` (`MenuBarExtra`).

- [ ] **Step 4: Register `ScreenAnnotator.swift` in `build_app.sh` and update `roadmap.md`**

Add `"$SCRIPT_DIR/Sources/ScreenAnnotator.swift"` to `swiftc` in `build_app.sh`, and add **v0.2.5 / Phase 2 — Live Screen Annotations, Inline Mark & Ask, and Guided Pins** to `roadmap.md`.

---

### Task 5: Full Build, Tests, Deploy & Live Verification

**Files:**
- Verify: `harness/tests/`, `autobot-desktop/macos-app/build_app.sh`, live `http://localhost:5173/api/autobots/desktop`

- [ ] **Step 1: Run full Harness pytest suite**

Run: `cd /Users/varun/POC/Optimus-AI/optimus-ai/harness && .venv/bin/pytest -v`
Expected: All tests pass (`31+ passed`, `0` failures).

- [ ] **Step 2: Compile, sign & install `Optimus Autobots.app`**

Run: `/Users/varun/POC/Optimus-AI/optimus-ai/autobot-desktop/macos-app/build_app.sh && (pkill -x OptimusAutobots || true) && sleep 0.5 && rm -rf "/Applications/Optimus Autobots.app" && ditto "/Users/varun/POC/Optimus-AI/optimus-ai/autobot-desktop/macos-app/dist/Optimus Autobots.app" "/Applications/Optimus Autobots.app"`
Expected: `exit 0`, `0` compiler warnings/errors, `Info.plist: OK`.

- [ ] **Step 3: Restart Harness daemon and launch updated Mac app**

Kill previous Harness daemon, start fresh Harness daemon (`IsDaemon: true`), run `open "/Applications/Optimus Autobots.app"`.

- [ ] **Step 4: Verify live bridge capabilities & zero-crash overlay round-trip**

Run live check confirming:
- `pgrep -fl OptimusAutobots` running.
- `GET http://localhost:5173/api/autobots/desktop` returns `"connected": true` with `"annotate_screen"` and `"clear_annotations"` in `capabilities`.
- `GET http://localhost:5173/api/autobots/hud` returns `"show_annotation_dock": true`.
- Remind user to toggle **Optimus Autobots** OFF → ON once in **System Settings → Privacy & Security → Accessibility** and **Screen & System Audio Recording** after this rebuild, then test both the floating **Mark** button (`⌃⇧A`) and asking Bumblebee to highlight/pin items on screen!
