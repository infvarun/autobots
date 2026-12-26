"""Tests for Autobots registry, 5-bot cap, desktop WebSocket bridge, and approvals."""

from __future__ import annotations

import asyncio
from pathlib import Path

from fastapi.testclient import TestClient

from optimus_harness.app import create_app
from optimus_harness.config import HarnessConfig


def _make_cfg(tmp_path: Path) -> HarnessConfig:
    return HarnessConfig(
        model="mock-1",
        provider={"name": "byok", "type": "openai", "base_url": "http://127.0.0.1:11435/v1"},
        provider_label="openai",
        data_dir=tmp_path / "data",
    )


def test_autobots_crud_and_five_bot_limit(tmp_path: Path):
    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)

    # Default starter fleet has 3 bots, maxBots=5
    res = client.get("/api/autobots")
    assert res.status_code == 200
    body = res.json()
    assert body["maxBots"] == 5
    assert len(body["bots"]) == 3
    assert body["desktop"]["connected"] is False

    # Create #4 and #5
    for idx in (4, 5):
        r = client.post(
            "/api/autobots",
            json={
                "name": f"Autobot {idx}",
                "role": f"Custom task {idx}",
                "color": "violet",
                "instructions": "Help with custom tasks",
            },
        )
        assert r.status_code == 201, r.text

    # #6 must be rejected with 409
    r6 = client.post(
        "/api/autobots",
        json={"name": "Autobot 6", "role": "Too many", "color": "blue"},
    )
    assert r6.status_code == 409

    # Update one bot
    bot_id = client.get("/api/autobots").json()["bots"][-1]["id"]
    ru = client.put(f"/api/autobots/{bot_id}", json={"name": "Jazz Prime", "safety_mode": "autonomous"})
    assert ru.status_code == 200
    assert ru.json()["name"] == "Jazz Prime"
    assert ru.json()["safety_mode"] == "autonomous"

    # Delete one bot, now we have 4 and can create again
    rd = client.delete(f"/api/autobots/{bot_id}")
    assert rd.status_code == 204
    assert len(client.get("/api/autobots").json()["bots"]) == 4


def test_desktop_bridge_websocket_and_rpc(tmp_path: Path):
    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)

    with client.websocket_connect("/api/autobots/agent/ws") as ws:
        ws.send_json({
            "type": "hello",
            "hostname": "Varuns-MacBook",
            "os": "macOS",
            "osVersion": "15.2",
            "screen": "1512x982",
            "accessibility": True,
            "capabilities": ["screenshot", "workspace_info", "notify"],
        })
        ack = ws.receive_json()
        assert ack["type"] == "hello_ack"

        status = client.get("/api/autobots/desktop").json()
        assert status["connected"] is True
        assert status["hostname"] == "Varuns-MacBook"
        assert status["screen"] == "1512x982"

    # After disconnect, status goes offline
    status_after = client.get("/api/autobots/desktop").json()
    assert status_after["connected"] is False


def test_approval_gate_resolution(tmp_path: Path):
    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)

    # Unknown approval returns 404
    assert client.post("/api/autobots/approvals/missing", json={"approved": True}).status_code == 404

    # Register a pending future and resolve it via HTTP
    loop = asyncio.new_event_loop()
    try:
        fut = loop.create_future()
        app.state.autobots._approvals["apr-test"] = fut
        res = client.post("/api/autobots/approvals/apr-test", json={"approved": True})
        assert res.status_code == 200
        assert res.json()["approved"] is True
        assert fut.result() is True
    finally:
        loop.close()


