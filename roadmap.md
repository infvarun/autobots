# Optimus Autobots — Product Roadmap

Bringing friendly, customizable AI teammates (**Autobots**) to **Pfizer Digital application development, maintenance, support, and operations**, built on top of Optimus.

---

## v0.1 — Foundation (Shipped)
- Optimus Harness (FastAPI + Copilot SDK + BYOK Ollama/enterprise gateway) with ServiceNow and Dynatrace ops tools
- Optimus Web Console with Prime mascot, team & app onboarding, app configuration canvas, and incident workspace
- Initial Autobots registry (up to 5 customizable bots per user), WebSocket desktop bridge, and human-in-the-loop approval gates

## v0.2 — Calm Desktop App & Soothing Computer-Use HUD (Current Release)
- **Sign in via Optimus Web:** one-click browser handoff (`optimus-autobots://auth`) that inherits your Optimus identity, teams, onboarded apps, and enterprise permissions—no duplicate auth setup in the desktop app
- **3-Pane Calm Desktop App (`Optimus Autobots.app`):**
  - Left rail with Optimus + up to 5 customizable Autobots
  - Clean center chat workspace with inline tool activity, screenshots, and approval gates
  - Collapsible right panel with `Activity` | `Config`, Routines, Computer status, and Computer Use HUD settings
- **Create new Bot Studio:** name, specialty, 14 distinct geometric/organic bot shapes with expressive eyes, and 11 color palettes
- **Soothing Computer-Use Takeover HUD:**
  - Automatically hides the main Autobot window while controlling the computer
  - Top-center floating Bot pill showing live action status + instant **Take Over** (`Esc` or click)
  - Soft breathing glow around the active browser window edge (or full screen edge)
  - Miro-style smooth gliding pointer with tiny Autobot name badge and gentle click ripples
- **Routines:** reusable one-click workflows for Pfizer Digital dev, maintenance, support, and operations

## v0.2.5 — Phase 2: Live Screen Annotations, Inline Mark & Ask, and Guided Pins (Current Release)
- **Draggable Floating Mark & Ask Mini-Button (`⌃⇧A`):** Always-available floating Autobot orb across all macOS Spaces with one-click draw mode and live pin counter + clear chip
- **Draw on Screen & Ask Inline (Figma/Miro Comments):** Circle, box, or drop a pin over any object, text, error, or chart on screen and pop a floating inline comment bubble right next to your mark — capturing both the annotated 1:1 full screen and a tight zoomed crop with multi-turn inline follow-ups and inline approval cards
- **Bot Highlights, Circles, Arrows & Labeled Pins (`desktop_annotate_screen`):** Click-through visual overlays let Autobots find features/buttons via Accessibility + Apple Vision OCR (`target_text`) or 1:1 coordinates and mark them with numbered Miro-style pins, glowing highlight boxes, circles, and curved arrows without hijacking your mouse
- **Multi-Engine & MCP Power:** Native Computer Use (`GPT-6.3 Astra`, `GPT-6.3 Astra Healthcare`, `GPT-5.4`, `GPT-5.5`), 100% local Ollama vision (`qwen3.5:9b`, `qwen3-vl:8b`), persistent SQLite chat history, and live `https://mcp.draw.io/mcp` editable diagram generation

## v0.3 — Voice & Meetings (Planned)
- **Live Voice Chat:** real-time full-duplex spoken conversation with your Autobots (selectable voices, push-to-talk or hands-free dictation right from the composer)
- **Add to Meeting:** invite an Autobot to Microsoft Teams / Zoom / WebEx war rooms and standups to pull live Dynatrace/ServiceNow context, capture incident timelines, and generate post-meeting action items and change drafts
- **Scheduled Background Routines:** cron-driven local/cloud routines (e.g., 8:00 AM pre-standup app health sweep, Friday change-window readiness report)

## v0.4 — Enterprise Scale & Deep Integrations (Planned)
- **Entra ID / SSO:** native enterprise OIDC token exchange between Optimus Web, Harness, and Desktop App
- **Live Enterprise Connectors:** production ServiceNow Table API, Dynatrace Environment API v2, GitHub Enterprise / Azure DevOps PR & pipeline checks, and Jira
- **Team-Shared Autobots & Skills Library:** publish approved routines and skills across Pfizer Digital support teams with lead-approved write/remediation gates and full audit logging
- **Cross-Platform Desktop Packaging:** notarized macOS `.dmg` and Windows `.msix` installers distributed directly from Optimus Web
