# Optimus Autobots — Windows 10/11 Porting Plan

> Bringing 100% feature parity of **Optimus Autobots** (v0.2.5 — Enterprise Desktop App, Soothing Takeover HUD, Native Computer Use, and Phase 2 Live Screen Annotations / Inline Mark & Ask) to **Windows 10 & Windows 11** for Pfizer Digital engineering, maintenance, support, and operations.

---

## 1. Executive Summary & What Already Works

Because Optimus Autobots uses an OS-agnostic HTTP + SSE + WebSocket architecture, **zero backend rewrite is needed**:

| Layer | Current Stack | Windows Portability |
|---|---|---|
| **Optimus Harness** (`harness/`) | Python 3.12 + FastAPI + SQLite (`optimus.db`) + OpenAI Responses API + Ollama + `draw.io` MCP | **Already cross-platform** — only minor OS-aware prompt hints (`Ctrl` vs `Cmd`, PowerShell/cmd vs zsh) needed in `autobot_engine.py` |
| **Optimus Web Console** (`optimus-console/`) | React + Vite + TypeScript | **Already cross-platform** — add Windows `.msix`/`.exe` download card alongside macOS `.zip` |
| **Desktop Bridge Protocol** (`/ws/autobot-desktop`) | JSON WebSocket (`hello`, `action`, `action_result`, `hud_start`, `hud_action`, `hud_end`, `cancel`) | **100% identical** — Windows client connects to the exact same endpoint |
| **Desktop Native Client** (`autobot-desktop/macos-app/`) | SwiftUI + AppKit (8 source files) | **Port target** → new `autobot-desktop/windows-app/` |

---

## 2. Architecture Choice

### Recommended: Native C# / WPF on `.NET 8` (`autobot-desktop/windows-app/`)
- **1-to-1 mirror of the macOS client:** Direct, zero-overhead access to Win32 `SendInput`, `UIAutomation`, `Windows.Media.Ocr`, DXGI screen capture, and transparent click-through `WS_EX_LAYERED | WS_EX_TRANSPARENT` overlay windows.
- **Enterprise-friendly packaging:** Single self-contained `.exe` (~25–35 MB) or signed `.msix` deployable via **Microsoft Intune / Software Center** without Node.js or Chromium bloat.
- **Rich Markdown & Enterprise UI:** Render `RichMarkdownView` natively via WPF `FlowDocument` / `Markdig.Wpf` (or embedded lightweight `WebView2` for pixel-identical shared CSS with Optimus Console).
- **Zero macOS TCC friction:** Normal non-admin Windows apps do **not** require repeated Accessibility or Screen Recording toggles after rebuilds.

### Alternative: Tauri 2 (Rust + React/TypeScript)
- Choose this only if you plan to **replace the native macOS Swift app too** and maintain a single unified UI codebase sharing components with `optimus-console/`.
- Native OS automation & click-through overlays still require platform-specific Rust/Win32 crates (`windows-rs`).

---

## 3. File-to-File Port Mapping (macOS → Windows WPF `.NET 8`)

