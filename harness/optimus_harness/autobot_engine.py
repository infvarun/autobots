"""Direct native multimodal Vision-Action Loop for Autobots (OpenAI Responses API).

Why this replaces the two-hop Copilot SDK loop for OpenAI-backed Autobots:
- Native `input_image` directly inside `function_call_output` (zero walkie-talkie text hop!)
- Server-side `previous_response_id` state for fast multi-step turns
- `desktop_batch` executes an entire ordered sequence of mouse/keyboard steps in ONE turn
  and automatically returns a fresh coordinate-gridded screenshot so the model sees results
  immediately
- Persistent long-running memory (`memory_remember`, `playbook_learn`) + full Optimus Ops tools
"""

from __future__ import annotations

import asyncio
import json
import time
from collections.abc import AsyncIterator, Callable
from typing import Any

import httpx

from .tools.dynatrace import (
    LogSearchParams,
    ProblemsParams,
    ServiceHealthParams,
    log_search,
    problems,
    service_health,
)
from .tools.servicenow import (
    ChangeSearchParams,
    CmdbLookupParams,
    IncidentSearchParams,
    KbSearchParams,
    change_search,
    cmdb_lookup,
    incident_search,
    kb_search,
)

# Direct callable map for Optimus Ops tools (reusing exact Pydantic schemas & implementations)
_OPS_SPECS: dict[str, tuple[str, type, Callable]] = {
    "servicenow_cmdb_lookup": (
        "Look up an enterprise application in ServiceNow CMDB (team, on-call, Dynatrace entity, CI ID).",
        CmdbLookupParams,
        cmdb_lookup,
    ),
    "servicenow_incident_search": (
        "Search ServiceNow incidents for an application.",
        IncidentSearchParams,
        incident_search,
    ),
    "servicenow_change_search": (
        "Search recent or upcoming ServiceNow change requests for an application.",
        ChangeSearchParams,
        change_search,
    ),
    "servicenow_kb_search": (
        "Search ServiceNow knowledge-base runbooks and remediation articles.",
        KbSearchParams,
        kb_search,
    ),
    "dynatrace_problems": (
        "List active or recent Dynatrace problems for an application.",
        ProblemsParams,
        problems,
    ),
    "dynatrace_service_health": (
        "Get Dynatrace service health metrics (error rate, latency, throughput) for an application.",
        ServiceHealthParams,
        service_health,
    ),
    "dynatrace_log_search": (
        "Search Dynatrace logs for an application.",
        LogSearchParams,
        log_search,
    ),
}


def _fn(name: str, description: str, properties: dict[str, Any], required: list[str] | None = None) -> dict[str, Any]:
    return {
        "type": "function",
        "name": name,
        "description": description,
        "parameters": {
            "type": "object",
            "properties": properties,
            "required": required or [],
        },
    }


def supports_native_computer_tool(model_id: str) -> bool:
    """True for OpenAI frontier models that natively support Responses API `{"type": "computer"}`."""
    m = (model_id or "").strip().lower()
    if not m or m.startswith("ollama:") or "nano" in m:
        return False
    return m.startswith(("gpt-6", "gpt-5.6", "gpt-5.5", "gpt-5.4", "computer-use"))


def is_ollama_model(model_id: str) -> bool:
    return (model_id or "").strip().lower().startswith("ollama:")


def strip_ollama_prefix(model_id: str) -> str:
    s = (model_id or "").strip()
    return s[7:].strip() if s.lower().startswith("ollama:") else s


