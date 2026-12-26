"""Streamable HTTP MCP client for the official hosted draw.io MCP server (https://mcp.draw.io/mcp).

Enables any Autobot (OpenAI GPT-5.4/5.5 or local Ollama qwen3.5:9b / qwen3-vl:8b)
to generate styled, auto-laid-out, fully editable draw.io diagrams from Mermaid,
XML, PlantUML, or CSV in a single fast tool call and open the rendered edit link
directly in the user's browser.
"""

from __future__ import annotations

import json
import os
import re
from typing import Any

import httpx

DEFAULT_DRAWIO_MCP_URL = "https://mcp.draw.io/mcp"
_EDIT_URL_RE = re.compile(r"https://app\.diagrams\.net/[^\s\"'<>)]+")


def drawio_mcp_url() -> str:
    return (os.environ.get("DRAWIO_MCP_URL") or DEFAULT_DRAWIO_MCP_URL).strip()


def extract_drawio_edit_url(texts: list[str]) -> str | None:
    for t in texts:
        m = _EDIT_URL_RE.search(t)
        if m:
            return m.group(0).rstrip(".,;")
    return None


def _parse_mcp_response(resp: httpx.Response) -> dict[str, Any]:
    ct = (resp.headers.get("content-type") or "").lower()
    if "text/event-stream" in ct:
        last_json: dict[str, Any] = {}
        for line in resp.text.splitlines():
            if line.startswith("data:"):
                raw = line[5:].strip()
                if raw:
                    try:
                        last_json = json.loads(raw)
                    except Exception:
                        pass
        return last_json
    return resp.json()


class DrawioMCPClient:
    """Lightweight async MCP Streamable HTTP client for `https://mcp.draw.io/mcp`."""

    def __init__(self, endpoint: str | None = None) -> None:
        self.endpoint = endpoint or drawio_mcp_url()
        self._headers = {
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
            "User-Agent": "optimus-autobots-mcp/0.1",
        }

    async def call_tool(self, name: str, arguments: dict[str, Any], timeout: float = 30.0) -> dict[str, Any]:
        """Initialize an MCP session and invoke a draw.io MCP tool cleanly."""
        try:
            async with httpx.AsyncClient(timeout=httpx.Timeout(timeout, connect=10.0)) as client:
                init_resp = await client.post(
                    self.endpoint,
                    headers=self._headers,
                    json={
                        "jsonrpc": "2.0",
                        "id": 1,
                        "method": "initialize",
                        "params": {
                            "protocolVersion": "2025-03-26",
                            "capabilities": {},
                            "clientInfo": {"name": "optimus-autobots", "version": "0.1.0"},
                        },
                    },
                )
                if init_resp.status_code != 200:
                    return {
                        "ok": False,
                        "error": f"draw.io MCP initialize failed (HTTP {init_resp.status_code}): {init_resp.text[:250]}",
                    }

                sid = init_resp.headers.get("mcp-session-id") or init_resp.headers.get("Mcp-Session-Id")
                call_headers = dict(self._headers)
                if sid:
                    call_headers["Mcp-Session-Id"] = sid

                clean_args = {k: v for k, v in arguments.items() if v is not None and v != ""}
                call_resp = await client.post(
                    self.endpoint,
                    headers=call_headers,
                    json={
                        "jsonrpc": "2.0",
                        "id": 2,
                        "method": "tools/call",
                        "params": {"name": name, "arguments": clean_args},
                    },
                )
                if call_resp.status_code != 200:
                    return {
                        "ok": False,
                        "error": f"draw.io MCP tool '{name}' failed (HTTP {call_resp.status_code}): {call_resp.text[:250]}",
                    }

                payload = _parse_mcp_response(call_resp)
                if payload.get("error"):
                    err = payload["error"]
                    msg = err.get("message") if isinstance(err, dict) else str(err)
                    return {"ok": False, "error": f"draw.io MCP error: {msg}"}

                result = payload.get("result") or {}
                is_error = bool(result.get("isError", False))
                blocks = result.get("content") or []
                texts = [str(b.get("text") or "") for b in blocks if isinstance(b, dict) and b.get("text")]

                edit_url = extract_drawio_edit_url(texts)
                summary_parts: list[str] = []
                converted_format: str | None = None
                for t in texts:
                    if t.strip().startswith("{"):
                        try:
                            obj = json.loads(t)
                            if obj.get("converted"):
                                converted_format = str(obj["converted"])
                            if obj.get("error"):
                                summary_parts.append(str(obj["error"]))
                            continue
                        except Exception:
                            pass
                    if "https://app.diagrams.net/" not in t and "The user sees the diagram itself" not in t:
                        summary_parts.append(t.strip())

                out: dict[str, Any] = {
                    "ok": not is_error,
                    "tool": name,
                    "summary": " ".join(summary_parts)[:1800] or ("Diagram created." if not is_error else "Diagram error."),
                }
                if edit_url:
                    out["editUrl"] = edit_url
                if converted_format:
                    out["converted"] = converted_format
                if is_error:
                    out["error"] = out["summary"]
                return out
        except Exception as exc:  # noqa: BLE001
            return {"ok": False, "error": f"Could not reach draw.io MCP at {self.endpoint}: {exc}"}
