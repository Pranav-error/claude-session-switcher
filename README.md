# Claude Session Switcher

A tiny macOS menu-bar app for people who run several [Claude Code](https://claude.com/claude-code) sessions at once. See every live session, jump to the exact terminal tab, get told when one needs you, and watch a pixel cat run around your screen while Claude works.

![24 pixel cats to choose from](docs/cats.png)

Local only: no network, no telemetry, nothing leaves your Mac.

## Features

- **Every session in one list.** Each row shows the repo and the latest action (the last prompt, or the tool about to run).
- **Jump to the exact tab.** Click a row to focus that session in Warp, Terminal or iTerm2. VS Code and other apps are raised, with the project window in front when Accessibility can see it.
- **Know when you're needed.** A loud sound when a session waits for you, a soft one when it finishes, and an orange badge in the menu bar while anything is waiting. Banners for waiting, finished and long-running sessions.
- **Long-job watcher.** A session working longer than your limit (default 20 minutes) turns red, shows a timer in the menu bar and alerts once.
- **A cat on your screen.** It runs along the screen edges while sessions work (one cat per working session, up to 5, then one cat with a count), jumps now and then, and sits in a corner when idle. When a session waits on you it walks to your mouse and meows. Click it to open the list.
- **24 cats to pick from**, each with its own walk cycle, in a picker grid in the popover.
- **Everywhere.** The overlay joins every Space and sits over full-screen apps.
- **Hotkey.** Control-Option-Space opens the list.
- **Resume fast.** Right-click a row to copy `claude --resume <id>`.

![Walk cycle](docs/walk.gif)

## Requirements

- macOS 14 or later
- Swift 5.9+ toolchain (Xcode or the command line tools)

## Build and run

    make app      # builds build/ClaudeSessionSwitcher.app
    make install  # build and copy to ~/Applications/ClaudeSessionSwitcher.app
    make run      # install and launch
    make stop     # quit the app
    make clean

The installed copy registers itself as a login item on first launch ("Start at login" in the popover turns it off). It has no Dock icon: look for it in the menu bar.

## Permissions

- **Accessibility** (System Settings > Privacy & Security > Accessibility): needed to focus the right Warp tab. Granted per signing identity, so a re-signed build may ask again.
- **Notifications**: allow when prompted.
- **Automation**: macOS asks the first time a row jumps to Terminal or iTerm2; allow it so the exact tab is selected.

## Hooks (optional, for waiting and done banners)

    make hooks-preview     # dry run, shows the diff
    make hooks-install     # adds Notification, Stop, UserPromptSubmit and PreToolUse entries to ~/.claude/settings.json
    make hooks-uninstall

Only those four entries are written, and a backup is saved in the app support folder first. Events land in `~/Library/Application Support/ClaudeSessionSwitcher/events.jsonl`.

## Settings in the popover

Checkboxes for Overlay, Sounds, Badge and Start at login, the cat picker, and the cat's extras (Feed, Wake me, Pet & play).

## Layout

`Sources/ClaudeSessionSwitcher`: Store (session state), Warp and Hosts (tab jumping), Overlay and Sprite (cat and ball), Notifier, HotKey, Views, App. `hooks/` and `scripts/` hold the hook installer. `Resources/cats` holds the sprites.

## Contributing

Issues and pull requests welcome. New cats: a transparent PNG per cat plus a `_side` walk sheet (see `Sprite.swift` for the layout).

## License

MIT, see [LICENSE](LICENSE).