def to_ollama_tools(tool_schemas: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Convert flat Responses API function schemas into Ollama `/api/chat` tool definitions."""
    out: list[dict[str, Any]] = []
    for t in tool_schemas:
        if t.get("type") != "function":
            continue
        out.append({
            "type": "function",
            "function": {
                "name": t["name"],
                "description": t.get("description", ""),
                "parameters": t.get("parameters", {"type": "object", "properties": {}}),
            },
        })
    return out


def build_direct_tool_schemas(caps: Any, *, native_computer: bool = False) -> list[dict[str, Any]]:
    """Return OpenAI Responses API tool schemas enabled for this Autobot."""
    tools: list[dict[str, Any]] = []

    if native_computer and caps.screen_vision and caps.computer_control:
        # Frontier native pixel-exact Computer Use tool (GPT-5.4 / GPT-5.5)
        tools.append({"type": "computer"})

    if caps.screen_vision:
        if not native_computer:
            tools.append(
                _fn(
                    "desktop_screenshot",
                    (
                        "Capture a live macOS screenshot overlaid with an exact cyan screen-pixel coordinate grid "
                        "(X along top, Y along left). YOU SEE THE IMAGE PIXELS DIRECTLY. Use this to see app layouts, "
                        "icons, connected status, blue Freeform arrow handles, and exact (x, y) coordinates."
                    ),
                    {},
                )
            )
        tools.append(
            _fn(
                "desktop_inspect_ui",
                "Read visible UI buttons, labels, and their (x, y) centers via macOS Accessibility + Vision OCR.",
                {"app_name": {"type": "string", "description": "Optional macOS app name to focus & inspect"}},
            )
        )
        tools.append(
            _fn(
                "desktop_workspace_info",
                "Get frontmost app, active window title, running apps, screen size, and battery status.",
                {},
            )
        )
        tools.append(
            _fn(
                "desktop_annotate_screen",
                (
                    "Draw persistent, click-through visual annotations directly on top of the user's live Mac screen "
                    "without taking over their mouse! Use this whenever the user asks to FIND a feature/button, "
                    "HIGHLIGHT an error/object/metric, CIRCLE something, draw an ARROW, or PIN & LABEL steps on screen. "
                    "Each item in `items` supports `kind` ('pin' | 'highlight' | 'circle' | 'arrow'). "
                    "Pass `target_text` (e.g. 'Quick Connect', 'Rollback', 'Settings') to auto-snap dead-center onto a "
                    "visible UI element via macOS Accessibility + Vision OCR, OR pass exact 1:1 screen coordinates "
                    "(`x`, `y`, `width`, `height`, or `from_x`, `from_y`, `to_x`, `to_y` for arrows)."
                ),
                {
                    "items": {
                        "type": "array",
                        "minItems": 1,
                        "maxItems": 12,
                        "items": {
                            "type": "object",
                            "properties": {
                                "kind": {"type": "string", "enum": ["pin", "highlight", "circle", "arrow"]},
                                "target_text": {"type": "string", "description": "Optional visible UI button/label text to auto-snap to"},
                                "app_name": {"type": "string", "description": "Optional macOS app name when using target_text"},
                                "x": {"type": "integer", "description": "Screen X (center for pin, left or center for highlight/circle)"},
                                "y": {"type": "integer", "description": "Screen Y (tip for pin, top or center for highlight/circle)"},
                                "width": {"type": "integer", "description": "Box/circle width in screen points"},
                                "height": {"type": "integer", "description": "Box/circle height in screen points"},
                                "from_x": {"type": "integer", "description": "Arrow start X"},
                                "from_y": {"type": "integer", "description": "Arrow start Y"},
                                "to_x": {"type": "integer", "description": "Arrow end X (arrowhead)"},
                                "to_y": {"type": "integer", "description": "Arrow end Y (arrowhead)"},
                                "label": {"type": "string", "description": "Short crisp callout label shown next to the pin/highlight/arrow"},
                                "color": {"type": "string", "description": "Optional accent color: pink | blue | green | amber | red | violet | teal"},
                                "number": {"type": "integer", "description": "Optional pin step number (1, 2, 3...)"},
                            },
                            "required": ["kind"],
                        },
                    },
                    "replace": {"type": "boolean", "description": "Default true: replace previous bot annotations on screen."},
                    "ttl_seconds": {"type": "number", "description": "Optional auto-clear timeout in seconds. Omit to stay visible until user clears."},
                },
                ["items"],
            )
        )
        tools.append(
            _fn(
                "desktop_clear_annotations",
                "Clear all bot pins, highlight boxes, circles, and arrows currently drawn on the user's screen.",
                {},
            )
        )

    if caps.computer_control:
        tools.append(
            _fn(
                "desktop_open_app",
                "Open or cleanly focus a macOS app by name without exiting Fullscreen (e.g. 'Freeform', 'Surfshark', 'Calculator', 'Safari'). Set maximize=true to expand a small window to fill the visible screen.",
                {
                    "app_name": {"type": "string", "description": "macOS app name"},
                    "maximize": {"type": "boolean", "description": "Optional: expand the app's window to fill the visible screen (great for canvas apps like Freeform)"},
                },
                ["app_name"],
            )
        )
        tools.append(
            _fn(
                "desktop_open_url",
                "Open an http:// or https:// URL in the default browser.",
                {"url": {"type": "string", "description": "HTTP or HTTPS URL"}},
                ["url"],
            )
        )
        if not native_computer:
            tools.append(
                _fn(
                    "desktop_click_element",
                    "Find and click a visible button or UI label by name (e.g. 'Quick Connect', '+', 'AC', 'Sticky Note').",
                    {
                        "label": {"type": "string", "description": "Button text or symbol to click"},
                        "app_name": {"type": "string", "description": "Optional macOS app name"},
                    },
                    ["label"],
                )
            )
            tools.append(
                _fn(
                    "desktop_batch",
                    (
                        "FAST BATCH EXECUTION: Run an ordered list of 1-15 desktop steps in ONE turn without waiting "
                        "between steps, then automatically capture and return a fresh coordinate-gridded screenshot so you "
                        "immediately see the result! Use this whenever arranging multiple sticky notes, drawing arrows, "
                        "typing sequences, or clicking multiple buttons. Supported step actions: "
                        "`click` (x, y), `double_click` (x, y), `click_element` (label, app_name?), "
                        "`drag` (from_x, from_y, to_x, to_y, steps?), `draw_path` (points: [[x,y],...], close?), "
                        "`type_text` (text), `hotkey` (keys: ['escape'] | ['command','a']), `wait` (seconds)."
                    ),
                    {
                        "summary": {"type": "string", "description": "Short 1-line description of what this batch does"},
                        "steps": {
                            "type": "array",
                            "minItems": 1,
                            "maxItems": 15,
                            "items": {
                                "type": "object",
                                "properties": {
                                    "action": {
                                        "type": "string",
                                        "enum": [
                                            "click",
                                            "double_click",
                                            "click_element",
                                            "drag",
                                            "draw_path",
                                            "type_text",
                                            "hotkey",
                                            "wait",
                                        ],
                                    },
                                    "x": {"type": "integer"},
                                    "y": {"type": "integer"},
                                    "from_x": {"type": "integer"},
                                    "from_y": {"type": "integer"},
                                    "to_x": {"type": "integer"},
                                    "to_y": {"type": "integer"},
                                    "steps": {"type": "integer"},
                                    "points": {
                                        "type": "array",
                                        "items": {"type": "array", "items": {"type": "integer"}},
                                    },
                                    "close": {"type": "boolean"},
                                    "label": {"type": "string"},
                                    "app_name": {"type": "string"},
                                    "text": {"type": "string"},
                                    "keys": {"type": "array", "items": {"type": "string"}},
                                    "seconds": {"type": "number"},
                                },
                                "required": ["action"],
                            },
                        },
                        "capture_after": {
                            "type": "boolean",
                            "description": "Default true: capture a live screenshot after the batch finishes so you can visually verify.",
                        },
                    },
                    ["steps"],
                )
            )
            tools.append(
                _fn(
                    "desktop_click",
                    "Click at exact macOS screen pixel coordinates (x, y) read from the screenshot grid.",
                    {"x": {"type": "integer"}, "y": {"type": "integer"}},
                    ["x", "y"],
                )
            )
            tools.append(
                _fn(
                    "desktop_double_click",
                    "Double-click at exact screen coordinates (x, y) to edit text in a shape/sticky note.",
                    {"x": {"type": "integer"}, "y": {"type": "integer"}},
                    ["x", "y"],
                )
            )
            tools.append(
                _fn(
                    "desktop_drag",
                    "Drag mouse smoothly from (from_x, from_y) to (to_x, to_y) to move sticky notes, drag connector handles, or draw lines.",
                    {
                        "from_x": {"type": "integer"},
                        "from_y": {"type": "integer"},
                        "to_x": {"type": "integer"},
                        "to_y": {"type": "integer"},
                        "steps": {"type": "integer"},
                    },
                    ["from_x", "from_y", "to_x", "to_y"],
                )
            )
            tools.append(
                _fn(
                    "desktop_draw_path",
                    "Draw a smooth continuous stroke through [x, y] points (with optional close=true for boxes/diamonds).",
                    {
                        "points": {"type": "array", "items": {"type": "array", "items": {"type": "integer"}}},
                        "close": {"type": "boolean"},
                    },
                    ["points"],
                )
            )
            tools.append(
                _fn(
                    "desktop_type_text",
                    "Type text into the currently focused window or selected sticky note.",
                    {"text": {"type": "string"}},
                    ["text"],
                )
            )
            tools.append(
                _fn(
                    "desktop_press_hotkey",
                    "Press a macOS keyboard shortcut, e.g. ['escape'], ['command', 'c'], ['command', 'a'].",
                    {"keys": {"type": "array", "items": {"type": "string"}}},
                    ["keys"],
                )
            )
            tools.append(
                _fn(
                    "desktop_wait",
                    "Pause 0.5-15 seconds while an app connects or loads.",
                    {"seconds": {"type": "number"}},
                )
            )

    if caps.files_clipboard:
        tools.append(_fn("desktop_clipboard_read", "Read current macOS clipboard text.", {}))
        tools.append(
            _fn(
                "desktop_clipboard_write",
                "Copy text to the user's macOS clipboard.",
                {"text": {"type": "string"}},
                ["text"],
            )
        )
        tools.append(
            _fn(
                "desktop_list_files",
                "List recent files under Desktop, Downloads, or Documents.",
                {"folder": {"type": "string"}, "limit": {"type": "integer"}},
            )
        )
        tools.append(
            _fn(
                "desktop_read_file",
                "Read a UTF-8 file under Desktop, Downloads, or Documents.",
                {"path": {"type": "string"}},
                ["path"],
            )
        )
        tools.append(
            _fn(
                "desktop_write_file",
                "Write a text/markdown file under Desktop, Downloads, or Documents.",
                {"path": {"type": "string"}, "content": {"type": "string"}},
                ["path", "content"],
            )
        )

    if caps.shell_automation:
        tools.append(
            _fn(
                "desktop_notify",
                "Display a native macOS desktop notification banner.",
                {"title": {"type": "string"}, "message": {"type": "string"}},
                ["title", "message"],
            )
        )
        tools.append(
            _fn(
                "desktop_run_command",
                "Run a shell command on the user's Mac (20s timeout).",
                {"command": {"type": "string"}},
                ["command"],
            )
        )

    if caps.optimus_ops:
        for name, (desc, params_cls, _tool) in _OPS_SPECS.items():
            schema = params_cls.model_json_schema()
            tools.append({
                "type": "function",
                "name": name,
                "description": desc,
                "parameters": {
                    "type": "object",
                    "properties": schema.get("properties", {}),
                    "required": schema.get("required", []),
                },
            })

    # Official draw.io MCP diagram tools (https://mcp.draw.io/mcp) — always available!
    tools.append(
        _fn(
            "drawio_create_diagram",
            (
                "INSTANT DIAGRAM CREATION via official draw.io MCP (https://mcp.draw.io/mcp). "
                "Pass clean Mermaid (`mermaid`, e.g. 'flowchart TD\\n  A[Start] --> B{n <= 1?}'), "
                "draw.io XML (`xml`), PlantUML (`plantuml`), or CSV (`csv`) to generate a beautifully styled, "
                "auto-laid-out, fully editable draw.io diagram AND automatically open it in the user's browser! "
                "ALWAYS prefer this tool for flowcharts, architecture diagrams, sequence diagrams, ER diagrams, "
                "mind maps, and draw.io requests instead of manually dragging boxes."
            ),
            {
                "mermaid": {"type": "string", "description": "Mermaid diagram code (e.g. flowchart TD, sequenceDiagram, erDiagram)"},
                "xml": {"type": "string", "description": "Optional draw.io mxGraphModel XML (mutually exclusive with mermaid/plantuml/csv)"},
                "plantuml": {"type": "string", "description": "Optional PlantUML source (@startuml ... @enduml)"},
                "csv": {"type": "string", "description": "Optional draw.io CSV diagram"},
                "direction": {"type": "string", "description": "Optional layout direction, e.g. 'TB' or 'LR'"},
                "open_in_browser": {"type": "boolean", "description": "Default true: automatically open the editable draw.io link in the user's browser."},
            },
        )
    )
    tools.append(
        _fn(
            "drawio_search_shapes",
            "Search draw.io MCP shape & icon libraries (AWS, Azure, GCP, Kubernetes, Cisco, UI, network) before building XML architecture diagrams.",
            {
                "query": {"type": "string", "description": "Icon or stencil search term (e.g. 'aws lambda', 'kubernetes pod', 'database')"},
                "limit": {"type": "integer", "description": "Max results (default 10)"},
            },
            ["query"],
        )
    )
    tools.append(
        _fn(
            "drawio_get_reference",
            "Fetch official draw.io MCP syntax/styling reference for a format ('mermaid', 'xml', 'plantuml', or 'csv').",
            {"format": {"type": "string", "enum": ["mermaid", "xml", "plantuml", "csv"]}},
            ["format"],
        )
    )

    # Persistent Long-Running Memory tools (always available!)
    tools.append(
        _fn(
            "memory_remember",
            "Save a durable fact or user preference to your long-term persistent memory across sessions.",
            {
                "fact": {"type": "string", "description": "Concise fact or preference to remember"},
                "category": {"type": "string", "description": "preference | app | workflow | general"},
            },
            ["fact"],
        )
    )
    tools.append(
        _fn(
            "playbook_learn",
            "Save a reusable macOS/web app tip to shared Autobots playbooks so all Autobots handle this app better next time.",
            {
                "app_name": {"type": "string", "description": "App name, e.g. 'Freeform', 'Surfshark', 'ServiceNow'"},
                "tip": {"type": "string", "description": "Concrete proven technique or shortcut"},
            },
            ["app_name", "tip"],
        )
    )

    return tools


async def run_ops_tool_direct(name: str, args: dict[str, Any]) -> dict[str, Any]:
    """Invoke one of the existing Optimus ServiceNow/Dynatrace tools directly."""
    spec = _OPS_SPECS.get(name)
    if not spec:
        return {"ok": False, "error": f"Unknown ops tool '{name}'."}
    _desc, params_cls, tool_obj = spec
    try:
        # Call the underlying copilot Tool handler with a lightweight invocation shim
        class _Inv:
            def __init__(self, a: dict[str, Any]) -> None:
                self.arguments = a

        result = await tool_obj.handler(_Inv(args))
        text = getattr(result, "text_result_for_llm", "")
        try:
            return json.loads(text)
        except Exception:
            return {"ok": True, "output": text}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "error": str(exc)}


async def run_direct_multimodal_loop(
    *,
    base_url: str,
    api_key: str,
    model_id: str,
    system_instructions: str,
    user_prompt: str,
    tool_schemas: list[dict[str, Any]],
    execute_tool: Callable[[str, dict[str, Any]], Any],
    execute_computer_actions: Callable[[list[dict[str, Any]]], Any] | None = None,
    fallback_tool_schemas: list[dict[str, Any]] | None = None,
    initial_images: list[dict[str, str]] | None = None,
    cancel_event: asyncio.Event,
    max_tool_calls: int = 45,
    timeout_seconds: float = 240.0,
) -> AsyncIterator[dict[str, Any]]:
    """Direct single-hop OpenAI Responses API loop supporting BOTH:
    - Native Computer Use (`computer_call` -> `computer_call_output` with 1:1 `detail: "original"` screenshots)
    - Standard function tools (`function_call` -> `function_call_output`, including Optimus Ops & memory)
    """
    url = f"{base_url.rstrip('/')}/responses"
    headers = {"Authorization": f"Bearer {api_key}", "Content-Type": "application/json"}

    deadline = time.monotonic() + timeout_seconds
    previous_response_id: str | None = None
    if initial_images:
        content_blocks: list[dict[str, Any]] = [{"type": "input_text", "text": user_prompt}]
        for img in initial_images:
            b64 = img.get("base64")
            if b64:
                content_blocks.append({
                    "type": "input_image",
                    "image_url": f"data:{img.get('mime', 'image/jpeg')};base64,{b64}",
                    "detail": img.get("detail", "high"),
                })
        next_input: Any = [{"role": "user", "content": content_blocks}]
    else:
        next_input = user_prompt
    active_tools = list(tool_schemas)
    step = 0
    tool_calls_total = 0

    async with httpx.AsyncClient(timeout=httpx.Timeout(90.0, connect=15.0)) as client:
        while True:
            if cancel_event.is_set():
                return
            if time.monotonic() >= deadline:
                yield {"type": "error", "message": "Autobot run timed out."}
                return

            step += 1
            yield {"type": "turn_start", "step": step}

            payload: dict[str, Any] = {
                "model": model_id,
                "instructions": system_instructions,
                "input": next_input,
                "tools": active_tools,
            }
            if previous_response_id:
                payload["previous_response_id"] = previous_response_id

            try:
                resp = await client.post(url, headers=headers, json=payload)
            except Exception as exc:  # noqa: BLE001
                yield {"type": "error", "message": f"OpenAI request failed: {exc}"}
                return

            if resp.status_code == 400 and fallback_tool_schemas and step == 1 and "computer" in resp.text.lower():
                # Model rejected native {"type": "computer"} -> fall back cleanly to multimodal function tools!
                active_tools = list(fallback_tool_schemas)
                payload["tools"] = active_tools
                try:
                    resp = await client.post(url, headers=headers, json=payload)
                except Exception as exc:  # noqa: BLE001
                    yield {"type": "error", "message": f"OpenAI request failed: {exc}"}
                    return

            if resp.status_code != 200:
                try:
                    err_body = resp.json()
                    msg = (err_body.get("error") or {}).get("message") or resp.text[:400]
                except Exception:
                    msg = resp.text[:400]
                yield {"type": "error", "message": f"OpenAI API error ({resp.status_code}): {msg}"}
                return

            data = resp.json()
            previous_response_id = data.get("id")
            output_items = data.get("output") or []

            comp_calls = [it for it in output_items if it.get("type") == "computer_call"]
            fn_calls = [it for it in output_items if it.get("type") == "function_call"]
            text_parts: list[str] = []
            for it in output_items:
                if it.get("type") == "message":
                    for block in it.get("content") or []:
                        if block.get("type") in ("output_text", "text") and block.get("text"):
                            text_parts.append(block["text"])

            reply_text = "\n".join(text_parts).strip()

            if not comp_calls and not fn_calls:
                if reply_text:
                    yield {"type": "delta", "text": reply_text}
                    yield {"type": "message", "content": reply_text}
                return

            tool_outputs: list[dict[str, Any]] = []

            # 1. Execute native OpenAI Computer Use calls (`computer_call`)
            for cc in comp_calls:
                if cancel_event.is_set():
                    return
                tool_calls_total += 1
                if tool_calls_total > max_tool_calls:
                    yield {"type": "error", "message": f"Reached maximum of {max_tool_calls} tool calls."}
                    return

                call_id = cc.get("call_id") or cc.get("id") or f"cc-{tool_calls_total}"
                actions = cc.get("actions") or ([cc["action"]] if cc.get("action") else [])
                if not actions:
                    actions = [{"type": "screenshot"}]

                if len(actions) == 1:
                    label_name = f"computer_{actions[0].get('type', 'action')}"
                else:
                    kinds = ", ".join(dict.fromkeys(str(a.get("type", "")) for a in actions))
                    label_name = f"computer ({len(actions)}: {kinds})"

                yield {
                    "type": "tool_start",
                    "toolCallId": call_id,
                    "toolName": label_name,
                    "arguments": {"actions": actions},
                }

                if execute_computer_actions is None:
                    yield {
                        "type": "tool_end",
                        "toolCallId": call_id,
                        "success": False,
                        "error": "Native computer executor is not configured.",
                    }
                    yield {"type": "error", "message": "Native computer executor is not configured."}
                    return

                res = await execute_computer_actions(actions)
                ok = bool(res.get("ok", False))
                err_msg = res.get("error")
                img_b64 = res.get("imageBase64")
                mime = res.get("mime", "image/jpeg")

                yield {
                    "type": "tool_end",
                    "toolCallId": call_id,
                    "success": ok and bool(img_b64),
                    "result": f"Executed {res.get('executed', len(actions))} action(s)" if (ok and img_b64) else None,
                    "error": err_msg if not (ok and img_b64) else None,
                }

                if not img_b64:
                    yield {"type": "error", "message": err_msg or "Failed to capture screen for computer use."}
                    return

                comp_output: dict[str, Any] = {
                    "type": "computer_call_output",
                    "call_id": call_id,
                    "output": {
                        "type": "computer_screenshot",
                        "image_url": f"data:{mime};base64,{img_b64}",
                        "detail": "original",
                    },
                }
                if cc.get("pending_safety_checks"):
                    comp_output["acknowledged_safety_checks"] = cc["pending_safety_checks"]
                tool_outputs.append(comp_output)

            # 2. Execute standard function calls (`function_call`)
            for fc in fn_calls:
                if cancel_event.is_set():
                    return
                tool_calls_total += 1
                if tool_calls_total > max_tool_calls:
                    yield {"type": "error", "message": f"Reached maximum of {max_tool_calls} tool calls."}
                    return

                call_id = fc.get("call_id") or fc.get("id") or f"call-{tool_calls_total}"
                name = fc.get("name") or ""
                raw_args = fc.get("arguments") or "{}"
                try:
                    args = json.loads(raw_args) if isinstance(raw_args, str) else dict(raw_args)
                except Exception:
                    args = {}

                yield {"type": "tool_start", "toolCallId": call_id, "toolName": name, "arguments": args}

                res = await execute_tool(name, args)
                ok = bool(res.get("ok", True)) if isinstance(res, dict) else True
                vision_img = res.pop("_vision_image", None) if isinstance(res, dict) else None
                res_text = json.dumps(res, default=str)[:4000]

                yield {
                    "type": "tool_end",
                    "toolCallId": call_id,
                    "success": ok,
                    "result": res_text if ok else None,
                    "error": res.get("error") if isinstance(res, dict) and not ok else None,
                }

                if vision_img and isinstance(vision_img, dict) and vision_img.get("base64"):
                    mime = vision_img.get("mime", "image/jpeg")
                    tool_outputs.append({
                        "type": "function_call_output",
                        "call_id": call_id,
                        "output": [
                            {"type": "input_text", "text": res_text},
                            {
                                "type": "input_image",
                                "image_url": f"data:{mime};base64,{vision_img['base64']}",
                                "detail": "high",
                            },
                        ],
                    })
                else:
                    tool_outputs.append({
                        "type": "function_call_output",
                        "call_id": call_id,
                        "output": res_text,
                    })

            next_input = tool_outputs


async def run_ollama_multimodal_loop(
    *,
    ollama_base_url: str,
    model_name: str,
    system_instructions: str,
    user_prompt: str,
    tool_schemas: list[dict[str, Any]],
    execute_tool: Callable[[str, dict[str, Any]], Any],
    initial_images: list[dict[str, str]] | None = None,
    cancel_event: asyncio.Event,
    max_tool_calls: int = 30,
    timeout_seconds: float = 240.0,
    num_ctx: int = 32768,
) -> AsyncIterator[dict[str, Any]]:
    """Direct local Ollama `/api/chat` multimodal vision + tool-calling loop.

    Runs 100% locally on Apple Silicon (e.g. qwen3-vl:8b, qwen3.5:9b, qwen3:8b):
    - Sends raw base64 coordinate-gridded screenshots via Ollama's native `images` field
    - Keeps only the 2 most recent screenshots in context so 24 GB unified memory stays fast & 100% GPU
    - Disables slow hidden `<think>` loops automatically when supported (`think: false`) for snappy UI steps
    """
    base = ollama_base_url.rstrip("/")
    if base.endswith("/v1"):
        base = base[:-3]
    url = f"{base}/api/chat"
    ollama_tools = to_ollama_tools(tool_schemas)

    first_user_msg: dict[str, Any] = {"role": "user", "content": user_prompt}
    if initial_images:
        raw_imgs = [img["base64"] for img in initial_images if img.get("base64")]
        if raw_imgs:
            first_user_msg["images"] = raw_imgs

    messages: list[dict[str, Any]] = [
        {"role": "system", "content": system_instructions},
        first_user_msg,
    ]

    deadline = time.monotonic() + timeout_seconds
    step = 0
    tool_calls_total = 0
    send_think_false = True
    last_call_sig: str | None = None
    repeat_streak = 0
    nudges_used = 0
    max_nudges = 4

    def _looks_like_unfinished_narration(text: str) -> bool:
        low = text.strip().lower()
        if not low:
            return True
        if low.endswith(":"):
            return True
        intent_phrases = (
            "let me ",
            "i'll ",
            "i will ",
            "i am going to ",
            "i'm going to ",
            "first, i",
            "next, i",
            "now i'll",
            "now let me",
            "i need to ",
            "clicking ",
            "let's click",
        )
        return any(p in low for p in intent_phrases)

    def _prune_old_images(max_keep: int = 2) -> None:
        img_indices = [i for i, m in enumerate(messages) if m.get("images")]
        for idx in img_indices[:-max_keep]:
            messages[idx].pop("images", None)

    async with httpx.AsyncClient(timeout=httpx.Timeout(120.0, connect=10.0)) as client:
        while True:
            if cancel_event.is_set():
                return
            if time.monotonic() >= deadline:
                yield {"type": "error", "message": "Local Ollama Autobot run timed out."}
                return

            step += 1
            yield {"type": "turn_start", "step": step}
            _prune_old_images(2)

            payload: dict[str, Any] = {
                "model": model_name,
                "stream": False,
                "messages": messages,
                "tools": ollama_tools,
                "options": {"num_ctx": num_ctx, "temperature": 0.25, "repeat_penalty": 1.12},
            }
            if send_think_false:
                payload["think"] = False

            try:
                resp = await client.post(url, json=payload)
            except Exception as exc:  # noqa: BLE001
                yield {
                    "type": "error",
                    "message": f"Could not reach local Ollama at {base} ({exc}). Make sure Ollama is running.",
                }
                return

            if resp.status_code != 200:
                err_txt = resp.text[:400]
                # Retry once without `think` flag if an older/custom model rejects it
                if send_think_false and "think" in err_txt.lower():
                    send_think_false = False
                    payload.pop("think", None)
                    resp = await client.post(url, json=payload)
                if resp.status_code != 200:
                    try:
                        err_txt = resp.json().get("error") or resp.text[:400]
                    except Exception:
                        err_txt = resp.text[:400]
                    yield {"type": "error", "message": f"Ollama error ({resp.status_code}): {err_txt}"}
                    return

            data = resp.json()
            msg = data.get("message") or {}
            content = str(msg.get("content") or "").strip()
            tool_calls = msg.get("tool_calls") or []

            assistant_entry: dict[str, Any] = {"role": "assistant", "content": content}
            if tool_calls:
                assistant_entry["tool_calls"] = tool_calls
            messages.append(assistant_entry)

            if not tool_calls:
                if nudges_used < max_nudges and step <= 18 and _looks_like_unfinished_narration(content):
                    nudges_used += 1
                    print(f"[autobot] Ollama ({model_name}) step {step}: narrated without tool call -> auto-nudge {nudges_used}/{max_nudges}", flush=True)
                    messages.append({
                        "role": "user",
                        "content": (
                            "Do NOT describe what you plan to do in text — ACTUALLY CALL THE TOOL NOW "
                            "(for example `desktop_click_element`, `desktop_clipboard_write`, `desktop_press_hotkey`, "
                            "`desktop_batch`, or `desktop_screenshot`) and keep calling tools until the entire task "
                            "is visibly finished on screen."
                        ),
                    })
                    continue
                if content:
                    yield {"type": "delta", "text": content}
                    yield {"type": "message", "content": content}
                return

            latest_images: list[str] = []
            for tc in tool_calls:
                if cancel_event.is_set():
                    return
                tool_calls_total += 1
                if tool_calls_total > max_tool_calls:
                    yield {"type": "error", "message": f"Reached maximum of {max_tool_calls} tool calls."}
                    return

                fn = tc.get("function") or {}
                name = str(fn.get("name") or "")
                raw_args = fn.get("arguments") or {}
                if isinstance(raw_args, str):
                    try:
                        args = json.loads(raw_args)
                    except Exception:
                        args = {}
                elif isinstance(raw_args, dict):
                    args = dict(raw_args)
                else:
                    args = {}

                call_id = tc.get("id") or f"ollama-call-{tool_calls_total}"
                call_sig = f"{name}:{json.dumps(args, sort_keys=True, default=str)}"
                if call_sig == last_call_sig:
                    repeat_streak += 1
                else:
                    last_call_sig = call_sig
                    repeat_streak = 1

                if repeat_streak >= 2 and name in ("desktop_click", "desktop_double_click", "desktop_drag"):
                    print(f"[autobot] Ollama ({model_name}) step {step}: blocked duplicate {call_sig}", flush=True)
                    messages.append({
                        "role": "tool",
                        "tool_name": name,
                        "content": json.dumps({
                            "ok": False,
                            "error": (
                                f"Blocked repeating identical {name}({args}). That spot did not work — "
                                "use desktop_click_element(label='<exact button text>') or desktop_inspect_ui() "
                                "to find the exact target, or take a desktop_screenshot and pick a different approach."
                            ),
                        }),
                    })
                    continue

                print(f"[autobot] Ollama ({model_name}) step {step}: {name} {str(args)[:140]}", flush=True)
                yield {"type": "tool_start", "toolCallId": call_id, "toolName": name, "arguments": args}

                res = await execute_tool(name, args)
                ok = bool(res.get("ok", True)) if isinstance(res, dict) else True
                vision_img = res.pop("_vision_image", None) if isinstance(res, dict) else None
                res_text = json.dumps(res, default=str)[:4000]

                yield {
                    "type": "tool_end",
                    "toolCallId": call_id,
                    "success": ok,
                    "result": res_text if ok else None,
                    "error": res.get("error") if isinstance(res, dict) and not ok else None,
                }

                messages.append({
                    "role": "tool",
                    "tool_name": name,
                    "content": res_text,
                })
                if vision_img and isinstance(vision_img, dict) and vision_img.get("base64"):
                    latest_images.append(vision_img["base64"])

            if latest_images:
                messages.append({
                    "role": "user",
                    "content": (
                        "Attached is the live screenshot with a cyan macOS screen-pixel coordinate grid "
                        "(X along top, Y along left). CALL THE NEXT TOOL RIGHT NOW to make progress "
                        "(do not narrate your plan in plain text; only reply with text once the whole task is visually done)."
                    ),
                    "images": [latest_images[-1]],
                })