def test_web_auth_handoff_and_hud_settings(tmp_path: Path):
    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)

    # Start auth flow
    r_start = client.post("/api/autobots/auth/start")
    assert r_start.status_code == 200
    state = r_start.json()["state"]
    assert client.get(f"/api/autobots/auth/poll/{state}").json()["status"] == "pending"

    # Complete from Optimus Web
    r_done = client.post(
        "/api/autobots/auth/complete",
        json={
            "state": state,
            "user_name": "Varun",
            "user_email": "varun@pfizer.com",
            "user_initials": "VA",
            "team_name": "Clinical Systems",
            "apps": ["Clinical Supply Portal", "LabTrack LIMS"],
            "permissions": {
                "optimus_ops": True,
                "computer_use": True,
                "files_clipboard": True,
                "shell_automation": False,
                "change_proposals": True,
            },
        },
    )
    assert r_done.status_code == 200
    assert r_done.json()["signed_in"] is True

    # Poll returns authorized session
    polled = client.get(f"/api/autobots/auth/poll/{state}").json()
    assert polled["status"] == "authorized"
    assert polled["session"]["team_name"] == "Clinical Systems"
    assert polled["session"]["permissions"]["shell_automation"] is False

    # HUD settings round-trip
    r_hud = client.put(
        "/api/autobots/hud",
        json={
            "auto_hide_window": True,
            "edge_glow_enabled": True,
            "edge_glow_target": "browser",
            "edge_glow_intensity": 0.85,
            "miro_pointer_enabled": True,
            "animation_speed": "soothing",
            "show_top_pill": True,
        },
    )
    assert r_hud.status_code == 200
    assert r_hud.json()["edge_glow_intensity"] == 0.85
    assert client.get("/api/autobots/hud").json()["animation_speed"] == "soothing"


def test_persistent_memory_and_playbooks(tmp_path: Path):
    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)

    # Default playbooks seeded
    pbs = client.get("/api/autobots/playbooks").json()["playbooks"]
    assert "Freeform" in pbs
    assert "Calculator" in pbs

    # Save fact + learned playbook tip and verify persistence across reloads
    mgr = app.state.autobots
    mgr.memory.remember_fact("bot-scout", "User prefers left-to-right flowcharts", "preference")
    mgr.memory.learn_playbook("Freeform", "Use 250px spacing between sticky notes")

    mem = client.get("/api/autobots/bot-scout/memory").json()
    assert any("left-to-right" in f["fact"] for f in mem["facts"])

    # Recreate app on same data_dir to verify durability across restart
    app2 = create_app(_make_cfg(tmp_path))
    ctx = app2.state.autobots.memory.format_context("bot-scout", "Draw a Freeform flowchart")
    assert "left-to-right" in ctx
    assert "blue arrow handles" in ctx
    assert "250px spacing" in ctx


def test_sqlite_chat_history_persists_across_restart(tmp_path: Path):
    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)

    # Save a turn directly to SQLite chat_db
    app.state.autobots.chat_db.append_turn(
        bot_id="bot-scout",
        user_text="Open Calculator and solve 4+6",
        bot_text="The answer is **10**.",
        tools=[{"id": "t-0", "name": "desktop_open_app", "status": "ok", "detail": "Done"}],
    )

    # Verify via HTTP endpoint on a fresh app instance (simulates restart)
    app2 = create_app(_make_cfg(tmp_path))
    client2 = TestClient(app2)
    msgs = client2.get("/api/autobots/bot-scout/messages").json()["messages"]
    assert len(msgs) == 2
    assert msgs[0]["role"] == "user"
    assert "4+6" in msgs[0]["text"]
    assert msgs[1]["role"] == "bot"
    assert "**10**" in msgs[1]["text"]
    assert msgs[1]["tools"][0]["name"] == "desktop_open_app"

    # Clear history works
    assert client2.delete("/api/autobots/bot-scout/messages").status_code == 204
    assert client2.get("/api/autobots/bot-scout/messages").json()["messages"] == []


