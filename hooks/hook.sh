#!/bin/sh
# Appends one JSON line per Claude Code hook event for the menu bar app. Local file only, never fails the hook.
dir="$HOME/Library/Application Support/ClaudeSessionSwitcher"
mkdir -p "$dir" 2>/dev/null
/usr/bin/python3 -I -c '
import json, os, sys, time
try:
    d = json.load(sys.stdin)
except Exception:
    d = {}
ev = sys.argv[1]
e = {"session_id": d.get("session_id", ""), "cwd": d.get("cwd", ""), "event": ev, "ts": time.time()}
if d.get("notification_type"):
    e["kind"] = d["notification_type"]
if ev == "Notification" and d.get("message"):
    e["message"] = str(d["message"])[:200]
def short(s, n):
    s = " ".join(str(s).split())
    return s if len(s) <= n else s[:n - 1] + "…"
# One short line for the menu: the prompt just sent, or the tool about to run.
if ev == "UserPromptSubmit" and d.get("prompt"):
    e["action"] = "› " + short(d["prompt"], 80)
if ev == "PreToolUse":
    tool = str(d.get("tool_name", "tool")).split("__")[-1]
    i = d.get("tool_input") if isinstance(d.get("tool_input"), dict) else {}
    detail = (i.get("description") or (i.get("file_path") and os.path.basename(str(i["file_path"])))
              or i.get("pattern") or i.get("command") or i.get("query") or i.get("url") or i.get("prompt") or "")
    e["action"] = short(tool + (": " + str(detail) if detail else ""), 80)
if e["session_id"]:
    sys.stdout.write(json.dumps(e) + "\n")
' "${1:-unknown}" >> "$dir/events.jsonl" 2>/dev/null
exit 0
