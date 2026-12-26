"""Lightweight SQLite store for persistent Autobot chat history (zero Docker needed).

Stores every user prompt and Autobot reply per bot under `<data_dir>/optimus.db`
so conversations survive Desktop App and Harness restarts cleanly.
"""

from __future__ import annotations

import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


def _utc_now() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _short_local_time() -> str:
    return datetime.now().strftime("%-I:%M %p")


class AutobotChatDB:
    def __init__(self, data_dir: Path) -> None:
        data_dir.mkdir(parents=True, exist_ok=True)
        self._db_path = data_dir / "optimus.db"
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self._db_path)
        conn.row_factory = sqlite3.Row
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS chat_messages (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    bot_id TEXT NOT NULL,
                    role TEXT NOT NULL,
                    text TEXT NOT NULL,
                    time_label TEXT NOT NULL,
                    tools_json TEXT NOT NULL DEFAULT '[]',
                    outcome TEXT,
                    created_at TEXT NOT NULL
                )
                """
            )
            conn.execute(
                "CREATE INDEX IF NOT EXISTS idx_chat_bot_id ON chat_messages (bot_id, id)"
            )

    def append_turn(
        self,
        bot_id: str,
        user_text: str,
        bot_text: str,
        tools: list[dict[str, Any]] | None = None,
        outcome: str = "answered",
        time_label: str | None = None,
    ) -> None:
        now_iso = _utc_now()
        tlabel = time_label or _short_local_time()
        tools_str = json.dumps(tools or [], default=str)
        with self._connect() as conn:
            conn.execute(
                "INSERT INTO chat_messages (bot_id, role, text, time_label, tools_json, outcome, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                (bot_id, "user", user_text, tlabel, "[]", None, now_iso),
            )
            if bot_text or tools:
                conn.execute(
                    "INSERT INTO chat_messages (bot_id, role, text, time_label, tools_json, outcome, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                    (bot_id, "bot", bot_text, tlabel, tools_str, outcome, now_iso),
                )

    def list_messages(self, bot_id: str, limit: int = 100) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT id, bot_id, role, text, time_label, tools_json, outcome, created_at
                FROM chat_messages
                WHERE bot_id = ?
                ORDER BY id DESC
                LIMIT ?
                """,
                (bot_id, limit),
            ).fetchall()
        items: list[dict[str, Any]] = []
        for r in reversed(rows):
            try:
                tools = json.loads(r["tools_json"] or "[]")
            except Exception:
                tools = []
            items.append({
                "id": str(r["id"]),
                "botId": r["bot_id"],
                "role": r["role"],
                "text": r["text"],
                "time": r["time_label"],
                "tools": tools,
                "outcome": r["outcome"],
                "createdAt": r["created_at"],
            })
        return items

    def clear_messages(self, bot_id: str) -> None:
        with self._connect() as conn:
            conn.execute("DELETE FROM chat_messages WHERE bot_id = ?", (bot_id,))

    def seed_from_runs_if_empty(self, runs: list[Any]) -> None:
        """One-time migration from legacy autobot_runs.json when optimus.db is brand new."""
        with self._connect() as conn:
            count = conn.execute("SELECT COUNT(*) FROM chat_messages").fetchone()[0]
        if count > 0 or not runs:
            return
        # Insert oldest first so chronological order is preserved
        for r in reversed(runs[:20]):
            self.append_turn(
                bot_id=r.bot_id,
                user_text=r.prompt,
                bot_text=r.answer or f"({r.outcome})",
                tools=[],
                outcome=r.outcome,
                time_label=r.started_at[11:16] + " UTC",
            )
