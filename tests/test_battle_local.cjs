"use strict";

const fs = require("fs");
const path = require("path");

const ROOT = path.resolve(__dirname, "..");

function stripInlineComment(line) {
    let inSingle = false;
    let inDouble = false;
    for (let i = 0; i < line.length; i += 1) {
        const ch = line[i];
        const prev = i > 0 ? line[i - 1] : "";
        if (ch === "'" && !inDouble && prev !== "\\") {
            inSingle = !inSingle;
        } else if (ch === "\"" && !inSingle && prev !== "\\") {
            inDouble = !inDouble;
        } else if (!inSingle && !inDouble && ch === "-" && line[i + 1] === "-") {
            return line.slice(0, i);
        }
    }
    return line;
}

function splitTopLevelParams(raw) {
    const out = [];
    let current = "";
    let angle = 0;
    let paren = 0;
    for (let i = 0; i < raw.length; i += 1) {
        const ch = raw[i];
        if (ch === "<") angle += 1;
        else if (ch === ">" && angle > 0) angle -= 1;
        else if (ch === "(") paren += 1;
        else if (ch === ")" && paren > 0) paren -= 1;
        if (ch === "," && angle === 0 && paren === 0) {
            out.push(current.trim());
            current = "";
        } else {
            current += ch;
        }
    }
    if (current.trim().length > 0) out.push(current.trim());
    return out;
}

function parseParamNames(rawParams) {
    if (!rawParams.trim()) return "";
    return splitTopLevelParams(rawParams)
        .map((param) => {
            const noDefault = param.split("=")[0].trim();
            const parts = noDefault.split(/\s+/);
            return parts[parts.length - 1];
        })
        .join(", ");
}