def test_native_computer_use_loop_and_schemas(monkeypatch):
    import asyncio
    from optimus_harness.autobot_engine import (
        build_direct_tool_schemas,
        run_direct_multimodal_loop,
        supports_native_computer_tool,
    )
    from optimus_harness.autobots import AutobotCapabilities

    assert supports_native_computer_tool("gpt-6.3-astra") is True
    assert supports_native_computer_tool("gpt-6.3-astra-healthcare") is True
    assert supports_native_computer_tool("gpt-5.4") is True
    assert supports_native_computer_tool("gpt-5.5") is True
    assert supports_native_computer_tool("gpt-5.4-mini") is True
    assert supports_native_computer_tool("gpt-5.4-nano") is False
    assert supports_native_computer_tool("gpt-4.1") is False

    caps = AutobotCapabilities()
    schemas = build_direct_tool_schemas(caps, native_computer=True)
    assert schemas[0] == {"type": "computer"}
    fn_names = {t["name"] for t in schemas if t.get("type") == "function"}
    assert "desktop_open_app" in fn_names
    assert "memory_remember" in fn_names
    assert "desktop_drag" not in fn_names
    assert "desktop_batch" not in fn_names

    posted_payloads = []
    executed_batches = []

    class _FakeResp:
        def __init__(self, status_code, body):
            self.status_code = status_code
            self._body = body
            self.text = str(body)

        def json(self):
            return self._body

    class _FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, headers=None, json=None):
            posted_payloads.append(json)
            if len(posted_payloads) == 1:
                return _FakeResp(
                    200,
                    {
                        "id": "resp_turn1",
                        "output": [
                            {
                                "type": "computer_call",
                                "id": "cu_1",
                                "call_id": "call_cu_1",
                                "actions": [
                                    {
                                        "type": "drag",
                                        "path": [{"x": 884, "y": 501}, {"x": 300, "y": 300}],
                                    }
                                ],
                            }
                        ],
                    },
                )
            return _FakeResp(
                200,
                {
                    "id": "resp_turn2",
                    "output": [
                        {
                            "type": "message",
                            "content": [{"type": "output_text", "text": "Moved sticky note cleanly."}],
                        }
                    ],
                },
            )

    import optimus_harness.autobot_engine as engine_mod
    monkeypatch.setattr(engine_mod.httpx, "AsyncClient", _FakeClient)

    async def _exec_comp(actions):
        executed_batches.append(actions)
        return {"ok": True, "executed": len(actions), "imageBase64": "ZmFrZQ==", "mime": "image/jpeg"}

    async def _exec_fn(name, args):
        return {"ok": True}

    async def _run():
        events = []
        async for ev in run_direct_multimodal_loop(
            base_url="https://api.openai.com/v1",
            api_key="test-key",
            model_id="gpt-5.4",
            system_instructions="Test",
            user_prompt="Drag Start note",
            tool_schemas=schemas,
            execute_tool=_exec_fn,
            execute_computer_actions=_exec_comp,
            cancel_event=asyncio.Event(),
        ):
            events.append(ev)
        return events

    events = asyncio.run(_run())
    assert len(executed_batches) == 1
    assert executed_batches[0][0]["type"] == "drag"
    assert len(posted_payloads) == 2
    turn2_input = posted_payloads[1]["input"]
    assert turn2_input[0]["type"] == "computer_call_output"
    assert turn2_input[0]["call_id"] == "call_cu_1"
    assert turn2_input[0]["output"]["type"] == "computer_screenshot"
    assert turn2_input[0]["output"]["detail"] == "original"
    assert any(ev["type"] == "message" and "Moved sticky note" in ev["content"] for ev in events)


