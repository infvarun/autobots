"""macOS desktop computer-use and automation actions for Optimus Autobots.

Uses native macOS tools (screencapture, sips, osascript, pbpaste/pbcopy, open) so it
works out of the box with zero heavy native dependencies.
"""

from __future__ import annotations

import asyncio
import base64
import os
import platform
import shutil
import socket
import subprocess
import tempfile
from datetime import datetime, timezone
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

HOME = Path.home().resolve()
ALLOWED_ROOTS = {
    "desktop": (HOME / "Desktop").resolve(),
    "downloads": (HOME / "Downloads").resolve(),
    "documents": (HOME / "Documents").resolve(),
}

KEY_CODE_MAP = {
    "return": 36,
    "enter": 36,
    "tab": 48,
    "space": 49,
    "delete": 51,
    "backspace": 51,
    "escape": 53,
    "esc": 53,
    "left": 123,
    "right": 124,
    "down": 125,
    "up": 126,
}

MODIFIER_MAP = {
    "cmd": "command down",
    "command": "command down",
    "ctrl": "control down",
    "control": "control down",
    "opt": "option down",
    "option": "option down",
    "alt": "option down",
    "shift": "shift down",
}


def _run(cmd: list[str], timeout: float = 15.0, input_text: str | None = None) -> tuple[int, str, str]:
    proc = subprocess.run(
        cmd,
        input=input_text,
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    return proc.returncode, proc.stdout.strip(), proc.stderr.strip()


def _escape_as(text: str) -> str:
    return text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ")


def _screen_size() -> str:
    try:
        rc, out, _ = _run(
            ["osascript", "-e", 'tell application "Finder" to get bounds of window of desktop'],
            timeout=4.0,
        )
        if rc == 0 and out:
            parts = [p.strip() for p in out.split(",")]
            if len(parts) == 4:
                return f"{parts[2]}x{parts[3]}"
    except Exception:
        pass
    return "unknown"


def _check_accessibility() -> bool:
    try:
        rc, out, _ = _run(
            ["osascript", "-e", 'tell application "System Events" to get name of first application process whose frontmost is true'],
            timeout=3.0,
        )
        return rc == 0 and bool(out)
    except Exception:
        return False


def get_host_hello() -> dict[str, Any]:
    return {
        "type": "hello",
        "hostname": socket.gethostname(),
        "os": "macOS" if platform.system() == "Darwin" else platform.system(),
        "osVersion": platform.mac_ver()[0] or platform.release(),
        "screen": _screen_size(),
        "accessibility": _check_accessibility(),
        "capabilities": [
            "screenshot",
            "workspace_info",
            "open_app",
            "open_url",
            "click",
            "type_text",
            "hotkey",
            "clipboard_read",
            "clipboard_write",
            "list_files",
            "read_file",
            "write_file",
            "notify",
            "run_command",
        ],
    }


def _resolve_safe_path(rel: str) -> Path:
    cleaned = rel.strip().lstrip("~/").lstrip("/")
    if not cleaned:
        raise ValueError("Path cannot be empty. Start with Desktop, Downloads, or Documents.")
    parts = Path(cleaned).parts
    root_key = parts[0].lower()
    if root_key not in ALLOWED_ROOTS:
        raise ValueError("Path must start with Desktop, Downloads, or Documents.")
    root = ALLOWED_ROOTS[root_key]
    target = (root / Path(*parts[1:])).resolve()
    if target != root and root not in target.parents:
        raise ValueError("Path escapes allowed folder.")
    return target


def action_workspace_info(_params: dict[str, Any]) -> dict[str, Any]:
    front_app = "Unknown"
    front_window = ""
    open_apps: list[str] = []

    script = (
        'tell application "System Events"\n'
        '  set fa to name of first application process whose frontmost is true\n'
        '  set appList to name of every application process whose background only is false\n'
        '  set winTitle to ""\n'
        '  try\n'
        '    set winTitle to name of front window of application process fa\n'
        '  end try\n'
        '  return fa & "|||" & winTitle & "|||" & (appList as string)\n'
        'end tell'
    )
    try:
        rc, out, _ = _run(["osascript", "-e", script], timeout=6.0)
        if rc == 0 and "|||" in out:
            fa, wt, apps_str = out.split("|||", 2)
            front_app = fa.strip()
            front_window = wt.strip()
            open_apps = [a.strip() for a in apps_str.split(",") if a.strip()]
    except Exception:
        pass

    battery = ""
    try:
        rc, out, _ = _run(["pmset", "-g", "batt"], timeout=4.0)
        if rc == 0 and out:
            lines = [line.strip() for line in out.splitlines() if line.strip()]
            battery = lines[-1] if lines else ""
    except Exception:
        pass

    return {
        "hostname": socket.gethostname(),
        "activeApp": front_app,
        "activeWindow": front_window or None,
        "openApps": open_apps[:25],
        "screen": _screen_size(),
        "battery": battery or None,
        "localTime": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
    }


def action_screenshot(_params: dict[str, Any]) -> dict[str, Any]:
    if not shutil.which("screencapture"):
        raise RuntimeError("screencapture is only available on macOS.")
    info = action_workspace_info({})
    with tempfile.TemporaryDirectory(prefix="autobot-shot-") as tmp:
        raw_png = Path(tmp) / "raw.png"
        thumb_jpg = Path(tmp) / "thumb.jpg"
        rc, _, err = _run(["screencapture", "-x", "-t", "png", str(raw_png)], timeout=10.0)
        if rc != 0 or not raw_png.exists():
            raise RuntimeError(
                f"Screen capture failed ({err or 'permission denied'}). "
                "Grant Screen Recording permission in macOS System Settings -> Privacy & Security."
            )
        # Resize to a crisp 1100px JPEG for fast streaming to Optimus Console
        width, height = None, None
        if shutil.which("sips"):
            _run(["sips", "-Z", "1100", "-s", "format", "jpeg", "-s", "formatOptions", "72", str(raw_png), "--out", str(thumb_jpg)], timeout=10.0)
            rc_dim, out_dim, _ = _run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(thumb_jpg)], timeout=4.0)
            if rc_dim == 0:
                for line in out_dim.splitlines():
                    if "pixelWidth:" in line:
                        width = int(line.split(":", 1)[1].strip())
                    elif "pixelHeight:" in line:
                        height = int(line.split(":", 1)[1].strip())
        target = thumb_jpg if thumb_jpg.exists() else raw_png
        mime = "image/jpeg" if target == thumb_jpg else "image/png"
        b64 = base64.b64encode(target.read_bytes()).decode("ascii")
        return {
            "captured": True,
            "mime": mime,
            "imageBase64": b64,
            "width": width,
            "height": height,
            "activeApp": info.get("activeApp"),
            "activeWindow": info.get("activeWindow"),
            "openApps": info.get("openApps", []),
            "screen": info.get("screen"),
        }


