# Phase 2 Design: Live Screen Annotations, Inline Comments & Guided Pins

**Date:** 2026-12-26
**Project:** Optimus Autobots (`optimus-ai/autobot-desktop/macos-app` + `optimus-ai/harness`)
**Selected Approach:** Approach A — Native macOS SwiftUI/AppKit Overlay Suite (`ScreenAnnotator.swift`) + Harness Screen Annotation Tools

---

## 1. Intent & Why

Phase 1 gave Autobots the ability to *take over* and operate the Mac. Phase 2 turns Autobots into an **interactive visual co-pilot** that works *alongside* the user without taking over control:

1. **User → Autobot (Mark & Ask Inline):** While working in any Mac app (Chrome, ServiceNow, Dynatrace, VS Code, Slack, Excel, Terminal), the user taps a floating Autobot mini-button (or `⌃⇧A`), draws directly on screen (circle, box, or pin) over any object, chart, error, or text, and asks a question inside a **Figma/Miro-style inline comment bubble** right beside their mark.
2. **Autobot → User (Draw, Highlight & Pin):** From either an inline comment bubble or the main Autobot chat, the user can ask *"find X"*, *"where is the rollback button?"*, *"highlight what's broken"*, or *"walk me through this screen"*. The Autobot locates targets visually (1:1 pixels) or by Accessibility/Vision OCR text label and draws **click-through glowing highlight boxes, freehand circles, arrows, and numbered pins with labels** right on top of the live app so the user can see and interact with the real app underneath.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- **Always-ready floating mini-button:** Small, draggable floating `NSPanel` visible across all macOS Spaces showing the active Autobot's avatar/color, a one-click **Mark** trigger (`⌃⇧A` — toggles to **Cancel** while actively drawing), and a live count/clear badge (`3 pins ×`) whenever pins or drawings are on screen.
- **Zero-friction drawing tools:** `Freehand Pen` (default for quick circling/underlining), `Box` (highlight rectangle), and `Pin` (single-click comment pin), plus `Clear` and `Esc` to cancel. Lifting the mouse (`mouseUp`) immediately pops the inline comment bubble right beside your mark (zero extra "Done" click required!), with a **`+ Mark`** button inside the bubble if you want to add another mark to the same question before sending.
- **Figma/Miro-style inline comment bubble:** One active inline bubble at a time (starting a fresh mark replaces the prior bubble cleanly), smartly clamped inside screen bounds, accepts keyboard input cleanly, streams the Autobot's reply right inside the bubble, supports **follow-up replies** (re-attaching the cached annotated screen + crop + inline thread history), includes **compact inline Approve / Reject buttons** if a follow-up asks the bot to take a guarded action, and persists the text turns into the Autobot's SQLite chat history (`optimus.db`, with live screenshot thumbnails shown in-session and zero DB schema migration).
- **Context-rich visual grounding for inline questions:** When the user submits an inline question, the Mac app captures BOTH:
  1. The live 1:1 full screen (`1512×982`) with the user's drawn mark rendered cleanly on it (so the model sees global screen context + exact mark location), AND
  2. A tight padded crop around the user's marked bounding box (so tiny text, icons, or chart numbers inside the mark are crystal-clear even for 9B Ollama models!).
- **Bot-drawn click-through annotations (`desktop_annotate_screen` & `desktop_clear_annotations`):**
  - Supports **4 visual primitives** in one call:
    - `pin`: numbered Miro-style teardrop/pill pin at `(x, y)` (or resolved by `label` / `target_text`!) with a crisp text callout label (e.g. `1 · Click Rollback Pool`).
    - `highlight`: soothing glowing translucent box (`x, y, width, height` or auto-sized around `target_text`) with an optional floating tag.
    - `circle`: smooth animated oval/circle ring around a region (`x, y, width, height` or `target_text`) with an optional label.
    - `arrow`: smooth curved/straight vector arrow from `(from_x, from_y)` to `(to_x, to_y)` with arrowhead and optional callout label.
  - Supports **`target_text` auto-snapping** (optional): if the Autobot passes `target_text` (e.g. `"Quick Connect"` or `"Deploy"`), `DesktopActions` resolves the exact Accessibility/Vision OCR bounding box (`CGRect`) on the Mac and snaps the pin/highlight/circle dead-center onto that real UI control!
  - All bot annotations render on a **100% click-through** full-screen `NSPanel` (`ignoresMouseEvents = true`), persisting until the user clicks `Clear` on the floating mini-button, the bot calls `desktop_clear_annotations`, or an optional `ttl_seconds` expires (default: no auto-fade).