def test_ollama_multimodal_loop_and_model_routing(monkeypatch):
    import asyncio
    from optimus_harness.autobot_engine import (
        build_direct_tool_schemas,
        is_ollama_model,
        run_ollama_multimodal_loop,
        strip_ollama_prefix,
        supports_native_computer_tool,
        to_ollama_tools,
    )
    from optimus_harness.autobots import AutobotCapabilities

    assert is_ollama_model("ollama:qwen3-vl:8b") is True
    assert is_ollama_model("gpt-5.4") is False
    assert strip_ollama_prefix("ollama:qwen3-vl:8b") == "qwen3-vl:8b"
    assert supports_native_computer_tool("ollama:qwen3-vl:8b") is False

    schemas = build_direct_tool_schemas(AutobotCapabilities(), native_computer=False)
    ol_tools = to_ollama_tools(schemas)
    assert any(t["function"]["name"] == "desktop_screenshot" for t in ol_tools)
    assert any(t["function"]["name"] == "desktop_batch" for t in ol_tools)

    posted = []

    class _FakeResp:
        def __init__(self, code, body):
            self.status_code = code
            self._body = body
            self.text = str(body)

        def json(self):
            return self._body

    class _FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, json=None):
            # Snapshot messages list because loop mutates it on subsequent turns
            import copy
            posted.append(copy.deepcopy(json))
            if len(posted) == 1:
                return _FakeResp(
                    200,
                    {
                        "message": {
                            "role": "assistant",
                            "content": "",
                            "tool_calls": [
                                {"function": {"name": "desktop_screenshot", "arguments": {}}}
                            ],
                        }
                    },
                )
            if len(posted) == 2:
                # Simulate local model narrating its next action without emitting tool_calls -> should auto-nudge!
                return _FakeResp(
                    200,
                    {
                        "message": {
                            "role": "assistant",
                            "content": "Let me click the Discard button now:",
                        }
                    },
                )
            return _FakeResp(
                200,
                {
                    "message": {
                        "role": "assistant",
                        "content": "VPN is connected on screen.",
                    }
                },
            )

    import optimus_harness.autobot_engine as engine_mod
    monkeypatch.setattr(engine_mod.httpx, "AsyncClient", _FakeClient)

    async def _exec(name, args):
        return {"ok": True, "activeApp": "Surfshark", "_vision_image": {"base64": "aW1n", "mime": "image/jpeg"}}

    async def _run():
        evs = []
        async for ev in run_ollama_multimodal_loop(
            ollama_base_url="http://127.0.0.1:11434",
            model_name="qwen3-vl:8b",
            system_instructions="Local CUA test",
            user_prompt="Check VPN status",
            tool_schemas=schemas,
            execute_tool=_exec,
            cancel_event=asyncio.Event(),
        ):
            evs.append(ev)
        return evs

    evs = asyncio.run(_run())
    assert len(posted) == 3
    assert posted[0]["model"] == "qwen3-vl:8b"
    assert posted[0]["think"] is False
    # Turn 2 must carry the raw base64 screenshot in a user message's `images` array
    turn2_msgs = posted[1]["messages"]
    assert any(m.get("images") == ["aW1n"] for m in turn2_msgs)
    # Turn 3 must include the auto-continue nudge after narrate-without-tool
    assert any("ACTUALLY CALL THE TOOL NOW" in str(m.get("content", "")) for m in posted[2]["messages"])
    assert any(ev["type"] == "message" and "VPN is connected" in ev["content"] for ev in evs)


def test_drawio_mcp_client_and_schema(monkeypatch):
    import asyncio
    from optimus_harness.autobot_engine import build_direct_tool_schemas, to_ollama_tools
    from optimus_harness.autobot_mcp import DrawioMCPClient, extract_drawio_edit_url
    from optimus_harness.autobots import AutobotCapabilities

    # Verify tool is exposed in BOTH native OpenAI CUA and local Ollama schemas
    cua_names = {t["name"] for t in build_direct_tool_schemas(AutobotCapabilities(), native_computer=True) if t.get("type") == "function"}
    ol_names = {t["function"]["name"] for t in to_ollama_tools(build_direct_tool_schemas(AutobotCapabilities(), native_computer=False))}
    assert "drawio_create_diagram" in cua_names
    assert "drawio_create_diagram" in ol_names
    assert "drawio_search_shapes" in ol_names

    assert extract_drawio_edit_url(["Open: https://app.diagrams.net/?pv=0#Rabc123."]) == "https://app.diagrams.net/?pv=0#Rabc123"

    calls = []

    class _FakeResp:
        def __init__(self, code, body, headers=None):
            self.status_code = code
            self._body = body
            self.headers = headers or {"content-type": "application/json"}
            self.text = str(body)

        def json(self):
            return self._body

    class _FakeClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, headers=None, json=None):
            calls.append((url, headers, json))
            if json["method"] == "initialize":
                return _FakeResp(200, {"jsonrpc": "2.0", "id": 1, "result": {}}, {"content-type": "application/json", "mcp-session-id": "sess-99"})
            return _FakeResp(
                200,
                {
                    "jsonrpc": "2.0",
                    "id": 2,
                    "result": {
                        "content": [
                            {"type": "text", "text": '{"xml":"<mxGraphModel/>","converted":"mermaid"}'},
                            {"type": "text", "text": "Converted from Mermaid into 4 shapes."},
                            {"type": "text", "text": "Open link: https://app.diagrams.net/?pv=0&grid=0#Rxyz987"},
                        ]
                    },
                },
            )

    import optimus_harness.autobot_mcp as mcp_mod
    monkeypatch.setattr(mcp_mod.httpx, "AsyncClient", _FakeClient)

    res = asyncio.run(DrawioMCPClient("https://mcp.draw.io/mcp").call_tool("create_diagram", {"mermaid": "flowchart TD\nA-->B"}))
    assert res["ok"] is True
    assert res["converted"] == "mermaid"
    assert res["editUrl"] == "https://app.diagrams.net/?pv=0&grid=0#Rxyz987"
    assert calls[1][1]["Mcp-Session-Id"] == "sess-99"


