<p align="center"><img src="docs/icon.png" width="160" alt="Notchcraft app icon"></p>

# Notchcraft

**The top of your Mac, put to work.** Notchcraft is a free, open-source notch app for macOS. Move the pointer to the top of the screen and the notch opens into a small command strip: now playing, your next meeting, a file shelf, coding-agent approvals, focus sessions and clipboard history.

Native SwiftUI and AppKit, no Electron, no account, no analytics. MIT licensed.

## Features

| Panel | What it does |
|---|---|
| **Playing** | Track, artwork, scrubbing and controls for Music and Spotify. While music plays, the closed notch shows the artwork and a level meter. |
| **Up next** | Your next events from the calendars on this Mac. One-click **Join** for Zoom, Meet, Teams, Webex, Whereby and Jitsi. Five minutes before an event, the closed notch shows a countdown. |
| **Shelf** | Drop files on the notch to park them. Drag them back out into any app, Quick Look, AirDrop, copy or reveal them. The shelf is kept across relaunches, and items follow files you move or rename. |
| **Agent** | A local approval server for coding agents. Claude Code (through a hook) or any script (through `notchcraft-ask`) asks; you press **Allow** (⌘↩) or **Deny** (⌘⌫) in the notch. |
| **Focus** | A focus timer that keeps its countdown in the closed notch and can run a Shortcut when a session starts and ends, for example to switch a Focus mode on. |
| **Clipboard** | The last 30 bits of text you copied, kept in memory only. Items that password managers mark as concealed are skipped. |

What makes it more than a notch skin:

- **Context modes.** When the notch opens, it goes to the panel that suits the app in front: Figma opens the shelf, Zoom opens Up next, your terminal or editor opens the agent desk. You can change the rules.
- **Any display.** Macs and monitors without a notch get a slim virtual one. You can also turn Notchcraft on for every display.
- **Keyboard first.** ⌥ Space opens or closes the notch from anywhere. Agent approvals have their own key shortcuts, and Esc closes the notch.
- **Smart drops.** Start dragging a file anywhere and the notch widens to catch it.
- **Live activities.** The closed notch shows the most important thing going on, in this order: an agent waiting, a focus session, a meeting about to start, music.

## Requirements

- macOS 14 Sonoma or later, Apple silicon or Intel
- Xcode 15 or later (or the Swift 5.9+ command-line tools) to build

## Build and run

```bash
git clone https://github.com/usmankdesign/notchcraft.git
cd notchcraft
./scripts/build-app.sh
open build/Notchcraft.app
```

For day-to-day development, open `Package.swift` in Xcode and run the `Notchcraft` scheme, or use `swift run`. Some features need the `.app` bundle: launch at login, and the calendar and Automation permission prompts, which macOS ties to a bundle ID.

Signed releases: `SIGN_IDENTITY="Developer ID Application: …" ./scripts/build-app.sh` builds with the hardened runtime and the entitlements in `Resources/Notchcraft.entitlements`, ready for `notarytool`. `UNIVERSAL=1` builds for both architectures.

## Permissions

Notchcraft asks for each permission only when you first use the feature that needs it.

| Permission | Used for |
|---|---|
| Calendars (full access) | Up next. Read on device, never sent anywhere. |
| Automation: Music, Spotify | Controls, artwork and the play position. Track changes come from public system notifications and need no permission. |

Notchcraft does not need Accessibility or Screen Recording. Following the pointer across apps uses ordinary mouse-move monitoring.

## Coding-agent approvals

Notchcraft runs a small HTTP server on `127.0.0.1:47821`. It only accepts connections from this Mac, refuses requests that come from web pages, and checks a token kept in `~/Library/Application Support/Notchcraft/agent-token` (mode 600).

Install the command-line tools from **Settings › Agents › Install tools**. That puts `notchcraft-ask` and `notchcraft-claude-hook` in `~/.notchcraft/bin`.

### Claude Code

Add this to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash|Edit|Write|MultiEdit|WebFetch",
        "hooks": [
          { "type": "command", "command": "~/.notchcraft/bin/notchcraft-claude-hook", "timeout": 180 }
        ]
      }
    ]
  }
}
```

Each matching tool call shows up in the notch. **Allow** and **Deny** go back to Claude Code as the hook's permission decision. If you don't answer in time, or Notchcraft isn't running, Claude Code asks in the terminal as it normally would. See `integrations/claude-code/README.md`.

### Any script

```bash
notchcraft-ask "Deploy to production?" --detail "git push origin main" && git push origin main
```

Exit codes: `0` allowed, `1` denied, `2` no answer or Notchcraft not running.

### HTTP API

```
GET  /v1/health                 → {"ok": true}
POST /v1/ask                    {"title", "detail", "source", "cwd", "timeout"}
                                → {"decision": "allow" | "deny" | "timeout"}
POST /v1/hooks/claude-code      Claude Code PreToolUse hook input → hook output
```

Every request except `health` needs `Authorization: Bearer <token>`. The connection stays open until you decide.

## Project layout

```
Sources/Notchcraft/
  App/         AppDelegate, AppCoordinator (menu bar, hotkey, displays), Services container
  Notch/       NotchPanel and NotchController (window, hover, hit-testing), geometry, view model
  Services/    Media, Calendar, Shelf, AgentServer (HTTP + Claude Code hook), Focus, Clipboard, CLI installer
  Views/       Notch shape, closed and open notch, the six panels, shared components
  Settings/    SettingsStore (UserDefaults) and the Settings window
  Support/     AppleScript runner, Carbon hotkey, Quick Look, helpers
Resources/     Info.plist, entitlements
scripts/       build-app.sh
```

How the notch works: one borderless, non-activating `NSPanel` per display sits above the menu bar on every Space. It ignores mouse events, so clicks reach the menu bar, until the pointer enters the notch's hit area. Global mouse-move monitoring decides when to open and close. Notch size comes from `NSScreen.safeAreaInsets` and `auxiliaryTopLeftArea` / `auxiliaryTopRightArea`.

## Roadmap

- Now playing for browsers and other players, through a MediaRemote adapter
- A plugin API for third-party panels
- Remappable hotkey
- Shared shelf across Macs via iCloud Drive
- Localisation

## Contributing

Issues and pull requests are welcome. Please keep the app free of telemetry, ask for permissions only when a feature needs them, and test on a Mac with a notch and on an external display before you open a PR.

## License

MIT. See [LICENSE](LICENSE).

Notchcraft is an independent project. It isn't affiliated with or endorsed by Apple or the makers of any other notch app.
