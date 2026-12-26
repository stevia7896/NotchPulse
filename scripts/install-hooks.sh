#!/bin/zsh
set -euo pipefail

DEST="$HOME/Library/Application Support/NotchPulse"
mkdir -p "$DEST"

cat > "$DEST/notify.sh" << 'EOF'
#!/bin/zsh
AGENT="${1:-claude}"
EVENT="${2:-done}"
PROJECT="${3:-}"
MESSAGE="${4:-}"

STDIN_DATA=""
if [ ! -t 0 ]; then
  STDIN_DATA="$(cat 2>/dev/null || true)"
fi

/usr/bin/python3 - "$AGENT" "$EVENT" "$PROJECT" "$MESSAGE" "$STDIN_DATA" << 'PY' >/dev/null 2>&1 || true
import json, os, socket, sys

agent, event, project, message, stdin_data = sys.argv[1:6]
if stdin_data.strip():
    try:
        payload = json.loads(stdin_data)
        if not project and isinstance(payload.get("cwd"), str) and payload["cwd"]:
            project = os.path.basename(payload["cwd"].rstrip("/"))
        if not message and isinstance(payload.get("message"), str):
            message = payload["message"][:60]
    except Exception:
        pass

if not project:
    project = os.path.basename(os.getcwd().rstrip("/"))

sock_path = "/tmp/notchpulse.sock"
if not os.path.exists(sock_path):
    sys.exit(0)

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(0.2)
try:
    s.connect(sock_path)
    s.sendall(json.dumps({
        "agent": agent,
        "event": event,
        "project": project,
        "message": message,
    }).encode("utf-8"))
finally:
    s.close()
PY
exit 0
EOF

chmod +x "$DEST/notify.sh"
echo "Installed notify helper at: $DEST/notify.sh"
echo "Add it to ~/.claude/settings.json (Stop / Notification hooks) or ~/.codex/config.toml (notify)."
