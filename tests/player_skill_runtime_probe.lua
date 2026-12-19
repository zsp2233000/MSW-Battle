-- #135 player skill 1: the matched server instance. Run once per match after player_skill_fixture_runtime_probe.lua logged INSTANCE_READY
-- (list_contexts shows server_instance_<key>; dispatch there). MODE = "BATTLE" holds the session clock and walks the acceptance with the existing manual
-- clock (BeginManualSimulation / AdvanceForTest), then gives the clock back and plays the match out to its result; MODE = "RETURN" moves both players to
-- the lobby and is only for after the result: a match left before its RESULT is rejoined by MatchFlow and the room is reclaimed, which ends Play.
--   BATTLE logs WAIT_KEY : the REAL player's first cast must come from the real 1 key (maker_keyboard_input ["1"] while the match is on the client);
--   BATTLE logs WAIT_BUTTON : its second cast must come from the bottom button (player_skill_client_runtime_probe.lua STEP = "BUTTON" in the client).
-- Everything else goes through the formal entry PlayerSkillCaster:TryCastSkillForUser, which the client request (RequestCastPlayerSkill) calls with the
-- sender: no HP, cooldown, use count, pending hit or result is written by this script, only read.
-- TIMING: AdvanceForTest moves the session clock, but the native physics of the monsters keeps running in real time, and every manual step costs about half
-- a second of real time in Maker (each unit logs), so the manual clock is used for the first cast only: its 0.25 s hit is checked step by step (the exact -20
-- needs the first ~15 s of the match, before the two tank lines 15 units apart touch). The rest runs live against the caster's own status (cooldowns that end,
-- uses that stay spent), and later hits are read from the pending queue and the [VRF][PlayerSkill] HIT lines (castAt, hitAt, clock, targets). Dispatch
-- BATTLE at INSTANCE_READY, the client BAR step as soon as the client is in the match, press 1 at BAR_PASS and send the client BUTTON step at WAIT_BUTTON.
-- Read from the console afterwards: for the second cast exactly one CAST, one REJECT ... reason=SHARED_COOLDOWN, one HIT line and one CAST_EFFECT line.
-- Expected: [VRF][PlayerSkillProbe] BATTLE_PASS ... (the last line, after END_PASS) and, after RETURN, [VRF][PlayerSkillProbe] RETURN_DISPATCHED.
local MODE = "BATTLE"
local VIRTUAL_PROFILE = "hf6935"
local LEVEL_KEY = "I135SkillLevels20261128"
local function await(predicate, tries)
    for _ = 1, tries or 400 do if predicate() then return true end wait(0.1) end
    return false
end
local function approx(value, expected) return math.abs(value - expected) < 0.001 end

