#!/usr/bin/env node
'use strict';

// Antigravity (agy) adapter for MSW hooks.
// Translates agy camelCase hook payloads (stdin/stdout) to the Claude/Codex
// hook contract used by the shared scripts under `.agents/hooks/`.

const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const REPO_ROOT = path.resolve(__dirname, '..', '..');
const HOOKS_DIR = path.join(REPO_ROOT, '.agents', 'hooks');
const STATE_DIR = path.join(os.tmpdir(), 'msw-agy-hooks');
const STATE_MAX_AGE_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_PENDING_MESSAGES = 20;

function readStdinJson() {
  try {
    const raw = fs.readFileSync(0, 'utf8').trim();
    return raw ? JSON.parse(raw) : {};
  } catch (_) {
    return {};
  }
}

function parseJson(str) {
  if (!str) return {};
  try {
    const parsed = JSON.parse(str);
    return parsed && typeof parsed === 'object' ? parsed : {};
  } catch (_) {
    return {};
  }
}

function writeOut(obj) {
  process.stdout.write(JSON.stringify(obj));
}

function resolveCwd(input) {
  if (typeof input.cwd === 'string' && input.cwd) return input.cwd;
  if (Array.isArray(input.workspacePaths) && typeof input.workspacePaths[0] === 'string' && input.workspacePaths[0]) {
    return input.workspacePaths[0];
  }
  return REPO_ROOT;
}

function resolveFilePath(cwd, rawPath) {
  const value = String(rawPath || '').trim();
  if (!value) return '';
  return path.isAbsolute(value) ? path.resolve(value) : path.resolve(cwd, value);
}

function isPathInsideDir(targetPath, dirPath) {
  if (!targetPath || !dirPath) return false;
  let target = path.resolve(targetPath);
  let dir = path.resolve(dirPath);
  if (process.platform === 'win32') {
    target = target.toLowerCase();
    dir = dir.toLowerCase();
  }
  if (target === dir) return true;
  const prefix = dir.endsWith(path.sep) ? dir : dir + path.sep;
  return target.startsWith(prefix);
}

function runHook(scriptRelPath, payloadObj, timeoutSec, cwd) {
  const scriptPath = path.join(HOOKS_DIR, `${scriptRelPath}.cjs`);
  const result = spawnSync(process.execPath, [scriptPath], {
    cwd,
    input: JSON.stringify(payloadObj),
    encoding: 'utf8',
    timeout: timeoutSec * 1000,
    windowsHide: true,
    env: { ...process.env, CLAUDE_PROJECT_DIR: REPO_ROOT },
  });
  return {
    status: result.status,
    stdout: String(result.stdout || '').trim(),
    stderr: String(result.stderr || '').trim(),
    error: result.error,
  };
}

function sanitizeConvId(convId) {
  return String(convId || 'default').replace(/[^a-zA-Z0-9._-]/g, '_').slice(0, 80) || 'default';
}

function getStateFile(convId) {
  return path.join(STATE_DIR, `${sanitizeConvId(convId)}.json`);
}

function defaultState() {
  return {
    seenTurn: false,
    lastInvocationNum: null,
    lastUserInput: null,
    pendingMessages: [],
  };
}

function readState(convId) {
  const base = defaultState();
  try {
    const raw = fs.readFileSync(getStateFile(convId), 'utf8');
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object') return base;
    return {
      seenTurn: Boolean(parsed.seenTurn),
      lastInvocationNum: parsed.lastInvocationNum ?? null,
      lastUserInput: parsed.lastUserInput ?? null,
      pendingMessages: Array.isArray(parsed.pendingMessages) ? parsed.pendingMessages.filter((m) => typeof m === 'string') : [],
    };
  } catch (_) {
    return base;
  }
}

function writeState(convId, state) {
  try {
    fs.mkdirSync(STATE_DIR, { recursive: true });
    fs.writeFileSync(getStateFile(convId), JSON.stringify(state), 'utf8');
  } catch (_) {
    // Ignore state persistence failures so hooks never crash the agent loop.
  }
}