| macOS Swift File | Windows C# Equivalent (`autobot-desktop/windows-app/`) | Responsibility |
|---|---|---|
| `OptimusAutobotsApp.swift` | `App.xaml.cs` + `MainWindow.xaml(.cs)` | 3-pane calm workspace, editorial reading column, quiet action trail, two-tier luminous composer, system tray icon, single-instance mutex |
| `AutobotBridge.swift` | `Services/AutobotBridge.cs` | REST client (`GET/POST/PATCH/DELETE /api/autobots*`), SSE chat stream parser, persistent `ClientWebSocket` bridge + auto-reconnect, Optimus Web OAuth callback (`optimus-autobots://auth`) |
| `DesktopActions.swift` | `Services/DesktopActions.cs` | All 24 desktop capabilities (input injection, DXGI screenshots, UIAutomation, OCR, file/clipboard/shell ops, app launch) |
| `TakeoverHUD.swift` | `Overlays/TakeoverHudOverlay.xaml(.cs)` | Auto-hide main window, top-center floating Bot pill + instant **Take Over** (`Esc` global hook), breathing window/screen edge glow, Miro-style gliding pointer + click ripples |
| `ScreenAnnotator.swift` | `Overlays/ScreenAnnotatorManager.cs` + 4 overlay windows | Floating draggable Mark & Ask mini-button (`Ctrl+Shift+A`), click-through bot annotation overlay (pins, boxes, circles, curved arrows), interactive freehand draw canvas, anchored inline comment bubble |
| `RichMarkdownView.swift` | `Controls/RichMarkdownView.xaml(.cs)` | Headings, styled pipe tables, inline monospace code pills, fenced code blocks with Copy, clickable links + bare URL detection, citation marker stripping (`【...】`), Light/Dark theme adaptation |
| `BotAvatarView.swift` | `Controls/BotAvatarControl.xaml(.cs)` | 14 vector `Path` avatar shapes + expressive animated eyes + 11 color palettes |
| `CreateBotSheet.swift` | `Views/CreateBotDialog.xaml(.cs)` | Bot Studio modal (create/edit name, role, avatar shape, color, model, safety policy) |
| `build_app.sh` | `build_windows.ps1` + GitHub Actions workflow | `dotnet publish -r win-x64 --self-contained`, icon embedding, Authenticode signing, `.msix` + portable `.zip` packaging |

---

## 4. Exact Capability & API Mapping (All 24 Capabilities)

The Windows client sends `"os": "Windows"`, `"osVersion": "11.0"` (or `Environment.OSVersion`), `"screen": "<logicalW>x<logicalH>"`, `"accessibility": true`, and the full 24-item `capabilities` list in its `hello` message:

### A. Vision & Screen Capture
- **`screenshot`** (full screen or region, 1:1 logical coordinate system):
  - **API:** `IDXGIOutputDuplication` (DXGI Desktop Duplication) with `BitBlt` GDI fallback; encode JPEG/PNG via `System.Drawing` / `SkiaSharp` / WIC.
  - **Critical requirement:** Declare `<dpiAwareness>PerMonitorV2</dpiAwareness>` in `app.manifest`. Normalize all reported screenshots and input coordinates to the exact same logical (or physical) coordinate space so 125% / 150% / 200% Windows display scaling never drifts click positions.
  - **Overlay cleanliness:** Hide the `TakeoverHUD` pointer/pill (or set `WDA_EXCLUDEFROMCAPTURE` via `SetWindowDisplayAffinity` on HUD windows!) so the AI sees a crystal-clear unobstructed screen — **Windows `WDA_EXCLUDEFROMCAPTURE` is actually cleaner than macOS hide/show flicker!**
- **Inline Mark & Ask Dual Capture (`fullImageBase64` + `cropImageBase64`):**
  - Capture raw desktop + composite user's vector mark onto the full image and generate a tight zoomed crop around `markRect` (matching `AnnotatedCapturePayload` verbatim).

### B. UI Inspection & Grounded Annotations
- **`inspect_ui` & `click_element`:**
  - **Primary:** **Windows UI Automation (`UIAutomationClient` / `IUIAutomation`)** — walks the focused window's automation tree (`ControlType`, `Name`, `AutomationId`, `BoundingRectangle`, `InvokePattern` / `ValuePattern`). Excels on Microsoft 365 (Excel, Outlook, Teams), Edge/Chrome (with accessibility enabled), WPF, WinUI, WinForms, and SAP GUI.
  - **Fallback OCR:** **`Windows.Media.Ocr.OcrEngine`** (built into Windows 10/11 via `Microsoft.Windows.SDK.Contracts`, zero extra downloads) for canvas apps, Citrix/RDP windows, and custom-drawn controls.
