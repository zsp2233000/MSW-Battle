-- #141. Run in server_instance_<matchKey> as soon as the room exists. The fixture owns the ticket and roster;
-- this probe observes the public battle and drives only normal cast, disconnect and return entry points.
local MODE = "LOBBY" -- LOBBY, WAR_LATE, GUARD, ABORT, or FINISH
local PROFILE_A, PROFILE_B = "wp2641", "wp2642"
local KEY = "I141Lifecycle"
local CASTER = "wp2641"
local DRIVER = "KEY" -- KEY (use the local Maker client), KICK (cast as a disposable virtual player, kick, add it again)
local DELAYED = false -- requires a separate test dataset (see tests/README.md)
local HIT_DELAY_SECONDS = 12 -- must match the installed fixture; ABORT can use a longer delay for a follow-up match
local PREVIOUS_MATCH = "" -- set both values for the next lobby match after ABORT; do not cast while observing
local PREVIOUS_DEADLINE_MS = 0
local TAG = "[VRF][Skill141Room] "

local function await(predicate, seconds)
    for _ = 1, 20 * seconds do
        local value = predicate()
        if value then return value end
        wait(0.05)
    end
end

local function find(profile)
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if isvalid(user) and user.PlayerComponent.ProfileCode == profile then return user end
    end
end

local function id(user) return user.PlayerComponent.UserId end

local function hp(battle, side)
    local total = 0
    for _, unit in ipairs(battle:GetLivingUnits(side)) do total = total + unit:GetComponent("script.BattleUnit").Hp end
    return total
end

local function slot(battle, profile)
    local uses, readyAt = battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(profile)).state:match("^1\t(%d+)\t([^\n]+)")
    return tonumber(uses), tonumber(readyAt)
end