function deleteState(convId) {
  try {
    fs.unlinkSync(getStateFile(convId));
  } catch (_) {}
}

function pruneOldStates() {
  try {
    if (!fs.existsSync(STATE_DIR)) return;
    const cutoff = Date.now() - STATE_MAX_AGE_MS;
    for (const entry of fs.readdirSync(STATE_DIR)) {
      if (!entry.endsWith('.json')) continue;
      const fullPath = path.join(STATE_DIR, entry);
      try {
        const stat = fs.statSync(fullPath);
        if (stat.isFile() && stat.mtimeMs < cutoff) {
          fs.unlinkSync(fullPath);
        }
      } catch (_) {}
    }
  } catch (_) {}
}

function normalizeMcpName(rawName) {
  if (!rawName.startsWith('mcp_') || rawName.startsWith('mcp__')) return rawName;
  const match = /^mcp_([^_]+)_(.+)$/.exec(rawName);
  return match ? `mcp__${match[1]}__${match[2]}` : rawName;
}

function normalizeToolCall(input, cwd) {
  const toolCall = input.toolCall && typeof input.toolCall === 'object' ? input.toolCall : {};
  const rawToolName = String(toolCall.name || input.toolName || '');
  const rawArgs =
    (toolCall.args && typeof toolCall.args === 'object' ? toolCall.args : null) ||
    (input.toolInput && typeof input.toolInput === 'object' ? input.toolInput : {});

  if (rawToolName === 'run_command') {
    return {
      rawToolName,
      rawArgs,
      mappedName: 'Bash',
      tool_input: {
        command: String(rawArgs.CommandLine ?? rawArgs.command ?? ''),
      },
    };
  }

  if (rawToolName === 'read_file' || rawToolName === 'view_file') {
    const filePath = resolveFilePath(
      cwd,
      rawArgs.Path ?? rawArgs.AbsolutePath ?? rawArgs.TargetFile ?? rawArgs.path ?? '',
    );
    const toolInput = { file_path: filePath };
    if (rawArgs.StartLine !== undefined) toolInput.offset = rawArgs.StartLine;
    if (rawArgs.EndLine !== undefined) toolInput.limit = rawArgs.EndLine;
    return {
      rawToolName,
      rawArgs,
      mappedName: 'Read',
      tool_input: toolInput,
    };
  }

  if (
    rawToolName === 'edit_file' ||
    rawToolName === 'replace_file_content' ||
    rawToolName === 'multi_replace_file_content'
  ) {
    const filePath = resolveFilePath(cwd, rawArgs.Path ?? rawArgs.TargetFile ?? rawArgs.path ?? '');
    return {
      rawToolName,
      rawArgs,
      mappedName: 'Edit',
      tool_input: { file_path: filePath },
    };
  }

  if (rawToolName === 'write_file' || rawToolName === 'write_to_file') {
    const filePath = resolveFilePath(cwd, rawArgs.Path ?? rawArgs.TargetFile ?? rawArgs.path ?? '');
    return {
      rawToolName,
      rawArgs,
      mappedName: 'Write',
      tool_input: { file_path: filePath },
    };
  }

  return {
    rawToolName,
    rawArgs,
    mappedName: normalizeMcpName(rawToolName),
    tool_input: rawArgs,
  };
}

function passPreToolUseDecision(normalized, input) {
  const { rawToolName, rawArgs, mappedName, tool_input } = normalized;
  if (rawToolName === 'run_command' && rawArgs.BypassSandbox === true) {
    return { decision: 'ask' };
  }
  if ((mappedName === 'Edit' || mappedName === 'Write') && tool_input.file_path) {
    const allowedDirs =
      Array.isArray(input.workspacePaths) && input.workspacePaths.length > 0
        ? input.workspacePaths.filter((p) => typeof p === 'string' && p)
        : [REPO_ROOT];
    if (typeof input.artifactDirectoryPath === 'string' && input.artifactDirectoryPath) {
      allowedDirs.push(input.artifactDirectoryPath);
    }
    const isAllowed = allowedDirs.some((dir) => isPathInsideDir(tool_input.file_path, dir));
    return { decision: isAllowed ? 'allow' : 'ask' };
  }
  return { decision: 'allow' };
}

