"""CLI entry point for the Optimus Autobot Desktop Companion.

Usage:
    python -m autobot_desktop
    python -m autobot_desktop --url ws://127.0.0.1:8787/api/autobots/agent/ws
"""

from __future__ import annotations

import argparse
import asyncio
import json
import os
import signal
import sys

import websockets

from .actions import execute_action, get_host_hello

DEFAULT_URL = os.environ.get("OPTIMUS_AUTOBOT_WS", "ws://127.0.0.1:8787/api/autobots/agent/ws")
TOKEN = os.environ.get("HARNESS_API_TOKEN")


async def run_client(url: str) -> None:
    backoff = 1.0
    headers = {"Authorization": f"Bearer {TOKEN}"} if TOKEN else None
    print(f"[autobot-desktop] Connecting to Optimus at {url} ...", flush=True)

    while True:
        try:
            async with websockets.connect(
                url,
                additional_headers=headers,
                max_size=16 * 1024 * 1024,
                ping_interval=20,
                ping_timeout=20,
            ) as ws:
                hello = get_host_hello()
                await ws.send(json.dumps(hello))
                print(
                    f"[autobot-desktop] Connected as {hello['hostname']} "
                    f"({hello['os']} {hello['osVersion']}, screen={hello['screen']})",
                    flush=True,
                )
                backoff = 1.0

                async def handle_exec(msg: dict) -> None:
                    rid = msg.get("requestId")
                    action = str(msg.get("action") or "")
                    params = msg.get("params") or {}
                    print(f"[autobot-desktop] -> exec {action}", flush=True)
                    res = await execute_action(action, params)
                    await ws.send(json.dumps({"type": "result", "requestId": rid, **res}))

                async for raw in ws:
                    try:
                        msg = json.loads(raw)
                    except json.JSONDecodeError:
                        continue
                    kind = msg.get("type")
                    if kind == "hello_ack":
                        print("[autobot-desktop] Handshake complete. Ready for Autobot tasks.", flush=True)
                    elif kind == "exec":
                        asyncio.create_task(handle_exec(msg))
        except asyncio.CancelledError:
            print("[autobot-desktop] Shutting down.", flush=True)
            raise
        except Exception as exc:  # noqa: BLE001
            print(f"[autobot-desktop] Disconnected ({exc}). Reconnecting in {backoff:.0f}s...", flush=True)
            await asyncio.sleep(backoff)
            backoff = min(backoff * 1.6, 8.0)


def main() -> None:
    parser = argparse.ArgumentParser(description="Optimus Autobot Desktop Companion")
    parser.add_argument("--url", default=DEFAULT_URL, help="Optimus harness WebSocket URL")
    args = parser.parse_args()

    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)
    task = loop.create_task(run_client(args.url))

    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, task.cancel)
        except NotImplementedError:
            pass

    try:
        loop.run_until_complete(task)
    except asyncio.CancelledError:
        pass
    finally:
        loop.close()


if __name__ == "__main__":
    main()
