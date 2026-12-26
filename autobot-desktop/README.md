# Autobot Desktop Companion

Local macOS companion daemon that connects your computer to **Optimus Autobots** over WebSocket.

## Run

```bash
cd optimus-ai/autobot-desktop
../harness/.venv/bin/python -m autobot_desktop
```

By default it connects to `ws://127.0.0.1:8787/api/autobots/agent/ws` (override with `--url` or `OPTIMUS_AUTOBOT_WS`).

## Capabilities
- **Screen & Vision**: live desktop screenshots (`screencapture`) and open app/window inspection
- **Computer Control**: open macOS apps, open URLs, click, type text, keyboard shortcuts
- **Files & Clipboard**: read/write clipboard, safely inspect/read/write files under `~/Desktop`, `~/Downloads`, and `~/Documents`
- **Automations**: native macOS notifications and shell commands (approval-gated in Optimus Console)