def test_phase2_screen_annotations_and_inline_grounding(tmp_path: Path, monkeypatch):
    import asyncio
    import copy
    from optimus_harness.autobot_engine import (
        build_direct_tool_schemas,
        run_direct_multimodal_loop,
        run_ollama_multimodal_loop,
        to_ollama_tools,
    )
    from optimus_harness.autobots import (
        COMPUTER_USE_ACTIONS,
        AutobotCapabilities,
        READ_ONLY_DESKTOP_ACTIONS,
    )

    # 1. Visual overlay tools exist in BOTH native CUA and Ollama/standard schemas
    caps = AutobotCapabilities()
    cua_names = {t["name"] for t in build_direct_tool_schemas(caps, native_computer=True) if t.get("type") == "function"}
    ol_names = {t["function"]["name"] for t in to_ollama_tools(build_direct_tool_schemas(caps, native_computer=False))}
    assert "desktop_annotate_screen" in cua_names
    assert "desktop_clear_annotations" in cua_names
    assert "desktop_annotate_screen" in ol_names
    assert "desktop_clear_annotations" in ol_names

    # 2. Pure visual overlays never trigger approvals (even in ask_all!) or Takeover HUD
    assert "annotate_screen" in READ_ONLY_DESKTOP_ACTIONS
    assert "clear_annotations" in READ_ONLY_DESKTOP_ACTIONS
    assert "annotate_screen" not in COMPUTER_USE_ACTIONS
    assert "clear_annotations" not in COMPUTER_USE_ACTIONS

    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)
    mgr = app.state.autobots
    bot = mgr.get_bot("bot-scout")
    wheeljack = mgr.get_bot("bot-builder")  # safety_mode == "ask_all"
    assert wheeljack.safety_mode == "ask_all"
    assert mgr._needs_approval(bot, "annotate_screen") is False
    assert mgr._needs_approval(bot, "clear_annotations") is False
    assert mgr._needs_approval(wheeljack, "annotate_screen") is False
    assert mgr._needs_approval(wheeljack, "clear_annotations") is False

    # Verify model-aware image detail helper (gpt-4o/o4-mini must use "high", not "original")
    from optimus_harness.autobots import AnnotationContext, _build_annotation_inputs
    ann = AnnotationContext(
        fullImageBase64="ZnVsbA==",
        cropImageBase64="Y3JvcA==",
        markKind="box",
        markRect={"x": 10, "y": 20, "width": 80, "height": 40},
        activeApp="Safari",
        threadHistory=[{"role": "user", "text": "Prev Q"}, {"role": "bot", "text": "Prev A"}],
    )
    prompt_astra, imgs_astra = _build_annotation_inputs("What is this?", ann, "gpt-6.3-astra")
    assert imgs_astra[0]["detail"] == "original"
    assert "Prev Q" in prompt_astra and "Safari" in prompt_astra
    _, imgs_4o = _build_annotation_inputs("What is this?", ann, "gpt-4o")
    assert imgs_4o[0]["detail"] == "high"
    _, imgs_o4 = _build_annotation_inputs("What is this?", ann, "o4-mini")
    assert imgs_o4[0]["detail"] == "high"

    # 3. HUD show_annotation_dock defaults False (Mark lives in macOS menu bar) and round-trips via PUT /api/autobots/hud
    assert client.get("/api/autobots/hud").json()["show_annotation_dock"] is False
    r_hud = client.put("/api/autobots/hud", json={"show_annotation_dock": True})
    assert r_hud.status_code == 200
    assert r_hud.json()["show_annotation_dock"] is True

    # 4. OpenAI native loop injects initial_images (full original + crop high) into Turn 1
    openai_payloads = []

    class _FakeResp:
        def __init__(self, body):
            self.status_code = 200
            self._body = body
            self.text = str(body)

        def json(self):
            return self._body

    class _FakeOpenAIClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, headers=None, json=None):
            openai_payloads.append(copy.deepcopy(json))
            return _FakeResp({
                "id": "resp_inline_1",
                "output": [{"type": "message", "content": [{"type": "output_text", "text": "That red badge is a 502 error."}]}],
            })

    import optimus_harness.autobot_engine as engine_mod
    monkeypatch.setattr(engine_mod.httpx, "AsyncClient", _FakeOpenAIClient)

    init_imgs = [
        {"base64": "ZnVsbA==", "mime": "image/jpeg", "detail": "original"},
        {"base64": "Y3JvcA==", "mime": "image/jpeg", "detail": "high"},
    ]

    async def _noop(*args, **kwargs):
        return {"ok": True}

    async def _run_oa():
        return [
            ev
            async for ev in run_direct_multimodal_loop(
                base_url="https://api.openai.com/v1",
                api_key="test",
                model_id="gpt-6.3-astra",
                system_instructions="Test",
                user_prompt="What is this marked badge?",
                tool_schemas=build_direct_tool_schemas(caps, native_computer=True),
                execute_tool=_noop,
                initial_images=init_imgs,
                cancel_event=asyncio.Event(),
            )
        ]

    oa_events = asyncio.run(_run_oa())
    assert any(ev["type"] == "message" and "502 error" in ev["content"] for ev in oa_events)
    turn1_input = openai_payloads[0]["input"]
    assert isinstance(turn1_input, list) and turn1_input[0]["role"] == "user"
    content_blocks = turn1_input[0]["content"]
    img_blocks = [b for b in content_blocks if b.get("type") == "input_image"]
    assert len(img_blocks) == 2
    assert img_blocks[0]["detail"] == "original"
    assert img_blocks[1]["detail"] == "high"

    # 5. Ollama multimodal loop injects both initial_images into Turn 1 user message
    ollama_payloads = []

    class _FakeOllamaClient:
        def __init__(self, *args, **kwargs):
            pass

        async def __aenter__(self):
            return self

        async def __aexit__(self, *args):
            return False

        async def post(self, url, json=None):
            ollama_payloads.append(copy.deepcopy(json))
            return _FakeResp({"message": {"role": "assistant", "content": "It is a 502 error."}})

    monkeypatch.setattr(engine_mod.httpx, "AsyncClient", _FakeOllamaClient)

    async def _run_ol():
        return [
            ev
            async for ev in run_ollama_multimodal_loop(
                ollama_base_url="http://127.0.0.1:11434",
                model_name="qwen3.5:9b",
                system_instructions="Test",
                user_prompt="What is this marked badge?",
                tool_schemas=build_direct_tool_schemas(caps, native_computer=False),
                execute_tool=_noop,
                initial_images=init_imgs,
                cancel_event=asyncio.Event(),
            )
        ]

    ol_events = asyncio.run(_run_ol())
    assert any(ev["type"] == "message" and "502 error" in ev["content"] for ev in ol_events)
    ol_user_msg = ollama_payloads[0]["messages"][1]
    assert ol_user_msg["images"] == ["ZnVsbA==", "Y3JvcA=="]


