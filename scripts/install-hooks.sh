#!/bin/zsh
set -euo pipefail

DEST="$HOME/Library/Application Support/NotchPulse"
mkdir -p "$DEST"

cat > "$DEST/notify.sh" << 'EOF'
#!/bin/zsh
# Usage: notify.sh <agent: claude|codex|grok|antigravity> <event: done|waiting> [project] [message]
AGENT="${1:-claude}"
EVENT="${2:-done}"
PROJECT="${3:-}"
MESSAGE="${4:-}"

is_grok_caller() {
  if [ -n "${GROK_HOOK_EVENT:-}${GROK_HOOK_NAME:-}${GROK_EVENT:-}${GROK_WORKSPACE_ROOT:-}${GROK_SESSION_ID:-}${GROK_AGENT_HOST_RUNTIME_DIR:-}" ]; then
    return 0
  fi

  local pid="$PPID"
  local hops=0
  local line ppid comm base lower
  while [ -n "$pid" ] && [ "$pid" -gt 1 ] && [ "$hops" -lt 12 ]; do
    line="$(/bin/ps -o ppid=,comm= -p "$pid" 2>/dev/null || true)"
    [ -z "$line" ] && break
    ppid="$(printf '%s\n' "$line" | /usr/bin/awk '{print $1}')"
    comm="$(printf '%s\n' "$line" | /usr/bin/sed 's/^[[:space:]]*[0-9][0-9]*[[:space:]]*//')"
    base="${comm:t}"
    lower="${(L)comm}"
    base="${(L)base}"
    if [ "$base" = "grok" ] || [ "$base" = "grok-agents" ] || [[ "$lower" == *"grok build"* ]] || [[ "$lower" == *"grok-agents"* ]]; then
      return 0
    fi
    if [ -z "$ppid" ] || [ "$ppid" = "$pid" ]; then
      break
    fi
    pid="$ppid"
    hops=$((hops + 1))
  done
  return 1
}

# Grok Build scans ~/.claude/settings.json when [compat.claude] hooks = true.
# Ignore Claude-labeled NotchPulse hooks when invoked by Grok Build so only
# the native ~/.grok/hooks/notchpulse.json hook fires.
if [ "${(L)AGENT}" = "claude" ] && is_grok_caller; then
  exit 0
fi

TARGET=""
if [ "${(L)AGENT}" = "grok" ]; then
  if [ "${TERM_PROGRAM:-}" = "ghostty" ]; then
    TARGET="ghostty"
  else
    TARGET="grok-build"
  fi
fi

# Read stdin if available (Claude Code / Grok Build pass JSON with cwd/message)
STDIN_DATA=""
if [ ! -t 0 ]; then
  STDIN_DATA="$(cat 2>/dev/null || true)"
fi

/usr/bin/python3 - "$AGENT" "$EVENT" "$PROJECT" "$MESSAGE" "$TARGET" "$STDIN_DATA" << 'PY' >/dev/null 2>&1 || true
import json, os, socket, sys

agent, event, project, message, target, stdin_data = sys.argv[1:7]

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
    workspace_root = os.environ.get("GROK_WORKSPACE_ROOT", "").strip()
    if workspace_root:
        project = os.path.basename(workspace_root.rstrip("/"))
    else:
        project = os.path.basename(os.getcwd().rstrip("/"))

sock_path = "/tmp/notchpulse.sock"
if not os.path.exists(sock_path):
    sys.exit(0)

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(0.2)
try:
    s.connect(sock_path)
    data = {
        "agent": agent,
        "event": event,
        "project": project,
        "message": message,
    }
    if target:
        data["target"] = target
    s.sendall(json.dumps(data).encode("utf-8"))
finally:
    s.close()
PY
exit 0
EOF

chmod +x "$DEST/notify.sh"
echo "Installed notify helper at: $DEST/notify.sh"

if [ -d "$HOME/.grok" ]; then
  mkdir -p "$HOME/.grok/hooks"
  cat > "$HOME/.grok/hooks/notchpulse.json" << EOF
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "\"$DEST/notify.sh\" grok done",
            "timeout": 5
          }
        ]
      }
    ],
    "Notification": [
      {
        "matcher": "permission_prompt",
        "hooks": [
          {
            "type": "command",
            "command": "\"$DEST/notify.sh\" grok waiting",
            "timeout": 5
          }
        ]
      }
    ]
  }
}
EOF
  echo "Installed Grok Build hooks at: $HOME/.grok/hooks/notchpulse.json"
fi

echo "Add notify.sh to ~/.claude/settings.json (Stop / Notification hooks) or ~/.codex/config.toml (notify)."
