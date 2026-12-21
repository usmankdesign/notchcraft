import Foundation

/// Installs the small command-line tools that talk to the approval server.
enum CLIInstaller {
    enum InstallError: LocalizedError {
        case writeFailed(String)
        var errorDescription: String? {
            switch self {
            case .writeFailed(let reason): "Could not install the tools: \(reason)"
            }
        }
    }

    @discardableResult
    static func install() throws -> URL {
        let directory = AppPaths.cliDirectory
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            let tools = [
                ("notchcraft-ask", askScript),
                ("notchcraft-claude-hook", claudeHookScript),
                ("notchcraft-codex-notify", codexNotifyScript),
                ("notchcraft-notify", notifyScript)
            ]
            for (name, contents) in tools {
                let url = directory.appendingPathComponent(name)
                try contents.write(to: url, atomically: true, encoding: .utf8)
                try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
        } catch {
            throw InstallError.writeFailed(error.localizedDescription)
        }
        return directory
    }

    static let claudeSettingsSnippet = #"""
    {
      "hooks": {
        "PreToolUse": [
          {
            "matcher": "Bash|Edit|Write|MultiEdit|WebFetch",
            "hooks": [
              { "type": "command", "command": "~/.notchcraft/bin/notchcraft-claude-hook", "timeout": 180 }
            ]
          }
        ],
        "Stop": [
          { "hooks": [ { "type": "command", "command": "~/.notchcraft/bin/notchcraft-claude-hook" } ] }
        ],
        "Notification": [
          { "hooks": [ { "type": "command", "command": "~/.notchcraft/bin/notchcraft-claude-hook" } ] }
        ]
      }
    }
    """#

    static var codexConfigSnippet: String {
        let path = AppPaths.cliDirectory.appendingPathComponent("notchcraft-codex-notify").path
        return "# ~/.codex/config.toml\nnotify = [\"\(path)\"]"
    }

    static let notifyExample = #"notchcraft-notify "Build finished" --detail "All 212 tests passed" --symbol hammer.fill"#

    static let askExample = #"notchcraft-ask "Deploy to production?" --detail "git push origin main" && git push origin main"#

    static let askScript = #"""
    #!/bin/bash
    # notchcraft-ask: ask for approval in the Notchcraft notch.
    # Exit codes: 0 allowed, 1 denied, 2 no answer or Notchcraft not running.
    set -u
    PORT="${NOTCHCRAFT_PORT:-47821}"
    TOKEN_FILE="$HOME/Library/Application Support/Notchcraft/agent-token"
    TITLE=""
    DETAIL=""
    SOURCE="${NOTCHCRAFT_SOURCE:-Terminal}"
    TIMEOUT=120

    usage() {
      echo "usage: notchcraft-ask \"Question\" [--detail text] [--source name] [--timeout seconds]"
    }

