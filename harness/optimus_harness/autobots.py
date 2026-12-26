"""Autobots: customizable desktop bots (up to 5) connected to Optimus via a live Desktop Bridge.

Supports:
- Up to 5 Autobots per user with 14 custom shapes, 11 color palettes, routines, and safety guardrails
- Sign-in & permission inheritance from Optimus Web (`/api/autobots/auth/*`)
- Computer Use HUD preferences (`/api/autobots/hud`)
- Live WebSocket Desktop Bridge + Takeover HUD telemetry (`hud_start`, `hud_action`, `hud_end`)
- Human-in-the-loop approval gates for guarded desktop actions
"""

from __future__ import annotations

import asyncio
import base64
import contextlib
import io
import json
import os
import secrets
import time
import uuid
from collections.abc import AsyncIterator, Callable
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Literal

import httpx
from copilot import define_tool
from copilot.session_events import SessionErrorData, SessionEvent, SessionIdleData
from fastapi import WebSocket
from pydantic import BaseModel, Field

from .autobot_db import AutobotChatDB
from .autobot_engine import (
    build_direct_tool_schemas,
    is_ollama_model,
    run_direct_multimodal_loop,
    run_ollama_multimodal_loop,
    run_ops_tool_direct,
    strip_ollama_prefix,
    supports_native_computer_tool,
)
from .autobot_mcp import DrawioMCPClient
from .autobot_memory import AutobotMemoryStore
from .config import HarnessConfig
from .sessions import HttpError, SessionManager, map_event, permission_policy
from .tools import OPS_TOOLS

MAX_AUTOBOTS = 5
MAX_QUICK_TASKS = 8
MAX_RUN_HISTORY = 40
APPROVAL_TIMEOUT_SECONDS = 180

BotColor = Literal[
    "black",
    "brown",
    "red",
    "orange",
    "amber",
    "green",
    "teal",
    "blue",
    "violet",
    "pink",
    "gray",
    # Backwards-compatible aliases
    "cyan",
    "emerald",
]
BotShape = Literal[
    # Signature animated mini-bot mascots
    "duo",
    "cyclops",
    "antenna",
    "monowheel",
    "tanker",
    # Legacy aliases kept for backwards compatibility with persisted configs
    "circle",
    "cloud",
    "square",
    "star4",
    "clover",
    "heart",
    "flower",
    "drop",
    "pill",
    "triangle",
    "house",
    "burst",
    "hex",
    "snow",
]
BotExpression = Literal["happy", "focused", "curious", "wink", "grin"]
SafetyMode = Literal["ask_all", "auto_readonly", "autonomous"]
ScheduleKind = Literal["manual", "interval", "daily", "weekdays", "weekly"]

WEEKDAY_NAMES = ("Mondays", "Tuesdays", "Wednesdays", "Thursdays", "Fridays", "Saturdays", "Sundays")

READ_ONLY_DESKTOP_ACTIONS = frozenset({
    "screenshot",
    "workspace_info",
    "inspect_ui",
    "wait",
    "clipboard_read",
    "list_files",
    "read_file",
    "annotate_screen",
    "clear_annotations",
})

COMPUTER_USE_ACTIONS = frozenset({
    "screenshot",
    "workspace_info",
    "inspect_ui",
    "click_element",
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
})


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


class AutobotCapabilities(BaseModel):
    screen_vision: bool = True
    computer_control: bool = True
    files_clipboard: bool = True
    shell_automation: bool = False
    optimus_ops: bool = True


class QuickTask(BaseModel):
    id: str = Field(default_factory=lambda: uuid.uuid4().hex[:8])
    label: str = Field(min_length=1, max_length=60)
    prompt: str = Field(min_length=1, max_length=1000)
    schedule: str | None = Field(default=None, max_length=60)
    enabled: bool = True
    schedule_kind: ScheduleKind = "manual"
    interval_minutes: int | None = Field(default=None, ge=1, le=10080)
    time_of_day: str | None = Field(default=None, max_length=8)  # "HH:MM" 24-hour local time
    weekday: int | None = Field(default=None, ge=0, le=6)        # 0=Mon .. 6=Sun
    last_scheduled_at: str | None = None


def format_routine_schedule(task: QuickTask) -> str:
    """Build a crisp human-readable schedule summary for display."""
    if task.schedule_kind == "manual":
        return "On demand"
    if not task.enabled:
        return "Paused"
    if task.schedule_kind == "interval":
        mins = task.interval_minutes or 60
        if mins >= 60 and mins % 60 == 0:
            hrs = mins // 60
            return f"Every {hrs} hr" if hrs == 1 else f"Every {hrs} hrs"
        return f"Every {mins} min"
    tod = (task.time_of_day or "09:00").strip()
    if task.schedule_kind == "daily":
        return f"Daily · {tod}"
    if task.schedule_kind == "weekdays":
        return f"Weekdays · {tod}"
    if task.schedule_kind == "weekly":
        wd = task.weekday if task.weekday is not None and 0 <= task.weekday <= 6 else 0
        return f"{WEEKDAY_NAMES[wd]} · {tod}"
    return task.schedule or "On demand"


def _parse_iso_utc(ts: str | None) -> datetime | None:
    if not ts:
        return None
    try:
        return datetime.fromisoformat(ts.replace("Z", "+00:00")).astimezone(timezone.utc)
    except Exception:
        return None


def is_routine_due(task: QuickTask, now_local: datetime) -> bool:
    """Return True if an enabled scheduled routine should trigger at now_local."""
    if not task.enabled or task.schedule_kind == "manual":
        return False

    now_utc = now_local.astimezone(timezone.utc) if now_local.tzinfo else now_local.replace(tzinfo=timezone.utc)
    last_utc = _parse_iso_utc(task.last_scheduled_at)

    if task.schedule_kind == "interval":
        mins = task.interval_minutes or 60
        if last_utc is None:
            return True
        return (now_utc - last_utc).total_seconds() >= mins * 60

    # Time-of-day schedules: daily, weekdays (Mon-Fri), weekly
    tod = (task.time_of_day or "").strip()
    parts = tod.split(":")
    if len(parts) != 2:
        return False
    try:
        hh, mm = int(parts[0]), int(parts[1])
    except ValueError:
        return False
    if not (0 <= hh <= 23 and 0 <= mm <= 59):
        return False

    wd = now_local.weekday()  # 0=Mon..6=Sun
    if task.schedule_kind == "weekdays" and wd > 4:
        return False
    if task.schedule_kind == "weekly":
        target_wd = task.weekday if task.weekday is not None else 0
        if wd != target_wd:
            return False

    scheduled_today = now_local.replace(hour=hh, minute=mm, second=0, microsecond=0)
    delta_sec = (now_local - scheduled_today).total_seconds()
    # Fire within a 2-minute catch-up window after scheduled HH:MM
    if not (0 <= delta_sec < 120):
        return False

    # Never fire twice on the same local calendar day
    if last_utc is not None:
        last_local = last_utc.astimezone(now_local.tzinfo) if now_local.tzinfo else last_utc.replace(tzinfo=None)
        if last_local.date() == now_local.date():
            return False

    return True


def _normalize_quick_tasks(tasks: list[QuickTask], existing: list[QuickTask] | None = None) -> list[QuickTask]:
    prev_map = {t.id: t for t in (existing or [])}
    out: list[QuickTask] = []
    for raw in tasks[:MAX_QUICK_TASKS]:
        t = raw if isinstance(raw, QuickTask) else QuickTask.model_validate(raw)
        prev = prev_map.get(t.id)
        last_at = t.last_scheduled_at or (prev.last_scheduled_at if prev else None)
        # Anchor newly enabled interval routines to "now" so saving doesn't fire immediately
        if t.schedule_kind == "interval" and t.enabled and last_at is None:
            last_at = _utc_now()
        if t.schedule_kind == "manual":
            last_at = None
        norm = t.model_copy(update={"last_scheduled_at": last_at})
        norm = norm.model_copy(update={"schedule": format_routine_schedule(norm)})
        out.append(norm)
    return out


class AutobotCreate(BaseModel):
    name: str = Field(min_length=1, max_length=40)
    role: str = Field(default="Pfizer Digital Assistant", min_length=1, max_length=90)
    color: BotColor = "blue"
    shape: BotShape = "duo"
    expression: BotExpression = "happy"
    model: str | None = Field(default=None, max_length=120)
    instructions: str = Field(default="", max_length=4000)
    capabilities: AutobotCapabilities = Field(default_factory=AutobotCapabilities)
    safety_mode: SafetyMode = "auto_readonly"
    quick_tasks: list[QuickTask] = Field(default_factory=list, max_length=MAX_QUICK_TASKS)


class AutobotUpdate(BaseModel):
    name: str | None = Field(default=None, min_length=1, max_length=40)
    role: str | None = Field(default=None, min_length=1, max_length=90)
    color: BotColor | None = None
    shape: BotShape | None = None
    expression: BotExpression | None = None
    model: str | None = Field(default=None, max_length=120)
    instructions: str | None = Field(default=None, max_length=4000)
    capabilities: AutobotCapabilities | None = None
    safety_mode: SafetyMode | None = None
    quick_tasks: list[QuickTask] | None = Field(default=None, max_length=MAX_QUICK_TASKS)


class AutobotConfig(BaseModel):
    id: str
    name: str
    role: str
    color: BotColor = "blue"
    shape: BotShape = "duo"
    expression: BotExpression = "happy"
    model: str | None = None
    instructions: str = ""
    capabilities: AutobotCapabilities = Field(default_factory=AutobotCapabilities)
    safety_mode: SafetyMode = "auto_readonly"
    quick_tasks: list[QuickTask] = Field(default_factory=list)
    created_at: str = Field(default_factory=_utc_now)
    updated_at: str = Field(default_factory=_utc_now)
    run_count: int = 0
    last_run_at: str | None = None


class HudSettings(BaseModel):
    auto_hide_window: bool = True
    edge_glow_enabled: bool = True
    edge_glow_target: Literal["browser", "screen"] = "browser"
    edge_glow_intensity: float = Field(default=0.78, ge=0.2, le=1.0)
    miro_pointer_enabled: bool = True
    animation_speed: Literal["soothing", "balanced", "snappy"] = "soothing"
    show_top_pill: bool = True
    show_annotation_dock: bool = False


class AnnotationContext(BaseModel):
    fullImageBase64: str | None = None
    cropImageBase64: str | None = None
    mime: str = "image/jpeg"
    markKind: str = "pen"
    markRect: dict[str, Any] | None = None
    activeApp: str | None = None
    screen: str | None = None
    threadHistory: list[dict[str, str]] = Field(default_factory=list)


def _supports_original_image_detail(model_id: str) -> bool:
    m = (model_id or "").strip().lower()
    return m.startswith(("gpt-6", "gpt-5", "gpt-4.1", "computer-use"))


def _build_annotation_inputs(
    prompt: str,
    annotation: AnnotationContext | None,
    model_id: str,
) -> tuple[str, list[dict[str, str]] | None]:
    if annotation is None:
        return prompt, None
    full_detail = "original" if _supports_original_image_detail(model_id) else "high"
    imgs: list[dict[str, str]] = []
    if annotation.fullImageBase64:
        imgs.append({
            "base64": annotation.fullImageBase64,
            "mime": annotation.mime or "image/jpeg",
            "detail": full_detail,
        })
    if annotation.cropImageBase64:
        imgs.append({
            "base64": annotation.cropImageBase64,
            "mime": annotation.mime or "image/jpeg",
            "detail": "high",
        })
    ctx_lines = [
        f"[INLINE SCREEN MARK QUESTION — app: {annotation.activeApp or 'Unknown'}, screen: {annotation.screen or '1512x982'}, mark: {annotation.markKind}, rect: {json.dumps(annotation.markRect or {})}]",
        "Attached image 1 is the full 1:1 screen with the user's bright mark drawn on it; image 2 is a zoomed crop of the marked region.",
    ]
    if annotation.threadHistory:
        prior = "\n".join(
            f"{t.get('role', 'user').title()}: {str(t.get('text', ''))[:400]}"
            for t in annotation.threadHistory[-6:]
        )
        ctx_lines.append(f"Previous messages in this inline comment bubble:\n{prior}")
    ctx_lines.append(f"User's question about the marked object/text:\n{prompt}")
    return "\n\n".join(ctx_lines), (imgs or None)