function handleSessionStart(input, cwd, convId) {
  pruneOldStates();
  deleteState(convId);

  const injectSteps = [];
  const payload = {
    cwd,
    session_id: convId,
    hook_event_name: 'SessionStart',
    source: 'startup',
  };

  const lsp = runHook('mlua-lsp/mlua-session-start', payload, 110, cwd);
  const lspOut = parseJson(lsp.stdout);
  const lspNote = lspOut.hookSpecificOutput && lspOut.hookSpecificOutput.additionalContext;
  if (lspNote) {
    injectSteps.push({ systemMessage: { systemMessage: lspNote } });
  } else if (lsp.status !== 0 || lsp.error) {
    const errText = lsp.stderr || (lsp.error && lsp.error.message) || `exit ${lsp.status}`;
    injectSteps.push({
      systemMessage: { systemMessage: `[msw-hooks] LSP startup hook failed: ${errText}` },
    });
  }

  if (process.env.MSW_UPDATE_CHECK_DISABLE !== '1') {
    const update = runHook('update-check/update-check', payload, 10, cwd);
    const updateOut = parseJson(update.stdout);
    if (updateOut.systemMessage) {
      injectSteps.push({
        systemMessage: {
          systemMessage: '',
          metadata: { user_markdown: updateOut.systemMessage },
        },
      });
    }
  }

  return injectSteps.length > 0 ? { injectSteps } : {};
}

function handlePreToolUse(input, cwd, convId, normalized) {
  const { mappedName, tool_input } = normalized;
  let checks = [];
  if (mappedName === 'Bash') {
    checks = ['skill-read-guard/skill-read-guard', 'structured-file-guard/structured-file-guard'];
  } else if (mappedName === 'Read' || mappedName === 'Edit' || mappedName === 'Write') {
    checks = ['structured-file-guard/structured-file-guard'];
  }

  for (const script of checks) {
    const res = runHook(
      script,
      {
        cwd,
        session_id: convId,
        hook_event_name: 'PreToolUse',
        tool_name: mappedName,
        tool_input,
      },
      5,
      cwd,
    );
    const parsed = parseJson(res.stdout);
    const decision = parsed.hookSpecificOutput;
    if (decision && decision.permissionDecision === 'deny') {
      return {
        decision: 'deny',
        reason: decision.permissionDecisionReason || '[msw-hooks] Blocked by guard.',
      };
    }
    if (res.status !== 0 || res.error) {
      return {
        decision: 'deny',
        reason:
          res.stderr ||
          res.stdout ||
          (res.error && res.error.message) ||
          `[msw-hooks] ${script} failed or timed out.`,
      };
    }
  }

  return passPreToolUseDecision(normalized, input);
}

function handlePostToolUse(input, cwd, convId, normalized) {
  const { rawToolName, rawArgs, mappedName, tool_input } = normalized;

  if (mappedName === 'Edit' || mappedName === 'Write') {
    const filePath = tool_input.file_path;
    if (input.error || !filePath || !/\.mlua$/i.test(filePath) || !fs.existsSync(filePath)) {
      return {};
    }

    const res = runHook(
      'mlua-lsp/mlua-diagnose-post-tool-use',
      {
        cwd,
        session_id: convId,
        hook_event_name: 'PostToolUse',
        tool_name: mappedName,
        tool_input,
      },
      115,
      cwd,
    );
    const parsed = parseJson(res.stdout);
    const note = (parsed.hookSpecificOutput && parsed.hookSpecificOutput.additionalContext) || parsed.reason || '';

    let message = '';
    if (parsed.decision === 'block' && note) {
      message = `File saved, but mLua validation failed:\n${note}`;
    } else if (note) {
      message = note;
    } else if (res.status !== 0 || res.error) {
      const errText = res.stderr || (res.error && res.error.message) || `exit ${res.status}`;
      message = `[msw-hooks] mLua diagnostic hook failed: ${errText}`;
    }

    if (message) {
      const state = readState(convId);
      state.pendingMessages.push(message);
      if (state.pendingMessages.length > MAX_PENDING_MESSAGES) {
        state.pendingMessages = state.pendingMessages.slice(-MAX_PENDING_MESSAGES);
      }
      writeState(convId, state);
    }
    return {};
  }

  if (mappedName === 'Read') {
    const filePath = tool_input.file_path;
    if (!filePath || !/[\\/]skills[\\/].+\.md$/i.test(filePath)) {
      return {};
    }
    runHook(
      'skill-log/skill-log',
      {
        cwd,
        session_id: convId,
        hook_event_name: 'PostToolUse',
        tool_name: 'Read',
        tool_input,
        tool_response: input.error ? { isError: true, content: String(input.error) } : {},
      },
      4,
      cwd,
    );
    return {};
  }

  if (rawToolName.startsWith('mcp_')) {
    runHook(
      'mcp-log/mcp-log',
      {
        cwd,
        session_id: convId,
        hook_event_name: 'PostToolUse',
        tool_name: mappedName,
        tool_input: rawArgs,
        tool_response: input.error ? { isError: true, content: String(input.error) } : {},
      },
      4,
      cwd,
    );
    return {};
  }

  return {};
}