- **`annotate_screen` & `clear_annotations`:**
  - Resolve `target_text` using cached single-pass UIAutomation → `Windows.Media.Ocr` lookup (matching our macOS Phase 2 optimization), fall back to explicit `x`/`y`/`rect`, and render onto the click-through annotation layer (`pin`, `box`, `circle`, `arrow`, `highlight`, `spotlight`) with optional `ttl_seconds` and `replace`.

### C. Input Automation (Mouse & Keyboard)
- **`click`, `double_click`, `move`, `scroll`, `drag`, `draw_path`:**
  - **API:** Win32 `SendInput` (`INPUT_MOUSE` with `MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK | MOUSEEVENTF_MOVE`).
  - Smooth interpolated dragging (`MOUSEEVENTF_LEFTDOWN` → 12–24 interpolated `MOUSEEVENTF_MOVE` steps → `MOUSEEVENTF_LEFTUP`) with Miro pointer gliding hook (`onPointerTarget`) firing on every target.
  - Vertical & horizontal wheel via `MOUSEEVENTF_WHEEL` / `MOUSEEVENTF_HWHEEL`.
- **`type_text`:**
  - ASCII & Unicode typed reliably via `SendInput` (`KEYEVENTF_UNICODE` — supports full Unicode directly without needing keycode tables!) with clipboard (`Ctrl+V`) fallback for long multi-line blocks.
- **`hotkey`:**
  - Map normalized modifier names cleanly for Windows:
    - `ctrl` / `control` → `VK_CONTROL`
    - `cmd` / `command` / `meta` / `super` → `VK_LWIN` (or smart translation note in Harness prompt so models send `ctrl+c`, `ctrl+l`, `alt+tab`, `win+r` on Windows!)
    - `alt` / `opt` / `option` → `VK_MENU`
    - `shift` → `VK_SHIFT`
  - Support lone-modifier presses (e.g., `["win"]`) and standard combos (`["ctrl", "shift", "t"]`).

