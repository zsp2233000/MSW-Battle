# MSW hooks for Antigravity (`agy`)

Antigravity (`agy` CLI, IDE, and 2.0) auto-loads `.agents/hooks.json` from the repository root. The adapter at `.agents/hooks/msw-hooks-bridge.cjs` needs `node` on `PATH`, uses only relative repository paths, and reuses the shared scripts in `.agents/hooks/` without modifying `.claude/`, `.codex/`, or `.pi/`.

| Original behavior | Antigravity integration |
| --- | --- |
| Skill and structured-file guards | `PreToolUse` on `run_command` and file read/edit/write tools; translates denials to `{ decision: "deny", reason }` and preserves sandbox/outside-workspace `ask` prompts |
| Skill/reference and MCP logging | `PostToolUse` on `read_file`/`view_file` (`.md` under `skills/`) and `mcp_*`; writes under `.mswai/logs/` |
| Skill-router reminder | `PreInvocation` once per user turn (deduped across model invocations via state under the OS temp directory `msw-agy-hooks`) |
| LSP startup and update check | `SessionStart` starts `mlua-lsp` in background and checks `@maplestoryworlds/ai-cli` updates (`MSW_UPDATE_CHECK_DISABLE=1` disables) |
| mLua diagnosis | `PostToolUse` on `.mlua` edits runs `mlua-diagnose-post-tool-use`, returns `{}` so tool output is preserved, and queues diagnostics under `msw-agy-hooks` in the OS temp directory for injection in the next `PreInvocation` |

## Antigravity hook platform limitations

1. **No automatic `maker_refresh_workspace`**: `agy` hooks only support `type: "command"` (not `mcp_tool`), so writes do not auto-refresh Maker; the agent must still call `maker_refresh_workspace` directly.
2. **No `SessionEnd` event**: `agy` has no session-end hook event, so the mLua LSP daemon is not automatically stopped when a session closes.
3. **No `InstructionsLoaded` event and no `PostToolUse` original result**: `skill.log` and `mcp.log` record tool invocations and errors without original response bodies, and `InstructionsLoaded` context loads are not logged.
