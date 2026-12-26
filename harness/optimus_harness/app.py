"""FastAPI app: session API with Server-Sent Events streaming."""

from __future__ import annotations

import asyncio
import contextlib
import hmac
import json
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated, Literal, Optional

from dotenv import load_dotenv
from fastapi import Depends, FastAPI, Header, HTTPException, Request, WebSocket
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse, PlainTextResponse, Response, StreamingResponse
from pydantic import BaseModel, Field

from .autobots import (
    AnnotationContext,
    AutobotCreate,
    AutobotManager,
    AutobotUpdate,
    HudSettings,
    OptimusAuthCompleteBody,
)
from .config import HarnessConfig, load_config
from .sessions import HttpError, SessionManager


class MessageBody(BaseModel):
    prompt: str = Field(min_length=1, max_length=16_000)
    #: "auto": investigate until resolved (plans itself for complex work).
    #: "plan": write Plan.md and stop for approval; send a follow-up in "auto" to execute it.
    mode: Literal["auto", "plan"] = "auto"
    #: What the user is looking at, e.g. {"app": "Clinical Supply Portal", "incident": "INC0104521"}.
    #: Lets "this app" resolve without the agent asking back.
    context: Optional[dict[str, Annotated[str, Field(max_length=200)]]] = Field(default=None, max_length=8)


class AutobotRunBody(BaseModel):
    prompt: str = Field(min_length=1, max_length=16_000)
    annotation: AnnotationContext | None = None


class ApprovalDecisionBody(BaseModel):
    approved: bool


