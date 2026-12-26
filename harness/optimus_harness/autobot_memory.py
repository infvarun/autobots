"""Persistent long-running memory and learned app playbooks for Autobots.

Stored as clean JSON under `<data_dir>/memory/` so every Autobot remembers user
preferences, Pfizer Digital context, recent conversation turns, and learned app
tips across restarts.
"""

from __future__ import annotations

import json
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

MAX_FACTS_PER_BOT = 40
MAX_TURNS_PER_BOT = 14
MAX_TIPS_PER_APP = 10


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


DEFAULT_PLAYBOOKS: dict[str, list[str]] = {
    "Freeform": [
        "Open Freeform with `desktop_open_app('Freeform', maximize=true)` so the board fills the visible screen and clicks never hit outside the window.",
        "Turn on Connectors (bottom-right connector button or View -> Show Connectors): clicking a node reveals 4 blue arrow handles — dragging a blue handle out into open space automatically creates a snapped arrow AND connected node!",
        "After typing text inside a sticky note, ALWAYS press Escape before dragging it; dragging while editing text only highlights text.",
        "Arrange flowchart nodes on a clean non-overlapping grid spaced at least 230px apart (zoom out with Cmd+- or create a fresh board with Cmd+N if crowded).",
        "Always visually verify the final board on the screenshot to confirm zero overlaps and visible arrows before replying.",
    ],
    "Calculator": [
        "Always press Escape (`hotkey: ['escape']`) or click `AC` before starting a new calculation so leftover digits never corrupt the result.",
        "Verify the displayed number matches the exact expected mathematical answer (respecting order of operations); if not, clear and redo it automatically.",
    ],
    "Surfshark": [
        "Click 'Quick Connect' or 'Fastest location' to initiate VPN, wait 3-4 seconds, then visually inspect `desktop_screenshot` for a green Connected / Disconnect indicator.",
    ],
    "draw.io": [
        "USE THE OFFICIAL DRAW.IO MCP TOOL FIRST: call `drawio_create_diagram(mermaid='flowchart TD\\n...', open_in_browser=true)` — it calls https://mcp.draw.io/mcp to convert your Mermaid/XML/PlantUML into beautifully laid-out, styled, native editable draw.io shapes and automatically opens the finished diagram directly in the user's browser in 1 second!",
        "Never waste time clicking draw.io menus or dragging boxes manually when `drawio_create_diagram` is available.",
        "If `drawio_create_diagram` reports a Mermaid syntax error, fix the syntax and call `drawio_create_diagram` again.",
        "For AWS/Azure/GCP/Kubernetes/Cisco architecture diagrams, call `drawio_search_shapes` if you need specific icon styles.",
    ],
}