class OptimusAuthPermissions(BaseModel):
    optimus_ops: bool = True
    computer_use: bool = True
    files_clipboard: bool = True
    shell_automation: bool = True
    change_proposals: bool = True


class OptimusAuthCompleteBody(BaseModel):
    state: str = Field(min_length=4, max_length=80)
    user_name: str = Field(min_length=1, max_length=80)
    user_email: str = Field(min_length=3, max_length=120)
    user_initials: str = Field(min_length=1, max_length=4)
    team_name: str | None = None
    apps: list[str] = Field(default_factory=list, max_length=30)
    permissions: OptimusAuthPermissions = Field(default_factory=OptimusAuthPermissions)


class OptimusDesktopSession(BaseModel):
    signed_in: bool = False
    token: str | None = None
    user_name: str | None = None
    user_email: str | None = None
    user_initials: str | None = None
    team_name: str | None = None
    apps: list[str] = Field(default_factory=list)
    permissions: OptimusAuthPermissions = Field(default_factory=OptimusAuthPermissions)
    signed_in_at: str | None = None


class AutobotRunRecord(BaseModel):
    id: str
    bot_id: str
    bot_name: str
    bot_color: BotColor
    prompt: str
    outcome: str
    answer: str = ""
    tool_calls: int = 0
    started_at: str
    finished_at: str
    duration_ms: int = 0


class AutobotTemplate(BaseModel):
    key: str
    name: str
    role: str
    color: BotColor
    shape: BotShape
    expression: BotExpression
    instructions: str
    capabilities: AutobotCapabilities
    safety_mode: SafetyMode
    quick_tasks: list[QuickTask]


BOT_TEMPLATES: list[AutobotTemplate] = [
    AutobotTemplate(
        key="scout",
        name="Bumblebee",
        role="Support & Incident Triage",
        color="pink",
        shape="duo",
        expression="curious",
        instructions=(
            "You are Bumblebee, a calm Pfizer Digital support and incident triage Autobot connected to Optimus. "
            "Check ServiceNow incidents, Dynatrace problems, and the user's open browser/apps when asked, "
            "and summarize root causes and next steps cleanly."
        ),
        capabilities=AutobotCapabilities(
            screen_vision=True,
            computer_control=True,
            files_clipboard=True,
            shell_automation=True,
            optimus_ops=True,
        ),
        safety_mode="auto_readonly",
        quick_tasks=[
            QuickTask(
                id="qt-triage",
                label="Triage Clinical Supply Portal",
                prompt="Check active Dynatrace problems and ServiceNow incidents for Clinical Supply Portal, then summarize root cause and next steps.",
                schedule="On demand",
            ),
            QuickTask(
                id="qt-snap",
                label="Inspect current workspace",
                prompt="Take a screenshot, inspect my open apps and active window, and summarize what I am working on.",
                schedule="On demand",
            ),
            QuickTask(
                id="qt-docs",
                label="Open Optimus API docs",
                prompt="Open http://127.0.0.1:8787/docs in my browser and send a desktop notification when ready.",
                schedule="On demand",
            ),
        ],
    ),
    AutobotTemplate(
        key="ops",
        name="Ratchet",
        role="App Health & Maintenance",
        color="blue",
        shape="antenna",
        expression="focused",
        instructions=(
            "You are Ratchet, a Pfizer Digital application maintenance and operations Autobot. "
            "Monitor service health, upcoming change windows, and KB runbooks in Optimus, "
            "copying crisp status briefs to the clipboard or notifying the user on desktop."
        ),
        capabilities=AutobotCapabilities(
            screen_vision=True,
            computer_control=False,
            files_clipboard=True,
            shell_automation=True,
            optimus_ops=True,
        ),
        safety_mode="auto_readonly",
        quick_tasks=[
            QuickTask(
                id="qt-lims",
                label="Morning LabTrack health check",
                prompt="Check LabTrack LIMS health and upcoming ServiceNow changes, then send a macOS desktop notification with a one-line status.",
                schedule="Weekdays 8:30 AM",
            ),
            QuickTask(
                id="qt-brief",
                label="Draft exec status to clipboard",
                prompt="Check Clinical Supply Portal incidents and copy a crisp executive status update to my clipboard.",
                schedule="On demand",
            ),
        ],
    ),
    AutobotTemplate(
        key="builder",
        name="Wheeljack",
        role="Dev & Release Automation",
        color="teal",
        shape="monowheel",
        expression="grin",
        instructions=(
            "You are Wheeljack, a Pfizer Digital application development and release automation Autobot. "
            "Help organize local workspace files, generate release/maintenance checklists, and run safe developer checks."
        ),
        capabilities=AutobotCapabilities(
            screen_vision=False,
            computer_control=True,
            files_clipboard=True,
            shell_automation=True,
            optimus_ops=True,
        ),
        safety_mode="ask_all",
        quick_tasks=[
            QuickTask(
                id="qt-files",
                label="Audit Desktop & Downloads",
                prompt="List the recent files in my Desktop and Downloads folders and suggest a clean organization plan.",
                schedule="Fridays 4:00 PM",
            ),
            QuickTask(
                id="qt-note",
                label="Create release checklist note",
                prompt="Write a concise Pfizer Digital release readiness checklist markdown file to Desktop/release-checklist.md.",
                schedule="On demand",
            ),
        ],
    ),
    AutobotTemplate(
        key="scribe",
        name="Jazz",
        role="Ops Comms & Knowledge Scribe",
        color="violet",
        shape="cyclops",
        expression="wink",
        instructions=(
            "You are Jazz, a clear communications and knowledge-base Autobot. "
            "Turn incident findings, clipboard notes, and screen context into polished stakeholder updates and KB drafts."
        ),
        capabilities=AutobotCapabilities(
            screen_vision=True,
            computer_control=False,
            files_clipboard=True,
            shell_automation=False,
            optimus_ops=True,
        ),
        safety_mode="auto_readonly",
        quick_tasks=[
            QuickTask(
                id="qt-polish",
                label="Polish clipboard update",
                prompt="Read my clipboard, rewrite it into a crisp stakeholder update, and copy the polished version back to my clipboard.",
                schedule="On demand",
            ),
        ],
    ),
    AutobotTemplate(
        key="guardian",
        name="Ironhide",
        role="Change Guard & Watchdog",
        color="orange",
        shape="tanker",
        expression="focused",
        instructions=(
            "You are Ironhide, a reliable change-window and production operations watchdog Autobot. "
            "Verify active problems, high-risk changes, and local desktop tools before approving releases."
        ),
        capabilities=AutobotCapabilities(
            screen_vision=True,
            computer_control=False,
            files_clipboard=False,
            shell_automation=True,
            optimus_ops=True,
        ),
        safety_mode="auto_readonly",
        quick_tasks=[
            QuickTask(
                id="qt-watch",
                label="Active problem sweep",
                prompt="Check active Dynatrace problems across Clinical Supply Portal and LabTrack LIMS and notify me on desktop.",
                schedule="Hourly",
            ),
        ],
    ),
]


def _default_bots() -> list[AutobotConfig]:
    now = _utc_now()
    starter_keys = ("scout", "ops", "builder")
    bots: list[AutobotConfig] = []
    for tpl in BOT_TEMPLATES:
        if tpl.key in starter_keys:
            bots.append(
                AutobotConfig(
                    id=f"bot-{tpl.key}",
                    name=tpl.name,
                    role=tpl.role,
                    color=tpl.color,
                    shape=tpl.shape,
                    expression=tpl.expression,
                    instructions=tpl.instructions,
                    capabilities=tpl.capabilities.model_copy(),
                    safety_mode=tpl.safety_mode,
                    quick_tasks=[t.model_copy() for t in tpl.quick_tasks],
                    created_at=now,
                    updated_at=now,
                )
            )
    return bots


# ---- Desktop Companion WebSocket Bridge ------------------------------------


class DesktopBridge:
    """Manages a live WebSocket connection from the local `Optimus Autobots.app` desktop app."""

    def __init__(self) -> None:
        self._ws: WebSocket | None = None
        self._info: dict[str, Any] = {}
        self._connected_at: str | None = None
        self._last_seen: float = 0.0
        self._pending: dict[str, asyncio.Future[dict[str, Any]]] = {}

    @property
    def connected(self) -> bool:
        return self._ws is not None

    def status(self) -> dict[str, Any]:
        return {
            "connected": self._ws is not None,
            "hostname": self._info.get("hostname"),
            "os": self._info.get("os"),
            "osVersion": self._info.get("osVersion"),
            "screen": self._info.get("screen"),
            "accessibility": self._info.get("accessibility", False),
            "capabilities": self._info.get("capabilities", []),
            "connectedAt": self._connected_at,
        }

    async def send_hud(self, payload: dict[str, Any]) -> None:
        """Fire-and-forget visual HUD event to the connected desktop app."""
        if self._ws is None:
            return
        with contextlib.suppress(Exception):
            await self._ws.send_json(payload)

    async def attach(self, ws: WebSocket) -> None:
        await ws.accept()
        if self._ws is not None:
            with contextlib.suppress(Exception):
                await self._ws.close(code=1001, reason="Replaced by new desktop connection")
        self._ws = ws
        self._connected_at = _utc_now()
        self._last_seen = time.monotonic()
        try:
            while True:
                raw = await ws.receive_text()
                self._last_seen = time.monotonic()
                try:
                    msg = json.loads(raw)
                except json.JSONDecodeError:
                    continue
                kind = msg.get("type")
                if kind == "hello":
                    self._info = {
                        "hostname": msg.get("hostname"),
                        "os": msg.get("os"),
                        "osVersion": msg.get("osVersion"),
                        "screen": msg.get("screen"),
                        "accessibility": bool(msg.get("accessibility", False)),
                        "capabilities": msg.get("capabilities") or [],
                    }
                    await ws.send_json({"type": "hello_ack", "server": "optimus-harness", "ts": _utc_now()})
                elif kind == "pong":
                    continue
                elif kind == "result":
                    rid = msg.get("requestId")
                    fut = self._pending.pop(rid, None) if rid else None
                    if fut and not fut.done():
                        fut.set_result(msg)
        except Exception:
            pass
        finally:
            if self._ws is ws:
                self._ws = None
                self._connected_at = None
                for rid, fut in list(self._pending.items()):
                    if not fut.done():
                        fut.set_result({"ok": False, "error": "Desktop app disconnected during execution."})
                    self._pending.pop(rid, None)

    async def call_action(self, action: str, params: dict[str, Any], timeout: float = 45.0) -> dict[str, Any]:
        if self._ws is None:
            return {
                "ok": False,
                "error": "Optimus Autobots desktop app is offline. Open Optimus Autobots.app on your Mac.",
            }
        rid = uuid.uuid4().hex
        loop = asyncio.get_running_loop()
        fut: asyncio.Future[dict[str, Any]] = loop.create_future()
        self._pending[rid] = fut
        try:
            await self._ws.send_json({"type": "exec", "requestId": rid, "action": action, "params": params})
            return await asyncio.wait_for(fut, timeout=timeout)
        except asyncio.TimeoutError:
            self._pending.pop(rid, None)
            return {"ok": False, "error": f"Desktop action '{action}' timed out after {int(timeout)}s."}
        except Exception as exc:  # noqa: BLE001
            self._pending.pop(rid, None)
            return {"ok": False, "error": f"Desktop bridge error: {exc}"}