def create_app(cfg: HarnessConfig | None = None) -> FastAPI:
    if cfg is None:
        # Local dev convenience. Real deployments should inject env vars from a
        # secret store (Key Vault, Vault, AWS Secrets Manager) instead.
        load_dotenv()
        cfg = load_config()

    sessions = SessionManager(cfg)
    autobots = AutobotManager(cfg, sessions)

    @asynccontextmanager
    async def lifespan(_app: FastAPI):
        await sessions.start()
        autobots.start_scheduler()
        try:
            yield
        finally:
            await autobots.stop_scheduler()
            await sessions.stop()

    app = FastAPI(title="Optimus harness", version="0.1.0", lifespan=lifespan)
    app.state.sessions = sessions
    app.state.autobots = autobots
    app.state.cfg = cfg

    if cfg.cors_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=cfg.cors_origins,
            allow_methods=["GET", "POST", "PUT", "DELETE"],
            allow_headers=["Authorization", "Content-Type"],
        )

    @app.exception_handler(HttpError)
    async def _http_error(_req: Request, exc: HttpError):
        return JSONResponse({"error": exc.message}, status_code=exc.status)

    # --- Auth (placeholder) -------------------------------------------------
    # A shared bearer token is NOT enterprise auth. Swap for OIDC/SSO (Entra ID)
    # at a gateway or here before exposing beyond localhost.
    def require_token(authorization: str | None = Header(default=None)) -> None:
        if not cfg.api_token:
            return
        got = (authorization or "").removeprefix("Bearer ")
        if not hmac.compare_digest(got.encode(), cfg.api_token.encode()):
            raise HTTPException(status_code=401, detail="Unauthorized")

    @app.get("/healthz")
    async def healthz():
        return {"ok": True, "model": cfg.model, "provider": cfg.provider_label, "baseUrl": cfg.provider["base_url"]}

    api = [Depends(require_token)]

    @app.post("/api/sessions", status_code=201, dependencies=api)
    async def create_session():
        return {"id": await sessions.create()}

    @app.get("/api/sessions", dependencies=api)
    async def list_sessions():
        return {"sessions": sessions.list()}

    @app.get("/api/sessions/{sid}", dependencies=api)
    async def session_state(sid: str):
        """Current plan, last resolution and workspace files (for reconnecting UIs)."""
        return sessions.state(sid)

    @app.get("/api/sessions/{sid}/files", dependencies=api)
    async def list_files(sid: str):
        return {"files": sessions.files(sid)}

    @app.get("/api/sessions/{sid}/files/{name}", dependencies=api)
    async def read_file(sid: str, name: str):
        return PlainTextResponse(sessions.read_file(sid, name), media_type="text/markdown")

    @app.delete("/api/sessions/{sid}", dependencies=api)
    async def delete_session(sid: str):
        return Response(status_code=204 if await sessions.delete(sid) else 404)

    @app.post("/api/sessions/{sid}/abort", status_code=202, dependencies=api)
    async def abort_session(sid: str):
        await sessions.abort(sid)
        return {"aborted": True}

    @app.post("/api/sessions/{sid}/messages", dependencies=api)
    async def send_message(sid: str, body: MessageBody, request: Request):
        """Stream the reply as Server-Sent Events. Each `data:` line is a JSON
        event; the stream always ends with {"type": "done"}."""
        sessions.assert_ready(sid)  # 404 / 409 as JSON, before SSE headers

        async def stream():
            # The agent runs in its own task and feeds a queue, so a quiet period
            # (a local model thinking for a minute) never cancels it; we just send
            # SSE heartbeats meanwhile.
            q: asyncio.Queue[dict | None] = asyncio.Queue()

            async def produce() -> None:
                try:
                    async for ev in sessions.send_turn(sid, body.prompt, body.mode, body.context):
                        await q.put(ev)
                except HttpError as exc:
                    await q.put({"type": "error", "message": exc.message})
                    await q.put({"type": "done", "outcome": "error"})
                except Exception as exc:  # noqa: BLE001
                    await q.put({"type": "error", "message": str(exc) or type(exc).__name__})
                    await q.put({"type": "done", "outcome": "error"})
                finally:
                    await q.put(None)

            producer = asyncio.create_task(produce())
            try:
                while True:
                    try:
                        ev = await asyncio.wait_for(q.get(), timeout=15)
                    except asyncio.TimeoutError:
                        if await request.is_disconnected():
                            break
                        yield ": ping\n\n"  # keeps proxies from closing idle streams
                        continue
                    if ev is None:
                        break
                    yield f"event: {ev['type']}\ndata: {json.dumps(ev, default=str)}\n\n"
            finally:
                # If the client went away mid-run, cancelling the producer closes the
                # agent run, which aborts it so we stop spending tokens.
                if not producer.done():
                    producer.cancel()
                    with contextlib.suppress(asyncio.CancelledError, Exception):
                        await producer

        return StreamingResponse(
            stream(),
            media_type="text/event-stream",
            headers={"Cache-Control": "no-cache, no-transform", "X-Accel-Buffering": "no"},
        )

    # --- Autobots (desktop bots, up to 5) -----------------------------------

    @app.get("/api/autobots", dependencies=api)
    async def list_autobots():
        return autobots.list_payload()

    @app.post("/api/autobots", status_code=201, dependencies=api)
    async def create_autobot(body: AutobotCreate):
        return autobots.create_bot(body)

    @app.get("/api/autobots/desktop", dependencies=api)
    async def desktop_status():
        return autobots.bridge.status()

    @app.get("/api/autobots/hud", dependencies=api)
    async def get_hud_settings():
        return autobots.get_hud()

    @app.put("/api/autobots/hud", dependencies=api)
    async def update_hud_settings(body: HudSettings):
        return autobots.update_hud(body.model_dump())

    @app.post("/api/autobots/auth/start", dependencies=api)
    async def start_autobot_auth(consoleOrigin: str = "http://localhost:5173"):
        return autobots.start_web_auth(consoleOrigin)

    @app.post("/api/autobots/auth/complete", dependencies=api)
    async def complete_autobot_auth(body: OptimusAuthCompleteBody):
        return autobots.complete_web_auth(body)

    @app.get("/api/autobots/auth/poll/{state}", dependencies=api)
    async def poll_autobot_auth(state: str):
        return autobots.poll_web_auth(state)

    @app.get("/api/autobots/auth/session", dependencies=api)
    async def get_autobot_auth_session():
        return autobots.get_auth_session()

    @app.post("/api/autobots/auth/logout", dependencies=api)
    async def logout_autobot_auth():
        return autobots.logout_auth()

    @app.get("/api/autobots/desktop/download", dependencies=api)
    async def download_desktop_app():
        zip_path = (
            Path(__file__).resolve().parents[2]
            / "autobot-desktop"
            / "macos-app"
            / "dist"
            / "Optimus-Autobots-macOS.zip"
        )
        if not zip_path.exists():
            raise HttpError(404, "macOS app archive not built yet. Run autobot-desktop/macos-app/build_app.sh.")
        return FileResponse(
            path=str(zip_path),
            filename="Optimus-Autobots-macOS.zip",
            media_type="application/zip",
        )

    @app.get("/api/autobots/runs", dependencies=api)
    async def list_autobot_runs(botId: str | None = None):
        return {"runs": autobots.list_runs(botId)}

    @app.get("/api/autobots/playbooks", dependencies=api)
    async def list_autobot_playbooks():
        return {"playbooks": autobots.memory.all_playbooks()}

    @app.get("/api/autobots/{bot_id}/memory", dependencies=api)
    async def get_autobot_memory(bot_id: str):
        autobots.get_bot(bot_id)
        return autobots.memory.load_bot(bot_id)

    @app.delete("/api/autobots/{bot_id}/memory", dependencies=api)
    async def clear_autobot_memory(bot_id: str):
        autobots.get_bot(bot_id)
        autobots.memory.clear_bot(bot_id)
        return Response(status_code=204)

    @app.get("/api/autobots/{bot_id}/messages", dependencies=api)
    async def get_autobot_messages(bot_id: str, limit: int = 100):
        autobots.get_bot(bot_id)
        return {"messages": autobots.chat_db.list_messages(bot_id, limit=min(max(limit, 1), 200))}

    @app.delete("/api/autobots/{bot_id}/messages", dependencies=api)
    async def clear_autobot_messages(bot_id: str):
        autobots.get_bot(bot_id)
        autobots.chat_db.clear_messages(bot_id)
        return Response(status_code=204)

    @app.post("/api/autobots/approvals/{approval_id}", dependencies=api)
    async def decide_approval(approval_id: str, body: ApprovalDecisionBody):
        return autobots.resolve_approval(approval_id, body.approved)

    @app.post("/api/autobots/runs/{run_id}/abort", status_code=202, dependencies=api)
    async def abort_autobot_run(run_id: str):
        return {"aborted": await autobots.abort_run(run_id)}

    @app.put("/api/autobots/{bot_id}", dependencies=api)
    async def update_autobot(bot_id: str, body: AutobotUpdate):
        return autobots.update_bot(bot_id, body)

    @app.delete("/api/autobots/{bot_id}", dependencies=api)
    async def delete_autobot(bot_id: str):
        return Response(status_code=204 if autobots.delete_bot(bot_id) else 404)

    @app.post("/api/autobots/{bot_id}/run", dependencies=api)
    async def run_autobot(bot_id: str, body: AutobotRunBody, request: Request):
        autobots.get_bot(bot_id)  # 404 as JSON before SSE headers

        async def stream():
            q: asyncio.Queue[dict | None] = asyncio.Queue()

            async def produce() -> None:
                try:
                    async for ev in autobots.run_bot(bot_id, body.prompt, annotation=body.annotation):
                        await q.put(ev)
                except HttpError as exc:
                    await q.put({"type": "error", "message": exc.message})
                    await q.put({"type": "done", "outcome": "error"})
                except Exception as exc:  # noqa: BLE001
                    await q.put({"type": "error", "message": str(exc) or type(exc).__name__})
                    await q.put({"type": "done", "outcome": "error"})
                finally:
                    await q.put(None)

            producer = asyncio.create_task(produce())
            try:
                while True:
                    try:
                        ev = await asyncio.wait_for(q.get(), timeout=15)
                    except asyncio.TimeoutError:
                        if await request.is_disconnected():
                            break
                        yield ": ping\n\n"
                        continue
                    if ev is None:
                        break
                    yield f"event: {ev['type']}\ndata: {json.dumps(ev, default=str)}\n\n"
            finally:
                if not producer.done():
                    producer.cancel()
                    with contextlib.suppress(asyncio.CancelledError, Exception):
                        await producer

        return StreamingResponse(
            stream(),
            media_type="text/event-stream",
            headers={"Cache-Control": "no-cache, no-transform", "X-Accel-Buffering": "no"},
        )

    @app.websocket("/api/autobots/agent/ws")
    async def autobot_desktop_ws(websocket: WebSocket):
        if cfg.api_token:
            token = (websocket.headers.get("authorization") or "").removeprefix("Bearer ")
            if not hmac.compare_digest(token.encode(), cfg.api_token.encode()):
                await websocket.close(code=4401)
                return
        await autobots.bridge.attach(websocket)

    return app
