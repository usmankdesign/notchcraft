# Claude Code + Notchcraft

Approve Claude Code's tool calls from the notch instead of switching to the terminal.

1. Open Notchcraft, then **Settings › Agents › Install tools**. This writes `~/.notchcraft/bin/notchcraft-claude-hook`.
2. Copy `settings.example.json` into `~/.claude/settings.json`, or merge its `hooks` block into the one you already have.
3. Start Claude Code. When it wants to run a matching tool, the notch opens on the Agent panel with the command.

| You press | Claude Code gets |
|---|---|
| Allow (⌘↩) | `permissionDecision: "allow"` |
| Deny (⌘⌫) | `permissionDecision: "deny"` |
| Nothing before the timeout | `permissionDecision: "ask"`, so Claude Code asks in the terminal |

If Notchcraft isn't running, the hook prints nothing and Claude Code behaves as if the hook weren't there.

The hook's input and output follow the PreToolUse hook format in Claude Code's documentation. If that format changes, update `ClaudeCodeHook` in `Sources/Notchcraft/Services/AgentServer.swift`.

Change `matcher` to choose which tools ask. `Bash` alone is a good start; `.*` asks for everything.