local function run()
    assert(Environment:IsMakerPlay() and _RoomService:IsInstanceRoom(), "run in the matched Maker room")
    local map = _EntityService:GetEntityByPath("/maps/matchprobe")
    local battle = map:GetComponent("script.BattleSession")
    _FormationService.StorageKey, _MonsterLevelStorage.StorageKey = KEY .. "Forms", KEY .. "Levels"
    _FactionWar.FactionKey, _FactionWar.TownKey = KEY .. "Faction", KEY .. "Town"
    _FactionWarTownDocument.TownStorageName, _AbsentResult.StorageKey = KEY .. "Board", KEY .. "Absent"
    local key = _RoomService.RoomKey
    assert(await(function() return battle.Phase == "WAITING" or battle:IsBattleActive() end, 10), "match initialized before the first input")
    if DELAYED then
        -- Select the test catalog before the first cast, never replace the formal row or write pending hits.
        assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot("PLAYER").state == "" and battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot("ENEMY").state == "", "do not reload after a cast")
        battle.Entity:GetComponent("script.PlayerSkillCaster").PlayerSkillDataSetName = "PlayerSkillLifecycleTestData"
        assert(battle.Phase == "WAITING", "choose delayed dataset before battle")
        local caster = map:GetComponent("script.PlayerSkillCaster")
        local home, away = {}, {}
        for slot = 1, 4 do
            local a, b = caster:ResolveSkill(battle.HomeProfile, slot), caster:ResolveSkill(battle.AwayProfile, slot)
            home[slot], away[slot] = a and a.SkillId or "", b and b.SkillId or ""
        end
        assert(battle:LoadPlayerSkills(), "load the delayed skill dataset")
        assert(caster:BindSide("PLAYER", battle.HomeProfile, home))
        assert(caster:BindSide("ENEMY", battle.AwayProfile, away))
    end
    if MODE == "WAR_LATE" then
        local first = assert(await(function() return find(PROFILE_A) end, 8), "on-time side is here")
        assert(battle.Phase == "WAITING", "observe the actual admission wait")
        assert(not battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(id(first), 1, nil).accepted, "cannot cast during admission wait")
        assert(not isvalid(find(PROFILE_B)), "late player has not arrived")
        log(TAG .. "WAITING_REJECT match=" .. key)
        assert(await(function() return battle:IsBattleActive() end, 38), "sealed absentees fielded")
        assert(not isvalid(find(PROFILE_B)) and battle:ParticipantSide(PROFILE_B) ~= "", "late player's roster fights before they arrive")
        assert(not battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser("", 1, nil).accepted and battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(PROFILE_B)).state == "", "no cast for an absent player")
        log(TAG .. "STARTED_ABSENT match=" .. key)
    end
    assert(await(function() return battle:IsBattleActive() and isvalid(find(CASTER)) end, 50), "caster admitted to a running battle")
    local caster = find(CASTER)
    local casterId = id(caster)
    local own = battle:ParticipantSide(CASTER)
    assert(own ~= "", "caster is a sealed participant")
    local opposing = own == "PLAYER" and "ENEMY" or "PLAYER"
    local peer = own == "PLAYER" and battle.AwayProfile or battle.HomeProfile
    if MODE == "GUARD" or MODE == "ABORT" or MODE == "FINISH" then
        assert(own == "PLAYER" and peer == "guard:gushan", "the official guard claim made this match")
        assert(not battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(peer, 1, nil).accepted, "the guard is not a connected shooter")
    end
    if MODE == "FINISH" then
        -- Let native guard attacks put the one-tank lineup close to defeat before sending the 12 s cast.
        assert(DELAYED and DRIVER == "KEY", "FINISH needs a delayed cast by the local player")
        assert(await(function() local left = hp(battle, own); return left > 0 and left <= 180 end, 70), "tank close to defeat")
    end
    local targetCount = #battle:GetLivingUnits(opposing)
    local ownHp, enemyHp = hp(battle, own), hp(battle, opposing)
    assert(targetCount > 0 and ownHp > 0 and enemyHp > 0, "both formations are alive")
    assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(CASTER)).state == "" and battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(peer)).state == "", "both sides start fresh")
    if PREVIOUS_MATCH ~= "" then
        assert(MODE == "LOBBY" and not DELAYED and PREVIOUS_MATCH ~= key, "observe a different room with the shipped catalog")
        assert(PREVIOUS_DEADLINE_MS > DateTime.UtcNow.Elapsed, "start observing before the old hit would be due")
        log(TAG .. "FRESH_MATCH match=" .. key .. " previous=" .. PREVIOUS_MATCH .. " side=" .. own)
        repeat
            -- Normal attacks can change HP. Player-skill damage is the DAMAGE event with no monster source.
            assert(not battle:GetEventHistory():find("DAMAGE::", 1, true), "no damage from a player's skill in the new room")
            assert(battle:IsBattleActive(), "the new room survived across the old deadline")
            wait(0.05)
        until DateTime.UtcNow.Elapsed >= PREVIOUS_DEADLINE_MS + 1000
        assert(not battle:GetEventHistory():find("DAMAGE::", 1, true), "still no skill damage after the old deadline")
        assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(CASTER)).state == "" and battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(peer)).state == "", "no old state appeared in the new room")
        assert(await(function() return battle.Phase == "RESULT" end, 140), "normal result in the fresh match")
        for _, user in ipairs(_UserService.UserEntities.Values) do _MatchFlow:ReturnForUser(id(user)) end
        log(TAG .. "PASS FRESH match=" .. key)
        return
    end
    assert(not battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser("missing-141", 1, nil).accepted, "unadmitted caller is not a participant")
    log(TAG .. "READY " .. MODE .. " match=" .. key .. " side=" .. own .. " hp=" .. ownHp .. "/" .. enemyHp)
    assert(DRIVER == "KEY" or DRIVER == "KICK", "unknown cast driver")
    if DRIVER == "KICK" then
        assert(DELAYED and CASTER == "wp2641", "only kick the disposable wp2641 test profile")
        assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(casterId, 1, nil).accepted, "virtual player's formal cast")
    end
    assert(await(function() return slot(battle, CASTER) == 1 end, 10), "slot 1 accepted once through the cast entry")
    local _, readyAt = slot(battle, CASTER)
    log(TAG .. "ACCEPTED remaining=" .. tostring(readyAt - _UtilLogic.ServerElapsedSeconds) .. " match=" .. key)
    if MODE == "FINISH" then
        local deadline = readyAt - 60 + HIT_DELAY_SECONDS
        assert(await(function() return battle.Phase == "RESULT" end, HIT_DELAY_SECONDS), "natural result")
        assert(battle:ResultForProfile(CASTER) == "LOSE" and _UtilLogic.ServerElapsedSeconds < deadline, "the result came before the scheduled hit")
        local terminal = hp(battle, opposing)
        assert(terminal > enemyHp - 20 * targetCount, "the delayed skill had not hit at result")
        log(TAG .. string.format("FINISHED_BEFORE_HIT now=%.3f deadline=%.3f hp=%d", _UtilLogic.ServerElapsedSeconds, deadline, terminal))
        assert(not battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(casterId, 1, nil).accepted, "no cast after result")
        wait(deadline - _UtilLogic.ServerElapsedSeconds + 1)
        assert(battle:ResultForProfile(CASTER) == "LOSE" and hp(battle, opposing) == terminal, "the expired cast cannot change the result or survivor HP")
        _MatchFlow:ReturnForUser(casterId)
        log(TAG .. "PASS FINISH match=" .. key)
        return
    end
    if DELAYED then
        assert(hp(battle, own) == ownHp and hp(battle, opposing) == enemyHp, "still before the hit")
        local expectedAt = readyAt - 60 + HIT_DELAY_SECONDS
        if DRIVER == "KICK" then
            if MODE == "ABORT" then
                local deadlineMs = math.floor(DateTime.UtcNow.Elapsed + (expectedAt - _UtilLogic.ServerElapsedSeconds) * 1000)
                log(TAG .. string.format("ABORT_CAST match=%s deadlineUtcMs=%.0f", key, deadlineMs))
            end
            _UserService:KickUser(casterId, KickReason.ETC)
            if MODE == "ABORT" then return end -- the room will be reclaimed; server_main observes no settlement and stale-ticket recovery
            assert(await(function() return not isvalid(find(CASTER)) end, 5), "caster actually left the room")
            assert(isvalid(find(peer)) and battle:IsBattleActive(), "opponent keeps the original battle alive")
            log(TAG .. "LEFT match=" .. key)
        else
            -- Maker try_reconnect disconnects the local client, leaving the peer and the simulation alive.
            assert(await(function() return _MatchFlow:IsOffline(casterId) end, 8), "caster disconnected before the hit")
            local reject = battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(casterId, 1, nil)
            assert(not reject.accepted and reject.reason == "NOT_PARTICIPANT", "retained offline entity cannot send a new cast")
            log(TAG .. "OFFLINE_REJECT match=" .. key)
        end
        -- The battle clock is authoritative; the server's published cooldown uses the same clock projected onto real elapsed time.
        assert(_UtilLogic.ServerElapsedSeconds < expectedAt and hp(battle, opposing) == enemyHp, "no early hit while the caster is away")
        assert(await(function() return hp(battle, opposing) ~= enemyHp end, 16), "accepted skill hit after the caster left")
        local observedAt = _UtilLogic.ServerElapsedSeconds
        assert(math.abs(observedAt - expectedAt) < 1.0, "delayed hit near its original deadline")
        log(TAG .. string.format("ON_TIME observed=%0.3f expected=%0.3f", observedAt, expectedAt))
    else
        assert(await(function() return hp(battle, opposing) ~= enemyHp end, 4), "accepted field skill hit")
    end
    assert(hp(battle, opposing) == enemyHp - targetCount * 20 and hp(battle, own) == ownHp, "every opposing unit lost exactly 20, none of caster's own")
    wait(0.35)
    assert(hp(battle, opposing) == enemyHp - targetCount * 20, "no duplicate hit")
    assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(peer)).state == "", "guard or other side did not auto-cast")
    log(TAG .. "HIT_ONCE hp=" .. ownHp .. "/" .. enemyHp .. " -> " .. hp(battle, own) .. "/" .. hp(battle, opposing))
    if DELAYED then
        local rejoined = assert(await(function()
            local user = find(CASTER)
            return isvalid(user) and not _MatchFlow:IsOffline(id(user)) and _MatchFlow:StateForUser(id(user)) == "IN_ROOM" and user
        end, 40), "same-match reconnect")
        assert(DRIVER ~= "KICK" or id(rejoined) ~= casterId, "relogin made a new entity")
        local uses, after = slot(battle, CASTER)
        local now = _UtilLogic.ServerElapsedSeconds
        assert(battle.MatchKey == key and uses == 1 and after > now and math.abs(after - readyAt) < 1.0,
            "original match, one spent use and original cooldown deadline")
        assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(id(rejoined), 1, nil).reason == "SKILL_COOLDOWN", "cannot recast while cooldown runs")
        log(TAG .. "REJOIN remaining=" .. tostring(after - now) .. " uses=" .. uses .. " match=" .. key)
    end
    assert(await(function() return battle.Phase == "RESULT" end, 140), "normal result")
    local result, terminalOwn, terminalOther = battle.Result, hp(battle, own), hp(battle, opposing)
    log(TAG .. "RESULT " .. result .. " match=" .. key)
    local again = assert(find(CASTER), "caster present at result")
    assert(not battle.Entity:GetComponent("script.PlayerSkillCaster"):TryCastSkillForUser(id(again), 1, nil).accepted, "no cast at result")
    wait(2)
    assert(battle.Result == result and hp(battle, own) == terminalOwn and hp(battle, opposing) == terminalOther, "fixed result and HP")
    for _, user in ipairs(_UserService.UserEntities.Values) do _MatchFlow:ReturnForUser(id(user)) end
    log(TAG .. "PASS " .. MODE .. " result=" .. result .. " match=" .. key)
end

local ok, reason = pcall(run)
if not ok then log_error(TAG .. "FAIL " .. tostring(reason)) end
