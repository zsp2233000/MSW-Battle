-- #141. server_main, Maker only. One test round using the normal queue, transfer, late-entry recovery and return.
-- Set MODE, PROFILE_A/B and a fresh KEY. Run the room and client probes while this script waits for the participants to return.
-- No map, participant, combat-state or skill-state injection. Run only in a local Play with disposable virtual profiles and an idle local player.
local MODE = "LOBBY" -- LOBBY, WAR_LATE, GUARD, ABORT, or FINISH
local PROFILE_A, PROFILE_B = "wp2641", "wp2642"
local KEY = "I141Lifecycle"
local TAG = "[VRF][Skill141Fixture] "

local function await(predicate, seconds)
    for _ = 1, 10 * seconds do
        local value = predicate()
        if value then return value end
        wait(0.1)
    end
end

local function find(profile)
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if isvalid(user) and user.PlayerComponent.ProfileCode == profile then return user end
    end
end

local function id(user) return user.PlayerComponent.UserId end

local function unlocked(user)
    return not _MatchFlow:IsFormationLocked(id(user)) and not _FormationHandoff:IsLockedForUser(id(user))
end

local function run()
    assert(Environment:IsMakerPlay() and not _RoomService:IsInstanceRoom(), "run in Maker server_main")
    assert(MODE == "LOBBY" or MODE == "WAR_LATE" or MODE == "GUARD" or MODE == "ABORT" or MODE == "FINISH", "invalid mode")
    local war = MODE ~= "LOBBY"
    local paired = MODE == "LOBBY" or MODE == "WAR_LATE"
    local profiles = paired and { PROFILE_A, PROFILE_B } or { PROFILE_A }
    assert(KEY:match("^I141[%w_]+$"), "use a new I141-prefixed fixture namespace")
    if MODE == "ABORT" then assert(PROFILE_A == "wp2641", "only the disposable user can run ABORT") end
    local oldForms, oldLevels = _FormationService.StorageKey, _MonsterLevelStorage.StorageKey
    local oldFaction, oldTown = _FactionWar.FactionKey, _FactionWar.TownKey
    local oldBoard, oldAbsent = _FactionWarTownDocument.TownStorageName, _AbsentResult.StorageKey
    local original = {}
    for _, profile in ipairs(profiles) do
        local player = assert(await(function() return find(profile) end, 35), "missing " .. profile)
        assert(await(function() return unlocked(player) end, 15), "must start unlocked: " .. profile)
        local storage = _DataStorageService:GetUserDataStorage(profile)
        local code, raw = storage:GetAndWait(_FormationHandoff.StorageKey)
        assert(code == 0 or code == 1000002, "backup the handoff")
        original[profile] = { storage = storage, handoff = raw }
        log(TAG .. "BACKUP " .. _HttpService:JSONEncode({ profile = profile, handoff = raw or false }))
    end

    local lateId = nil
    local ok, reason = pcall(function()
        _FormationService.StorageKey, _MonsterLevelStorage.StorageKey = KEY .. "Forms", KEY .. "Levels"
        _FactionWar.FactionKey, _FactionWar.TownKey = KEY .. "Faction", KEY .. "Town"
        _FactionWarTownDocument.TownStorageName, _AbsentResult.StorageKey = KEY .. "Board", KEY .. "Absent"
        for side, profile in ipairs(profiles) do
            local player = find(profile)
            local record = _FormationService:GetSession(id(player))
            _FormationService:Load(record)
            assert(await(function() return record.initialized and not record.pending and record.loadState == "NEW" end, 30), "fresh formation key")
            -- The two formations are far apart so HP can isolate a delayed skill before natural melee. The stronger side wins naturally afterwards.
            local roster = { { monsterId = "monster_tank", x = -7, y = 0 } }
            if side == 1 and MODE ~= "FINISH" then roster[2] = { monsterId = "monster_tank", x = -6, y = 1 } end
            assert(await(function() return unlocked(player) end, 15), "login recovery completed")
            _FormationService:SaveForUser(id(player), roster, 1, record.saved.slots["1"].revision, _UtilLogic:NewGuid())
            assert(await(function() return not record.pending and #record.saved.slots["1"].units == #roster end, 20), "formation save failed: " .. tostring(record.message))
            _FormationService:ActivateForUser(id(player), 1, record.saved.slots["1"].revision)
            assert(await(function() return not record.pending and record.saved.activeSlot == 1 end, 30), "formation activated")
            if side == 1 and MODE ~= "FINISH" then
                local levels = _MonsterLevelStorage:Encode({ schema = 1, monsters = { monster_tank = { level = 30, experience = 0 } }, settled = {} })
                assert(original[profile].storage:SetAndWait(KEY .. "Levels", levels) == 0, "seed isolated levels")
            end
            if war then
                local origin = side == 1 and "zuoying" or "gushan"
                assert(original[profile].storage:SetAndWait(KEY .. "Faction", side == 1 and "A" or "B") == 0, "seed isolated faction")
                assert(_FactionWar:Move(player, origin) and await(function() return player.CurrentMapName == origin end, 15), "move to origin")
            else
                _TeleportService:TeleportToMapPosition(player, Vector3(0, 0, 0), "formationlobby")
                assert(await(function() return player.CurrentMapName == "formationlobby" end, 15), "move to formation lobby")
            end
        end
        log(TAG .. "SETUP " .. MODE)
        local a, b = find(PROFILE_A), paired and find(PROFILE_B) or nil
        if MODE == "WAR_LATE" then
            lateId = id(b)
            _MatchFaults:ConfigureAbsent(lateId, true)
        end
        if war then
            _FactionWarAttack:AttackFor(id(a), "gushan")
            if paired then _FactionWarAttack:AttackFor(id(b), "zuoying") end
        else
            _MatchFlow:QueueForUser(id(a))
            _MatchFlow:QueueForUser(id(b))
        end
        assert(await(function() return not isvalid(find(PROFILE_A)) end, 45), "home moved to match room")
        log(TAG .. "ENTERED " .. MODE)
        if lateId ~= nil then
            wait(34) -- starts from the home move; ADR 0017 admits the absent formation after 30 seconds
            _MatchFaults:ConfigureAbsent(lateId, false)
            _MatchFlow:Recover(lateId)
            assert(await(function() return not isvalid(find(PROFILE_B)) end, 20), "late participant admitted")
            log(TAG .. "LATE_ADMITTED")
        end
        assert(await(function()
            for side, profile in ipairs(profiles) do
                local user = find(profile)
                local destination = not war and "formationlobby" or (side == 1 and "zuoying" or "gushan")
                if not isvalid(user) or user.CurrentMapName ~= destination or not unlocked(user) then return false end
                -- No state is changed here: finish the native login/return callbacks before restoring their storage keys.
                local userId = id(user)
                if _MatchFlow:PlayerFlow(userId).timers.arrival ~= nil or _MatchFlow:PlayerFlow(userId).busy or _FactionWarLanding:IsJudging(userId)
                    or _FactionWar._T.remembering[profile] ~= nil then return false end
            end
            return true
        end, 240), "participants returned to their origin unlocked")
        if war then
            local towns
            _FactionWarTownDocument:Read(function(value) towns = value end)
            assert(await(function() return towns end, 10), "read the isolated war board")
            if MODE == "ABORT" then
                assert(towns.gushan.strength == 100 and #(towns.settled or {}) == 0, "aborted battle did not settle")
                local ticket = _FormationHandoff:Read(PROFILE_A)
                local matchKey = ticket and ticket.data and ticket.data.matchKey or ""
                assert(matchKey ~= "" and ticket.data.state == "RETURNED" and _MatchTransfer:FindRoom(matchKey) == nil,
                    "the reclaimed room's ticket was closed")
                local experience
                _MonsterLevelStorage:Read(PROFILE_A, function(code, value) if code == "OK" then experience = value end end)
                assert(await(function() return experience end, 10) and #(experience.settled or {}) == 0, "aborted room credited no experience")
                log(TAG .. "ABORT_RECOVERED match=" .. matchKey)
            end
            log(TAG .. "TOWNS gushan=" .. tostring(towns.gushan.strength) .. " entries=" .. tostring(#(towns.settled or {})))
        end
        log(TAG .. "RETURNED " .. MODE)
    end)

    if lateId ~= nil then _MatchFaults:Remove() end
    -- Do not overwrite a live ticket after a failed run. BACKUP provides the original bytes for cleanup once Play is stopped and the room is gone.
    assert(ok, reason)
    _FormationService.StorageKey, _MonsterLevelStorage.StorageKey = oldForms, oldLevels
    _FactionWar.FactionKey, _FactionWar.TownKey = oldFaction, oldTown
    _FactionWarTownDocument.TownStorageName, _AbsentResult.StorageKey = oldBoard, oldAbsent
    for profile, saved in pairs(original) do
        local keys = { KEY .. "Forms", KEY .. "Levels", KEY .. "Faction", KEY .. "Town", KEY .. "Absent" }
        local code = saved.storage:BatchDeleteAndWait(keys)
        if code ~= 0 then
            -- Older Maker versions can report a partial delete for keys no step wrote.
            for _, key in ipairs(keys) do
                local readCode, value = saved.storage:GetAndWait(key)
                assert(readCode == 1000002 or (readCode == 0 and value == nil), "fixture cleanup failed for " .. key .. ": " .. tostring(code))
            end
        end
        if saved.handoff == nil then assert(saved.storage:DeleteAndWait(_FormationHandoff.StorageKey) == 0, "delete fixture ticket")
        else assert(saved.storage:SetAndWait(_FormationHandoff.StorageKey, saved.handoff) == 0, "restore handoff") end
        local player = find(profile)
        local record = _FormationService:GetSession(id(player))
        _FormationService:Load(record)
        _FormationService:LoadLevels(record)
    end
    if war then assert(_DataStorageService:DeleteGlobalDataStorageAndWait(KEY .. "Board") == 0, "delete isolated board") end
    log(TAG .. "PASS " .. MODE .. " CLEANUP")
end

local ok, reason = pcall(run)
if not ok then log_error(TAG .. "FAIL " .. tostring(reason)) end
