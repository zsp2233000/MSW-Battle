-- Maker-only #139 acceptance. Fresh Play, one local player in template, the separate server-only fixture dataset loaded (see tests/README.md).
-- Run CLIENT_SETUP in client first and CLIENT_CLEANUP last. Each SERVER_* step builds its own scene, runs one battle and removes it again; the
-- casts are the player's own, through the 2 / 4 keys (or the bar) and a left click on the battlefield. Only public observations are read:
-- HP, positions, AttackSerial, the shooter's ball count and the aiming ring on the client; no status timer, HP or result is written.
local STEP = "SERVER_REFRESH"
local tag = "[VRF][Stun139] "
local map = _EntityService:GetEntityByPath("/maps/template")
if STEP:sub(1, 6) == "SERVER" and isvalid(map) and not isvalid(map:GetComponent("script.PlayerSkillCaster")) then
    map:AddComponent("script.PlayerSkillCaster")
end
local session = isvalid(map) and map:GetComponent("script.BattleSession") or nil

if STEP == "CLIENT_SETUP" or STEP == "CLIENT_CLEANUP" then
    assert(Environment:IsMakerPlay() and isvalid(session) and isvalid(_UserService.LocalPlayer)
        and _UserService.LocalPlayer.CurrentMap == map, "run in the template client")
    -- This authored mode flag does not sync; only the fixture uses template as a matched battlefield.
    session.RequireMatchedFormations = STEP == "CLIENT_SETUP"
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    log(tag .. STEP .. " PASS")
    return
end
if STEP == "CLIENT_AIM" then
    -- What the pointing shows right now: the ring's width follows the aimed slot's radius.
    local ring = isvalid(map) and map:GetChildByName("SkillAimRing") or nil
    if isvalid(ring) then
        log(tag .. string.format("AIM ring enabled=%s scale=%.5f", tostring(ring.Enable), ring.TransformComponent.Scale.x))
    else
        log(tag .. "AIM ring absent")
    end
    return
end

local ownsClock, ownsScene, saved = false, false, nil
local function row(monsterId, name, x, overrides)
    return { monsterId = monsterId, name = name, position = Vector3(x, 0, 0), overrides = overrides }
end
local function entityOf(name)
    local entity = _EntityService:GetEntityByPath("/maps/template/" .. name)
    assert(isvalid(entity), name .. " not spawned")
    return entity, entity:GetComponent("script.BattleUnit")
end
local function prepare(players, enemies, datasetName, key)
    assert(Environment:IsMakerPlay() and isvalid(session) and not session.RequireMatchedFormations, "fresh Play on template required")
    local profile = ""
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if isvalid(user) and user.CurrentMap == map then
            assert(profile == "", "use one local player in template")
            profile = user.PlayerComponent.ProfileCode
        end
    end
    assert(profile ~= "", "put the local player in template before running")
    assert(_DataService:GetTable(datasetName) ~= nil, "dataset " .. datasetName .. " is not loaded")
    saved = { dataset = session.Entity:GetComponent("script.PlayerSkillCaster").PlayerSkillDataSetName, key = session.MatchKey, home = session.HomeProfile, away = session.AwayProfile }
    assert(session:BeginManualSimulation(), "cannot acquire the clock for setup")
    ownsClock, ownsScene = true, true
    assert(session:PrepareBattleForTest(players, enemies), "cannot prepare the scene")
    session.RequireMatchedFormations = true
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    session.MatchKey, session.HomeProfile, session.AwayProfile = key, profile, key .. "-away"
    session.Entity:GetComponent("script.PlayerSkillCaster").PlayerSkillDataSetName = datasetName
    assert(session:LoadPlayerSkills()
        and session._T.skillCaster:BindSide("PLAYER", session.HomeProfile, nil)
        and session._T.skillCaster:BindSide("ENEMY", session.AwayProfile, nil) and session:TryStartBattle(), "cannot start the fixture battle")
    session:EndManualSimulation()
    ownsClock = false
    return profile
end
local function where(entity) local p = entity.TransformComponent.WorldPosition return string.format("x=%.3f y=%.3f", p.x, p.y) end

