"use strict";

const fs = require("fs");
const path = require("path");
const { lowerMlua } = require("./test_battle_local.cjs");
const { composeProbe } = require("./test_battle_probe.cjs");

const rules = fs.readFileSync(path.join(__dirname, "test_battle_deployment_probe_rules.lua"), "utf8").replace(/\r\n/g, "\n");
const helperLua = fs.readFileSync(path.join(__dirname, "test_battle_deployment_helper.lua"), "utf8").replace(/\r\n/g, "\n");

const prelude = `
function Vector2(x, y) return { x = x or 0, y = y or 0 } end
function Vector3(x, y, z) return { x = x or 0, y = y or 0, z = z or 0 } end
function Color(r, g, b, a) return { r = r or 0, g = g or 0, b = b or 0, a = a or 1 } end
function DataRef(id) return { DataId = id or "" } end
function isvalid(v) return v ~= nil and v.__destroyed ~= true end
function ButtonClickEvent() return { __event = "ButtonClickEvent" } end
UITransformAxis = { Horizontal = 0, Vertical = 1 }
KeyboardKey = { Mouse1 = 324 }
_PlacementPreview = { Select = function() return 1 end, Hide = function() end, Show = function() end, Clear = function() end }
_TEST_LOGS = {}
function log(msg) _TEST_LOGS[#_TEST_LOGS + 1] = tostring(msg) end
function log_error(msg) _TEST_LOGS[#_TEST_LOGS + 1] = "ERROR:" .. tostring(msg) end
`;

const compiledConfig = lowerMlua("RootDesk/MyDesk/TestBattle/RealtimeTrialConfig.mlua");
const compiledRealtimeHud = lowerMlua("RootDesk/MyDesk/TestBattle/TestBattleRealtimeHUD.mlua");
const compiledUi = lowerMlua("RootDesk/MyDesk/TestBattle/TestBattleUI.mlua");
const compiledBattleUi = lowerMlua("RootDesk/MyDesk/Combat/BattleUIController.mlua")
    .replace(/function BattleUIController:UpdateCardLevelUps\(\)[\s\S]*?(?=\nfunction BattleUIController:CountUnits\()/, "function BattleUIController:UpdateCardLevelUps() end\n");
const loadProbeFns = `
function _LOAD_DEPLOYMENT_HELPER()
${helperLua}
end
function _RUN_DEPLOYMENT_ENTER_PROBE()
${composeProbe("deployment", { step: "ENTER" })}
end
function _RUN_DEPLOYMENT_INPUT_PROBE()
${composeProbe("deployment", { step: "INPUT" })}
end
function _RUN_DEPLOYMENT_BATTLE_PROBE()
${composeProbe("deployment", { step: "BATTLE" })}
end
function _RUN_SKILLS_PROBE()
${composeProbe("skills")}
end
function _RUN_ROUNDS_PROBE()
${composeProbe("rounds")}
end
`;

process.stdout.write([
    prelude,
    compiledConfig,
    compiledRealtimeHud,
    compiledUi,
    "local _ProductionBattleUIController = (function()\n" + compiledBattleUi + "\nreturn _BattleUIController\nend)()\n_BattleUIController = nil",
    require('./player_skill_lowering.cjs').load('PlayerSkillCaster'),
    loadProbeFns,
    "local ok, failure = xpcall(function()\n" + rules + "\nend, debug.traceback)\nif not ok then print(tostring(failure)); os.exit(1) end",
].join("\n\n"));
