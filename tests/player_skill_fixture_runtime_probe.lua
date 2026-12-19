-- #135 player skill 1. SETUP in server_main of a fresh lobby Play with one real player and a virtual hf6935:
--   add_virtual_player -profile_code hf6935 -nickname SkillPeer   (wait 14 s for its entity), then dispatch this script and leave it running.
-- The real player must stand in formationlobby. A player whose last town is stored is placed in that town at login; move such a player first with
--   _TeleportService:TeleportToMapPosition(user, Vector3(0, 0, 0), "formationlobby")   (server_main; it leaves the stored last town alone).
-- It owns disposable formation and level keys and backs up the handoff bytes (BACKUP), then queues one natural match per entry of ROUNDS:
--   round 1  the real player queues first (the real client is the home side); the real player fields two Lv30 tanks, the virtual player one Lv1 tank:
--            a skill's damage must not care about monster level. They stand in a staggered pair at x = -7 and x = -6 (home) against x = 8 (away), the farthest the deployment
--            zone allows, 15 units apart; the tanks meet after roughly 18 s and the Lv30 pair then wins in about a minute. The stagger makes the two
--            tanks blow one after the other, so the opponent's last tank can be read as about to fall before the blow that kills it.
--   round 2  the virtual player queues first (the real client is the away side and sees the field mirrored); the same tanks.
-- A match that is left before its result is rejoined by MatchFlow and the room is reclaimed, which ends Play: always let each match reach its RESULT
-- (the BATTLE probe plays it out), then dispatch RETURN.
-- Per round, in the new matched server (list_contexts shows server_instance_<key>) and the client of the real player:
--   player_skill_runtime_probe.lua   MODE = "BATTLE" (it plays the match out to its result), then MODE = "RETURN"
--   player_skill_client_runtime_probe.lua  STEP = "BAR", then the real 1 key, then STEP = "BUTTON" when the server logs WAIT_BUTTON
-- Keep this script running until CLEANUP_PASS before stopping Play: it restores the original keys and handoff bytes after the last return.
local ROUNDS = { 1, 2 }
local VIRTUAL_PROFILE = "hf6935"
local FORMATION_KEY, LEVEL_KEY = "I135SkillForms20261128", "I135SkillLevels20261128"
local function await(predicate, tries)
    for _ = 1, tries or 400 do if predicate() then return true end wait(0.1) end
    return false
end
local function tanks(count)
    local units = {}
    for i = 1, count do units[i] = { monsterId = "monster_tank", x = -8 + i, y = i - 1 } end
    return units
end
local function rosterFor(round, p)
    return tanks(p.virtual and 1 or 2)
end
local function levelsFor(round, p)
    return { monster_tank = { level = p.virtual and 1 or 30, experience = 0 } }