# ---- Desktop Tool Schemas --------------------------------------------------


class OpenAppParams(BaseModel):
    app_name: str = Field(description="Exact macOS application name, e.g. 'Surfshark', 'Safari', 'Notes', 'Calculator'")


class InspectUIParams(BaseModel):
    app_name: str | None = Field(
        default=None,
        description="Optional macOS app name to focus and inspect (e.g. 'Surfshark', 'Google Chrome'). Omit to inspect the frontmost app.",
    )


class ClickElementParams(BaseModel):
    label: str = Field(
        min_length=1,
        max_length=120,
        description="Visible text or button label to click, e.g. 'Quick Connect', 'Disconnect', 'Submit', 'Settings'",
    )
    app_name: str | None = Field(
        default=None,
        description="Optional macOS app name containing the button, e.g. 'Surfshark'",
    )


class WaitParams(BaseModel):
    seconds: float = Field(default=3.0, ge=0.5, le=15.0, description="Seconds to wait for an app or network action to finish")


class ScreenshotParams(BaseModel):
    question: str | None = Field(
        default=None,
        max_length=400,
        description=(
            "Specific visual question to answer from the live screenshot with exact screen (x, y) coordinates, "
            "e.g. 'List each sticky note center (x, y), whether any overlap, and whether connecting arrows are visible.'"
        ),
    )


class OpenUrlParams(BaseModel):
    url: str = Field(description="HTTP or HTTPS URL to open in the user's default browser")


class ClickParams(BaseModel):
    x: int = Field(ge=0, description="Horizontal screen coordinate in pixels")
    y: int = Field(ge=0, description="Vertical screen coordinate in pixels")


class DragParams(BaseModel):
    from_x: int = Field(ge=0, description="Start X coordinate in pixels")
    from_y: int = Field(ge=0, description="Start Y coordinate in pixels")
    to_x: int = Field(ge=0, description="End X coordinate in pixels")
    to_y: int = Field(ge=0, description="End Y coordinate in pixels")
    steps: int = Field(default=22, ge=6, le=60, description="Interpolation steps for smooth dragging/drawing")


class DrawPathParams(BaseModel):
    points: list[list[int]] = Field(
        min_length=2,
        max_length=60,
        description="Ordered list of [x, y] screen pixel coordinates to draw a continuous stroke through, e.g. [[300,250],[500,250],[500,320],[300,320]]",
    )
    close: bool = Field(default=False, description="Set true to close the shape back to the first point (e.g. a box or diamond)")


class TypeTextParams(BaseModel):
    text: str = Field(min_length=1, max_length=2000, description="Text to type into the currently focused window")


class HotkeyParams(BaseModel):
    keys: list[str] = Field(
        min_length=1,
        max_length=4,
        description="Keys to press together, e.g. ['command', 'space'] or ['command', 'c']",
    )


class ClipboardWriteParams(BaseModel):
    text: str = Field(max_length=16_000, description="Text to copy to the user's clipboard")


class ListFilesParams(BaseModel):
    folder: str = Field(
        default="Desktop",
        description="Folder to list: 'Desktop', 'Downloads', 'Documents', or a subfolder like 'Desktop/Autobots'",
    )
    limit: int = Field(default=30, ge=1, le=100)


class ReadFileParams(BaseModel):
    path: str = Field(description="Relative path under Desktop, Downloads, or Documents, e.g. 'Desktop/notes.md'")


class WriteFileParams(BaseModel):
    path: str = Field(description="Relative path under Desktop, Downloads, or Documents, e.g. 'Desktop/release-checklist.md'")
    content: str = Field(max_length=64_000, description="UTF-8 text or markdown content to write")


class NotifyParams(BaseModel):
    title: str = Field(min_length=1, max_length=80, description="Notification title")
    message: str = Field(min_length=1, max_length=240, description="Short notification body")


class ShellCommandParams(BaseModel):
    command: str = Field(min_length=1, max_length=1000, description="Shell command to execute on the user's desktop")


class AnnotateScreenParams(BaseModel):
    items: list[dict[str, Any]] = Field(min_length=1, max_length=12, description="Visual pins, highlight boxes, circles, or arrows to draw on screen")
    replace: bool = Field(default=True, description="Replace existing bot annotations on screen")
    ttl_seconds: float | None = Field(default=None, ge=1.0, le=300.0, description="Optional auto-clear seconds")


# ---- Autobot Manager -------------------------------------------------------


OPENAI_MODELS: list[dict[str, str]] = [
    {"id": "gpt-6.3-astra", "label": "GPT-6.3 Astra", "note": "Latest flagship · Computer Use & reasoning"},
    {"id": "gpt-6.3-astra-healthcare", "label": "GPT-6.3 Astra Healthcare", "note": "Healthcare / Pharma specialist"},
    {"id": "gpt-6.2-astra", "label": "GPT-6.2 Astra", "note": "Astra generation flagship"},
    {"id": "gpt-6.2-sol", "label": "GPT-6.2 Sol", "note": "Fast GPT-6.2 variant"},
    {"id": "gpt-5.5", "label": "GPT-5.5 (Computer Use)", "note": "Flagship reasoning + computer use"},
    {"id": "gpt-5.4", "label": "GPT-5.4 (Computer Use)", "note": "Native pixel-exact computer use"},
    {"id": "gpt-5.4-mini", "label": "GPT-5.4 mini (Fast CUA)", "note": "Fast native computer use"},
    {"id": "gpt-4.1", "label": "GPT-4.1", "note": "General tools & chat"},
    {"id": "gpt-4o", "label": "GPT-4o", "note": "Multimodal chat"},
    {"id": "o4-mini", "label": "o4-mini", "note": "Fast reasoning"},
]


_OLLAMA_CACHE: dict[str, Any] = {"ts": 0.0, "models": []}


def _ollama_base_url() -> str:
    return (os.environ.get("OLLAMA_BASE_URL") or "http://127.0.0.1:11434").rstrip("/")


def _format_ollama_option(name: str) -> tuple[int, dict[str, str]]:
    low = name.lower()
    if low.startswith("qwen3-vl"):
        return (0, {"id": f"ollama:{name}", "label": f"Ollama · {name} (Local CUA)", "note": "100% local · Vision + GUI grounding + tools"})
    if low.startswith("qwen3.5"):
        return (1, {"id": f"ollama:{name}", "label": f"Ollama · {name} (Local Vision)", "note": "100% local · Unified vision + ops + tools"})
    if any(low.startswith(p) for p in ("qwen2.5vl", "qwen2.5-vl", "minicpm-v", "ui-tars", "llava")):
        return (2, {"id": f"ollama:{name}", "label": f"Ollama · {name} (Local Vision)", "note": "100% local · Multimodal vision"})
    if low.startswith("qwen3"):
        return (3, {"id": f"ollama:{name}", "label": f"Ollama · {name} (Local Tools)", "note": "100% local · Fast ops & shell tools"})
    return (4, {"id": f"ollama:{name}", "label": f"Ollama · {name} (Local)", "note": "100% local via Ollama"})


def _discover_ollama_models(force: bool = False) -> list[dict[str, str]]:
    now = time.monotonic()
    if not force and (now - _OLLAMA_CACHE["ts"]) < 15.0:
        return list(_OLLAMA_CACHE["models"])
    found: list[tuple[int, dict[str, str]]] = []
    try:
        with httpx.Client(timeout=0.5) as client:
            r = client.get(f"{_ollama_base_url()}/api/tags")
            if r.status_code == 200:
                for item in r.json().get("models") or []:
                    name = str(item.get("name") or "").strip()
                    if name:
                        found.append(_format_ollama_option(name))
    except Exception:
        pass
    found.sort(key=lambda pair: (pair[0], pair[1]["id"]))
    models = [pair[1] for pair in found]
    _OLLAMA_CACHE["ts"] = now
    _OLLAMA_CACHE["models"] = models
    return list(models)


def _available_models(cfg: HarnessConfig, default_model: str) -> list[dict[str, str]]:
    if cfg.provider_label == "openai":
        models = list(OPENAI_MODELS)
    else:
        models = [{"id": default_model, "label": default_model, "note": cfg.provider_label}]
    if default_model and not any(m["id"] == default_model for m in models):
        models.insert(0, {"id": default_model, "label": default_model, "note": "Configured default"})
    # Append locally installed Ollama models side-by-side so any Autobot can switch to 100% local inference live
    for om in _discover_ollama_models():
        if not any(m["id"] == om["id"] for m in models):
            models.append(om)
    return models


def _add_coordinate_grid(img_b64: str, screen: str | None) -> tuple[str, str]:
    """Overlay a crisp screen-pixel coordinate grid onto a copy of the screenshot for Vision LLMs."""
    try:
        from PIL import Image, ImageDraw
    except Exception:
        return img_b64, "image/jpeg"

    try:
        raw = base64.b64decode(img_b64)
        img = Image.open(io.BytesIO(raw)).convert("RGBA")
        iw, ih = img.size
        sw, sh = iw, ih
        if screen and "x" in screen:
            parts = screen.lower().split("x")
            if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
                sw, sh = int(parts[0]), int(parts[1])

        overlay = Image.new("RGBA", (iw, ih), (0, 0, 0, 0))
        draw = ImageDraw.Draw(overlay)

        # Vertical grid lines every 100 screen px
        for sx in range(100, sw, 100):
            px = int(round(sx * iw / sw))
            major = (sx % 200 == 0)
            draw.line([(px, 0), (px, ih)], fill=(0, 210, 255, 115 if major else 55), width=1)
            if major:
                label = str(sx)
                draw.rectangle([(px - 14, 2), (px + 18, 16)], fill=(10, 12, 32, 210))
                draw.text((px - 11, 3), label, fill=(130, 240, 255, 255))

        # Horizontal grid lines every 100 screen px
        for sy in range(100, sh, 100):
            py = int(round(sy * ih / sh))
            major = (sy % 200 == 0)
            draw.line([(0, py), (iw, py)], fill=(0, 210, 255, 115 if major else 55), width=1)
            if major:
                label = str(sy)
                draw.rectangle([(2, py - 7), (32, py + 7)], fill=(10, 12, 32, 210))
                draw.text((4, py - 6), label, fill=(130, 240, 255, 255))

        out_img = Image.alpha_composite(img, overlay).convert("RGB")
        buf = io.BytesIO()
        out_img.save(buf, format="JPEG", quality=82)
        return base64.b64encode(buf.getvalue()).decode("ascii"), "image/jpeg"
    except Exception:
        return img_b64, "image/jpeg"


