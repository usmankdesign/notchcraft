<p align="center"><img src="docs/icon.png" width="160" alt="Notchcraft app icon"></p>

# Notchcraft

**The top of your Mac, put to work.** Notchcraft is a free, open-source notch app for macOS. Move the pointer to the top of the screen and the notch opens into a small command strip, styled like iOS.

Native SwiftUI and AppKit, no Electron, no account, no analytics. MIT licensed.

## Features

| Panel | What it does |
|---|---|
| **Home** | Widgets at a glance: now playing, next event, Pomodoro, and counts for the shelf, to-dos and waiting agents. |
| **Now Playing** | Artwork, scrubbing and controls for Music and Spotify. Artwork and a level meter sit beside the camera while music plays. |
| **Up Next** | Your next events, with one-click **Join** for Zoom, Meet, Teams, Webex, Whereby and Jitsi. A countdown shows in the closed notch five minutes before. |
| **Shelf** | Drop files on the notch to park them, then drag them out into any app. While you drag, the notch shows drop targets for Shelf, AirDrop and Compress. Pin files to keep them, or let unpinned ones expire. |
| **Converter** | Right-click a shelf file to convert it: images to PNG, JPEG, HEIC, TIFF or PDF; video to MP4 or M4A; zip and unzip. Combine all shelf images into one PDF. |
| **Agents** | Approve or deny Claude Code tool calls from the notch (⌘↩ / ⌘⌫). Notices when Claude Code or Codex finishes a task. Any script can ask with `notchcraft-ask` or post a notice with `notchcraft-notify`. |
| **Timers** | A Pomodoro timer with short and long breaks, plus any number of quick timers side by side. Both count down in the closed notch. |
| **Notes** | Notes and to-dos, saved on this Mac. |
| **Mirror** | Your camera as a mirror before a call. The camera turns off when you leave the panel. |
| **Launcher** | Pinned apps, Shortcuts and website links, one click away. |
| **Clipboard** | The last 50 bits of text you copied, searchable and pinnable, in memory only. Password-manager items are skipped. |

Live activities in the closed notch, iOS style: volume and brightness levels, charging and low battery, music, meetings, timers, agent requests, file drops, and notices from your scripts.

What sets it apart:

- **Context modes.** The notch opens on the panel that suits the app in front: Figma opens the shelf, Zoom opens Up Next, your terminal opens Agents.
- **Any display.** Macs and monitors without a notch get a virtual one, flush with the menu bar.
- **Keyboard and trackpad.** ⌥ Space opens the notch from anywhere, two-finger swipes move between panels, Esc closes it.
- **Black or Glass.** Choose a solid black notch or a frosted-glass one, in three sizes.
- **A local API.** `POST /v1/notify` lets builds, deploys and cron jobs show a notice in your notch.
- **Private by design.** No account, no analytics, nothing leaves your Mac.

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
| Calendars (full access) | Up Next. Read on device, never sent anywhere. |
| Camera | Mirror, only while that panel is open. |
| Automation: Music, Spotify | Controls, artwork and the play position. Track changes come from public system notifications and need no permission. |

Notchcraft does not need Accessibility or Screen Recording. Following the pointer across apps uses ordinary mouse-move monitoring.

## Quiet time and the command line

Notchcraft holds other apps' notifications while you're on a call, in a focus session or watching something full screen, then shows one summary banner when you're free. Alerts from your Mac (battery, timers) always show. Repeated alerts are shown once, and alerts take turns instead of covering each other. Each rule has a switch in Settings › Notifications.

The `notchcraft` command ships inside the app (Settings › Live Activities › Command line › Install):

```sh
notchcraft run "Build" -- make release            # running clock in the notch, then done or failed
notchcraft start render "Exporting film" --progress 40 --symbol film.fill
notchcraft update render "Exporting film" --progress 80
notchcraft end render
notchcraft notify "Backup finished" "312 GB"
```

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