-- Samples of one entity's x on every frame, for distances over a time window.
local function track()
    local samples = {}
    local tracker = {}
    function tracker:add(time, x) table.insert(samples, { time = time, x = x }) end
    function tracker:xAt(time)
        for i = 2, #samples do
            local a, b = samples[i - 1], samples[i]
            if a.time <= time and b.time >= time and b.time > a.time then
                assert(b.time - a.time < 0.12, "stalled frames at a measurement boundary; retry")
                return a.x + (b.x - a.x) * ((time - a.time) / (b.time - a.time))
            end
        end
        error("no frame samples at " .. tostring(time))
    end
    function tracker:walked(from, to) return math.abs(self:xAt(to) - self:xAt(from)) end
    return tracker
end

-- A runner walking left along one straight lane, far from anybody, and the time of each skill hit on it (by its HP). Ends when done(hits, elapsed).
local function runLane(key, datasetName, slots, done)
    prepare({ row("monster_warrior", "StunAnchor", -7, { MoveSpeed = 0, AttackDamageMin = 0, AttackDamageMax = 0, MaxHp = 1000 }) },
        { row("monster_warrior", "StunRunner", 7, { MoveSpeed = 1, AttackDamageMin = 0, AttackDamageMax = 0, MaxHp = 200 }) }, datasetName, key)
    local runner, unit = entityOf("StunRunner")
    local started = _UtilLogic.ServerElapsedSeconds
    local tracker, hits, hp, ready = track(), {}, unit.Hp, false
    repeat
        assert(isvalid(runner) and session:IsBattleActive() and unit:IsAlive(), "the runner must stay alive in the battle")
        local elapsed = _UtilLogic.ServerElapsedSeconds - started
        local position = runner.TransformComponent.WorldPosition
        assert(math.abs(position.y) < 0.05, "the runner must keep to its straight lane")
        tracker:add(elapsed, position.x)
        if unit.Hp ~= hp then
            hp = unit.Hp
            table.insert(hits, elapsed)
            log(tag .. string.format("HIT %d t=%.3f hp=%d %s", #hits, elapsed, hp, where(runner)))
        end
        if elapsed >= 1.25 and not ready then
            ready = true
            log(tag .. "READY cast " .. slots .. " at StunRunner " .. where(runner))
        end
        if done(hits, elapsed) then break end
        assert(elapsed < 30, "timed out")
        wait(0.01)
    until false
    local baseline = tracker:walked(0.55, 1.05) / 0.5
    assert(baseline > 0.8, "the runner did not pursue normally before the casts: " .. tostring(baseline))
    return tracker, hits, baseline, unit
end
local function ratio(tracker, baseline, label, from, to, expected)
    local value = tracker:walked(from, to) / (to - from) / baseline
    log(tag .. string.format("%s t=%.3f..%.3f ratio=%.3f", label, from, to, value))
    assert(math.abs(value - expected) < 0.10, label .. " should walk at " .. tostring(expected) .. " of its pace")
end
local function spaced(hits)
    assert(hits[1] > 1.15 and hits[2] - hits[1] >= 1.10 and hits[2] - hits[1] <= 2.10, "retry: cast after READY and land the second hit 1.10–2.10 s after the first")
end

-- An attacker on a guard that never hurts back, with each wind-up announced. The scene ends when done(state) says so.
local function runDuel(key, attackerId, attackerX, overrides, guardX, done)
    prepare({ row("monster_warrior", "StunGuard", guardX, { MoveSpeed = 0, AttackDamageMin = 0, AttackDamageMax = 0, MaxHp = 1000 }) },
        { row(attackerId, "StunAttacker", attackerX, overrides) }, "PlayerSkillStunTestData", key)
    local attacker, unit = entityOf("StunAttacker")
    local guard, guardUnit = entityOf("StunGuard")
    local composition = attacker:GetComponent("script.BattleAttackComposition")
    local started = _UtilLogic.ServerElapsedSeconds
    local state = { windups = {}, guardHits = {}, launches = {}, stunAt = nil, ballsAtStun = 0, serialAtStun = 0 }
    local hp, guardHp, serial, balls = unit.Hp, guardUnit.Hp, unit.AttackSerial, 0
    repeat
        assert(isvalid(attacker) and session:IsBattleActive() and unit:IsAlive(), "the attacker must stay alive in the battle")
        local elapsed = _UtilLogic.ServerElapsedSeconds - started
        local count = composition:GetProjectileCount()
        if unit.AttackSerial ~= serial then
            serial = unit.AttackSerial
            table.insert(state.windups, elapsed)
            log(tag .. string.format("WINDUP %d t=%.3f StunAttacker %s", #state.windups, elapsed, where(attacker)))
        end
        if count > balls then
            table.insert(state.launches, elapsed)
            log(tag .. string.format("LAUNCH %d t=%.3f StunAttacker %s", #state.launches, elapsed, where(attacker)))
        end
        balls = count
        if unit.Hp ~= hp then
            assert(state.stunAt == nil and unit.Hp == hp - 12, "one stun of 12 on the attacker")
            hp = unit.Hp
            state.stunAt, state.ballsAtStun, state.serialAtStun = elapsed, count, serial
            state.xAtStun = attacker.TransformComponent.WorldPosition.x
            log(tag .. string.format("STUN t=%.3f hp=%d windups=%d balls=%d guardHits=%d", elapsed, hp, #state.windups, count, #state.guardHits))
        end
        if guardUnit.Hp ~= guardHp then
            guardHp = guardUnit.Hp
            table.insert(state.guardHits, elapsed)
            log(tag .. string.format("GUARD_HIT %d t=%.3f hp=%d", #state.guardHits, elapsed, guardHp))
        end
        if state.stunAt ~= nil and elapsed < state.stunAt + 2.95 then
            assert(serial == state.serialAtStun, "a stunned attacker starts no strike")
            assert(math.abs(attacker.TransformComponent.WorldPosition.x - state.xAtStun) < 0.02, "a stunned attacker does not step")
        end
        if done(state, elapsed) then break end
        assert(elapsed < 30, "timed out")
        wait(0.01)
    until false
    return state
end

local ok, detail = pcall(function()
    if STEP == "SERVER_AIM" then
        -- 2, then 4, then Esc, all without a click: nothing is spent and no wait starts.
        local profile = prepare({ row("monster_warrior", "StunAnchor", -7, { MoveSpeed = 0, AttackDamageMin = 0, AttackDamageMax = 0 }) },
            { row("monster_warrior", "StunIdle", 7, { MoveSpeed = 0, AttackDamageMin = 0, AttackDamageMax = 0 }) }, "PlayerSkillStunTestData", "stun-139-aim")
        log(tag .. "READY press 2, then 4, then Esc; do not click the field")
        wait(12)
        local _, idle = entityOf("StunIdle")
        assert(idle.Hp == idle.MaxHp, "nothing was cast")
        assert(session.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(session:SkillSideForProfile(profile)).state == "", "no accepted cast was published: " .. session.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(session:SkillSideForProfile(profile)).state)
        local caster = map:GetComponent("script.PlayerSkillCaster")
        for _, slot in ipairs({ 2, 4 }) do
            local status = caster:GetStatus(profile, slot)
            log(tag .. string.format("STATUS slot=%d uses=%d cooldown=%.3f shared=%.3f", slot, status.usesLeft, status.cooldownRemaining, status.sharedRemaining))
            assert(status.usesLeft == 2 and status.cooldownRemaining == 0 and status.sharedRemaining == 0, "slot " .. tostring(slot) .. " spent nothing")
        end
    elseif STEP == "SERVER_INTERRUPT" then
        -- A warrior with a long wind-up: the stun lands after the wind-up starts and before its blow.
        local windup = 1.6
        local state = runDuel("stun-139-interrupt", "monster_warrior", 3.6,
            { MoveSpeed = 0.3, ImpactDelaySeconds = windup, AttackIntervalSeconds = 4, AttackDamageMin = 7, AttackDamageMax = 7, MaxHp = 200 }, 3,
            function(s, elapsed) return s.stunAt ~= nil and #s.guardHits > 0 or (s.stunAt ~= nil and elapsed > s.stunAt + 9) end)
        assert(state.stunAt ~= nil and #state.windups >= 1, "the stun landed")
        assert(state.stunAt > state.windups[1] and state.stunAt < state.windups[1] + windup - 0.05 and state.serialAtStun == 1,
            "retry: land the stun during the first wind-up (the strike lands " .. tostring(windup) .. " s after WINDUP 1)")
        assert(#state.guardHits == 1 and state.guardHits[1] > state.stunAt + 2.95, "the interrupted blow never lands; the first blow comes after the stun")
        assert(#state.windups >= 2 and state.windups[2] > state.stunAt + 2.95, "the next wind-up starts only after the stun")
        log(tag .. string.format("INTERRUPTED windup=%.3f stun=%.3f nextWindup=%.3f firstBlow=%.3f", state.windups[1], state.stunAt, state.windups[2], state.guardHits[1]))
    elseif STEP == "SERVER_BALL" then
        -- A star pixie: the stun lands while its ball is in the air; the ball still strikes the guard, no new ball leaves until the stun ends.
        local state = runDuel("stun-139-ball", "monster_star_pixie", 6, { MoveSpeed = 0.3, AttackIntervalSeconds = 5, AttackDamageMin = 9, AttackDamageMax = 9, MaxHp = 200 }, 1.8,
            function(s, elapsed) return s.stunAt ~= nil and elapsed > s.stunAt + 3.4 end)
        assert(state.stunAt ~= nil and #state.launches >= 1, "the stun landed")
        assert(state.ballsAtStun == 1 and state.serialAtStun == 1 and state.stunAt > state.launches[1],
            "retry: land the stun after LAUNCH 1, while the ball is in the air")
        assert(#state.guardHits >= 1 and state.guardHits[1] > state.stunAt and state.guardHits[1] < state.stunAt + 2.95,
            "the ball launched before the stun strikes the guard while its shooter is stunned")
        assert(#state.launches == 1 or state.launches[2] > state.stunAt + 2.95, "no new ball leaves during the stun")
        log(tag .. string.format("BALL_KEPT launch=%.3f stun=%.3f arrival=%.3f", state.launches[1], state.stunAt, state.guardHits[1]))
    elseif STEP == "SERVER_REFRESH" then
        -- Two stuns on the pursuing runner, the second before the first ends: 3 s from the second hit, not from the first, not 6 s.
        local tracker, hits, baseline = runLane("stun-139-refresh", "PlayerSkillStunTestData", "2 twice, 1.5 s apart,", function(hits, elapsed)
            return #hits == 2 and elapsed >= hits[2] + 4.0 end)
        spaced(hits)
        local first, second = hits[1], hits[2]
        ratio(tracker, baseline, "STUNNED", first + 0.3, first + 0.9, 0)
        ratio(tracker, baseline, "PAST_FIRST_END", first + 3.05, first + 3.35, 0)
        ratio(tracker, baseline, "BEFORE_SECOND_END", second + 2.55, second + 2.9, 0)
        ratio(tracker, baseline, "PAST_SECOND_END", second + 3.15, second + 3.65, 1)
    elseif STEP == "SERVER_MIX" then
        -- A stun, then a slow 1.1–2.1 s later: no step while stunned, 70% between the stun's end and the slow's, then full pace.
        local tracker, hits, baseline = runLane("stun-139-mix", "PlayerSkillStunTestData", "2, then 4 about 1.5 s later,", function(hits, elapsed)
            return #hits == 2 and elapsed >= hits[2] + 4.0 end)
        spaced(hits)
        local stunned, slowed = hits[1], hits[2]
        ratio(tracker, baseline, "STUNNED", stunned + 0.3, stunned + 0.9, 0)
        ratio(tracker, baseline, "STUNNED_AND_SLOWED", slowed + 0.3, stunned + 2.9, 0)
        ratio(tracker, baseline, "SLOWED_AFTER_STUN", stunned + 3.15, stunned + 3.65, 0.7)
        ratio(tracker, baseline, "PAST_SLOW", slowed + 3.15, slowed + 3.65, 1)
    elseif STEP == "SERVER_FORMAL" then
        -- The shipped row: one 1 s stun of 12 on the runner.
        local tracker, hits, baseline = runLane("stun-139-formal", "PlayerSkillData", "2 once", function(hits, elapsed)
            return #hits == 1 and elapsed >= hits[1] + 2.0 end)
        assert(hits[1] > 1.15, "retry: cast after READY")
        ratio(tracker, baseline, "STUNNED", hits[1] + 0.25, hits[1] + 0.9, 0)
        ratio(tracker, baseline, "PAST_STUN", hits[1] + 1.25, hits[1] + 1.75, 1)
    else
        error("unknown probe step " .. STEP)
    end
end)

if ownsClock then session:EndManualSimulation() end
if ownsScene then
    session.Phase = "DEPLOYMENT" -- Leave BATTLE before removing both sides, so no draw can settle.
    session.RequireMatchedFormations = false
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    session.Entity:GetComponent("script.PlayerSkillCaster").PlayerSkillDataSetName = saved.dataset
    session.MatchKey, session.HomeProfile, session.AwayProfile = saved.key, saved.home, saved.away
    session:ResetRosterState()
end
if ok then log(tag .. STEP .. " PASS") else log_error(tag .. STEP .. " FAIL " .. tostring(detail)) end