- **Works across ALL configured engines:** Direct OpenAI (`GPT-6.3 Astra`, `GPT-6.3 Astra Healthcare`, `GPT-5.4`, `GPT-5.5`, `GPT-4.1`) and local Ollama (`qwen3.5:9b`, `qwen3-vl:8b`) get full inline image grounding + annotation tools; `copilot-sdk` fallback also registers `desktop_annotate_screen` and `desktop_clear_annotations` in `_build_tools`.

### Non-Goals
- DOM-scroll-anchored Chrome extension pins (explicitly deferred — Approach A uses native screen coordinates across all Mac apps).
- Persistent multi-user shared whiteboard sync across different Macs.
- Recording video/screen casts of annotations.

### Anti-Goals (What would make this feel broken)
- **Blocking normal clicks:** Bot pins/highlights MUST NEVER intercept mouse clicks on the app underneath; the drawing canvas must ONLY capture mouse events while the user is actively in Mark Mode.
- **Mac app stealing focus unexpectedly:** The floating mini-button and bot overlays must be `.nonactivatingPanel` so working in Chrome/VS Code never loses keyboard focus until the user explicitly opens an inline comment box to type.
- **No `@State` SwiftUI macros:** This Mac's Command Line Tools (`Swift 6.4.2`) lacks `SwiftUIMacros`; ALL SwiftUI state must live as `@Published` properties on `@MainActor ObservableObject` view models.
- **Broken or off-screen popovers:** Comment bubbles near the right/bottom edges of the screen must automatically flip left/up so the text field and reply stay 100% visible.
- **Main-thread AppKit crashes:** Every `NSPanel`, `NSScreen`, and UI mutation must run strictly on `@MainActor` / main thread.

---

## 3. Approaches Considered

1. **Approach A (Selected): Native macOS SwiftUI/AppKit Overlay Suite (`ScreenAnnotator.swift`) + Harness Annotation Tools**
   - *Pros:* 60fps native macOS overlays across every app (browsers, VS Code, Terminal, ServiceNow, Slack, Excel, Freeform); zero Chrome extension maintenance or enterprise browser policy hurdles; reuses existing WebSocket bridge and `NSPanel` overlay patterns from `TakeoverHUD.swift`.
   - *Trade-offs:* Annotations are screen-coordinate anchored (user taps Clear or re-asks after scrolling); requires one Mac app rebuild.
2. **Approach B (Rejected): Chrome Manifest V3 Content-Script Extension + Separate Mac Overlay**
   - *Pros:* Browser highlights could move with DOM scroll.
   - *Trade-offs:* Doubles codebase, fails outside Chrome (Safari, VS Code, native Mac apps), and creates enterprise Chrome extension deployment friction.

---

## 4. Detailed Architecture & Component Design

### 4.1 macOS Desktop App (`autobot-desktop/macos-app/Sources/`)

#### New file: `ScreenAnnotator.swift`
Contains `@MainActor` observable model + controller managing **4 lightweight `NSPanel` layers**:

