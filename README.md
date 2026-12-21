<p align="center"><img src="docs/banner.png" alt="Claude Session Switcher" width="800"></p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-informational?logo=apple">
  <img alt="Swift 5.9" src="https://img.shields.io/badge/Swift-5.9-orange?logo=swift">
  <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-green">
  <img alt="Local only" src="https://img.shields.io/badge/network-none-lightgrey">
</p>

A tiny macOS menu-bar app for people who run several [Claude Code](https://claude.com/claude-code) sessions at once. See every live session, jump to the exact terminal tab, get told when one needs you, and keep a pixel cat on your screen that reacts to what Claude is doing.

Local only: no network, no telemetry, nothing leaves your Mac.

## The cat

One cat per working session runs along the screen edges. It reacts to your sessions and to you.

| | |
|:--:|:--:|
| <img src="docs/walk.gif" width="360"><br>**Runs while Claude works.** Up to 5 cats, then one cat with a count. | <img src="docs/playing.gif" width="360"><br>**Plays.** Drag the yarn ball anywhere and the cat chases it. |
| <img src="docs/eating.gif" width="360"><br>**Eats.** A food bowl appears when a session finishes; click it to feed. | <img src="docs/petting.gif" width="360"><br>**Gets petted.** Double-click for hearts and a hop. |
| <img src="docs/napping.gif" width="360"><br>**Naps.** Curls up in its corner after a few idle minutes. | **Wakes you.** When a session waits on you, the cat walks to your mouse and meows. |

## Pick your cat

24 cats, each with its own walk cycle, in a picker grid in the popover.

![24 pixel cats to choose from](docs/cats.png)

## Features

- **Every session in one list.** Each row shows the repo and the latest action (the last prompt, or the tool about to run).
- **Jump to the exact tab.** Click a row to focus that session in Warp, Terminal or iTerm2. VS Code and other apps are raised, with the project window in front when Accessibility can see it.
- **Know when you're needed.** A loud sound when a session waits for you, a soft one when it finishes, an orange badge in the menu bar while anything waits, and banners for waiting, finished and long-running sessions.
- **Long-job watcher.** A session working longer than your limit (default 20 minutes) turns red, shows a timer in the menu bar and alerts once.
- **Everywhere.** The overlay joins every Space and sits over full-screen apps.
- **Hotkey.** Control-Option-Space opens the list.
- **Resume fast.** Right-click a row to copy `claude --resume <id>`.
- **Your cat, your rules.** Checkboxes for Overlay, Sounds, Badge, Start at login, Feed, Wake me, Pet & play, Roam and Nap (with its idle minutes).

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
