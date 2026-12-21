# Claude Session Switcher

A local-only macOS menu bar app. It lists every live Claude Code session, jumps to the exact Warp tab, and shows a pixel cat on screen while sessions work.

Nothing is pushed or sent anywhere: no network, no telemetry.

## Build and run

    make app      # builds build/ClaudeSessionSwitcher.app
    make install  # build and copy to ~/Applications/ClaudeSessionSwitcher.app (the copy that starts at login)
    make run      # install and launch the installed copy
    make stop     # quit the app
    make clean

The installed copy registers itself as a login item on first launch ("Start at login" in the popover turns it off). It has no Dock icon; look for it in the menu bar. Hotkey: Control-Option-Space.

## Permissions

- Accessibility: System Settings > Privacy & Security > Accessibility. Needed to focus the right Warp tab. Granted per signing identity, so a re-signed build may ask again.
- Notifications: allow when prompted. Waiting, finished and long-running sessions post banners.
- Automation: macOS asks the first time a row jumps to Terminal or iTerm2; allow it so the exact tab is selected.

## Hooks (optional, for waiting and done banners)

    make hooks-preview     # dry run, shows the diff
    make hooks-install     # appends Notification, Stop, UserPromptSubmit and PreToolUse entries to ~/.claude/settings.json
    make hooks-uninstall

Only those four entries are written, and a backup is saved in the app support folder first. Events land in ~/Library/Application Support/ClaudeSessionSwitcher/events.jsonl.

## Using it

- Each row shows the repo and the latest action (last prompt or tool about to run, from the hooks).
- Click a row to jump to that session: the exact tab in Warp, Terminal and iTerm2; VS Code and other apps are raised, with the project's window in front when Accessibility can see it.
- Sounds: a loud one when a session waits for you, a soft one when it finishes. The menu bar shows waiting sessions as an orange badge. Both have checkboxes.
- Long jobs: a session working longer than the set minutes (default 20) turns red, shows ⏱ in the menu bar and alerts once.
- Cat colour: pick a preset dot or any colour from the picker in the popover. Right-click a row to copy `claude --resume <id>`.
- The cat runs along the left, bottom and right screen edges while sessions work (one cat per working session up to 5, then one cat with a count). It jumps now and then, with a ball ahead of it.
- With nothing running the cat sits in the bottom-left corner and meows at random times. Click it to open the list.
- It lives on the primary display only.
- Turn the cat off with the Overlay checkbox in the popover.

## Layout

Sources/ClaudeSessionSwitcher: Store (session state), Warp (tab jumping), Overlay and Sprite (cat and ball), Notifier, HotKey, Views, App. hooks/ and scripts/ hold the hook installer.