### D. Apps, Files, Clipboard, Notifications & Shell
- **`workspace_info`:** `GetForegroundWindow` + `GetWindowThreadProcessId` + `Process.ProcessName` + visible top-level windows via `EnumWindows`.
- **`open_app`:** Resolve via Start Menu / `AppPaths` registry / `ShellExecuteW`, bring to foreground cleanly (handling Windows foreground lock via `AttachThreadInput` + `SetForegroundWindow`), and optional `maximize` via `ShowWindow(hwnd, SW_MAXIMIZE)` (guarding against own PID).
- **`open_url`:** `Process.Start(new ProcessStartInfo(url) { UseShellExecute = true })`.
- **`clipboard_read` / `clipboard_write`:** WPF `Clipboard.GetText()` / `Clipboard.SetText()` on STA thread.
- **`list_files`, `read_file`, `write_file`:** Scoped to `Desktop`, `Downloads`, `Documents` (`Environment.SpecialFolder.*`) with path-traversal canonicalization (`Path.GetFullPath`).
- **`notify`:** Windows Toast Notification (`Microsoft.Toolkit.Uwp.Notifications`).
- **`run_command`:** `powershell.exe -NoProfile -NonInteractive -Command ...` (with timeout + stdout/stderr truncation, guarded by the bot's `safety_mode`).
- **`wait`:** Async cancellable delay.

---

## 5. Transparent Overlay Architecture (Takeover HUD + Phase 2 Annotator)

All overlay windows use native Win32 extended styles applied in `SourceInitialized` via `SetWindowLongPtr(hwnd, GWL_EXSTYLE, ...)`:

| Overlay Window | Win32 Extended Styles | Behavior |
|---|---|---|
| **1. Floating Mark & Ask Mini-Button** | `WS_EX_TOPMOST \| WS_EX_TOOLWINDOW \| WS_EX_NOACTIVATE` | Always-on-top draggable Autobot orb; shows live pin badge + one-click Clear; never steals focus or appears in `Alt+Tab` |
| **2. Bot Annotations Layer** (pins, boxes, circles, arrows) | `WS_EX_LAYERED \| WS_EX_TRANSPARENT \| WS_EX_TOPMOST \| WS_EX_TOOLWINDOW \| WS_EX_NOACTIVATE` | Full-screen click-through vector overlay (`AllowsTransparency="True"`, `Background="Transparent"`) |
| **3. Freehand Draw Canvas + Top Toolbar** | `WS_EX_TOPMOST \| WS_EX_TOOLWINDOW` (visible only during draw mode) | Captures mouse strokes (`Pen`, `Box`, `Arrow`, `Pin`), color picker, `Undo`, `Clear`, `Ask`, `Esc` to cancel |
| **4. Inline Comment Bubble** | `WS_EX_TOPMOST \| WS_EX_TOOLWINDOW` | Anchored right next to the user's mark (clamped inside work area avoiding Windows Taskbar on any edge); accepts keyboard focus for typing follow-up questions; renders `RichMarkdownView` + inline approval cards + **Open in Chat** |
| **5. Takeover HUD** (edge glow, Miro cursor, top pill) | Glow & cursor: `WS_EX_TRANSPARENT \| WS_EX_NOACTIVATE \| WDA_EXCLUDEFROMCAPTURE`; Top pill: clickable **Take Over** + low-level keyboard hook (`WH_KEYBOARD_LL`) for global `Esc` abort | Smoothly hides main window during execution, glides Miro cursor, auto-dodges top-center clicks |

**Global Shortcut:** Register `Ctrl+Shift+A` via Win32 `RegisterHotKey` to toggle Mark & Ask from any Windows app or virtual desktop.

---

## 6. Minor Harness Updates for Windows Parity (`harness/`)

Only 3 small, backward-compatible updates are needed in the Python Harness:

1. **OS-Aware System Prompt (`harness/optimus_harness/autobot_engine.py`):**
   - Read `desktop_bridge.host_info.get("os")` (`"Windows"` vs `"macOS"`).
   - When `"Windows"`, instruct models to use `Ctrl` shortcuts (`ctrl+c`, `ctrl+v`, `ctrl+l`, `alt+tab`, `win+r`) instead of `cmd+*`, PowerShell commands instead of bash/zsh, and Windows app names (`Calculator`, `Notepad`, `Microsoft Edge`, `Teams`, `Excel`).
2. **Protocol Registration & Auth Handoff (`optimus-autobots://auth`):**
   - Register per-user URI scheme in `HKCU\Software\Classes\optimus-autobots\shell\open\command` on first launch (no admin privileges needed) + forward incoming auth callback arguments to the running instance via Named Pipe (`OptimusAutobots.IPC`).
3. **Console Download Banner (`optimus-console/`):**
   - Detect `navigator.userAgent` (`Windows` vs `Mac`) and offer the matching installer (`Optimus-Autobots-Setup.msix` / `.zip` or `Optimus-Autobots-macOS.zip`).

---

## 7. Windows Enterprise Security & Edge Cases to Handle Up Front

1. **UIPI (User Interface Privilege Isolation):**
   - A standard non-admin process cannot inject `SendInput` into elevated ("Run as Administrator") windows or UAC secure desktops.
   - **Mitigation:** Detect when foreground window belongs to an elevated process (`OpenProcessToken` / `GetTokenInformation(TokenElevation)`) and surface a clear, friendly message in chat + HUD instead of silently failing clicks. For IT-deployed enterprise rollouts, sign the `.msix` with Pfizer's code-signing cert and optionally enable `uiAccess="true"` in `app.manifest` (installed under `Program Files`).
2. **Multi-Monitor & Mixed-DPI Scaling:**
   - Laptops docked to external 4K/1080p monitors frequently mix 150% + 100% scaling.
   - **Mitigation:** Use `PerMonitorV2` DPI awareness, map `SendInput` across `SM_XVIRTUALSCREEN` / `SM_YVIRTUALSCREEN` / `SM_CXVIRTUALSCREEN` / `SM_CYVIRTUALSCREEN`, and clamp inline bubbles to the monitor work area (`MonitorFromPoint` + `GetMonitorInfo.rcWork`).
3. **Windows Defender / SmartScreen:**
   - Unsigned executables trigger SmartScreen warnings.
   - **Mitigation:** Sign release artifacts with Pfizer Authenticode / Azure Trusted Signing cert and distribute via Microsoft Intune `.msix` / `.intunewin`.
4. **Citrix / Remote Desktop / Virtual Apps:**
   - UIAutomation trees are opaque inside Citrix/RDP; `Windows.Media.Ocr` + native vision (`GPT-6.3 Astra`) handles these seamlessly via 1:1 coordinate clicks and OCR `target_text` grounding.

---

## 8. Phased Implementation Roadmap (Estimated ~5–7 Days)

### Phase W1 — Core Shell, Bridge & Auth (Days 1–2)
- Scaffold `autobot-desktop/windows-app/` (`.NET 8` WPF + `app.manifest` with `PerMonitorV2`).
- Port `AutobotBridge.cs` (REST, SSE chat streaming, WebSocket bridge, SQLite history hydration, `optimus-autobots://auth` per-user URI handler + Named Pipe single-instance handoff).
- Port 3-pane `MainWindow.xaml` (left bot rail, 14 vector `BotAvatarControl` shapes, `CreateBotDialog`, collapsible `Activity | Config` right panel).

### Phase W2 — Enterprise UI & Rich Markdown (Day 2–3)
- Port `RichMarkdownView` (ATX headings, styled tables, tinted inline code pills, fenced code blocks with Copy, clickable links + bare URL detection, citation stripping, Light/Dark adaptive palette).
- Port borderless editorial chat stream, quiet collapsible action trail, and two-tier luminous composer card (`+` routines, live `✨ Model` picker, `🛡️ Safety` mode badge, `Mark Screen` icon, gradient Send / Stop).

### Phase W3 — Native Computer Use Engine (Days 3–4)
- Implement all 24 actions in `DesktopActions.cs`: DXGI/`BitBlt` screenshots, `SendInput` mouse/drag/scroll/Unicode typing/hotkeys, `IUIAutomation` tree inspection + `Windows.Media.Ocr`, `open_app`, files, clipboard, PowerShell `run_command`, toast notifications.
- Add OS-aware Windows prompt hints to `harness/optimus_harness/autobot_engine.py`.

### Phase W4 — Soothing Takeover HUD & Phase 2 Screen Annotator (Days 5–6)
- Build click-through `TakeoverHudOverlay` (`WDA_EXCLUDEFROMCAPTURE` edge glow, Miro gliding cursor + name badge + ripples, top-center Bot pill, global `Esc` abort hook).
- Build 4-window `ScreenAnnotatorManager`: floating draggable mini-button, global `Ctrl+Shift+A`, freehand draw canvas (`Pen`/`Box`/`Arrow`/`Pin`), click-through bot annotations (`desktop_annotate_screen` + `desktop_clear_annotations`), and anchored inline comment bubble with dual-image capture (`fullImageBase64` + `cropImageBase64`) + multi-turn follow-up.

### Phase W5 — Packaging, CI & Enterprise Verification (Day 7)
- Add `build_windows.ps1` + GitHub Actions `windows-latest` CI workflow producing signed `.msix` + portable `.zip`.
- Run full end-to-end verification suite on Windows 11 (100% and 150% DPI scaling):
  - Auth handoff from Edge → `optimus-autobots://auth`
  - `GPT-6.3 Astra` computer use across Edge, Calculator, Excel, Teams, and `draw.io` MCP
  - Live guided pins (`desktop_annotate_screen`) on Optimus Console & ServiceNow
  - Inline Mark & Ask (`Ctrl+Shift+A`) + multi-turn follow-up + Open in Chat
  - Local Ollama (`qwen3.5:9b`) vision loop on Windows GPU/CPU
  - UIPI elevation graceful fallback check