function lowerMlua(filePath, overrideName) {
    const source = fs.readFileSync(path.join(ROOT, filePath), "utf8").replace(/\r\n/g, "\n");
    const lines = source.split("\n");
    const out = [];
    let scriptName = overrideName || null;
    let baseType = "Logic";
    let isLogic = false;
    const properties = [];
    let depth = 0;
    let pendingBrace = 0;

    for (let i = 0; i < lines.length; i += 1) {
        const line = lines[i];
        const trimmed = line.trim();

        if (!scriptName) {
            if (trimmed === "@Logic") {
                isLogic = true;
                continue;
            }
            if (trimmed === "@Component" || trimmed === "@Event" || trimmed.startsWith("@")) {
                continue;
            }
            const mScript = /^script\s+([A-Za-z0-9_]+)\s+extends\s+([A-Za-z0-9_]+)/.exec(trimmed);
            if (mScript) {
                scriptName = mScript[1];
                baseType = mScript[2];
                const globalName = isLogic || baseType === "Logic" ? "_" + scriptName : scriptName;
                out.push(`local ${scriptName} = { _T = {} }`);
                out.push(`${globalName} = ${scriptName}`);
                if (!isLogic && baseType === "EventType") {
                    out.push(`setmetatable(${scriptName}, { __call = function(cls) local e = {} for k, v in pairs(cls) do e[k] = v end return e end })`);
                }
                depth = 1;
                continue;
            }
            out.push(line);
            continue;
        }

        if (pendingBrace > 0) {
            properties[properties.length - 1].lines.push(trimmed);
            const code = stripInlineComment(trimmed);
            for (const ch of code) {
                if (ch === "{") pendingBrace += 1;
                else if (ch === "}") pendingBrace -= 1;
            }
            continue;
        }

        if (trimmed.startsWith("@")) {
            continue;
        }

        const mProp = /^(?:readonly\s+)?property\s+([^\s=]+(?:<[^>]+>)?)\s+([A-Za-z0-9_]+)(?:\s*=\s*(.*))?$/.exec(trimmed);
        if (depth === 1 && mProp) {
            const propName = mProp[2];
            const rhs = mProp[3] ? mProp[3].trim() : "nil";
            const entry = { name: propName, lines: [rhs] };
            properties.push(entry);
            const code = stripInlineComment(rhs);
            for (const ch of code) {
                if (ch === "{") pendingBrace += 1;
                else if (ch === "}") pendingBrace -= 1;
            }
            continue;
        }

        const mMethod = /^method\s+[^\s(]+(?:<[^>]+>)?\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)$/.exec(trimmed);
        if (depth === 1 && mMethod) {
            const params = parseParamNames(mMethod[2]);
            out.push(`function ${scriptName}:${mMethod[1]}(${params})`);
            depth += 1;
            continue;
        }

        const mHandler = /^handler\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)$/.exec(trimmed);
        if (depth === 1 && mHandler) {
            const params = parseParamNames(mHandler[2]);
            out.push(`function ${scriptName}:${mHandler[1]}(${params})`);
            depth += 1;
            continue;
        }

        const code = stripInlineComment(trimmed);
        if (code === "end") {
            depth -= 1;
            if (depth === 0) {
                for (const p of properties) {
                    out.push(`${scriptName}.${p.name} = ${p.lines.join("\n")}`);
                }
                continue;
            }
            out.push("end");
            continue;
        }

        // Track block starters/enders roughly to catch final `end`
        if (/^(?:if\b.*\bthen\b|for\b.*\bdo\b|while\b.*\bdo\b|function\b|.*\bfunction\s*\()/.test(code) && !/\bend\b\s*$/.test(code)) {
            depth += 1;
        } else if (/^repeat\b/.test(code)) {
            depth += 1;
        } else if (/^until\b/.test(code)) {
            depth -= 1;
        } else if (/\bend\b\s*$/.test(code) && !/^(?:local\s+)?function\b.*\bend\b/.test(code)) {
            // Inline block closures on same line keep depth stable; multi-word ends inside expressions handled carefully below
        }
        // Better block depth tracking by scanning keywords on stripped line
        if (code !== "end") {
            let delta = 0;
            const tokens = code.replace(/(["'])(?:\\.|(?!\1).)*\1/g, "''").match(/\b[A-Za-z_][A-Za-z0-9_]*\b/g) || [];
            for (const tok of tokens) {
                if (tok === "if" || tok === "for" || tok === "while" || tok === "function" || tok === "repeat") delta += 1;
                else if (tok === "elseif") delta -= 0; // balanced by single end
                else if (tok === "end" || tok === "until") delta -= 1;
            }
            // Undo heuristic if we already added 1 above
            depth = depth - ((/^(?:if\b.*\bthen\b|for\b.*\bdo\b|while\b.*\bdo\b|function\b|.*\bfunction\s*\()/.test(code) && !/\bend\b\s*$/.test(code)) || /^repeat\b/.test(code) ? 1 : 0) + (/^until\b/.test(code) ? 1 : 0) + delta;
        }

        // Support EventType construction `_G.TestBattleReturnEvent()` style or `TestBattleReturnEvent()`
        out.push(line);
    }

    return out.join("\n");
}

const modules = [
    "RootDesk/MyDesk/Combat/SkillWireCodec.mlua",
    "RootDesk/MyDesk/Combat/PlayerSkillLoadout.mlua",
    "RootDesk/MyDesk/TestBattle/TestBattleReturnEvent.mlua",
    "RootDesk/MyDesk/TestBattle/TestBattleService.mlua",
    "RootDesk/MyDesk/TestBattle/RealtimeTrialConfig.mlua",
    "RootDesk/MyDesk/TestBattle/RealtimeTrialAI.mlua",
    "RootDesk/MyDesk/TestBattle/TestBattleRoom.mlua",
    "RootDesk/MyDesk/Formations/FormationMapLayout.mlua",
    "RootDesk/MyDesk/Formations/FactionWarTownDocument.mlua",
    "RootDesk/MyDesk/Formations/FactionWarLanding.mlua",
    "RootDesk/MyDesk/Matchmaking/MatchRuntime.mlua",
    "RootDesk/MyDesk/Matchmaking/MatchFlow.mlua",
];

const prelude = `
function Vector2(x, y) return { x = x or 0, y = y or 0 } end
function Vector3(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
function isvalid(v) return v ~= nil end
local logs = {}
_TEST_LOGS = logs
function log(msg) logs[#logs + 1] = tostring(msg) end
function wait(sec) end
SharedMemoryResultCode = { OK = 0, NotFound = 1, Failed = 2, BadRequest = 3 }
SendEventRequestResultCode = { OK = 0, Cancelled = 1000000 }
`;

if (require.main === module) {
    const compiledModules = modules.map((m) => lowerMlua(m)).join("\n\n");
    const rules = fs.readFileSync(path.join(__dirname, "test_battle_rules.lua"), "utf8");
    process.stdout.write(require('./refactor_fixture.cjs').fixture());
    process.stdout.write([prelude, compiledModules,
        'local ok, failure = xpcall(function()', rules, 'end, debug.traceback)',
        'if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end',
    ].join("\n\n"));
}

module.exports = { lowerMlua };