1. **`AnnotationOverlayModel: ObservableObject`** (zero `@State` macros!)
   - `@Published var isMarkMode = false`
   - `@Published var activeTool: String = "pen"` (`"pen"` | `"box"` | `"pin"`)
   - `@Published var currentStroke: [CGPoint] = []` (live user freehand drag points)
   - `@Published var currentBox: CGRect? = nil` (live user box drag)
   - `@Published var userMarks: [UserScreenMark] = []` (user's active drawn shapes/pins)
   - `@Published var botAnnotations: [BotScreenAnnotation] = []` (pins, highlights, circles, arrows placed by the Autobot)
   - `@Published var commentBubble: InlineCommentBubbleState? = nil` (anchor point, question text, streaming reply, follow-up thread, loading state, `activeBotName`, `activeBotColor`, `activeBotShape`, marked bounding box)
   - `@Published var floatingDockEnabled = true` (toggleable in `Config -> Computer Use HUD` settings)

2. **Panel 1 — Floating Mini-Button (`miniButtonPanel: NSPanel`)**
   - Compact pill (`~112 × 42`, `.borderless`, `.nonactivatingPanel`, `.floating` level, `.canJoinAllSpaces`, `.fullScreenAuxiliary`).
   - Default position: docked cleanly near right-middle / bottom-right edge (`maxX - 130, midY`), **user-draggable anywhere on screen** (drag delta moves panel frame cleanly; click triggers `toggleMarkMode()`).
   - Displays: active Autobot avatar (`BotAvatarView`), **"Mark"** label (switches to **"Cancel"** while actively drawing), plus a live count chip (`3 pins ×`) whenever `botAnnotations` or `userMarks` is non-empty so you can clear the screen in 1 click without opening the main window!
   - Also registers a global hotkey **`⌃⇧A`** (`Control + Shift + A`) to enter/exit Mark Mode from any app. Clicking **"Mark Screen"** in the main `Optimus Autobots` window automatically hides the main window (`orderOut`) first so you can immediately mark the app behind it.

3. **Panel 2 — Click-Through Display Layer (`displayOverlayPanel: NSPanel`)**
   - Full-screen (`NSScreen.main.frame`), `ignoresMouseEvents = true`, `level = .floating`, transparent background.
   - Renders:
     - **Bot Highlight Boxes (`highlight`):** soft glowing rounded rectangle in the Autobot's accent color (or custom color: `pink`, `blue`, `green`, `amber`, `red`, `violet`) with subtle breathing outline + optional floating header pill.
     - **Bot Circles (`circle`):** smooth hand-drawn-feel glowing ellipse around target object + optional label pill.
     - **Bot Arrows (`arrow`):** smooth quadratic curved vector arrow from start → end with crisp arrowhead + optional callout tag near the tail.
     - **Bot Pins (`pin`):** Miro-style numbered badge (`1`, `2`, `3`…) with teardrop pointer tip landing dead-on `(x, y)` + high-contrast dark/frosted label pill beside it (`1 · Rollback Pool`), with smooth pop-in animation!
     - Also renders the user's finished drawn mark (glowing stroke/box/pin) while the inline comment bubble is open so the mark stays visible while the Autobot replies!

4. **Panel 3 — Interactive Draw Capture Layer (`drawCapturePanel: NSPanel`)**
   - Shown ONLY while `isMarkMode == true` (`ignoresMouseEvents = false`, `level = .statusBar`, subtle 4% veil + faint cursor crosshair).
   - Hosts a tiny floating top-center **Mark Toolbar** (`Pen` | `Box` | `Pin` | `Clear` | `Esc`) AND an AppKit `NSView` mouse-capture surface (`AnnotationDrawNSView`) so dragging freehand strokes, drawing rectangles, or dropping single-click pins is buttery 60fps native AppKit with zero SwiftUI gesture lag!
   - The instant `mouseUp` finishes a stroke, box, or pin:
     - Exits capture mode immediately (`drawCapturePanel` hides so the user isn't trapped),
     - Computes the mark's bounding `CGRect` (clamped to screen),
     - Captures the annotated screenshot + tight padded crop (hiding `miniButtonPanel` / `drawCapturePanel` cleanly for the instant of capture so they don't pollute the screenshot, while compositing the user's drawn stroke/box right onto the full-screen JPEG!),
     - Opens **Panel 4 (Inline Comment Bubble)** right beside the mark's right/bottom edge (auto-flipped if near screen edge)!

5. **Panel 4 — Figma/Miro Inline Comment Bubble (`commentPanel: NSPanel`)**
   - Custom `KeyablePanel: NSPanel` subclass (`override var canBecomeKey: Bool { true }`, `level = .statusBar`, `.canJoinAllSpaces`, `.fullScreenAuxiliary`) so the user can immediately type their question in the `TextField` without bringing the main `Optimus Autobots` window forward!
   - Layout (340pt wide, frosted white/glass card with subtle drop shadow & colored accent border matching the active Autobot):
     - Header: Active Autobot avatar + name + **`+ Mark`** (add another mark to the same question) + **`Clear & Close (×)`** button.
     - Thread area: scrollable compact turns (user question bubble + streaming Autobot Markdown reply + compact action badge + **inline Approve / Reject buttons** if the Autobot requests a guarded desktop action).
     - Composer footer: `"Ask Bumblebee about this mark…"` text field + Send arrow (`Return` submits, `Esc` dismisses) + quick-chip suggestions (`Explain this`, `What's wrong?`, `Pin next step`) when empty!
   - Submitting reuses the existing `runningBotId` single-active-run lock (preventing desktop races between main chat and inline bubble) and sends `POST /api/autobots/{bot_id}/run` with `annotation` (`fullImageBase64`, `cropImageBase64`, `markKind`, `markRect`, `activeApp`, `screen`, plus `threadHistory` on follow-up turns so follow-ups retain full visual + text context).
   - If `TakeoverHUD` engages mid-run (e.g., user asked `"click this for me"` from the inline bubble), `commentPanel` temporarily hides during physical mouse control and reappears cleanly when Takeover ends.

#### Updates to `DesktopActions.swift`
- Add capabilities `"annotate_screen"` and `"clear_annotations"`.
- Add `resolveElementRect(label: String, appName: String?) -> CGRect?` returning full `CGRect` (position + size) from Accessibility tree (`axFrame`) AND Apple Vision OCR (`VNRecognizedTextObservation.boundingBox` converted to CG points!) — so `target_text` auto-snaps both center `(x, y)` AND exact box `(width, height)`!
- Add `annotateScreen(_ params)` & `clearAnnotations()`:
  - Resolves any item specifying `target_text` into exact screen `CGRect` (with graceful fallback to provided `x, y, width, height`), dispatches to `ScreenAnnotator.shared.applyBotAnnotations(...)` on `@MainActor`, and returns resolved coordinates + `annotationCount` to the model!
- Add `captureAnnotatedContext(markRect: CGRect, strokePoints: [CGPoint], markKind: String)`:
  - Captures 1:1 logical screen (`1512×982`), composites a crisp magenta/coral highlight ring or freehand path onto a copy of the full-screen JPEG (so the LLM literally sees what the user circled!), AND produces a padded high-detail crop JPEG (e.g. `markRect.insetBy(dx: -80, dy: -60)` clipped to screen) so fine text is ultra-readable.

#### Updates to `AutobotBridge.swift` & `OptimusAutobotsApp.swift`
- Initialize `ScreenAnnotatorController` inside `AutobotBridge`, keep its active bot avatar/color/name synced with `selectedBot`, and wire inline question submission (`sendInlineAnnotationPrompt(...)`) to stream SSE replies directly into `commentBubble` AND append the completed turn to `messagesByBot[bot.id]`.
- Add a toggle in right inspector `Config -> Computer Use HUD`: **"Floating Mark & Ask button (`⌃⇧A`)"** (`show_annotation_dock`, default `true`) + a **"Mark Screen"** button right in the main app top bar for discoverability!

---

### 4.2 Optimus Harness (`optimus-ai/harness/optimus_harness/`)

#### `app.py` & `autobots.py`
- Extend `AutobotRunBody` in `app.py` with optional `annotation: dict[str, Any] | None = None` (fields: `fullImageBase64`, `cropImageBase64`, `mime`, `markKind`, `markRect`, `activeApp`, `screen`).
- Add `show_annotation_dock: bool = True` to `HudSettings` in `autobots.py`.
- Pass `initial_images` into BOTH `run_direct_multimodal_loop` (OpenAI Responses API: `input_text` + `input_image` with `detail: "original"` for full annotated screen + `detail: "high"` for tight crop!) AND `run_ollama_multimodal_loop` (Ollama `/api/chat`: `images: [full_b64, crop_b64]`) so **inline Mark & Ask questions work natively on GPT-6.3 Astra, GPT-5.4, AND local Ollama `qwen3.5:9b` / `qwen3-vl:8b` in 1 single turn (no extra screenshot round-trip needed!)**.
- Add **`desktop_annotate_screen`** and **`desktop_clear_annotations`** tools to `build_direct_tool_schemas` (included in **BOTH** native `computer` mode AND standard/Ollama function mode!) AND to `_build_tools` (Copilot SDK fallback), wired through `execute_tool` (non-mutating visual overlay — NEVER requires an approval gate and NEVER hides the user's screen with Takeover HUD, so the user stays in full control while pins/highlights appear!).
- Update system prompt in `autobots.py` so Autobots know:
  - Whenever the user asks *"find X"*, *"where is Y?"*, *"highlight ..."*, *"show me ..."*, *"mark ..."*, or *"pin ..."*, call `desktop_annotate_screen` with `pins` / `highlights` / `circles` / `arrows` (using `target_text` for labeled buttons/menus or exact `(x, y, width, height)` from a 1:1 screenshot!).
  - When answering an **inline screen mark** question, keep the reply crisp (2–5 sentences or tight bullets) so it fits cleanly inside the floating Figma/Miro comment bubble — and optionally drop helpful follow-up pins/arrows on screen if pointing the user to the fix!

#### `roadmap.md`
- Document Phase 2 (**v0.2.5 / Phase 2 — Live Screen Canvas, Inline Mark & Ask, and Guided Pins**) cleanly in `roadmap.md`.

---

## 5. Verification Plan
1. **Harness Unit Tests (`tests/test_autobots.py`):**
   - Test `desktop_annotate_screen` & `desktop_clear_annotations` are registered in both native OpenAI CUA and local Ollama schemas.
   - Test `POST /api/autobots/{bot_id}/run` accepts `annotation` payload and injects `input_image` into OpenAI Turn 1 AND `images` into Ollama Turn 1.
   - Test `desktop_annotate_screen` executes without requiring approval even in `auto_readonly` mode.
2. **Mac App Compilation & Live Deployment:**
   - Clean `build_app.sh` compile with `0` warnings / `0` errors (strictly zero `@State` macros).
   - Live bridge verification showing `"annotate_screen"` and `"clear_annotations"` in `GET /api/autobots/desktop` capabilities.
   - Live end-to-end verification testing `annotate_screen` (dropping a pin + highlight + arrow on screen and clearing it) and confirming zero crashes.

---

## 6. Calls Made by Builder (Confirm or Adjust)
- **Single-stroke auto-pop + `+ Mark`:** Lifting the mouse immediately pops the inline comment bubble (zero extra clicks), with a `+ Mark` button inside the bubble if you ever want to add a second circle/box to the same question.
- **Follow-up context & inline approvals:** Follow-up replies in the same bubble automatically re-attach the marked screen + crop + inline thread history, and guarded actions show compact inline Approve/Reject buttons right inside the bubble.
- **Main window `"Mark Screen"`:** Auto-hides the main window first so you can mark the app underneath cleanly; shares the single active-run lock so main chat and inline bubble never fight over your mouse.
- **SQLite history:** Saves inline question/reply text & tool pills into `optimus.db` cleanly without changing the SQLite schema (while keeping the annotated screenshot thumbnail live in-session).
- **Global shortcut:** `⌃⇧A` (`Control + Shift + A`) toggles Mark Mode alongside clicking the floating mini-button.
- **No approval prompt for visual overlays:** Bot highlights/pins/arrows are purely visual click-through overlays (they don't click or type anything), so they appear immediately without blocking on an Approve dialog, persisting until you click `Clear` (unless optional `ttl_seconds` is passed).
- **Zero Takeover HUD when only annotating:** Calling `desktop_annotate_screen` does NOT hide your workspace or hijack your pointer — it softly pops the pins/highlights right onto your live screen.