local map = _EntityService:GetEntityByPath("/maps/matchprobe")
local battle = map:GetComponent("script.BattleSession")
local held = false
local ok, detail = pcall(function()
    if MODE == "RETURN" then
        assert(battle.Phase == "RESULT", "return only after the result")
        -- The official way back: MatchFlow waits for the settlement and places each player (a bare room move leaves the result screen up).
        for _, user in ipairs(_UserService.UserEntities.Values) do _MatchFlow:ReturnForUser(user.PlayerComponent.UserId) end
        log("[VRF][PlayerSkillProbe] RETURN_DISPATCHED")
        return
    end

    -- The result settles monster experience: keep it off the real keys.
    _MonsterLevelStorage.StorageKey = LEVEL_KEY
    assert(await(function() return battle.Phase == "BATTLE" end, 600), "the matched battle started")
    assert(battle:BeginManualSimulation(), "hold the session clock")
    held = true
    local startedAt = _UtilLogic.ElapsedSeconds
    local catalog = map:GetComponent("script.PlayerSkillCatalog")
    local caster = map:GetComponent("script.PlayerSkillCaster")
    assert(catalog ~= nil and caster ~= nil, "the match loaded its player skills")

    local ids = {}
    for _, user in ipairs(_UserService.UserEntities.Values) do ids[user.PlayerComponent.ProfileCode] = user.PlayerComponent.UserId end
    local home, away = battle.HomeProfile, battle.AwayProfile
    local peer = VIRTUAL_PROFILE
    local real = home == peer and away or home
    assert(ids[real] ~= nil and ids[peer] ~= nil and real ~= peer, "one real player and the virtual peer are both in the room")
    local ownFaction = real == home and "PLAYER" or "ENEMY"
    local peerFaction = ownFaction == "PLAYER" and "ENEMY" or "PLAYER"
    log("[VRF][PlayerSkillProbe] SIDES real=" .. real .. " faction=" .. ownFaction .. " peer=" .. peer .. " faction=" .. peerFaction)

    local function units(faction)
        local list = {}
        for _, unit in ipairs(map:GetChildComponentsByTypeName("script.BattleUnit", false)) do
            if unit.Faction == faction then table.insert(list, unit) end
        end
        return list
    end
    local function hps(faction)
        local result = {}
        for _, unit in ipairs(units(faction)) do result[unit.Entity.Name] = unit.Hp end
        return result
    end
    local function expectDelta(faction, before, delta, label)
        for _, unit in ipairs(units(faction)) do
            assert(unit.Hp == before[unit.Entity.Name] + delta, label .. " " .. unit.Entity.Name .. " hp " .. tostring(unit.Hp) .. " expected " .. tostring(before[unit.Entity.Name] + delta))
        end
    end
    local function expectAtMost(faction, before, delta, label)
        for _, unit in ipairs(units(faction)) do
            assert(unit.Hp <= before[unit.Entity.Name] + delta, label .. " " .. unit.Entity.Name .. " hp " .. tostring(unit.Hp) .. " expected at most " .. tostring(before[unit.Entity.Name] + delta))
        end
    end
    local function expectCast(userId, expectedReason, label)
        local result = battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(userId, 1, nil)
        assert(result.accepted == (expectedReason == ""), label .. " accepted=" .. tostring(result.accepted) .. " reason=" .. tostring(result.reason))
        assert(result.reason == expectedReason, label .. " reason=" .. tostring(result.reason) .. " expected " .. expectedReason)
        return result
    end

    -- DATA: the shipped row is what the match loaded, and both players start with the full uses and no cooldown.
    local skill = catalog:GetSkillBySlot(1)
    assert(skill ~= nil and skill.SkillId == "skill_field_damage" and skill.TargetType == "FIELD" and skill.Damage == 20
        and skill.HitDelayFrames == 15 and skill.CooldownSeconds == 14 and skill.UsesPerMatch == 2, "the PlayerSkillData row loaded with the #134 values")
    for _, profile in ipairs({ home, away }) do
        local status = caster:GetStatus(profile, 1)
        assert(status.usesLeft == 2 and status.cooldownRemaining == 0 and status.sharedRemaining == 0, "a fresh match gives the full uses: " .. profile)
    end
    assert(caster:GetPendingCount() == 0, "no skill is waiting at the start")
    local ownUnits, peerUnits = units(ownFaction), units(peerFaction)
    assert(#ownUnits == 2 and #peerUnits == 1, "two tanks for the real player, one for the opponent")
    assert(ownUnits[1].MaxHp ~= peerUnits[1].MaxHp, "the sides differ in monster level, so a fixed 20 is a real test")
    log("[VRF][PlayerSkillProbe] DATA_PASS slot1=" .. skill.SkillId .. " ownMaxHp=" .. tostring(ownUnits[1].MaxHp) .. " peerMaxHp=" .. tostring(peerUnits[1].MaxHp))

    -- GATES: a stranger and an empty slot cast nothing and cost nothing.
    expectCast("not-a-user-in-this-room", "NOT_PARTICIPANT", "stranger")
    local emptySlot = battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(ids[real], 2, nil)
    assert(emptySlot.accepted == false and emptySlot.reason == "NO_SKILL", "slot 2 holds no skill yet")
    local fresh = caster:GetStatus(real, 1)
    assert(fresh.usesLeft == 2 and fresh.cooldownRemaining == 0 and caster:GetPendingCount() == 0, "refused input spent nothing")

    -- CAST 1, by the real 1 key. The session clock stands still while the request travels, so the numbers below are exact.
    log("[VRF][PlayerSkillProbe] WAIT_KEY press 1 with the matched map on the client")
    assert(await(function() return caster:GetStatus(real, 1).usesLeft == 1 end, 3000), "the 1 key reached the server")
    local sent = caster:GetStatus(real, 1)
    assert(approx(sent.cooldownRemaining, 14) and approx(sent.sharedRemaining, 1), "both cooldowns start at the send")
    assert(caster:GetPendingCount() == 1, "the cast is waiting to hit")
    local afterSend = hps(peerFaction)
    local ownBefore = hps(ownFaction)
    expectCast(ids[real], "SHARED_COOLDOWN", "a second press at once")
    assert(caster:GetStatus(real, 1).usesLeft == 1, "the refused press kept the use")
    battle:AdvanceForTest(0.2)
    expectDelta(peerFaction, afterSend, 0, "before the 0.25 s delay")
    assert(caster:GetPendingCount() == 1, "still waiting at 0.2 s")
    battle:AdvanceForTest(0.1)
    expectDelta(peerFaction, afterSend, -20, "the hit at 0.25 s")
    expectDelta(ownFaction, ownBefore, 0, "the caster's own side")
    -- A skill hit staggers its target like a monster hit: a unit that is not mid-attack is in ON_HIT right after.
    for _, unit in ipairs(units(peerFaction)) do assert(unit.CombatState == "ON_HIT" or unit.AttackPoiseActive == true, "a skill hit staggers its target: " .. unit.Entity.Name .. " " .. unit.CombatState) end
    assert(caster:GetPendingCount() == 0, "the skill has hit and nothing waits")
    log("[VRF][PlayerSkillProbe] CAST1_PASS key; -20 on the enemy at 0.25 s; own side untouched; target staggered; after " .. string.format("%.1f", _UtilLogic.ElapsedSeconds - startedAt) .. " s")

    -- From here the match runs live: AdvanceForTest costs about half a second of real time per step in Maker (every unit logs), so the long waits use the
    -- caster's own clock, which the live session advances, and the checks below are made against its status, not against sleeps.
    battle:EndManualSimulation()
    held = false
    local function untilStatus(label, predicate, tries)
        assert(await(function() return predicate(caster:GetStatus(real, 1)) end, tries or 400), label)
    end

    -- The opponent's cooldowns are its own: it casts at once, and the real side's Lv30 tanks lose the same 20 as the Lv1 one did.
    local peerSide = hps(ownFaction)
    expectCast(ids[peer], "", "the opponent casts while the real player cools down")
    wait(0.1)
    expectDelta(ownFaction, peerSide, 0, "0.1 s after the opponent's cast")
    assert(await(function() return caster:GetPendingCount() == 0 end, 20), "the opponent's skill hit")
    expectDelta(ownFaction, peerSide, -20, "the opponent's hit on every unit, whatever the monster level")
    expectDelta(peerFaction, afterSend, -20, "the real player's earlier hit stands, no second damage")
    log("[VRF][PlayerSkillProbe] OPPONENT_PASS independent clocks; fixed 20 at both levels, on both units; after " .. string.format("%.1f", _UtilLogic.ElapsedSeconds - startedAt) .. " s")

    -- COOLDOWNS: the shared second is over before the skill's own 14 s; every refusal keeps the use.
    untilStatus("the shared second ends", function(status) return status.sharedRemaining == 0 end)
    expectCast(ids[real], "SKILL_COOLDOWN", "after the shared second")
    assert(caster:GetStatus(real, 1).usesLeft == 1, "a refused press kept the use")
    untilStatus("the own cooldown is nearly over", function(status) return status.cooldownRemaining < 0.3 end, 200)
    expectCast(ids[real], "SKILL_COOLDOWN", "just before the cooldown ends")
    untilStatus("the own cooldown ends", function(status) return status.cooldownRemaining == 0 end)
    log("[VRF][PlayerSkillProbe] COOLDOWN_PASS shared 1 s, own 14 s; after " .. string.format("%.1f", _UtilLogic.ElapsedSeconds - startedAt) .. " s")

    -- CAST 2, by the bottom button (the client probe's STEP BUTTON). The monsters have met by now, so a hit takes at least the skill's 20.
    local beforeSecond = hps(peerFaction)
    log("[VRF][PlayerSkillProbe] WAIT_BUTTON click the bottom skill button with player_skill_client_runtime_probe.lua STEP BUTTON")
    assert(await(function() return caster:GetStatus(real, 1).usesLeft == 0 end, 3000), "the button reached the server")
    local second = caster:GetStatus(real, 1)
    assert(second.cooldownRemaining > 13.5 and second.sharedRemaining > 0.5, "cooldowns restart at the second send")
    -- The button and the 1 key came in the same frame: one cast is accepted (one use, one waiting hit), the other is refused as SHARED_COOLDOWN.
    assert(caster:GetPendingCount() == 1, "only one hit is waiting for the two inputs")
    assert(await(function() return caster:GetPendingCount() == 0 end, 20), "the second hit came")
    expectAtMost(peerFaction, beforeSecond, -20, "the second hit")
    log("[VRF][PlayerSkillProbe] CAST2_PASS button; second use spent; cooldowns restarted at the send; hit landed")

    -- USES: the cooldown runs out and the use does not return.
    assert(battle.Phase == "BATTLE", "the match goes on")
    untilStatus("the second cooldown ends", function(status) return status.cooldownRemaining == 0 end, 300)
    assert(battle.Phase == "BATTLE", "the match is still on after the cooldown")
    local spent = expectCast(ids[real], "NO_USES", "after the cooldown, with no use left")
    assert(spent.skillId == "" and caster:GetStatus(real, 1).usesLeft == 0 and caster:GetStatus(real, 1).cooldownRemaining == 0, "ready by the clock, empty by the count")
    assert(caster:GetStatus(peer, 1).usesLeft == 1, "the opponent used one of its two and keeps the other")
    log("[VRF][PlayerSkillProbe] USES_PASS a finished cooldown gives no use back")

    -- END, live: the opponent's last tank is about to fall; it casts so that the hit would land just after the fall. A skill still waiting when the
    -- match ends never hits, and nothing casts afterwards. The kill is read from the winners' attack: a tank's blow lands ImpactDelay after it starts.
    local dying = peerUnits[1]
    local serials = {}
    for _, unit in ipairs(ownUnits) do serials[unit.Entity.Name] = unit.AttackSerial end
    local casterTime = nil
    local ended = await(function()
        if battle.Phase ~= "BATTLE" then return true end
        for _, unit in ipairs(ownUnits) do
            local started = unit.AttackSerial ~= serials[unit.Entity.Name]
            serials[unit.Entity.Name] = unit.AttackSerial
            if started and dying.Hp <= 60 then log("[VRF][PlayerSkillProbe] END_BLOW dyingHp=" .. tostring(dying.Hp) .. " attacker=" .. unit.Entity.Name .. " damage=" .. tostring(unit.AttackDamageMin) .. "~" .. tostring(unit.AttackDamageMax)) end
            if casterTime == nil and started and dying.Hp > 0 and dying.Hp <= unit.AttackDamageMin then
                -- A blow just began: it lands in ImpactDelay seconds and the opponent's cast (0.25 s) is sent so that it would land after that.
                wait(math.max(0, unit.ImpactDelay - 0.15))
                local cast = battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(ids[peer], 1, nil)
                casterTime = _UtilLogic.ElapsedSeconds
                log("[VRF][PlayerSkillProbe] END_CAST accepted=" .. tostring(cast.accepted) .. " reason=" .. tostring(cast.reason) .. " dyingHp=" .. tostring(dying.Hp)
                    .. " pending=" .. tostring(caster:GetPendingCount()) .. " impactDelay=" .. tostring(unit.ImpactDelay))
                break
            end
        end
        return false
    end, 6000)
    assert(ended and battle.Phase == "RESULT", "the match reached its result")
    local pendingAtResult = caster:GetPendingCount()
    local frozen = {}
    for _, faction in ipairs({ "PLAYER", "ENEMY" }) do for name, hp in pairs(hps(faction)) do frozen[name] = hp end end
    wait(2)
    for _, faction in ipairs({ "PLAYER", "ENEMY" }) do
        for name, hp in pairs(hps(faction)) do assert(hp == frozen[name], "the result is final, no late damage: " .. name) end
    end
    assert(caster:GetPendingCount() == 0 and pendingAtResult == 0, "no skill is left waiting after the result")
    expectCast(ids[real], "NOT_BATTLE", "the real player after the result")
    expectCast(ids[peer], "NOT_BATTLE", "the opponent after the result")
    log("[VRF][PlayerSkillProbe] END_PASS result=" .. battle.Result .. " castNearTheEnd=" .. tostring(casterTime ~= nil) .. " (a HIT line after the last blow means the cast landed first)")
    log("[VRF][PlayerSkillProbe] BATTLE_PASS real=" .. real .. " faction=" .. ownFaction .. " (dispatch MODE RETURN)")
end)
if not ok then
    log_error("[VRF][PlayerSkillProbe] " .. MODE .. "_FAIL " .. tostring(detail))
    if held then battle:EndManualSimulation() end
end