class AutobotMemoryStore:
    """Durable per-bot memory + shared learned app playbooks."""

    def __init__(self, data_dir: Path) -> None:
        self._dir = data_dir / "memory"
        self._dir.mkdir(parents=True, exist_ok=True)
        self._playbooks_path = self._dir / "playbooks.json"
        self._playbooks: dict[str, list[str]] = self._load_playbooks()

    def _bot_path(self, bot_id: str) -> Path:
        safe = "".join(c for c in bot_id if c.isalnum() or c in ("-", "_")) or "bot"
        return self._dir / f"{safe}.json"

    def _load_playbooks(self) -> dict[str, list[str]]:
        if self._playbooks_path.exists():
            try:
                raw = json.loads(self._playbooks_path.read_text(encoding="utf-8"))
                if isinstance(raw, dict):
                    merged = {k: list(v) for k, v in DEFAULT_PLAYBOOKS.items()}
                    for app, tips in raw.items():
                        if isinstance(tips, list):
                            merged[app] = [str(t) for t in tips[:MAX_TIPS_PER_APP]]
                    return merged
            except Exception:
                pass
        self._save_playbooks_data(DEFAULT_PLAYBOOKS)
        return {k: list(v) for k, v in DEFAULT_PLAYBOOKS.items()}

    def _save_playbooks_data(self, data: dict[str, list[str]]) -> None:
        self._dir.mkdir(parents=True, exist_ok=True)
        self._playbooks_path.write_text(json.dumps(data, indent=2), encoding="utf-8")

    def load_bot(self, bot_id: str) -> dict[str, Any]:
        p = self._bot_path(bot_id)
        if p.exists():
            try:
                raw = json.loads(p.read_text(encoding="utf-8"))
                if isinstance(raw, dict):
                    return {
                        "facts": list(raw.get("facts") or []),
                        "turns": list(raw.get("turns") or []),
                    }
            except Exception:
                pass
        return {"facts": [], "turns": []}

    def _save_bot(self, bot_id: str, data: dict[str, Any]) -> None:
        self._dir.mkdir(parents=True, exist_ok=True)
        self._bot_path(bot_id).write_text(json.dumps(data, indent=2), encoding="utf-8")

    def remember_fact(self, bot_id: str, fact: str, category: str = "general") -> dict[str, Any]:
        cleaned = fact.strip()
        if not cleaned:
            return {"ok": False, "error": "Fact cannot be empty."}
        data = self.load_bot(bot_id)
        facts: list[dict[str, str]] = data["facts"]
        # Deduplicate case-insensitively
        low = cleaned.lower()
        facts = [f for f in facts if str(f.get("fact", "")).lower() != low]
        facts.append({"fact": cleaned[:300], "category": category[:30], "savedAt": _utc_now()})
        data["facts"] = facts[-MAX_FACTS_PER_BOT:]
        self._save_bot(bot_id, data)
        return {"ok": True, "saved": cleaned, "totalFacts": len(data["facts"])}

    def record_turn(self, bot_id: str, user_prompt: str, assistant_answer: str, tools_used: list[str] | None = None) -> None:
        data = self.load_bot(bot_id)
        turns: list[dict[str, Any]] = data["turns"]
        turns.append({
            "at": _utc_now(),
            "user": user_prompt[:500],
            "assistant": assistant_answer[:700],
            "tools": (tools_used or [])[:12],
        })
        data["turns"] = turns[-MAX_TURNS_PER_BOT:]
        self._save_bot(bot_id, data)

    def clear_bot(self, bot_id: str) -> None:
        self._save_bot(bot_id, {"facts": [], "turns": []})

    def learn_playbook(self, app_name: str, tip: str) -> dict[str, Any]:
        app = app_name.strip()[:60]
        cleaned = tip.strip()[:300]
        if not app or not cleaned:
            return {"ok": False, "error": "app_name and tip are required."}
        # Match existing app key case-insensitively
        target_key = next((k for k in self._playbooks if k.lower() == app.lower()), app)
        tips = list(self._playbooks.get(target_key, []))
        if not any(t.lower() == cleaned.lower() for t in tips):
            tips.append(cleaned)
        self._playbooks[target_key] = tips[-MAX_TIPS_PER_APP:]
        self._save_playbooks_data(self._playbooks)
        return {"ok": True, "app": target_key, "tipCount": len(self._playbooks[target_key])}

    def all_playbooks(self) -> dict[str, list[str]]:
        return {k: list(v) for k, v in self._playbooks.items()}

    def format_context(self, bot_id: str, current_prompt: str) -> str:
        """Build a concise, high-signal persistent memory + relevant playbook block for the prompt."""
        data = self.load_bot(bot_id)
        sections: list[str] = []

        facts = data.get("facts") or []
        if facts:
            lines = [f"- [{f.get('category', 'note')}] {f.get('fact')}" for f in facts[-15:]]
            sections.append("Long-term memory about this user & workspace:\n" + "\n".join(lines))

        # Include playbooks matching any app mentioned in prompt or recent turns
        haystack = current_prompt.lower()
        for t in (data.get("turns") or [])[-3:]:
            haystack += " " + str(t.get("user", "")).lower()
        matched_playbooks: list[str] = []
        for app, tips in self._playbooks.items():
            if app.lower() in haystack:
                tip_block = "\n".join(f"  * {tip}" for tip in tips)
                matched_playbooks.append(f"- {app}:\n{tip_block}")
        if matched_playbooks:
            sections.append("Learned app playbooks (follow these proven techniques):\n" + "\n".join(matched_playbooks))

        turns = data.get("turns") or []
        if turns:
            recap = []
            for t in turns[-6:]:
                recap.append(f"User: {t.get('user', '')}\nAssistant: {t.get('assistant', '')}")
            sections.append("Recent persistent conversation history:\n" + "\n---\n".join(recap))

        return "\n\n".join(sections)