def test_five_pet_bot_mascot_shapes(tmp_path: Path):
    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)

    # Starter fleet uses new cool pet bot shapes
    bots = client.get("/api/autobots").json()["bots"]
    assert [b["shape"] for b in bots] == ["duo", "antenna", "monowheel"]

    # Create bots with cyclops and tanker shapes (and verify update works across all 5)
    for name, shape, color in (("Jazz", "cyclops", "violet"), ("Ironhide", "tanker", "orange")):
        r = client.post(
            "/api/autobots",
            json={"name": name, "role": "Pet Mascot", "color": color, "shape": shape},
        )
        assert r.status_code == 201, r.text
        assert r.json()["shape"] == shape

    # Switching a bot's shape across all 5 canonical shapes + a legacy alias succeeds
    target_id = bots[0]["id"]
    for shape in ("duo", "cyclops", "antenna", "monowheel", "tanker", "clover"):
        ru = client.put(f"/api/autobots/{target_id}", json={"shape": shape})
        assert ru.status_code == 200, ru.text
        assert ru.json()["shape"] == shape


def test_routine_editing_and_schedule_due_logic(tmp_path: Path):
    from datetime import datetime, timezone
    from optimus_harness.autobots import QuickTask, format_routine_schedule, is_routine_due

    app = create_app(_make_cfg(tmp_path))
    client = TestClient(app)
    bot_id = client.get("/api/autobots").json()["bots"][0]["id"]

    # Save edited & scheduled routines via PUT /api/autobots/{bot_id}
    tasks_payload = [
        {
            "id": "rt-int",
            "label": "Health Sweep",
            "prompt": "Check Dynatrace health",
            "enabled": True,
            "schedule_kind": "interval",
            "interval_minutes": 30,
        },
        {
            "id": "rt-wk",
            "label": "Weekday Standup Brief",
            "prompt": "Summarize P1 incidents",
            "enabled": True,
            "schedule_kind": "weekdays",
            "time_of_day": "08:30",
        },
    ]
    res = client.put(f"/api/autobots/{bot_id}", json={"quick_tasks": tasks_payload})
    assert res.status_code == 200, res.text
    saved = res.json()["quick_tasks"]
    assert len(saved) == 2
    assert saved[0]["schedule"] == "Every 30 min"
    assert saved[0]["last_scheduled_at"] is not None  # anchored so it doesn't double-fire immediately
    assert saved[1]["schedule"] == "Weekdays · 08:30"

    # Unit-test due logic across manual, paused, interval, daily, weekdays, weekly, and idempotency
    mon_0830 = datetime(2026, 12, 28, 8, 30, 15, tzinfo=timezone.utc)  # Monday
    sat_0830 = datetime(2026, 12, 26, 8, 30, 15, tzinfo=timezone.utc)  # Saturday

    t_manual = QuickTask(label="Manual", prompt="Run", schedule_kind="manual")
    assert is_routine_due(t_manual, mon_0830) is False

    t_paused = QuickTask(label="Paused", prompt="Run", enabled=False, schedule_kind="daily", time_of_day="08:30")
    assert format_routine_schedule(t_paused) == "Paused"
    assert is_routine_due(t_paused, mon_0830) is False

    t_weekday = QuickTask(label="WD", prompt="Run", schedule_kind="weekdays", time_of_day="08:30")
    assert is_routine_due(t_weekday, mon_0830) is True
    assert is_routine_due(t_weekday, sat_0830) is False

    # Already ran today -> must NOT fire again
    t_ran_today = t_weekday.model_copy(update={"last_scheduled_at": "2026-12-28T08:30:05Z"})
    assert is_routine_due(t_ran_today, mon_0830) is False

    # Weekly on Friday (4)
    fri_1600 = datetime(2026, 12, 25, 16, 0, 40, tzinfo=timezone.utc)
    t_weekly = QuickTask(label="Fri", prompt="Run", schedule_kind="weekly", weekday=4, time_of_day="16:00")
    assert format_routine_schedule(t_weekly) == "Fridays · 16:00"
    assert is_routine_due(t_weekly, fri_1600) is True
    assert is_routine_due(t_weekly, mon_0830) is False

    # Interval elapsed check
    t_int = QuickTask(
        label="Int",
        prompt="Run",
        schedule_kind="interval",
        interval_minutes=30,
        last_scheduled_at="2026-12-28T07:59:00Z",
    )
    assert is_routine_due(t_int, mon_0830) is True
    t_int_recent = t_int.model_copy(update={"last_scheduled_at": "2026-12-28T08:15:00Z"})
    assert is_routine_due(t_int_recent, mon_0830) is False