end
local ok, detail = pcall(function()
    local users = _UserService.UserEntities.Values
    assert(#users == 2, "one real player and virtual " .. VIRTUAL_PROFILE .. " required")
    local formationKey, levelKey = _FormationService.StorageKey, _MonsterLevelStorage.StorageKey
    local participants = {}
    for _, user in ipairs(users) do
        local id, profile = user.PlayerComponent.UserId, user.PlayerComponent.ProfileCode
        assert(user.CurrentMapName == "formationlobby" and not _FormationHandoff:IsLockedForUser(id), "idle lobby required")
        local storage = _DataStorageService:GetUserDataStorage(profile)
        for _, key in ipairs({ FORMATION_KEY, LEVEL_KEY }) do
            local code, raw = storage:GetAndWait(key)
            assert(code == 1000002 or (code == 0 and raw == nil), "unused isolated keys required")
        end
        local code, transfer = storage:GetAndWait(_FormationHandoff.StorageKey)
        assert(code == 0 or code == 1000002, "backup transfer")
        log("[VRF][PlayerSkillFixture] BACKUP " .. _HttpService:JSONEncode({ profile = profile, transfer = transfer or false }))
        table.insert(participants, { id = id, profile = profile, storage = storage, transfer = transfer, virtual = profile == VIRTUAL_PROFILE })
    end
    local ran, failure = pcall(function()
        _FormationService.StorageKey = FORMATION_KEY
        for _, p in ipairs(participants) do
            local session = _FormationService:GetSession(p.id)
            _FormationService:Load(session)
            assert(await(function() return session.initialized and not session.pending and session.loadState == "NEW" end), "isolated formation loaded")
        end
        for _, round in ipairs(ROUNDS) do
            for _, p in ipairs(participants) do
                local session = _FormationService:GetSession(p.id)
                local units = rosterFor(round, p)
                _FormationService:SaveForUser(p.id, units, 1, session.saved.slots["1"].revision, _UtilLogic:NewGuid())
                assert(await(function() return not session.pending end) and #session.saved.slots["1"].units == #units, "fixture saved for round " .. tostring(round))
                _FormationService:ActivateForUser(p.id, 1, session.saved.slots["1"].revision)
                assert(await(function() return not session.pending end), "fixture active")
                assert(p.storage:SetAndWait(LEVEL_KEY, _MonsterLevelStorage:Encode({ schema = 1, monsters = levelsFor(round, p), settled = {} })) == 0, "seed isolated levels")
            end
            _MonsterLevelStorage.StorageKey = LEVEL_KEY
            -- Round 2: the virtual player queues first; every other round the real player does.
            local order = {}
            for _, p in ipairs(participants) do
                if (round == 2) == p.virtual then table.insert(order, 1, p) else table.insert(order, p) end
            end
            for _, p in ipairs(order) do _MatchFlow:QueueForUser(p.id) end
            assert(await(function() return #_UserService.UserEntities.Values == 0 end), "native match admission")
            log("[VRF][PlayerSkillFixture] INSTANCE_READY round=" .. tostring(round) .. " queued first=" .. order[1].profile)
            -- After the result the probe dispatches RETURN; the lobby then needs the return released (the virtual player) and the real player, who is placed in
            -- its stored last town on arrival, moved back to formationlobby.
            local ticks = 0
            assert(await(function()
                ticks = ticks + 1
                for _, p in ipairs(participants) do
                    local user = _UserService:GetUserEntityByUserId(p.id)
                    if not isvalid(user) then return false end
                    if _FormationHandoff:IsLockedForUser(p.id) then
                        if user.CurrentMapName == "formationlobby" and ticks % 10 == 0 then _MatchFlow:ReturnForUser(p.id) end
                        return false
                    end
                    if user.CurrentMapName ~= "formationlobby" then
                        if ticks % 30 == 0 then _TeleportService:TeleportToMapPosition(user, Vector3(0, 0, 0), "formationlobby") end
                        return false
                    end
                end
                return true
            end, 9000), "participants returned unlocked")
        end
    end)
    _FormationService.StorageKey = formationKey
    _MonsterLevelStorage.StorageKey = levelKey
    for _, p in ipairs(participants) do
        assert(p.storage:DeleteAndWait(FORMATION_KEY) == 0 and p.storage:DeleteAndWait(LEVEL_KEY) == 0, "remove isolated keys")
        if p.transfer == nil then assert(p.storage:DeleteAndWait(_FormationHandoff.StorageKey) == 0, "remove fixture transfer")
        else assert(p.storage:SetAndWait(_FormationHandoff.StorageKey, p.transfer) == 0, "restore original transfer") end
        local session = _FormationService:GetSession(p.id)
        _FormationService:Load(session)
        _FormationService:LoadLevels(session)
    end
    assert(ran, failure)
    log("[VRF][PlayerSkillFixture] PASS rounds=" .. table.concat(ROUNDS, ",") .. "; CLEANUP_PASS")
end)
if not ok then log_error("[VRF][PlayerSkillFixture] FAIL " .. tostring(detail)) end