def action_open_app(params: dict[str, Any]) -> dict[str, Any]:
    app_name = str(params.get("app_name") or "").strip()
    if not app_name:
        raise ValueError("app_name is required")
    rc, _, err = _run(["open", "-a", app_name], timeout=10.0)
    if rc != 0:
        raise RuntimeError(f"Could not open app '{app_name}': {err or 'not found'}")
    return {"opened": True, "app": app_name}


def action_open_url(params: dict[str, Any]) -> dict[str, Any]:
    url = str(params.get("url") or "").strip()
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise ValueError("Only valid http:// or https:// URLs are allowed.")
    rc, _, err = _run(["open", url], timeout=10.0)
    if rc != 0:
        raise RuntimeError(f"Could not open URL: {err}")
    return {"opened": True, "url": url}


def action_click(params: dict[str, Any]) -> dict[str, Any]:
    x = int(params["x"])
    y = int(params["y"])
    # Uses CoreGraphics via Swift one-liner if available, else AppleScript System Events click
    swift_code = (
        "import CoreGraphics; "
        f"let p = CGPoint(x: {x}, y: {y}); "
        "let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left); "
        "let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left); "
        "down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap);"
    )
    if shutil.which("swift"):
        rc, _, err = _run(["swift", "-e", swift_code], timeout=12.0)
        if rc == 0:
            return {"clicked": True, "x": x, "y": y}
        raise RuntimeError(f"Click failed (grant Accessibility permission if blocked): {err}")
    rc, _, err = _run(["osascript", "-e", f'tell application "System Events" to click at {{{x}, {y}}}'], timeout=8.0)
    if rc != 0:
        raise RuntimeError(f"Click failed (check macOS Accessibility permission): {err}")
    return {"clicked": True, "x": x, "y": y}


def action_type_text(params: dict[str, Any]) -> dict[str, Any]:
    text = str(params.get("text") or "")
    if not text:
        raise ValueError("text is required")
    escaped = _escape_as(text)
    rc, _, err = _run(
        ["osascript", "-e", f'tell application "System Events" to keystroke "{escaped}"'],
        timeout=10.0,
    )
    if rc != 0:
        raise RuntimeError(f"Type text failed (grant macOS Accessibility permission): {err}")
    return {"typed": True, "chars": len(text)}


def action_hotkey(params: dict[str, Any]) -> dict[str, Any]:
    raw_keys = params.get("keys") or []
    if not isinstance(raw_keys, list) or not raw_keys:
        raise ValueError("keys list is required")
    keys = [str(k).strip().lower() for k in raw_keys if str(k).strip()]
    modifiers = [MODIFIER_MAP[k] for k in keys if k in MODIFIER_MAP]
    main_keys = [k for k in keys if k not in MODIFIER_MAP]
    if not main_keys:
        raise ValueError("Provide at least one non-modifier key (e.g. ['command', 'c'])")
    main = main_keys[-1]
    using_clause = f" using {{{', '.join(modifiers)}}}" if modifiers else ""
    if main in KEY_CODE_MAP:
        script = f'tell application "System Events" to key code {KEY_CODE_MAP[main]}{using_clause}'
    elif len(main) == 1:
        script = f'tell application "System Events" to keystroke "{_escape_as(main)}"{using_clause}'
    else:
        raise ValueError(f"Unsupported key '{main}'")
    rc, _, err = _run(["osascript", "-e", script], timeout=8.0)
    if rc != 0:
        raise RuntimeError(f"Hotkey failed (grant macOS Accessibility permission): {err}")
    return {"pressed": keys}


