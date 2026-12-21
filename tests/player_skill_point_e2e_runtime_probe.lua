-- Point skill end to end (#137), server side. Dispatch in `server_main` (Play) once the real player stands in the `template` map:
--   _TeleportService:TeleportToMapPosition(user, Vector3(0, 0, 0), "template")
-- It turns the template map's own BattleSession into a quiet matched battle for that player (units that neither move nor attack, so only skills change the
-- field), the real player as the home side or the away side (SIDE = "HOME" or "AWAY"), and gives every enemy unit a known place:
--   in    at (3, 1)    the circle's centre in the checks below
--   edge  at (4.6, 1)  exactly one radius (1.6) from the centre
--   out   at (6, -2)   far outside
-- The real client then does the rest (the 4 key, the mouse, Esc, the bar): see tests/README.md, "Point skill (#137)". `STEP = "STATE"` prints every unit's HP,
-- `STEP = "TEARDOWN"` ends the battle and gives the clock back.
-- Expect `[VRF][E2E137] SETUP PASS`.
local SIDE = "HOME"
local STEP = "SETUP"

local failures = 0
local function check(condition, message)
    if condition then return end
    failures = failures + 1
    log_error("[VRF][E2E137] FAIL " .. message)
end

local map = _EntityService:GetEntityByPath("/maps/template")
if STEP == "SETUP" and isvalid(map) and not isvalid(map:GetComponent("script.PlayerSkillCaster")) then
    map:AddComponent("script.PlayerSkillCaster")
end
local session = isvalid(map) and map:GetComponent("script.BattleSession") or nil
check(isvalid(session), "the template map carries a BattleSession")
if not isvalid(session) then return end

if STEP == "STATE" then
    local parts = {}
    for _, record in ipairs(session._T.units or {}) do
        local position = record.entity.TransformComponent.WorldPosition
        table.insert(parts, record.entity.Name .. "=" .. tostring(record.unit.Hp) .. "@" .. string.format("%.2f,%.2f", position.x, position.y))
    end
    log("[VRF][E2E137] STATE phase=" .. session.Phase .. " units " .. table.concat(parts, " "))
    local caster = session._T.skillCaster
    if caster ~= nil then
        log("[VRF][E2E137] STATE home=" .. session.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot("PLAYER").state:gsub("\n", ";") .. " away=" .. session.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot("ENEMY").state:gsub("\n", ";") .. " pending=" .. tostring(caster:GetPendingCount()))
    end
    return
end

if STEP == "TEARDOWN" then
    session.RequireMatchedFormations = false
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    session:EndManualSimulation()
    session:ResetRosterState()
    log("[VRF][E2E137] TEARDOWN done phase=" .. session.Phase)
    return
end

local user = nil
for _, candidate in ipairs(_UserService.UserEntities.Values) do
    if isvalid(candidate) and candidate.CurrentMap == map then user = candidate end
end
check(user ~= nil, "the real player stands in the template map")
if user == nil then return end
local profile = user.PlayerComponent.ProfileCode

local function quiet(extra)
    local profileRow = { MoveSpeed = 0, AttackDamageMin = 0, AttackDamageMax = 0, RetargetIntervalSeconds = 0, ImpactDelaySeconds = 0, AttackIntervalSeconds = 100, MaxHp = 200 }
    for key, value in pairs(extra or {}) do profileRow[key] = value end
    return profileRow
end
local function row(name, x, y)
    return { monsterId = "monster_tank", name = name, position = Vector3(x, y, 0), overrides = quiet() }
end

check(session:BeginManualSimulation(), "the clock is taken for the setup")
local prepared = session:PrepareBattleForTest(
    { row("Home_1", -5, 0), row("Home_2", -3, -2) },
    { row("in", 3, 1), row("edge", 4.6, 1), row("out", 6, -2) })
check(prepared == true, "the controlled scene is prepared")
-- The matched mode comes after the scene: the controlled scene refuses to replace a matched battle.
session.RequireMatchedFormations = true
session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
session.MatchKey = "probe-137"
if SIDE == "HOME" then
    session.HomeProfile, session.AwayProfile = profile, "probe-away"
else
    session.HomeProfile, session.AwayProfile = "probe-home", profile
end
check(session:LoadPlayerSkills()
        and session._T.skillCaster:BindSide("PLAYER", session.HomeProfile, nil)
        and session._T.skillCaster:BindSide("ENEMY", session.AwayProfile, nil) == true, "the skills load: " .. tostring(session.ConfigurationError))
check(session:TryStartBattle() == true, "the battle starts")
session:EndManualSimulation()
log("[VRF][E2E137] SETUP side=" .. SIDE .. " profile=" .. profile .. " phase=" .. session.Phase .. " bar=" .. string.gsub(session.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot("PLAYER").definition, "\n", ";"))
if failures == 0 then log("[VRF][E2E137] SETUP PASS") else log_error("[VRF][E2E137] SETUP FAIL failures=" .. tostring(failures)) end