    while [ $# -gt 0 ]; do
      case "$1" in
        --detail) DETAIL="${2:-}"; shift 2 ;;
        --source) SOURCE="${2:-}"; shift 2 ;;
        --timeout) TIMEOUT="${2:-120}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) if [ -z "$TITLE" ]; then TITLE="$1"; else DETAIL="${DETAIL:+$DETAIL }$1"; fi; shift ;;
      esac
    done

    [ -n "$TITLE" ] || { usage >&2; exit 2; }
    [ -r "$TOKEN_FILE" ] || { echo "notchcraft-ask: open Notchcraft once to create its token" >&2; exit 2; }
    TOKEN="$(cat "$TOKEN_FILE")"

    json() { /usr/bin/osascript -l JavaScript -e 'function run(a){return JSON.stringify(a[0])}' -- "$1"; }

    BODY="{\"title\":$(json "$TITLE"),\"detail\":$(json "$DETAIL"),\"source\":$(json "$SOURCE"),\"cwd\":$(json "$PWD"),\"timeout\":$TIMEOUT}"

    RESPONSE="$(printf '%s' "$BODY" | curl -sS --max-time $((TIMEOUT + 5)) \
      --header @<(printf 'Authorization: Bearer %s' "$TOKEN") \
      -H 'Content-Type: application/json' -H 'Expect:' \
      --data-binary @- "http://127.0.0.1:$PORT/v1/ask" 2>/dev/null)" || {
      echo "notchcraft-ask: Notchcraft is not running" >&2
      exit 2
    }

    case "$RESPONSE" in
      *'"decision":"allow"'*) exit 0 ;;
      *'"decision":"deny"'*) echo "notchcraft-ask: denied" >&2; exit 1 ;;
      *) echo "notchcraft-ask: no answer" >&2; exit 2 ;;
    esac
    """#

    static let notifyScript = #"""
    #!/bin/bash
    # notchcraft-notify: show a short notice in the notch.
    # usage: notchcraft-notify "Title" [--detail text] [--symbol sf.symbol.name]
    PORT="${NOTCHCRAFT_PORT:-47821}"
    TOKEN_FILE="$HOME/Library/Application Support/Notchcraft/agent-token"
    TITLE=""; DETAIL=""; SYMBOL="bell.fill"
    while [ $# -gt 0 ]; do
      case "$1" in
        --detail) DETAIL="${2:-}"; shift 2 ;;
        --symbol) SYMBOL="${2:-bell.fill}"; shift 2 ;;
        *) if [ -z "$TITLE" ]; then TITLE="$1"; else DETAIL="${DETAIL:+$DETAIL }$1"; fi; shift ;;
      esac
    done
    [ -n "$TITLE" ] || { echo "usage: notchcraft-notify \"Title\" [--detail text] [--symbol name]" >&2; exit 2; }
    [ -r "$TOKEN_FILE" ] || exit 0
    TOKEN="$(cat "$TOKEN_FILE")"
    json() { /usr/bin/osascript -l JavaScript -e 'function run(a){return JSON.stringify(a[0])}' -- "$1"; }
    BODY="{\"title\":$(json "$TITLE"),\"detail\":$(json "$DETAIL"),\"symbol\":$(json "$SYMBOL")}"
    printf '%s' "$BODY" | curl -sS --max-time 5 \
      --header @<(printf 'Authorization: Bearer %s' "$TOKEN") \
      -H 'Content-Type: application/json' -H 'Expect:' \
      --data-binary @- "http://127.0.0.1:$PORT/v1/notify" >/dev/null 2>&1
    exit 0
    """#

    static let codexNotifyScript = #"""
    #!/bin/bash
    # Codex notify program for Notchcraft. Codex passes one JSON argument when a turn finishes.
    PORT="${NOTCHCRAFT_PORT:-47821}"
    TOKEN_FILE="$HOME/Library/Application Support/Notchcraft/agent-token"
    [ -r "$TOKEN_FILE" ] || exit 0
    TOKEN="$(cat "$TOKEN_FILE")"
    printf '%s' "${1:-{\}}" | curl -sS --max-time 5 \
      --header @<(printf 'Authorization: Bearer %s' "$TOKEN") \
      -H 'Content-Type: application/json' -H 'Expect:' \
      --data-binary @- "http://127.0.0.1:$PORT/v1/hooks/codex" >/dev/null 2>&1
    exit 0
    """#

    static let claudeHookScript = #"""
    #!/bin/bash
    # Claude Code PreToolUse hook for Notchcraft.
    # Sends the hook input to Notchcraft and prints its decision as hook JSON.
    # If Notchcraft isn't running, prints nothing so Claude Code asks in the terminal as usual.
    PORT="${NOTCHCRAFT_PORT:-47821}"
    TOKEN_FILE="$HOME/Library/Application Support/Notchcraft/agent-token"
    [ -r "$TOKEN_FILE" ] || exit 0
    TOKEN="$(cat "$TOKEN_FILE")"

    RESPONSE="$(curl -sS --max-time 175 \
      --header @<(printf 'Authorization: Bearer %s' "$TOKEN") \
      -H 'Content-Type: application/json' -H 'Expect:' \
      --data-binary @- "http://127.0.0.1:$PORT/v1/hooks/claude-code" 2>/dev/null)" || exit 0

    printf '%s' "$RESPONSE"
    exit 0
    """#
}