def action_clipboard_read(_params: dict[str, Any]) -> dict[str, Any]:
    rc, out, err = _run(["pbpaste"], timeout=5.0)
    if rc != 0:
        raise RuntimeError(f"Clipboard read failed: {err}")
    truncated = len(out) > 8000
    return {"text": out[:8000], "chars": len(out), "truncated": truncated}


def action_clipboard_write(params: dict[str, Any]) -> dict[str, Any]:
    text = str(params.get("text") or "")
    rc, _, err = _run(["pbcopy"], timeout=5.0, input_text=text)
    if rc != 0:
        raise RuntimeError(f"Clipboard write failed: {err}")
    return {"copied": True, "chars": len(text)}


def action_list_files(params: dict[str, Any]) -> dict[str, Any]:
    folder = str(params.get("folder") or "Desktop")
    limit = max(1, min(int(params.get("limit") or 30), 100))
    target = _resolve_safe_path(folder)
    if not target.exists() or not target.is_dir():
        raise FileNotFoundError(f"Folder '~/{folder}' does not exist.")
    entries = []
    for p in target.iterdir():
        if p.name.startswith("."):
            continue
        try:
            st = p.stat()
            entries.append({
                "name": p.name,
                "kind": "dir" if p.is_dir() else "file",
                "bytes": st.st_size,
                "modified": datetime.fromtimestamp(st.st_mtime, tz=timezone.utc).strftime("%Y-%m-%d %H:%M UTC"),
                "_mtime": st.st_mtime,
            })
        except OSError:
            continue
    entries.sort(key=lambda e: e["_mtime"], reverse=True)
    for e in entries:
        e.pop("_mtime", None)
    return {"folder": f"~/{folder}", "count": len(entries), "items": entries[:limit]}


def action_read_file(params: dict[str, Any]) -> dict[str, Any]:
    rel = str(params.get("path") or "")
    target = _resolve_safe_path(rel)
    if not target.exists() or not target.is_file():
        raise FileNotFoundError(f"File '~/{rel}' not found.")
    raw = target.read_bytes()
    text = raw[:32_000].decode("utf-8", errors="replace")
    return {"path": f"~/{rel}", "bytes": len(raw), "truncated": len(raw) > 32_000, "content": text}


def action_write_file(params: dict[str, Any]) -> dict[str, Any]:
    rel = str(params.get("path") or "")
    content = str(params.get("content") or "")
    target = _resolve_safe_path(rel)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(content, encoding="utf-8")
    return {"written": True, "path": f"~/{rel}", "bytes": len(content.encode("utf-8"))}


def action_notify(params: dict[str, Any]) -> dict[str, Any]:
    title = _escape_as(str(params.get("title") or "Optimus Autobot"))
    message = _escape_as(str(params.get("message") or ""))
    script = f'display notification "{message}" with title "{title}" subtitle "Optimus Autobot"'
    rc, _, err = _run(["osascript", "-e", script], timeout=6.0)
    if rc != 0:
        raise RuntimeError(f"Notification failed: {err}")
    return {"notified": True, "title": title, "message": message}


def action_run_command(params: dict[str, Any]) -> dict[str, Any]:
    command = str(params.get("command") or "").strip()
    if not command:
        raise ValueError("command is required")
    proc = subprocess.run(
        ["/bin/zsh", "-lc", command],
        capture_output=True,
        text=True,
        timeout=20.0,
        cwd=str(HOME),
    )
    return {
        "exitCode": proc.returncode,
        "stdout": (proc.stdout or "")[:3500],
        "stderr": (proc.stderr or "")[:1500],
    }


ACTIONS = {
    "workspace_info": action_workspace_info,
    "screenshot": action_screenshot,
    "open_app": action_open_app,
    "open_url": action_open_url,
    "click": action_click,
    "type_text": action_type_text,
    "hotkey": action_hotkey,
    "clipboard_read": action_clipboard_read,
    "clipboard_write": action_clipboard_write,
    "list_files": action_list_files,
    "read_file": action_read_file,
    "write_file": action_write_file,
    "notify": action_notify,
    "run_command": action_run_command,
}


async def execute_action(action: str, params: dict[str, Any]) -> dict[str, Any]:
    fn = ACTIONS.get(action)
    if not fn:
        return {"ok": False, "error": f"Unknown desktop action '{action}'."}
    try:
        data = await asyncio.to_thread(fn, params or {})
        return {"ok": True, "data": data}
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": f"Desktop action '{action}' timed out."}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "error": str(exc) or type(exc).__name__}
