-- #166: disposable Maker only, start at formationlobby with one virtual qx9661.
-- Optional Lv1 check after setup: testEnter (server_main), testArena (test instance),
-- testHover and testLeave (client). Wait until back in lobby before queuing.
-- server_main: setup, queueA (wait for PASS), queueB. For late entry, set HOLD_PEER=true
-- in queueB, run arena, then releasePeer from server_main after arena PASS.
-- server_instance_<matchKey>: peerCast after the late peer has entered.
-- server_instance_<matchKey>: arena (manual simulation + one scaled field hit; exit Play before result).
-- client: hover (uses the real tooltip renderer on the local participant's received bar).
-- Optional guard: add a disposable virtual qx9662; queueGuard (server_main), guardArena
-- (guard instance immediately after it opens). If the round ended, guardBar only checks its retained bar.
-- server_main: legacy (decode a copy of the saved handoff without its skill level field), then
-- cleanup BEFORE stop, restoring the backed-up handoffs and deleting fixture keys.
local step = "setup"
local HOLD_PEER = false
local peerProfile = "qx9661"
local forms, monsters, slots, levels = "I166ProbeForms", "I166ProbeMonsters", "I166ProbeSlots", "I166ProbeEconomy"
local tag = "[VRF][166] "
local function await(fn, tries)
    for _ = 1, tries or 160 do if fn() then return true end wait(0.1) end
    return false
end
local function arena()
    local map = _EntityService:GetEntityByPath("/maps/matchprobe")
    assert(isvalid(map), "no match map in this context")
    return map:GetComponent("script.BattleSession"), map:GetComponent("script.PlayerSkillCaster")
end
local function inspect(bar)
    return _SkillWireCodec:Decode(bar.definition, bar.details, bar.state)
end
local function deleteIfPresent(storage, key)
    local code = storage:DeleteAndWait(key)
    assert(code == 0 or code == 1000002, "cleanup failed for " .. key .. ": " .. tostring(code))
end
local function setProgress(storage, field, point)
    local encoded = _PlayerEconomyStorage:Encode({schema = 1, mesos = 0, settled = {},
        skillLevels = {skill_field_damage = field, skill_point_damage = point}})
    assert(storage:SetAndWait(levels, encoded) == 0)
end
local function run()
    assert(Environment:IsMakerPlay())
    if step == "setup" then
        assert(await(function() return #_UserService.UserEntities.Values == 2 end), "add the virtual peer")
        for _, user in ipairs(_UserService.UserEntities.Values) do
            if user.CurrentMapName ~= "formationlobby" then
                _TeleportService:TeleportToMapPosition(user, Vector3(0, 0, 0), "formationlobby")
            end
            assert(await(function() return user.CurrentMapName == "formationlobby" end), "move to the lobby")
        end
        local fixture = { saved = {}, original = {_FormationService.StorageKey, _MonsterLevelStorage.StorageKey,
            _PlayerSkillLoadout.StorageKey, _PlayerEconomyStorage.StorageKey} }
        _FormationHandoff._T.skillLevelsProbe = fixture
        _FormationService.StorageKey, _MonsterLevelStorage.StorageKey, _PlayerSkillLoadout.StorageKey, _PlayerEconomyStorage.StorageKey = forms, monsters, slots, levels
        for _, user in ipairs(_UserService.UserEntities.Values) do
            local profile, id = user.PlayerComponent.ProfileCode, user.PlayerComponent.UserId
            assert(user.CurrentMapName == "formationlobby" and not _FormationHandoff:IsLockedForUser(id), "both users idle in lobby")
            local storage = _DataStorageService:GetUserDataStorage(profile)
            local status, base = storage:GetAndWait(_FormationHandoff.StorageKey)
            assert(status == 0 or status == 1000002)
            fixture.saved[profile] = { id = id, storage = storage, handoff = base }
            if profile ~= peerProfile then fixture.localProfile = profile end
            storage:DeleteAndWait(forms)
            local record = _FormationService:GetSession(id)
            _FormationService:Load(record)
            assert(await(function() return record.initialized and not record.pending and record.loadState == "NEW" end), "load isolated formation")
            local units = {{monsterId = "monster_tank", x = -7, y = 0}}
            _FormationService:SaveForUser(id, units, 1, record.saved.slots["1"].revision, _UtilLogic:NewGuid())
            assert(await(function() return not record.pending end), "save formation")
            _FormationService:ActivateForUser(id, 1, record.saved.slots["1"].revision)
            assert(await(function() return _FormationService:ActiveFormation(id) ~= nil end), "activate formation")
            -- Durable keys are isolated; only the handoff uses its normal key so the instance can admit it.
            storage:DeleteAndWait(monsters)
            assert(storage:SetAndWait(slots, _PlayerSkillLoadout:EncodeLoadout(_PlayerSkillLoadout.Defaults)) == 0)
            setProgress(storage, profile == peerProfile and 6 or 3, profile == peerProfile and 7 or 4)
        end
    elseif step == "queueGuard" then
        local fixture = assert(_FormationHandoff._T.skillLevelsProbe)
        local user = nil
        assert(await(function()
            for _, value in ipairs(_UserService.UserEntities.Values) do
                if value.PlayerComponent.ProfileCode == "qx9662" then user = value end
            end
            return isvalid(user)
        end), "add the dedicated guard virtual player")
        local id, profile = user.PlayerComponent.UserId, user.PlayerComponent.ProfileCode
        local ds = _DataStorageService:GetUserDataStorage(profile)
        local code, saved = ds:GetAndWait(_FormationHandoff.StorageKey)
        assert(code == 0 or code == 1000002)
        local entry = {id = id, storage = ds, handoff = saved, settlement = {}}
        fixture.saved[profile] = entry
        -- Guard fights can end before a probe attaches. Back up the disposable account's
        -- normal settlement keys too; the match-room uses its own storage configuration.
        for _, key in ipairs({fixture.original[2], fixture.original[4]}) do
            local status, before = ds:GetAndWait(key)
            assert(status == 0 or status == 1000002)
            table.insert(entry.settlement, {key = key, before = before})
        end
        ds:DeleteAndWait(forms)
        ds:DeleteAndWait(monsters)
        local record = _FormationService:GetSession(id)
        _FormationService:Load(record)
        assert(await(function() return record.initialized and not record.pending and record.loadState == "NEW" end))
        _FormationService:SaveForUser(id, {{monsterId = "monster_tank", x = -7, y = 0}}, 1, record.saved.slots["1"].revision, _UtilLogic:NewGuid())
        assert(await(function() return not record.pending end))
        _FormationService:ActivateForUser(id, 1, record.saved.slots["1"].revision)
        assert(await(function() return _FormationService:ActiveFormation(id) ~= nil end))
        assert(ds:SetAndWait(slots, _PlayerSkillLoadout:EncodeLoadout(_PlayerSkillLoadout.Defaults)) == 0)
        setProgress(ds, 8, 2)
        if user.CurrentMapName ~= "zuoying" then _TeleportService:TeleportToMapPosition(user, Vector3(0, 0, 0), "zuoying") end
        assert(await(function()
            local current = _MatchRuntime:User(id)
            return isvalid(current) and current.CurrentMapName == "zuoying"
                and _StandbyGuard:TravelBlock(id, _StandbyGuard.QueueAction, nil) == ""
                and _FormationService:ActiveFormation(id) ~= nil
        end), "wait for town arrival and a confirmed roster")
        local originalWait = _FactionWarGuard.WaitSeconds
        _FactionWarGuard.WaitSeconds = 1
        -- A capital guard fight cannot deduct town strength, even if the probe arrives after a win.
        local queued, result = pcall(function() return _MatchFlow:QueueForWar(id, "zuoying", "yancheng") end)
        _FactionWarGuard.WaitSeconds = originalWait
        assert(queued and result == "RESERVED", tostring(result))
    elseif step == "guardArena" or step == "guardBar" then
        local battle, caster = arena()
        assert(await(function() return battle.Phase == "BATTLE" or (step == "guardBar" and battle.Phase == "RESULT") end), "guard admission")
        assert(battle.AwayProfile == "guard:yancheng")
        local human = inspect(caster:Snapshot("PLAYER"))
        assert(human[1].detail.level == 8 and human[1].detail.damage == 34 and caster:Snapshot("ENEMY").definition == "")
        if step == "guardArena" then
            assert(battle:BeginManualSimulation())
            local id = _UserService.UserEntities.Values[1].PlayerComponent.UserId
            assert(caster:TryCastSkillForUser(id, 1, nil).accepted)
            local victim = battle:GetLivingUnits("ENEMY")[1]
            battle:AdvanceForTest(2)
            assert(string.find(battle:GetDebugSnapshot(), "DAMAGE::" .. victim.Name .. ":34", 1, true))
        end
    elseif step == "testEnter" then
        local fixture = assert(_FormationHandoff._T.skillLevelsProbe)
        local id = fixture.saved[fixture.localProfile].id
        local result = _StandbyGuard:RunGM(id, _StandbyGuard.TestBattleAction, function(lease)
            return _TestBattleService:EnterRoom(id, lease)
        end)
        assert(result.blocked == nil and result.outcome == "", "test room entry failed")
    elseif step == "testArena" or step == "testReplay" then
        local map = _EntityService:GetEntityByPath("/maps/testbattle")
        local room = map:GetComponent("script.TestBattleRoom")
        local battle = map:GetComponent("script.BattleSession")
        local caster = map:GetComponent("script.PlayerSkillCaster")
        if step == "testArena" then
            assert(await(function() return battle:IsDeploymentOpen() and room._T.battleReady end))
            assert(room:ApplyDeployment(battle, "ADD", "PLAYER", "monster_tank", 0, -7, 0) == "ADDED")
            assert(room:ApplyDeployment(battle, "ADD", "ENEMY", "monster_tank", 0, 7, 0) == "ADDED")
            assert(room:ApplyDeployment(battle, "START", "", "", 0, 0, 0) == "STARTED")
        end
        local owner = _UserService.UserEntities.Values[1].PlayerComponent.UserId
        local function hit()
            assert(battle:BeginManualSimulation())
            local bar = inspect(caster:Snapshot("PLAYER"))
            assert(bar[1].detail.level == 1 and bar[1].detail.damage == 20)
            assert(caster:TryCastSkillForUser(owner, 1, nil).accepted)
            local victim = battle:GetLivingUnits("ENEMY")[1]
            battle:AdvanceForTest(2)
            assert(string.find(battle:GetDebugSnapshot(), "DAMAGE::" .. victim.Name .. ":20", 1, true))
        end
        if step == "testArena" then hit() end
        local victim = battle:GetLivingUnits("ENEMY")[1]
        battle:QueueDamage(victim, 9999, nil)
        battle:AdvanceForTest(0.1)
        assert(battle.Phase == "RESULT")
        battle:EndManualSimulation()
        assert(battle:RestoreTestRoster(room._T.initialRoster, "REPLAY"), "restart the same Lv1 round")
        hit()
    elseif step == "testLeave" then
        local p = _UserService.LocalPlayer
        assert(p.CurrentMapName == "testbattle")
        p.CurrentMap:GetComponent("script.TestBattleRoom"):RequestLeave()
    elseif step == "queueA" then
        local fixture = assert(_FormationHandoff._T.skillLevelsProbe)
        local a = fixture.saved[fixture.localProfile]
        assert(a.storage:SetAndWait(levels, "INVALID") == 0)
        _MatchFlow:QueueForUser(a.id)
        assert(_MatchFlow:StateForUser(a.id) == "IDLE", "corrupt economy must refuse queue")
        setProgress(a.storage, 3, 4)
        _MatchFlow:QueueForUser(a.id)
        assert(await(function() return _MatchFlow:StateForUser(a.id) == "QUEUED" end), "confirmed economy queues")
        setProgress(a.storage, 9, 10)
        local book = _FormationHandoff:SkillSnapshot(_MatchFlow:TicketIdForUser(a.id))
        assert(book.levels.skill_field_damage == 3 and book.levels.skill_point_damage == 4, "post-queue edits must not change seal")
    elseif step == "queueB" or step == "releasePeer" then
        local b = assert(_FormationHandoff._T.skillLevelsProbe.saved[peerProfile])
        if step == "queueB" then
            if HOLD_PEER then _MatchFaults:ConfigureAbsent(b.id, true) end
            _MatchFlow:QueueForUser(b.id)
        else
            _MatchFaults:ConfigureAbsent(b.id, false)
            _MatchFlow:Recover(b.id)
        end
    elseif step == "arena" then
        local battle, caster = arena()
        assert(await(function() return battle.Phase == "BATTLE" end, 420), "wait for battle")
        assert(battle:BeginManualSimulation(), "pause native simulation before result")
        local aSide = battle.HomeProfile == peerProfile and "ENEMY" or "PLAYER"
        local bSide = aSide == "PLAYER" and "ENEMY" or "PLAYER"
        local a, b = inspect(caster:Snapshot(aSide)), inspect(caster:Snapshot(bSide))
        assert(a[1].detail.level == 3 and a[1].detail.damage == 24 and a[4].detail.damage == 13)
        assert(b[1].detail.level == 6 and b[1].detail.damage == 30 and b[4].detail.damage == 16)
        local actor = nil
        for _, user in ipairs(_UserService.UserEntities.Values) do
            if user.PlayerComponent.ProfileCode ~= peerProfile then actor = user end
        end
        assert(isvalid(actor), "local participant present")
        local victim = battle:GetLivingUnits(bSide)[1]
        assert(caster:TryCastSkillForUser(actor.PlayerComponent.UserId, 1, nil).accepted)
        battle:AdvanceForTest(2)
        -- Damage from a skill has no attacking monster. Ignore concurrent native monster attacks.
        assert(string.find(battle:GetDebugSnapshot(), "DAMAGE::" .. victim.Name .. ":24", 1, true),
            "native battle must apply the frozen field damage")
    elseif step == "peerCast" then
        local battle, caster = arena()
        local peer = nil
        assert(await(function()
            for _, user in ipairs(_UserService.UserEntities.Values) do
                if user.PlayerComponent.ProfileCode == peerProfile and user.CurrentMap == battle.Entity then peer = user end
            end
            return isvalid(peer)
        end), "peer must enter the running battle")
        local side = battle:SkillSideForPlayer(peer)
        local bar = inspect(caster:Snapshot(side))
        assert(bar[4].detail.level == 7 and bar[4].detail.damage == 16)
        local victim = battle:GetLivingUnits(side == "PLAYER" and "ENEMY" or "PLAYER")[1]
        local p = victim.TransformComponent.WorldPosition
        assert(caster:TryCastSkillForUser(peer.PlayerComponent.UserId, 4, {x = p.x, y = p.y}).accepted)
        battle:AdvanceForTest(0.5)
        assert(string.find(battle:GetDebugSnapshot(), "DAMAGE::" .. victim.Name .. ":16", 1, true), "point hit uses the sealed Lv7 damage")
    elseif step == "hover" or step == "testHover" then
        local battle = _PlayerSkillInput:GetCastableSession()
        assert(isvalid(battle), "local participant has a battle HUD")
        local caster = battle.Entity:GetComponent("script.PlayerSkillCaster")
        local level, damage = 3, 24
        if step == "testHover" then level, damage = 1, 20 end
        local side = battle:SkillSideForPlayer(_UserService.LocalPlayer)
        local other = side == "PLAYER" and "ENEMY" or "PLAYER"
        assert(await(function() return caster:InputSnapshot(side) ~= nil end), "own targeted bar arrives")
        assert(caster:InputSnapshot(other) == nil, "opponent bar not exposed to the local client")
        _PlayerSkillInput:OnSlotHoverEnter(1)
        assert(await(function()
            local ui = _PlayerSkillInput._T.ui
            return ui.tooltip.EnabledInHierarchy and string.find(ui.tooltipTitle.TextGUIRendererComponent.Text, "Lv." .. tostring(level), 1, true)
                and string.find(ui.tooltipDesc.TextGUIRendererComponent.Text, tostring(damage) .. " 點傷害", 1, true)
        end), "tooltip renders the expected level and damage")
        _PlayerSkillInput:OnSlotHoverExit(1)
    elseif step == "legacy" then
        local fixture = assert(_FormationHandoff._T.skillLevelsProbe)
        local code, raw = fixture.saved[fixture.localProfile].storage:GetAndWait(_FormationHandoff.StorageKey)
        assert(code == 0)
        local transfer = _HttpService:JSONDecode(raw).transfer
        assert(transfer.skillLevels.skill_field_damage == 3)
        transfer.skillLevels = nil
        local legacy = _FormationHandoff:DecodeTransfer(transfer, _FormationService:GetCatalog())
        assert(legacy.skillLoadout[1] == "skill_field_damage" and legacy.skillLevels == nil)
    elseif step == "cleanup" then
        local fixture = assert(_FormationHandoff._T.skillLevelsProbe)
        for _, entry in pairs(fixture.saved) do
            _MatchFaults:ConfigureAbsent(entry.id, false)
            if entry.handoff == nil then deleteIfPresent(entry.storage, _FormationHandoff.StorageKey)
            else assert(entry.storage:SetAndWait(_FormationHandoff.StorageKey, entry.handoff) == 0) end
            for _, record in ipairs(entry.settlement or {}) do
                if record.before == nil then deleteIfPresent(entry.storage, record.key)
                else assert(entry.storage:SetAndWait(record.key, record.before) == 0) end
            end
            for _, key in ipairs({ forms, monsters, slots, levels }) do deleteIfPresent(entry.storage, key) end
        end
        _FormationService.StorageKey, _MonsterLevelStorage.StorageKey, _PlayerSkillLoadout.StorageKey, _PlayerEconomyStorage.StorageKey = table.unpack(fixture.original)
        _FormationHandoff._T.skillLevelsProbe = nil
    else
        error("unknown step " .. step)
    end
end
local ok, reason = pcall(run)
if ok then log(tag .. step .. " PASS") else log_error(tag .. step .. " FAIL " .. tostring(reason)) end
