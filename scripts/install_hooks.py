#!/usr/bin/env python3
# Dry run prints the diff; --write applies it. Our entries are appended as new groups, others never touched.
# The backup goes to Application Support, so nothing but the hook entries is written under ~/.claude.
import argparse
import difflib
import json
import os
import shutil
import stat
import sys
import time

HOME = os.path.expanduser("~")
SETTINGS = os.path.join(HOME, ".claude", "settings.json")
SUPPORT = os.path.join(HOME, "Library", "Application Support", "ClaudeSessionSwitcher")
HOOK_DST = os.path.join(SUPPORT, "hook.sh")
HOOK_SRC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "hooks", "hook.sh")
MARKER = "ClaudeSessionSwitcher/hook.sh"
EVENTS = ["Notification", "Stop", "UserPromptSubmit", "PreToolUse"]


def command(event):
    return '"%s" %s' % (HOOK_DST, event)


def ours(group):
    return any(MARKER in h.get("command", "") for h in group.get("hooks", []))


def merged(settings, uninstall):
    out = json.loads(json.dumps(settings))
    hooks = out.setdefault("hooks", {})
    for event in EVENTS:
        groups = hooks.get(event, [])
        groups = [g for g in groups if not ours(g)]
        if not uninstall:
            groups.append({"hooks": [{"type": "command", "command": command(event), "timeout": 5}]})
        if groups:
            hooks[event] = groups
        else:
            hooks.pop(event, None)
    if not hooks:
        out.pop("hooks")
    return out


def dump(obj):
    return json.dumps(obj, indent=2, ensure_ascii=False) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", action="store_true")
    ap.add_argument("--uninstall", action="store_true")
    args = ap.parse_args()

    with open(SETTINGS) as f:
        original = f.read()
    new = dump(merged(json.loads(original), args.uninstall))
    before = original if original.endswith("\n") else original + "\n"
    diff = list(difflib.unified_diff(before.splitlines(True), new.splitlines(True),
                                     "settings.json (current)", "settings.json (new)"))
    if not diff:
        print("No change needed.")
        return 0
    sys.stdout.writelines(diff)
    if not args.write:
        print("\nDry run. Re-run with --write to apply.")
        return 0

    os.makedirs(SUPPORT, exist_ok=True)
    if not args.uninstall:
        shutil.copyfile(HOOK_SRC, HOOK_DST)
        os.chmod(HOOK_DST, os.stat(HOOK_DST).st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    backup = os.path.join(SUPPORT, "settings.json.bak-%d" % int(time.time()))
    shutil.copyfile(SETTINGS, backup)
    tmp = SETTINGS + ".tmp-css"
    with open(tmp, "w") as f:
        f.write(new)
    os.replace(tmp, SETTINGS)
    print("\nWrote %s (backup at %s)" % (SETTINGS, backup))
    return 0


if __name__ == "__main__":
    sys.exit(main())