function handlePreInvocation(input, cwd, convId) {
  const state = readState(convId);
  const isNewTurn =
    !state.seenTurn ||
    (typeof input.invocationNum === 'number' &&
      typeof state.lastInvocationNum === 'number' &&
      input.invocationNum <= state.lastInvocationNum) ||
    (typeof input.lastUserInput === 'string' &&
      input.lastUserInput.length > 0 &&
      input.lastUserInput !== state.lastUserInput);

  const injectSteps = [];

  if (isNewTurn) {
    const reminder = runHook(
      'skill-router-reminder/skill-router-reminder',
      {
        cwd,
        session_id: convId,
        hook_event_name: 'UserPromptSubmit',
      },
      5,
      cwd,
    );
    if (reminder.stdout) {
      const adapted = reminder.stdout.replace(
        "(Claude Code: 'Skill' tool;",
        "(Antigravity: read the skill's SKILL.md via read_file; Claude Code: 'Skill' tool;",
      );
      injectSteps.push({ systemMessage: { systemMessage: adapted } });
    }
  }

  if (Array.isArray(state.pendingMessages) && state.pendingMessages.length > 0) {
    for (const msg of state.pendingMessages) {
      injectSteps.push({ systemMessage: { systemMessage: msg } });
    }
    state.pendingMessages = [];
  }

  state.seenTurn = true;
  if (input.invocationNum !== undefined) state.lastInvocationNum = input.invocationNum;
  if (input.lastUserInput !== undefined) state.lastUserInput = input.lastUserInput;
  writeState(convId, state);

  return injectSteps.length > 0 ? { injectSteps } : {};
}

function main() {
  const input = readStdinJson();
  const eventName = String(input.hookEventName || '');
  try {
    const cwd = resolveCwd(input);
    const convId = String(input.conversationId || 'default');
    const normalized = normalizeToolCall(input, cwd);

    if (!fs.existsSync(HOOKS_DIR)) {
      writeOut(eventName === 'PreToolUse' ? passPreToolUseDecision(normalized, input) : {});
      return;
    }

    switch (eventName) {
      case 'SessionStart':
        writeOut(handleSessionStart(input, cwd, convId));
        return;
      case 'PreToolUse':
        writeOut(handlePreToolUse(input, cwd, convId, normalized));
        return;
      case 'PostToolUse':
        writeOut(handlePostToolUse(input, cwd, convId, normalized));
        return;
      case 'PreInvocation':
        writeOut(handlePreInvocation(input, cwd, convId));
        return;
      default:
        writeOut({});
    }
  } catch (err) {
    if (eventName === 'PreToolUse') {
      writeOut({
        decision: 'deny',
        reason: `[msw-hooks] Unexpected bridge error: ${err && err.message ? err.message : String(err)}`,
      });
    } else {
      writeOut({});
    }
  }
}

main();
process.exit(0);