class AutobotManager:
    def __init__(self, cfg: HarnessConfig, sessions: SessionManager) -> None:
        self.cfg = cfg
        self.sessions = sessions
        self.bridge = DesktopBridge()
        self._bots_path: Path = cfg.data_dir / "autobots.json"
        self._runs_path: Path = cfg.data_dir / "autobot_runs.json"
        self._hud_path: Path = cfg.data_dir / "autobot_hud.json"
        self._auth_path: Path = cfg.data_dir / "autobot_auth.json"
        self._bots: list[AutobotConfig] = []
        self._runs: list[AutobotRunRecord] = []
        self._hud: HudSettings = HudSettings()
        self._auth_session: OptimusDesktopSession = OptimusDesktopSession()
        self._pending_auth_states: dict[str, dict[str, Any]] = {}
        self._approvals: dict[str, asyncio.Future[bool]] = {}
        self._active_runs: dict[str, Any] = {}
        self._cancel_events: dict[str, asyncio.Event] = {}
        self._scheduler_task: asyncio.Task[None] | None = None
        self.memory = AutobotMemoryStore(cfg.data_dir)
        self.chat_db = AutobotChatDB(cfg.data_dir)
        self.drawio_mcp = DrawioMCPClient()
        self.default_model: str = (os.environ.get("AUTOBOT_MODEL") or "").strip() or cfg.model
        self._load()
        self.chat_db.seed_from_runs_if_empty(self._runs)

    def _load(self) -> None:
        self.cfg.data_dir.mkdir(parents=True, exist_ok=True)
        if self._bots_path.exists():
            try:
                raw = json.loads(self._bots_path.read_text(encoding="utf-8"))
                self._bots = [AutobotConfig.model_validate(item) for item in raw][:MAX_AUTOBOTS]
            except Exception:
                self._bots = _default_bots()
                self._save_bots()
        else:
            self._bots = _default_bots()
            self._save_bots()

        if self._runs_path.exists():
            try:
                raw_runs = json.loads(self._runs_path.read_text(encoding="utf-8"))
                self._runs = [AutobotRunRecord.model_validate(item) for item in raw_runs][:MAX_RUN_HISTORY]
            except Exception:
                self._runs = []

        if self._hud_path.exists():
            with contextlib.suppress(Exception):
                self._hud = HudSettings.model_validate(json.loads(self._hud_path.read_text(encoding="utf-8")))

        if self._auth_path.exists():
            with contextlib.suppress(Exception):
                self._auth_session = OptimusDesktopSession.model_validate(
                    json.loads(self._auth_path.read_text(encoding="utf-8"))
                )

    def _save_bots(self) -> None:
        self.cfg.data_dir.mkdir(parents=True, exist_ok=True)
        self._bots_path.write_text(json.dumps([b.model_dump() for b in self._bots], indent=2), encoding="utf-8")

    def _save_runs(self) -> None:
        self.cfg.data_dir.mkdir(parents=True, exist_ok=True)
        self._runs_path.write_text(
            json.dumps([r.model_dump() for r in self._runs[:MAX_RUN_HISTORY]], indent=2),
            encoding="utf-8",
        )

    def _save_hud(self) -> None:
        self.cfg.data_dir.mkdir(parents=True, exist_ok=True)
        self._hud_path.write_text(json.dumps(self._hud.model_dump(), indent=2), encoding="utf-8")

    def _save_auth(self) -> None:
        self.cfg.data_dir.mkdir(parents=True, exist_ok=True)
        self._auth_path.write_text(json.dumps(self._auth_session.model_dump(), indent=2), encoding="utf-8")

    # ---- Auth handoff via Optimus Web --------------------------------------

    def start_web_auth(self, console_origin: str = "http://localhost:5173") -> dict[str, Any]:
        state = secrets.token_urlsafe(16)
        self._pending_auth_states[state] = {"created_at": time.time(), "completed": False}
        # Clean stale states older than 10 minutes
        cutoff = time.time() - 600
        for k, v in list(self._pending_auth_states.items()):
            if v["created_at"] < cutoff:
                self._pending_auth_states.pop(k, None)
        origin = console_origin.rstrip("/")
        return {"state": state, "webUrl": f"{origin}/?autobotAuth={state}"}

    def complete_web_auth(self, body: OptimusAuthCompleteBody) -> dict[str, Any]:
        entry = self._pending_auth_states.get(body.state)
        if not entry:
            # Allow direct handoff even if harness restarted mid-flow
            self._pending_auth_states[body.state] = {"created_at": time.time(), "completed": False}
            entry = self._pending_auth_states[body.state]
        self._auth_session = OptimusDesktopSession(
            signed_in=True,
            token=f"opt_{secrets.token_urlsafe(24)}",
            user_name=body.user_name.strip(),
            user_email=body.user_email.strip(),
            user_initials=body.user_initials.strip().upper(),
            team_name=body.team_name,
            apps=body.apps,
            permissions=body.permissions,
            signed_in_at=_utc_now(),
        )
        self._save_auth()
        entry["completed"] = True
        return self._auth_session.model_dump()

    def poll_web_auth(self, state: str) -> dict[str, Any]:
        entry = self._pending_auth_states.get(state)
        if entry and entry.get("completed") and self._auth_session.signed_in:
            return {"status": "authorized", "session": self._auth_session.model_dump()}
        return {"status": "pending"}

    def get_auth_session(self) -> dict[str, Any]:
        return self._auth_session.model_dump()

    def logout_auth(self) -> dict[str, Any]:
        self._auth_session = OptimusDesktopSession()
        self._save_auth()
        return self._auth_session.model_dump()

    # ---- HUD settings ------------------------------------------------------

    def get_hud(self) -> dict[str, Any]:
        return self._hud.model_dump()

    def update_hud(self, patch: dict[str, Any]) -> dict[str, Any]:
        merged = {**self._hud.model_dump(), **{k: v for k, v in patch.items() if v is not None}}
        self._hud = HudSettings.model_validate(merged)
        self._save_hud()
        return self._hud.model_dump()

    # ---- Bots CRUD ---------------------------------------------------------

    def list_payload(self) -> dict[str, Any]:
        return {
            "bots": [b.model_dump() for b in self._bots],
            "maxBots": MAX_AUTOBOTS,
            "defaultModel": self.default_model,
            "availableModels": _available_models(self.cfg, self.default_model),
            "provider": self.cfg.provider_label,
            "desktop": self.bridge.status(),
            "hud": self._hud.model_dump(),
            "auth": self._auth_session.model_dump(),
            "templates": [t.model_dump() for t in BOT_TEMPLATES],
        }

    def get_bot(self, bot_id: str) -> AutobotConfig:
        for b in self._bots:
            if b.id == bot_id:
                return b
        raise HttpError(404, f"Autobot '{bot_id}' not found")

    def create_bot(self, body: AutobotCreate) -> dict[str, Any]:
        if len(self._bots) >= MAX_AUTOBOTS:
            raise HttpError(409, f"Maximum of {MAX_AUTOBOTS} Autobots reached. Delete or customize an existing Autobot.")
        now = _utc_now()
        bot = AutobotConfig(
            id=f"bot-{uuid.uuid4().hex[:8]}",
            name=body.name.strip(),
            role=body.role.strip(),
            color=body.color,
            shape=body.shape,
            expression=body.expression,
            model=body.model,
            instructions=body.instructions.strip(),
            capabilities=body.capabilities,
            safety_mode=body.safety_mode,
            quick_tasks=_normalize_quick_tasks(body.quick_tasks),
            created_at=now,
            updated_at=now,
        )
        self._bots.append(bot)
        self._save_bots()
        return bot.model_dump()

    def update_bot(self, bot_id: str, body: AutobotUpdate) -> dict[str, Any]:
        bot = self.get_bot(bot_id)
        data = body.model_dump(exclude_none=True)
        if "name" in data:
            data["name"] = data["name"].strip()
        if "role" in data:
            data["role"] = data["role"].strip()
        if "instructions" in data:
            data["instructions"] = data["instructions"].strip()
        if "quick_tasks" in data:
            data["quick_tasks"] = _normalize_quick_tasks(body.quick_tasks or [], existing=bot.quick_tasks)
        updated = bot.model_copy(update={**data, "updated_at": _utc_now()})
        self._bots = [updated if b.id == bot_id else b for b in self._bots]
        self._save_bots()
        return updated.model_dump()

    # ---- Background Routine Scheduler --------------------------------------

    def start_scheduler(self) -> None:
        if self._scheduler_task is None or self._scheduler_task.done():
            self._scheduler_task = asyncio.create_task(self._scheduler_loop(), name="autobot-routine-scheduler")

    async def stop_scheduler(self) -> None:
        task = self._scheduler_task
        self._scheduler_task = None
        if task is not None and not task.done():
            task.cancel()
            with contextlib.suppress(asyncio.CancelledError, Exception):
                await task

    async def _scheduler_loop(self) -> None:
        while True:
            try:
                await asyncio.sleep(20)
                await self.check_and_run_due_routines()
            except asyncio.CancelledError:
                break
            except Exception:
                continue

    async def check_and_run_due_routines(self, now_local: datetime | None = None) -> int:
        """Execute any due scheduled routines (skips if another Autobot run is busy)."""
        if self._active_runs or self._cancel_events:
            return 0
        now = now_local or datetime.now().astimezone()
        triggered = 0
        for bot in list(self._bots):
            for idx, qt in enumerate(bot.quick_tasks):
                if not is_routine_due(qt, now):
                    continue
                if self._active_runs or self._cancel_events:
                    return triggered
                # Stamp before running so it cannot re-trigger while running
                qt_updated = qt.model_copy(update={"last_scheduled_at": _utc_now()})
                new_tasks = list(bot.quick_tasks)
                new_tasks[idx] = qt_updated
                bot_updated = bot.model_copy(update={"quick_tasks": new_tasks, "updated_at": _utc_now()})
                self._bots = [bot_updated if b.id == bot.id else b for b in self._bots]
                self._save_bots()
                triggered += 1
                final_answer = ""
                try:
                    async for ev in self.run_bot(bot.id, qt.prompt):
                        if ev.get("type") == "done":
                            final_answer = str(ev.get("answer") or "")
                except Exception as exc:
                    final_answer = f"Routine error: {exc}"
                await self.bridge.send_hud({
                    "type": "routine_finished",
                    "botId": bot.id,
                    "routineId": qt.id,
                    "label": qt.label,
                })
                if self.bridge.connected and final_answer:
                    snippet = final_answer.replace("\n", " ").strip()[:160]
                    with contextlib.suppress(Exception):
                        await self.bridge.call_action(
                            "notify",
                            {"title": f"{bot.name} · {qt.label}", "message": snippet},
                            timeout=10.0,
                        )
        return triggered

    def delete_bot(self, bot_id: str) -> bool:
        before = len(self._bots)
        self._bots = [b for b in self._bots if b.id != bot_id]
        if len(self._bots) == before:
            return False
        self._save_bots()
        return True

    def list_runs(self, bot_id: str | None = None) -> list[dict[str, Any]]:
        items = [r for r in self._runs if bot_id is None or r.bot_id == bot_id]
        return [r.model_dump() for r in items[:MAX_RUN_HISTORY]]

    def resolve_approval(self, approval_id: str, approved: bool) -> dict[str, Any]:
        fut = self._approvals.pop(approval_id, None)
        if not fut or fut.done():
            raise HttpError(404, "Approval request not found or already resolved")
        fut.set_result(approved)
        return {"approvalId": approval_id, "approved": approved}

    async def abort_run(self, run_id: str) -> bool:
        ev = self._cancel_events.get(run_id)
        if ev:
            ev.set()
        sess = self._active_runs.get(run_id)
        if not sess:
            return bool(ev)
        with contextlib.suppress(Exception):
            await sess.abort()
        return True

    def _needs_approval(self, bot: AutobotConfig, action: str) -> bool:
        # Pure click-through visual overlays never require approval in any safety mode
        if action in ("annotate_screen", "clear_annotations"):
            return False
        if bot.safety_mode == "autonomous":
            return False
        if bot.safety_mode == "ask_all":
            return True
        return action not in READ_ONLY_DESKTOP_ACTIONS

    def _effective_capabilities(self, bot: AutobotConfig) -> AutobotCapabilities:
        """Intersect bot capabilities with Optimus Web inherited permissions when signed in."""
        caps = bot.capabilities
        if not self._auth_session.signed_in:
            return caps
        perms = self._auth_session.permissions
        return AutobotCapabilities(
            screen_vision=caps.screen_vision and perms.computer_use,
            computer_control=caps.computer_control and perms.computer_use,
            files_clipboard=caps.files_clipboard and perms.files_clipboard,
            shell_automation=caps.shell_automation and perms.shell_automation,
            optimus_ops=caps.optimus_ops and perms.optimus_ops,
        )

    async def _analyze_screenshot(
        self,
        img_b64: str,
        mime: str,
        screen: str | None,
        question: str | None,
        model_id: str,
    ) -> str | None:
        """Analyze the screenshot with real multimodal Vision (direct OpenAI-compatible API call)."""
        base_url = (self.cfg.provider.get("base_url") or "").rstrip("/")
        if not base_url:
            return None
        headers: dict[str, str] = {"Content-Type": "application/json"}
        if self.cfg.provider.get("bearer_token"):
            headers["Authorization"] = f"Bearer {self.cfg.provider['bearer_token']}"
        elif self.cfg.provider.get("api_key"):
            headers["Authorization"] = f"Bearer {self.cfg.provider['api_key']}"

        vision_model = model_id
        if self.cfg.provider_label == "openai" and model_id.startswith("o"):
            vision_model = "gpt-4.1"

        gridded_b64, gridded_mime = _add_coordinate_grid(img_b64, screen)
        prompt = (
            f"You are the vision system for a macOS computer-use agent. The real screen size is {screen or 'unknown'}. "
            "A cyan coordinate grid in REAL macOS screen pixels (X along top, Y along left) is overlaid on this screenshot. "
            "Be 100% honest and factual about what you actually see — never assume something succeeded if it is not visible. "
            "Give exact (x, y) screen pixel coordinates read from the grid for key buttons, shapes, sticky notes, or empty canvas areas.\n\n"
            + (f"Specific question to answer: {question}" if question else "Describe the active window, its current visual state, and key clickable/draggable elements with their exact (x, y) coordinates.")
        )

        try:
            async with httpx.AsyncClient(timeout=25.0) as client:
                r = await client.post(
                    f"{base_url}/chat/completions",
                    headers=headers,
                    json={
                        "model": vision_model,
                        "max_tokens": 500,
                        "messages": [
                            {
                                "role": "user",
                                "content": [
                                    {"type": "text", "text": prompt},
                                    {
                                        "type": "image_url",
                                        "image_url": {
                                            "url": f"data:{gridded_mime};base64,{gridded_b64}",
                                            "detail": "high",
                                        },
                                    },
                                ],
                            }
                        ],
                    },
                )
                if r.status_code == 200:
                    data = r.json()
                    return data["choices"][0]["message"]["content"]
        except Exception:
            return None
        return None

    def _build_tools(
        self,
        bot: AutobotConfig,
        run_id: str,
        emit: Callable[[dict[str, Any]], None],
        hud_state: dict[str, bool],
        model_id: str,
    ) -> list:
        tools: list = []

        async def ensure_hud_active(label: str) -> None:
            if not hud_state["active"]:
                hud_state["active"] = True
                await self.bridge.send_hud({
                    "type": "hud_start",
                    "runId": run_id,
                    "botId": bot.id,
                    "botName": bot.name,
                    "botColor": bot.color,
                    "botShape": bot.shape,
                    "status": label,
                })

        async def guarded_exec(action: str, summary: str, params: dict[str, Any], risk: str = "medium") -> dict[str, Any]:
            if not self.bridge.connected:
                return {
                    "ok": False,
                    "error": "Optimus Autobots desktop app is offline. Open Optimus Autobots.app on your Mac.",
                }
            if self._needs_approval(bot, action):
                approval_id = f"apr-{uuid.uuid4().hex[:10]}"
                loop = asyncio.get_running_loop()
                fut: asyncio.Future[bool] = loop.create_future()
                self._approvals[approval_id] = fut
                emit({
                    "type": "approval_required",
                    "approvalId": approval_id,
                    "runId": run_id,
                    "botId": bot.id,
                    "action": action,
                    "risk": risk,
                    "summary": summary,
                    "arguments": params,
                })
                try:
                    approved = await asyncio.wait_for(fut, timeout=APPROVAL_TIMEOUT_SECONDS)
                except asyncio.TimeoutError:
                    self._approvals.pop(approval_id, None)
                    emit({"type": "approval_resolved", "approvalId": approval_id, "approved": False, "reason": "timeout"})
                    return {"ok": False, "error": "Approval request timed out. Do not retry without user confirmation."}
                emit({"type": "approval_resolved", "approvalId": approval_id, "approved": approved})
                if not approved:
                    return {"ok": False, "rejected": True, "error": "The user rejected this desktop action."}

            # Engage soothing Computer-Use Takeover HUD for desktop visual actions
            if action in COMPUTER_USE_ACTIONS:
                await ensure_hud_active(summary)
                hud_ev: dict[str, Any] = {
                    "type": "hud_action",
                    "runId": run_id,
                    "action": action,
                    "label": summary,
                }
                if "x" in params and "y" in params:
                    hud_ev["x"] = params["x"]
                    hud_ev["y"] = params["y"]
                await self.bridge.send_hud(hud_ev)

            res = await self.bridge.call_action(action, params)
            if res.get("ok") and isinstance(res.get("data"), dict) and res["data"].get("imageBase64"):
                img_b64 = res["data"].pop("imageBase64")
                mime = res["data"].get("mime", "image/jpeg")
                emit({
                    "type": "screenshot",
                    "runId": run_id,
                    "mime": mime,
                    "imageBase64": img_b64,
                    "width": res["data"].get("width"),
                    "height": res["data"].get("height"),
                    "activeApp": res["data"].get("activeApp"),
                    "capturedAt": _utc_now(),
                })
                vision_text = await self._analyze_screenshot(
                    img_b64=img_b64,
                    mime=mime,
                    screen=res["data"].get("screen"),
                    question=params.get("question"),
                    model_id=model_id,
                )
                if vision_text:
                    res["data"]["visualAnalysis"] = vision_text
            return res

        caps = self._effective_capabilities(bot)
        if caps.screen_vision:
            tools.append(
                define_tool(
                    "desktop_inspect_ui",
                    description=(
                        "Read all visible UI elements, buttons, text, and their (x, y) coordinates from the frontmost "
                        "or named macOS app using macOS Accessibility + Apple Vision OCR. Always use this to see what "
                        "is on screen or verify app status (e.g. whether a VPN says Connected)."
                    ),
                    params_type=InspectUIParams,
                    handler=lambda p, _inv: guarded_exec(
                        "inspect_ui",
                        f"Reading UI of {p.app_name or 'active app'}…",
                        {"app_name": p.app_name} if p.app_name else {},
                        risk="low",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_screenshot",
                    description=(
                        "Capture a live screenshot of the user's Mac desktop and run real high-detail Vision analysis "
                        "with an exact macOS screen-pixel coordinate grid. Pass a specific `question` to check visual "
                        "status (e.g. VPN Connected icon, sticky note positions, whether arrows exist) and get exact (x, y) coordinates."
                    ),
                    params_type=ScreenshotParams,
                    handler=lambda p, _inv: guarded_exec(
                        "screenshot",
                        "Inspecting live screen with Vision…",
                        {"question": p.question} if p.question else {},
                        risk="low",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_workspace_info",
                    description="Inspect the user's Mac: frontmost app, active window title, running apps, battery/uptime, and screen size.",
                    handler=lambda _inv: guarded_exec("workspace_info", "Inspecting open apps & windows…", {}, risk="low"),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_annotate_screen",
                    description="Draw click-through pins with labels, highlight boxes, circles, or arrows directly on top of the user's screen.",
                    params_type=AnnotateScreenParams,
                    handler=lambda p, _inv: guarded_exec(
                        "annotate_screen",
                        f"Marking {len(p.items)} item(s) on screen…",
                        {"items": p.items, "replace": p.replace, **({"ttl_seconds": p.ttl_seconds} if p.ttl_seconds else {})},
                        risk="low",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_clear_annotations",
                    description="Clear all bot pins, highlight boxes, circles, and arrows currently drawn on screen.",
                    handler=lambda _inv: guarded_exec("clear_annotations", "Clearing screen annotations…", {}, risk="low"),
                    skip_permission=True,
                )
            )

        if caps.computer_control:
            tools.append(
                define_tool(
                    "desktop_click_element",
                    description=(
                        "Find and click a visible button, link, or UI control by its text label (e.g. 'Quick Connect', "
                        "'Disconnect', 'Sign In') using macOS Accessibility + Apple Vision OCR. Prefer this over "
                        "desktop_click whenever you know the button's label."
                    ),
                    params_type=ClickElementParams,
                    handler=lambda p, _inv: guarded_exec(
                        "click_element",
                        f"Clicking '{p.label}'" + (f" in {p.app_name}" if p.app_name else "") + "…",
                        {"label": p.label, **({"app_name": p.app_name} if p.app_name else {})},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_wait",
                    description="Pause briefly (1-10s) while an app finishes loading or connecting before inspecting UI again.",
                    params_type=WaitParams,
                    handler=lambda p, _inv: guarded_exec(
                        "wait",
                        f"Waiting {p.seconds:g}s…",
                        {"seconds": p.seconds},
                        risk="low",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_open_app",
                    description="Open or focus a macOS application by name (e.g. Safari, Notes, Calculator, Calendar).",
                    params_type=OpenAppParams,
                    handler=lambda p, _inv: guarded_exec(
                        "open_app",
                        f"Opening {p.app_name}…",
                        {"app_name": p.app_name},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_open_url",
                    description="Open an HTTP/HTTPS URL in the user's default browser.",
                    params_type=OpenUrlParams,
                    handler=lambda p, _inv: guarded_exec(
                        "open_url",
                        f"Opening {p.url}…",
                        {"url": p.url},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_click",
                    description="Click at screen coordinates (x, y) on the user's desktop.",
                    params_type=ClickParams,
                    handler=lambda p, _inv: guarded_exec(
                        "click",
                        f"Clicking at ({p.x}, {p.y})…",
                        {"x": p.x, "y": p.y},
                        risk="high",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_double_click",
                    description="Double-click at screen coordinates (x, y), e.g. to edit text inside a Freeform shape or sticky note.",
                    params_type=ClickParams,
                    handler=lambda p, _inv: guarded_exec(
                        "double_click",
                        f"Double-clicking at ({p.x}, {p.y})…",
                        {"x": p.x, "y": p.y},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_drag",
                    description="Smoothly press, drag, and release the mouse from (from_x, from_y) to (to_x, to_y) — use to move shapes/sticky notes, draw lines/arrows, or drag sliders.",
                    params_type=DragParams,
                    handler=lambda p, _inv: guarded_exec(
                        "drag",
                        f"Dragging ({p.from_x},{p.from_y}) -> ({p.to_x},{p.to_y})…",
                        {"from_x": p.from_x, "from_y": p.from_y, "to_x": p.to_x, "to_y": p.to_y, "steps": p.steps},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_draw_path",
                    description="Draw a continuous smooth mouse stroke through a list of [x, y] screen points (with optional close=true for boxes/diamonds). Great for drawing diagrams or arrows on a canvas like Freeform.",
                    params_type=DrawPathParams,
                    handler=lambda p, _inv: guarded_exec(
                        "draw_path",
                        f"Drawing path ({len(p.points)} points)…",
                        {"points": p.points, "close": p.close},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_type_text",
                    description="Type text into the currently focused desktop window.",
                    params_type=TypeTextParams,
                    handler=lambda p, _inv: guarded_exec(
                        "type_text",
                        f"Typing ({len(p.text)} chars)…",
                        {"text": p.text},
                        risk="high",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_press_hotkey",
                    description="Press a macOS keyboard shortcut, e.g. ['command', 'space'] or ['command', 'c'].",
                    params_type=HotkeyParams,
                    handler=lambda p, _inv: guarded_exec(
                        "hotkey",
                        f"Pressing {' + '.join(p.keys)}…",
                        {"keys": p.keys},
                        risk="high",
                    ),
                    skip_permission=True,
                )
            )

        if caps.files_clipboard:
            tools.append(
                define_tool(
                    "desktop_clipboard_read",
                    description="Read the current text contents of the user's macOS clipboard.",
                    handler=lambda _inv: guarded_exec("clipboard_read", "Reading clipboard…", {}, risk="low"),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_clipboard_write",
                    description="Write text to the user's macOS clipboard so they can paste it anywhere.",
                    params_type=ClipboardWriteParams,
                    handler=lambda p, _inv: guarded_exec(
                        "clipboard_write",
                        f"Copying {len(p.text)} chars to clipboard…",
                        {"text": p.text},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_list_files",
                    description="List recent files in Desktop, Downloads, or Documents.",
                    params_type=ListFilesParams,
                    handler=lambda p, _inv: guarded_exec(
                        "list_files",
                        f"Listing ~/{p.folder}…",
                        {"folder": p.folder, "limit": p.limit},
                        risk="low",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_read_file",
                    description="Read a text or markdown file under Desktop, Downloads, or Documents.",
                    params_type=ReadFileParams,
                    handler=lambda p, _inv: guarded_exec(
                        "read_file",
                        f"Reading ~/{p.path}…",
                        {"path": p.path},
                        risk="low",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_write_file",
                    description="Create or update a text/markdown file under Desktop, Downloads, or Documents.",
                    params_type=WriteFileParams,
                    handler=lambda p, _inv: guarded_exec(
                        "write_file",
                        f"Writing ~/{p.path}…",
                        {"path": p.path, "content": p.content},
                        risk="medium",
                    ),
                    skip_permission=True,
                )
            )

        if caps.shell_automation:
            tools.append(
                define_tool(
                    "desktop_notify",
                    description="Display a native macOS desktop notification banner to the user.",
                    params_type=NotifyParams,
                    handler=lambda p, _inv: guarded_exec(
                        "notify",
                        f"Sending notification: '{p.title}'",
                        {"title": p.title, "message": p.message},
                        risk="low",
                    ),
                    skip_permission=True,
                )
            )
            tools.append(
                define_tool(
                    "desktop_run_command",
                    description="Run a shell command on the user's Mac (20s timeout, stdout/stderr captured).",
                    params_type=ShellCommandParams,
                    handler=lambda p, _inv: guarded_exec(
                        "run_command",
                        f"Running `{p.command}`",
                        {"command": p.command},
                        risk="high",
                    ),
                    skip_permission=True,
                )
            )

        if caps.optimus_ops:
            tools.extend(OPS_TOOLS)

        return tools

    def _build_system_prompt(self, bot: AutobotConfig, prompt: str = "", model_id: str = "") -> tuple[str, str]:
        desktop = self.bridge.status()
        screen_str = desktop.get("screen") or "1512x982"
        host_line = (
            f"Connected desktop: {desktop['hostname']} ({desktop['os']} {desktop['osVersion'] or ''}, "
            f"exact logical screen {screen_str})."
            if desktop["connected"]
            else "Desktop app is currently OFFLINE."
        )
        auth_line = ""
        if self._auth_session.signed_in:
            apps_str = ", ".join(self._auth_session.apps) if self._auth_session.apps else "none selected"
            auth_line = (
                f"Signed in via Optimus as {self._auth_session.user_name} ({self._auth_session.user_email}). "
                f"Team: {self._auth_session.team_name or 'General'}. Onboarded apps: {apps_str}."
            )
        memory_block = self.memory.format_context(bot.id, prompt)
        identity = (
            f"You are {bot.name}, a fast, autonomous Pfizer Digital Autobot connected to Optimus for "
            f"application dev, maintenance, support, and operations. Your specialty: {bot.role}."
        )
        native_cua = supports_native_computer_tool(model_id or bot.model or self.default_model)
        vision_lines = (
            [
                f"- You have OpenAI's NATIVE pixel-exact `computer` tool on this {screen_str} macOS screen. Every screenshot returned by `computer` is at exact 1:1 logical display pixels ({screen_str}) — pixel (x, y) IS the exact macOS screen coordinate!",
                "- When asked to use a specific macOS app (e.g. Freeform, Surfshark, GarageBand, Calculator, Safari), call `desktop_open_app` first and confirm `focused: true` (or check the screenshot to confirm the app is actually in front!).",
                "- Keep each `computer` call focused and verified (1–6 closely related actions at a time, e.g. click + type + Escape, OR drag 1–2 notes, then inspect the returned screenshot!). NEVER emit 15–30 blind clicks/keystrokes in one turn without visually checking the screen in between.",
            ]
            if native_cua
            else [
                "- You have DIRECT NATIVE VISION: every `desktop_screenshot` (and `desktop_batch` with `capture_after=true`) returns the live screenshot overlaid with a cyan macOS screen-pixel coordinate grid (X along top, Y along left).",
                "- ALWAYS prefer `desktop_click_element(label='<visible text>')` over guessing raw `desktop_click(x, y)` whenever a button, dialog option, or menu item has visible text (e.g. 'Decide later', 'Arrange', 'Insert', 'Advanced', 'Mermaid', 'Quick Connect') — it uses macOS Accessibility + Apple Vision OCR to hit the exact button center on the first click!",
                "- Never repeat the same failing coordinate click twice; if a click doesn't change the screen, use `desktop_click_element`, `desktop_inspect_ui`, or a keyboard shortcut instead.",
                "- Use `desktop_batch` whenever doing multiple UI steps so they execute in ONE turn instead of slow round trips.",
            ]
        )
        instructions = "\n\n".join(
            part
            for part in [
                bot.instructions or f"Help the user with Pfizer Digital tasks in your role as {bot.role}.",
                auth_line,
                host_line,
                memory_block,
                "Execution principles (be fast, decisive, autonomous, and visually accurate):",
                "- NEVER stop mid-task to ask the user 'Would you like me to continue?', 'Please confirm', 'Should I resize the window?', or 'Please open the app'. Act immediately and finish the ENTIRE requested task before replying!",
                *vision_lines,
                "- Verify your finished result visually on the latest screenshot before replying. STRICT HONESTY RULE: look closely at the actual pixels — NEVER claim notes are separated or arrows are drawn unless you literally see non-overlapping notes AND visible arrows in the pixels!",
                "- SCREEN ANNOTATIONS & GUIDED PINS (`desktop_annotate_screen`): Whenever the user asks to FIND a feature/button, SHOW where something is, HIGHLIGHT objects/text/errors, CIRCLE something, or PIN & LABEL steps on screen, inspect the screen first (if you don't already have it) and call `desktop_annotate_screen` with crisp `pin` (with `number` + short `label`), `highlight`, `circle`, or `arrow` items! Pass `target_text` for labeled buttons/menus to auto-snap dead-center, or exact 1:1 pixel coordinates. Remember: annotations are click-through overlays, so do NOT click/hijack the user's mouse when they only asked you to find/highlight/show something!",
                "- INLINE SCREEN-MARK QUESTIONS: When the user marks an object/text on screen and asks a question inline (marked screenshot + zoomed crop attached), inspect the highlighted mark carefully, answer crisply in 2–5 sentences or short bullets so it reads cleanly inside the floating comment bubble, and optionally drop follow-up `desktop_annotate_screen` pins/arrows if pointing them to the next step.",
                "- For ANY flowchart, architecture diagram, sequence diagram, ER diagram, or draw.io request: IMMEDIATELY call `drawio_create_diagram(mermaid=..., open_in_browser=true)` (powered by official https://mcp.draw.io/mcp) — it lays out, styles, and auto-opens an editable draw.io diagram in 1 second with zero manual dragging! Include the returned `editUrl` in your final reply.",
                "- For Freeform boards (only when the user specifically asks for Apple Freeform): pass `maximize: true` to `desktop_open_app('Freeform', maximize=true)` so the canvas fills the screen and clicks never hit outside the window.",
                "- When you discover a useful user preference or app technique, save it with `memory_remember` or `playbook_learn`.",
                "- If the user rejects an approval request, respect that immediately and explain what you skipped.",
                "- Reply crisply in short Markdown once the task is genuinely complete.",
            ]
            if part
        )
        return identity, instructions

    def _inference_for(self, model_id: str) -> dict[str, Any]:
        inference: dict[str, Any] = {"default_provider": "byok", "providers": [self.cfg.provider]}
        if self.cfg.context_tokens:
            out = min(self.cfg.max_output_tokens, self.cfg.context_tokens // 4)
            inference["models"] = [{
                "id": model_id,
                "provider": "byok",
                "max_context_window_tokens": self.cfg.context_tokens,
                "max_prompt_tokens": self.cfg.context_tokens - out,
                "max_output_tokens": out,
            }]
        return inference

    async def _run_direct_openai(
        self,
        bot: AutobotConfig,
        model_id: str,
        run_id: str,
        prompt: str,
        identity: str,
        instructions: str,
        hud_state: dict[str, bool],
        annotation: AnnotationContext | None = None,
    ) -> AsyncIterator[dict[str, Any]]:
        """Direct native multimodal loop supporting OpenAI (`gpt-5.4`/`gpt-5.5` CUA & `gpt-4.1`) AND local Ollama (`ollama:...`)."""
        use_ollama = is_ollama_model(model_id)
        api_key = self.cfg.provider.get("bearer_token") or self.cfg.provider.get("api_key") or ""
        base_url = self.cfg.provider.get("base_url") or "https://api.openai.com/v1"
        caps = self._effective_capabilities(bot)
        native_computer = (not use_ollama) and supports_native_computer_tool(model_id) and caps.screen_vision and caps.computer_control
        tool_schemas = build_direct_tool_schemas(caps, native_computer=native_computer)
        cancel_ev = asyncio.Event()
        self._cancel_events[run_id] = cancel_ev

        extra_events: asyncio.Queue[dict[str, Any]] = asyncio.Queue()

        def emit_extra(ev: dict[str, Any]) -> None:
            extra_events.put_nowait(ev)

        async def ensure_hud(label: str) -> None:
            if not hud_state["active"]:
                hud_state["active"] = True
                await self.bridge.send_hud({
                    "type": "hud_start",
                    "runId": run_id,
                    "botId": bot.id,
                    "botName": bot.name,
                    "botColor": bot.color,
                    "botShape": bot.shape,
                    "status": label,
                })

        async def request_approval_if_needed(action: str, summary: str, args: dict[str, Any], risk: str) -> dict[str, Any] | None:
            if not self._needs_approval(bot, action):
                return None
            approval_id = f"apr-{uuid.uuid4().hex[:10]}"
            loop = asyncio.get_running_loop()
            fut: asyncio.Future[bool] = loop.create_future()
            self._approvals[approval_id] = fut
            emit_extra({
                "type": "approval_required",
                "approvalId": approval_id,
                "runId": run_id,
                "botId": bot.id,
                "action": action,
                "risk": risk,
                "summary": summary,
                "arguments": args,
            })
            try:
                approved = await asyncio.wait_for(fut, timeout=APPROVAL_TIMEOUT_SECONDS)
            except asyncio.TimeoutError:
                self._approvals.pop(approval_id, None)
                emit_extra({"type": "approval_resolved", "approvalId": approval_id, "approved": False, "reason": "timeout"})
                return {"ok": False, "error": "Approval request timed out."}
            emit_extra({"type": "approval_resolved", "approvalId": approval_id, "approved": approved})
            if not approved:
                return {"ok": False, "rejected": True, "error": "The user rejected this desktop action."}
            return None

        async def capture_for_vision(*, exact_logical: bool = False) -> tuple[dict[str, Any], dict[str, str] | None]:
            params = {"exact_logical": True, "skip_ocr": True} if exact_logical else {}
            res = await self.bridge.call_action("screenshot", params)
            if res.get("ok") and isinstance(res.get("data"), dict) and res["data"].get("imageBase64"):
                img_b64 = res["data"].pop("imageBase64")
                mime = res["data"].get("mime", "image/jpeg")
                screen = res["data"].get("screen")
                emit_extra({
                    "type": "screenshot",
                    "runId": run_id,
                    "mime": mime,
                    "imageBase64": img_b64,
                    "width": res["data"].get("width"),
                    "height": res["data"].get("height"),
                    "activeApp": res["data"].get("activeApp"),
                    "capturedAt": _utc_now(),
                })
                if exact_logical:
                    # Native Computer Use (GPT-5.4/5.5) uses raw 1:1 logical pixels without any grid overlay
                    return res, {"base64": img_b64, "mime": mime}
                gridded_b64, gridded_mime = _add_coordinate_grid(img_b64, screen)
                return res, {"base64": gridded_b64, "mime": gridded_mime}
            return res, None

        async def execute_computer_actions(actions: list[dict[str, Any]]) -> dict[str, Any]:
            if not self.bridge.connected:
                return {"ok": False, "error": "Optimus Autobots desktop app is offline. Open Optimus Autobots.app on your Mac."}

            mutating = [a for a in actions if str(a.get("type") or "") not in ("screenshot", "wait")]
            if mutating:
                desc = ", ".join(dict.fromkeys(str(a.get("type") or "action") for a in mutating))
                rejected = await request_approval_if_needed("computer", f"Computer actions: {desc}", {"actions": mutating}, "medium")
                if rejected:
                    return rejected

            summary_label = f"Controlling screen ({len(actions)} step{'s' if len(actions) != 1 else ''})…"
            await ensure_hud(summary_label)

            executed = 0
            did_mutate = False
            for idx, act in enumerate(actions):
                if cancel_ev.is_set():
                    break
                kind = str(act.get("type") or "").lower()
                if kind == "screenshot":
                    executed += 1
                    continue

                did_mutate = True
                bridge_action: str | None = None
                bridge_params: dict[str, Any] = {}
                hud_label = f"{kind.replace('_', ' ').title()} ({idx + 1}/{len(actions)})"
                hud_x = act.get("x")
                hud_y = act.get("y")

                if kind == "click":
                    bridge_action = "click"
                    bridge_params = {"x": act.get("x"), "y": act.get("y"), "button": act.get("button") or "left"}
                elif kind == "double_click":
                    bridge_action = "double_click"
                    bridge_params = {"x": act.get("x"), "y": act.get("y")}
                elif kind == "move":
                    bridge_action = "move"
                    bridge_params = {"x": act.get("x"), "y": act.get("y")}
                elif kind == "scroll":
                    bridge_action = "scroll"
                    bridge_params = {
                        "x": act.get("x"),
                        "y": act.get("y"),
                        "scroll_x": act.get("scroll_x") or 0,
                        "scroll_y": act.get("scroll_y") or 0,
                    }
                elif kind == "drag":
                    bridge_action = "drag"
                    path = act.get("path") or []
                    bridge_params = {"path": path}
                    if path and isinstance(path[-1], dict):
                        hud_x, hud_y = path[-1].get("x"), path[-1].get("y")
                elif kind == "type":
                    bridge_action = "type_text"
                    bridge_params = {"text": str(act.get("text") or "")}
                elif kind == "keypress":
                    bridge_action = "hotkey"
                    raw_keys = act.get("keys") or []
                    if isinstance(raw_keys, str):
                        raw_keys = [raw_keys]
                    keys: list[str] = []
                    for item in raw_keys:
                        s = str(item).strip()
                        if "+" in s and len(s) > 1:
                            keys.extend(p.strip() for p in s.split("+") if p.strip())
                        elif s:
                            keys.append(s)
                    bridge_params = {"keys": keys}
                elif kind == "wait":
                    bridge_action = "wait"
                    ms = act.get("ms") or act.get("duration_ms")
                    secs = (float(ms) / 1000.0) if ms else float(act.get("seconds") or 0.45)
                    bridge_params = {"seconds": min(max(secs, 0.25), 5.0)}
                else:
                    continue

                hud_ev: dict[str, Any] = {
                    "type": "hud_action",
                    "runId": run_id,
                    "action": bridge_action,
                    "label": hud_label,
                }
                if hud_x is not None and hud_y is not None:
                    hud_ev["x"], hud_ev["y"] = hud_x, hud_y
                await self.bridge.send_hud(hud_ev)

                print(f"[autobot] CUA {idx + 1}/{len(actions)}: {bridge_action} {str(bridge_params)[:160]}", flush=True)
                r = await self.bridge.call_action(bridge_action, bridge_params)
                executed += 1
                if not r.get("ok"):
                    err = r.get("error") or f"Action '{kind}' failed."
                    print(f"[autobot] native computer action '{kind}' failed: {err}", flush=True)
                    low = err.lower()
                    if any(w in low for w in ("permission", "accessibility", "screen recording", "offline", "rejected")):
                        return {"ok": False, "executed": executed, "error": err}
                    # Non-fatal action glitch (e.g. unrecognized key): stop remaining steps in this batch and return fresh screenshot so model recovers cleanly
                    break

            if did_mutate:
                await asyncio.sleep(0.24)
            shot_res, vision_img = await capture_for_vision(exact_logical=True)
            if isinstance(shot_res.get("data"), dict):
                print(
                    f"[autobot] CUA shot: activeApp={shot_res['data'].get('activeApp')} "
                    f"size={shot_res['data'].get('width')}x{shot_res['data'].get('height')}",
                    flush=True,
                )
            if not shot_res.get("ok") or not vision_img:
                return {
                    "ok": False,
                    "executed": executed,
                    "error": shot_res.get("error") or "Failed to capture 1:1 screenshot (check Screen Recording permission).",
                }
            return {
                "ok": True,
                "executed": executed,
                "imageBase64": vision_img["base64"],
                "mime": vision_img["mime"],
            }

        async def execute_tool(name: str, args: dict[str, Any]) -> dict[str, Any]:
            # Memory & playbook tools
            if name == "memory_remember":
                return self.memory.remember_fact(bot.id, str(args.get("fact", "")), str(args.get("category", "general")))
            if name == "playbook_learn":
                return self.memory.learn_playbook(str(args.get("app_name", "")), str(args.get("tip", "")))

            # Official draw.io MCP tools (https://mcp.draw.io/mcp)
            if name == "drawio_create_diagram":
                open_in_browser = bool(args.get("open_in_browser", True))
                mcp_args = {k: v for k, v in args.items() if k != "open_in_browser"}
                res = await self.drawio_mcp.call_tool("create_diagram", mcp_args)
                edit_url = str(res.get("editUrl") or "")
                if (
                    res.get("ok")
                    and edit_url.startswith("https://app.diagrams.net/")
                    and open_in_browser
                    and self.bridge.connected
                ):
                    open_res = await self.bridge.call_action("open_url", {"url": edit_url})
                    res["openedInBrowser"] = bool(open_res.get("ok", False))
                return res
            if name == "drawio_search_shapes":
                return await self.drawio_mcp.call_tool("search_shapes", args)
            if name == "drawio_get_reference":
                return await self.drawio_mcp.call_tool("get_drawio_reference", args)

            # Optimus Ops tools
            if name.startswith("servicenow_") or name.startswith("dynatrace_"):
                return await run_ops_tool_direct(name, args)

            if not self.bridge.connected:
                return {"ok": False, "error": "Optimus Autobots desktop app is offline."}

            # Fast batched desktop execution
            if name == "desktop_batch":
                steps = args.get("steps") or []
                summary = str(args.get("summary") or f"Run {len(steps)} desktop actions")
                rejected = await request_approval_if_needed("batch", summary, {"steps": steps}, "medium")
                if rejected:
                    return rejected
                await ensure_hud(summary)
                step_results: list[dict[str, Any]] = []
                for idx, st in enumerate(steps[:15]):
                    if cancel_ev.is_set():
                        break
                    act = str(st.get("action") or "")
                    st_params = {k: v for k, v in st.items() if k != "action"}
                    hud_ev: dict[str, Any] = {
                        "type": "hud_action",
                        "runId": run_id,
                        "action": act,
                        "label": f"{summary} ({idx + 1}/{len(steps)})",
                    }
                    if "x" in st_params and "y" in st_params:
                        hud_ev["x"], hud_ev["y"] = st_params["x"], st_params["y"]
                    elif "to_x" in st_params and "to_y" in st_params:
                        hud_ev["x"], hud_ev["y"] = st_params["to_x"], st_params["to_y"]
                    await self.bridge.send_hud(hud_ev)
                    r = await self.bridge.call_action(act, st_params)
                    if not r.get("ok"):
                        print(f"[autobot] batch step {idx + 1} ({act}) failed: {r.get('error')}", flush=True)
                    step_results.append({"step": idx + 1, "action": act, "ok": r.get("ok", False), **({"error": r.get("error")} if not r.get("ok") else {})})
                    if not r.get("ok"):
                        break
                out: dict[str, Any] = {"ok": all(s["ok"] for s in step_results), "executed": len(step_results), "results": step_results}
                if args.get("capture_after", True):
                    await asyncio.sleep(0.35)
                    shot_res, vision_img = await capture_for_vision()
                    if isinstance(shot_res.get("data"), dict):
                        out["screen"] = shot_res["data"].get("screen")
                        out["activeApp"] = shot_res["data"].get("activeApp")
                        out["visibleText"] = shot_res["data"].get("visibleText", [])[:25]
                    if vision_img:
                        out["_vision_image"] = vision_img
                return out

            # Map tool name -> desktop companion action
            action_map = {
                "desktop_screenshot": ("screenshot", "Capturing live screen…", "low"),
                "desktop_inspect_ui": ("inspect_ui", f"Inspecting {args.get('app_name') or 'active app'}…", "low"),
                "desktop_workspace_info": ("workspace_info", "Inspecting open apps…", "low"),
                "desktop_annotate_screen": ("annotate_screen", f"Marking {len(args.get('items') or [])} item(s) on screen…", "low"),
                "desktop_clear_annotations": ("clear_annotations", "Clearing screen pins…", "low"),
                "desktop_open_app": ("open_app", f"Opening {args.get('app_name', '')}…", "medium"),
                "desktop_open_url": ("open_url", f"Opening {args.get('url', '')}…", "medium"),
                "desktop_click_element": ("click_element", f"Clicking '{args.get('label', '')}'…", "medium"),
                "desktop_click": ("click", f"Clicking ({args.get('x')}, {args.get('y')})…", "high"),
                "desktop_double_click": ("double_click", f"Double-clicking ({args.get('x')}, {args.get('y')})…", "medium"),
                "desktop_drag": ("drag", f"Dragging ({args.get('from_x')},{args.get('from_y')}) -> ({args.get('to_x')},{args.get('to_y')})…", "medium"),
                "desktop_draw_path": ("draw_path", "Drawing path…", "medium"),
                "desktop_type_text": ("type_text", "Typing text…", "high"),
                "desktop_press_hotkey": ("hotkey", f"Pressing {' + '.join(args.get('keys', []))}…", "high"),
                "desktop_wait": ("wait", f"Waiting {args.get('seconds', 2)}s…", "low"),
                "desktop_clipboard_read": ("clipboard_read", "Reading clipboard…", "low"),
                "desktop_clipboard_write": ("clipboard_write", "Copying to clipboard…", "medium"),
                "desktop_list_files": ("list_files", f"Listing ~/{args.get('folder', 'Desktop')}…", "low"),
                "desktop_read_file": ("read_file", f"Reading ~/{args.get('path', '')}…", "low"),
                "desktop_write_file": ("write_file", f"Writing ~/{args.get('path', '')}…", "medium"),
                "desktop_notify": ("notify", f"Sending notification: {args.get('title', '')}", "low"),
                "desktop_run_command": ("run_command", f"Running `{args.get('command', '')}`", "high"),
            }
            if name not in action_map:
                return {"ok": False, "error": f"Unknown tool '{name}'."}
            act, summary, risk = action_map[name]
            rejected = await request_approval_if_needed(act, summary, args, risk)
            if rejected:
                return rejected

            if act in COMPUTER_USE_ACTIONS:
                await ensure_hud(summary)
                hud_ev = {"type": "hud_action", "runId": run_id, "action": act, "label": summary}
                if "x" in args and "y" in args:
                    hud_ev["x"], hud_ev["y"] = args["x"], args["y"]
                await self.bridge.send_hud(hud_ev)

            if act == "screenshot":
                shot_res, vision_img = await capture_for_vision()
                if vision_img:
                    shot_res["_vision_image"] = vision_img
                return shot_res

            return await self.bridge.call_action(act, args)

        full_instructions = f"{identity}\n\n{instructions}"
        effective_prompt, initial_images = _build_annotation_inputs(prompt, annotation, model_id)

        # Merge streamed loop events with side-channel events (screenshots & approvals) in real time
        merged: asyncio.Queue[dict[str, Any] | None] = asyncio.Queue()

        async def pump_loop() -> None:
            try:
                if use_ollama:
                    stream = run_ollama_multimodal_loop(
                        ollama_base_url=_ollama_base_url(),
                        model_name=strip_ollama_prefix(model_id),
                        system_instructions=full_instructions,
                        user_prompt=effective_prompt,
                        tool_schemas=tool_schemas,
                        execute_tool=execute_tool,
                        initial_images=initial_images,
                        cancel_event=cancel_ev,
                        max_tool_calls=max(self.cfg.max_tool_calls, 30),
                        timeout_seconds=min(self.cfg.turn_timeout_seconds, 240),
                    )
                else:
                    stream = run_direct_multimodal_loop(
                        base_url=base_url,
                        api_key=api_key,
                        model_id=model_id,
                        system_instructions=full_instructions,
                        user_prompt=effective_prompt,
                        tool_schemas=tool_schemas,
                        execute_tool=execute_tool,
                        execute_computer_actions=execute_computer_actions if native_computer else None,
                        fallback_tool_schemas=build_direct_tool_schemas(caps, native_computer=False) if native_computer else None,
                        initial_images=initial_images,
                        cancel_event=cancel_ev,
                        max_tool_calls=max(self.cfg.max_tool_calls, 45),
                        timeout_seconds=min(self.cfg.turn_timeout_seconds, 240),
                    )
                async for ev in stream:
                    while not extra_events.empty():
                        await merged.put(extra_events.get_nowait())
                    await merged.put(ev)
            finally:
                while not extra_events.empty():
                    await merged.put(extra_events.get_nowait())
                await merged.put(None)

        async def pump_extra() -> None:
            while not cancel_ev.is_set():
                try:
                    ev = await asyncio.wait_for(extra_events.get(), timeout=0.15)
                    await merged.put(ev)
                except asyncio.TimeoutError:
                    if loop_task.done():
                        break

        loop_task = asyncio.create_task(pump_loop())
        extra_task = asyncio.create_task(pump_extra())
        try:
            while True:
                ev = await merged.get()
                if ev is None:
                    break
                yield ev
        finally:
            cancel_ev.set()
            extra_task.cancel()
            with contextlib.suppress(asyncio.CancelledError, Exception):
                await extra_task
            with contextlib.suppress(asyncio.CancelledError, Exception):
                await loop_task
            self._cancel_events.pop(run_id, None)

    async def run_bot(
        self,
        bot_id: str,
        prompt: str,
        annotation: AnnotationContext | None = None,
    ) -> AsyncIterator[dict[str, Any]]:
        bot = self.get_bot(bot_id)
        model_id = (bot.model or "").strip() or self.default_model
        run_id = f"run-{uuid.uuid4().hex[:10]}"
        started_at = _utc_now()
        t0 = time.monotonic()

        hud_state = {"active": False}
        identity, instructions = self._build_system_prompt(bot, prompt, model_id=model_id)
        recorded_prompt = f"[Screen Mark] {prompt}" if annotation is not None else prompt

        tool_calls = 0
        steps = 0
        tools_used: list[str] = []
        answer = ""
        outcome = "answered"

        use_ollama = is_ollama_model(model_id)
        use_direct = use_ollama or (
            self.cfg.provider_label == "openai"
            and bool(self.cfg.provider.get("api_key") or self.cfg.provider.get("bearer_token"))
            and "api.openai.com" in (self.cfg.provider.get("base_url") or "")
        )

        if use_direct:
            native_cua = (not use_ollama) and supports_native_computer_tool(model_id) and bot.capabilities.screen_vision and bot.capabilities.computer_control
            engine_name = (
                "local-ollama-multimodal"
                if use_ollama
                else ("openai-native-computer-use" if native_cua else "direct-responses-vision")
            )
            try:
                yield {
                    "type": "run_start",
                    "runId": run_id,
                    "botId": bot.id,
                    "botName": bot.name,
                    "model": model_id,
                    "engine": engine_name,
                    "desktopConnected": self.bridge.connected,
                }
                async for item in self._run_direct_openai(
                    bot=bot,
                    model_id=model_id,
                    run_id=run_id,
                    prompt=prompt,
                    identity=identity,
                    instructions=instructions,
                    hud_state=hud_state,
                    annotation=annotation,
                ):
                    kind = item["type"]
                    if kind == "turn_start":
                        steps += 1
                    elif kind == "tool_start":
                        tool_calls += 1
                        tools_used.append(str(item.get("toolName") or ""))
                    elif kind == "message":
                        answer = item.get("content") or answer
                    elif kind == "error":
                        outcome = "error"
                    yield item
                yield {
                    "type": "done",
                    "runId": run_id,
                    "outcome": outcome,
                    "answer": answer,
                    "toolCalls": tool_calls,
                    "steps": steps,
                }
            finally:
                if hud_state["active"]:
                    await self.bridge.send_hud({"type": "hud_end", "runId": run_id, "outcome": outcome})
                self._record_finished_run(bot, run_id, recorded_prompt, outcome, answer, tool_calls, tools_used, started_at, t0)
            return

        # Fallback path (Ollama / non-OpenAI providers via Copilot SDK)
        queue: asyncio.Queue[dict[str, Any] | None] = asyncio.Queue()
        loop = asyncio.get_running_loop()

        def emit(ev: dict[str, Any]) -> None:
            loop.call_soon_threadsafe(queue.put_nowait, ev)

        tools = self._build_tools(bot, run_id, emit, hud_state, model_id)
        workspace = self.cfg.data_dir / "autobot-runs" / run_id
        workspace.mkdir(parents=True, exist_ok=True)

        session = await self.sessions.client.create_session(
            session_id=run_id,
            model=model_id,
            working_directory=str(workspace),
            system_message={
                "mode": "customize",
                "sections": {
                    "preamble": {"action": "replace", "content": identity},
                    "code_change_rules": {"action": "remove"},
                },
                "content": instructions,
            },
            permissions={"on_request": permission_policy},
            tools={"definitions": tools, "available_tools": ["custom:*"]},
            inference=self._inference_for(model_id),
            github={"capi": {"enabled": False}, "telemetry_enabled": False},
            events={"streaming": True},
        )
        self._active_runs[run_id] = session

        def on_event(ev: SessionEvent) -> None:
            mapped = map_event(ev)
            finished = isinstance(ev.data, (SessionIdleData, SessionErrorData)) and not ev.agent_id

            def push() -> None:
                if mapped:
                    queue.put_nowait(mapped)
                if finished:
                    queue.put_nowait(None)

            loop.call_soon_threadsafe(push)

        unsubscribe = session.on(on_event)
        running = False

        try:
            yield {
                "type": "run_start",
                "runId": run_id,
                "botId": bot.id,
                "botName": bot.name,
                "model": model_id,
                "engine": "copilot-sdk",
                "desktopConnected": self.bridge.connected,
                "toolCount": len(tools),
            }
            fallback_prompt, _ = _build_annotation_inputs(prompt, annotation, model_id)
            await session.send(fallback_prompt)
            running = True
            deadline = time.monotonic() + min(self.cfg.turn_timeout_seconds, 300)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    outcome = "timeout"
                    yield {"type": "error", "message": "Autobot run timed out."}
                    break
                try:
                    item = await asyncio.wait_for(queue.get(), timeout=remaining)
                except asyncio.TimeoutError:
                    outcome = "timeout"
                    yield {"type": "error", "message": "Autobot run timed out."}
                    break
                if item is None:
                    running = False
                    break
                kind = item["type"]
                if kind == "turn_start":
                    steps += 1
                    item["step"] = steps
                elif kind == "tool_start":
                    tool_calls += 1
                    tools_used.append(str(item.get("toolName") or ""))
                elif kind == "message":
                    answer = item.get("content") or answer
                elif kind == "error":
                    outcome = "error"
                yield item
                if kind == "tool_start" and tool_calls > self.cfg.max_tool_calls:
                    outcome = "max_tool_calls"
                    yield {"type": "error", "message": "Reached maximum tool calls for this run."}
                    break

            yield {
                "type": "done",
                "runId": run_id,
                "outcome": outcome,
                "answer": answer,
                "toolCalls": tool_calls,
                "steps": steps,
            }
        finally:
            unsubscribe()
            self._active_runs.pop(run_id, None)
            if hud_state["active"]:
                await self.bridge.send_hud({"type": "hud_end", "runId": run_id, "outcome": outcome})
            if running:
                with contextlib.suppress(Exception):
                    await session.abort()
            with contextlib.suppress(Exception):
                await session.disconnect()
            self._record_finished_run(bot, run_id, recorded_prompt, outcome, answer, tool_calls, tools_used, started_at, t0)

    def _record_finished_run(
        self,
        bot: AutobotConfig,
        run_id: str,
        prompt: str,
        outcome: str,
        answer: str,
        tool_calls: int,
        tools_used: list[str],
        started_at: str,
        t0: float,
    ) -> None:
        finished_at = _utc_now()
        duration_ms = int((time.monotonic() - t0) * 1000)
        for i, b in enumerate(self._bots):
            if b.id == bot.id:
                self._bots[i] = b.model_copy(
                    update={"run_count": b.run_count + 1, "last_run_at": finished_at}
                )
                self._save_bots()
                break
        rec = AutobotRunRecord(
            id=run_id,
            bot_id=bot.id,
            bot_name=bot.name,
            bot_color=bot.color,
            prompt=prompt,
            outcome=outcome,
            answer=answer[:4000],
            tool_calls=tool_calls,
            started_at=started_at,
            finished_at=finished_at,
            duration_ms=duration_ms,
        )
        self._runs.insert(0, rec)
        self._runs = self._runs[:MAX_RUN_HISTORY]
        self._save_runs()
        self.memory.record_turn(bot.id, prompt, answer, tools_used)
        tool_items = [
            {"id": f"t-{idx}", "name": name, "status": "ok", "detail": "Done"}
            for idx, name in enumerate(tools_used)
            if name
        ]
        self.chat_db.append_turn(
            bot_id=bot.id,
            user_text=prompt,
            bot_text=answer[:4000],
            tools=tool_items,
            outcome=outcome,
        )
