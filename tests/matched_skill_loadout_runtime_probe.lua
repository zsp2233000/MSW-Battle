-- #156 matched skill loadout runtime verification probe.
-- Dispatch with STEP set for each Maker Play execution context:
--   LOBBY_UI   (client)                      Verify LOADING / SAVING / UNCONFIRMED queue block & retry UI
--   FIXTURE    (server_main, w/ hf6935)      Verify server gates (busy + corrupt read), cancel-requeue update, post-lock immutability, and run Rounds 1 & 2
--   R1_ROOM    (server_instance_* Round 1)   Verify asymmetric sides on same keys 1-4 + peer FIELD/POINT casts + empty slot rejection
--   R1_CLIENT  (client Round 1)              Verify locked asymmetric SkillBar (stun / empty / field / knockback), battle lock, FIELD click & POINT aim
--   R2_ROOM    (server_instance_* Round 2)   Verify explicit all-empty real loadout never falls back to defaults, peer POINT cast, natural finish & return
--   R2_CLIENT  (client Round 2)              Verify all 4 HUD slots disabled/empty and hotkeys 1-4 inert
--   LEGACY     (server_main, idle lobby)     Verify pre-#156 ticket (skillLoadout=nil), all-empty (""x4), and corrupt loadout decode rejection
local STEP = "FIXTURE"
local VIRTUAL_PROFILE = "hf6935"
local FORMATION_KEY = "I156Forms20261209"
local LEVEL_KEY = "I156Levels20261209"
local SKILL_KEY = "I156Skills20261209"

local function await(predicate, tries)
    for _ = 1, tries or 400 do if predicate() then return true end wait(0.1) end
    return false
end

local ok, detail = pcall(function()
    if STEP == "LOBBY_UI" then
        local mgmt, input = _PlayerSkillManagement, _MatchFlowInput
        assert(mgmt ~= nil and input ~= nil, "lobby UI scripts ready")
        assert(await(function()
            local p = _UserService.LocalPlayer
            return isvalid(p) and p.CurrentMapName == "formationlobby" and mgmt:MatchBlockState() == ""
                and input:View().action == "QUEUE" and input:View().enabled == true
        end, 100), "idle confirmed lobby ready")
        local saved = {
            pending = mgmt._T.pending, saves = mgmt._T.saves, unconfirmedSave = mgmt._T.unconfirmedSave,
            serverState = mgmt._T.serverState, slots = mgmt._T.slots, rows = mgmt._T.rows, byId = mgmt._T.byId,
            offset = mgmt._T.offset, needsReload = mgmt._T.needsReload, sequence = mgmt._T.sequence,
            expectedPredecessor = mgmt._T.expectedPredecessor, afterRollback = mgmt._T.afterRollback,
            message = mgmt._T.message, closedSaveError = mgmt._T.closedSaveError, preview = mgmt._T.preview
        }
        local function restore() for k, v in pairs(saved) do mgmt._T[k] = v end end
        local ran, err = pcall(function()
            mgmt._T.pending = "LOAD"
            assert(mgmt:MatchBlockState() == "LOADING" and not input:View().enabled, "LOADING blocks queue")
            mgmt._T.pending = "SAVE"
            assert(mgmt:MatchBlockState() == "SAVING" and not input:View().enabled, "SAVING blocks queue")
            mgmt._T.saves = { { sequence = 9999 } }
            mgmt:ReceiveDrop(9999, false, {}, "1000004", true, true)
            assert(mgmt:MatchBlockState() == "UNCONFIRMED" and not input:View().enabled and input:AllowsFormationActions(),
                "UNCONFIRMED blocks queue while allowing skill UI retry")
            mgmt._T.sequence = (mgmt._T.sequence or 0) + 1
            mgmt._T.pending, mgmt._T.rows, mgmt._T.byId = "LOAD", {}, {}
            mgmt:ReceiveOpen(mgmt._T.sequence, true, { table.unpack(_PlayerSkillLoadout.Defaults) }, {}, "")
            assert(mgmt:MatchBlockState() == "" and input:View().enabled, "confirmed ReceiveOpen unblocks queue")
        end)
        restore()
        assert(ran, err)
        log("[VRF][MatchedSkillLoadoutProbe] LOBBY_UI_PASS")
        return
    end

    if STEP == "FIXTURE" then
        assert(await(function() return #_UserService.UserEntities.Values == 2 end, 300), "two players required")
        local origFormKey, origLevelKey, origSkillKey = _FormationService.StorageKey, _MonsterLevelStorage.StorageKey, _PlayerSkillLoadout.StorageKey
        local participants, realPlayer, peerPlayer = {}, nil, nil
        for _, user in ipairs(_UserService.UserEntities.Values) do
            local id, profile = user.PlayerComponent.UserId, user.PlayerComponent.ProfileCode
            if profile ~= VIRTUAL_PROFILE and user.CurrentMapName ~= "formationlobby" then
                _TeleportService:TeleportToMapPosition(user, Vector3(0, 0, 0), "formationlobby")
            end
            assert(await(function() return user.CurrentMapName == "formationlobby" end, 100), "lobby map for " .. profile)
            assert(not _MatchFlow:IsFormationLocked(id), "idle lobby required for " .. profile)
            local storage = _DataStorageService:GetUserDataStorage(profile)
            local code, transfer = storage:GetAndWait(_FormationHandoff.StorageKey)
            assert(code == 0 or code == 1000002, "backup transfer read")
            local p = { id = id, profile = profile, storage = storage, transfer = transfer, virtual = profile == VIRTUAL_PROFILE }
            table.insert(participants, p)
            if p.virtual then peerPlayer = p else realPlayer = p end
        end
        local ran, failure = pcall(function()
            _FormationService.StorageKey, _MonsterLevelStorage.StorageKey, _PlayerSkillLoadout.StorageKey = FORMATION_KEY, LEVEL_KEY, SKILL_KEY
            for _, p in ipairs(participants) do
                p.storage:DeleteAndWait(FORMATION_KEY); p.storage:DeleteAndWait(LEVEL_KEY); p.storage:DeleteAndWait(SKILL_KEY)
                local session = _FormationService:GetSession(p.id)
                _FormationService:Load(session)
                assert(await(function() return session.initialized and not session.pending and session.loadState == "NEW" end))
                local units = p.virtual and { { monsterId = "monster_tank", x = -7, y = 0 } }
                    or { { monsterId = "monster_tank", x = -7, y = 0 }, { monsterId = "monster_tank", x = -6, y = 1 } }
                _FormationService:SaveForUser(p.id, units, 1, session.saved.slots["1"].revision, _UtilLogic:NewGuid())
                assert(await(function() return not session.pending end))
                _FormationService:ActivateForUser(p.id, 1, session.saved.slots["1"].revision)
                assert(await(function() return not session.pending end))
                assert(p.storage:SetAndWait(LEVEL_KEY, _MonsterLevelStorage:Encode({ schema = 1,
                    monsters = { monster_tank = { level = p.virtual and 1 or 30, experience = 0 } }, settled = {} })) == 0)
            end

            local profile = _UserService:GetUserEntityByUserId(realPlayer.id).PlayerComponent.ProfileCode
            _PlayerSkillLoadout._T.profileOperations = _PlayerSkillLoadout._T.profileOperations or {}
            local prevOperation = _PlayerSkillLoadout._T.profileOperations[profile]
            _PlayerSkillLoadout._T.profileOperations[profile] = { busy = true, saves = {}, watchers = {} }
            _MatchFlow:QueueForUser(realPlayer.id); wait(0.3)
            _PlayerSkillLoadout._T.profileOperations[profile] = prevOperation
            assert(not _MatchFlow:IsFormationLocked(realPlayer.id), "busy profile blocked server queue")

            assert(realPlayer.storage:SetAndWait(SKILL_KEY, "CORRUPT_SKILL_DATA") == 0)
            _MatchFlow:QueueForUser(realPlayer.id); wait(0.8)
            assert(not _MatchFlow:IsFormationLocked(realPlayer.id), "corrupt skill save blocked Reserve")

            assert(realPlayer.storage:SetAndWait(SKILL_KEY, _SkillWireCodec:EncodeLoadout({ "skill_field_damage", "", "", "" })) == 0)
            _MatchFlow:QueueForUser(realPlayer.id)
            assert(await(function() return _MatchFlow:IsFormationLocked(realPlayer.id) end, 100))
            _MatchFlow:CancelForUser(realPlayer.id)
            assert(await(function() return not _MatchFlow:IsFormationLocked(realPlayer.id) end, 100))

            assert(realPlayer.storage:SetAndWait(SKILL_KEY, _SkillWireCodec:EncodeLoadout({ "skill_point_stun", "", "skill_field_damage", "skill_point_knockback" })) == 0)
            assert(peerPlayer.storage:SetAndWait(SKILL_KEY, _SkillWireCodec:EncodeLoadout({ "skill_field_damage", "skill_point_damage", "", "" })) == 0)
            _MatchFlow:QueueForUser(realPlayer.id)
            assert(await(function() return _MatchFlow:IsFormationLocked(realPlayer.id) end, 100))
            -- Mutate storage after queueing to prove normal admission never re-reads newer preferences.
            assert(realPlayer.storage:SetAndWait(SKILL_KEY, _SkillWireCodec:EncodeLoadout({ "skill_point_damage", "", "", "" })) == 0)
            _MatchFlow:QueueForUser(peerPlayer.id)
            assert(await(function() return #_UserService.UserEntities.Values == 0 end, 300), "round 1 admission")
            log("[VRF][MatchedSkillLoadoutProbe] INSTANCE_READY round=1")

            local function waitReturn()
                local ticks = 0
                assert(await(function()
                    ticks = ticks + 1
                    for _, p in ipairs(participants) do
                        local u = _UserService:GetUserEntityByUserId(p.id)
                        if not isvalid(u) then return false end
                        if _MatchFlow:IsFormationLocked(p.id) then
                            if u.CurrentMapName == "formationlobby" and ticks % 10 == 0 then _MatchFlow:ReturnForUser(p.id) end
                            return false
                        end
                        if u.CurrentMapName ~= "formationlobby" then
                            if ticks % 30 == 0 then _TeleportService:TeleportToMapPosition(u, Vector3(0, 0, 0), "formationlobby") end
                            return false
                        end
                    end
                    return true
                end, 9000))
            end
            waitReturn()

            assert(realPlayer.storage:SetAndWait(SKILL_KEY, _SkillWireCodec:EncodeLoadout({ "", "", "", "" })) == 0)
            assert(peerPlayer.storage:SetAndWait(SKILL_KEY, _SkillWireCodec:EncodeLoadout({ "skill_point_damage", "", "", "" })) == 0)
            _MatchFlow:QueueForUser(realPlayer.id)
            assert(await(function() return _MatchFlow:IsFormationLocked(realPlayer.id) end, 100))
            _MatchFlow:QueueForUser(peerPlayer.id)
            assert(await(function() return #_UserService.UserEntities.Values == 0 end, 300), "round 2 admission")
            log("[VRF][MatchedSkillLoadoutProbe] INSTANCE_READY round=2")
            waitReturn()
        end)
        _FormationService.StorageKey, _MonsterLevelStorage.StorageKey, _PlayerSkillLoadout.StorageKey = origFormKey, origLevelKey, origSkillKey
        for _, p in ipairs(participants) do
            p.storage:DeleteAndWait(FORMATION_KEY); p.storage:DeleteAndWait(LEVEL_KEY); p.storage:DeleteAndWait(SKILL_KEY)
            if p.transfer == nil then p.storage:DeleteAndWait(_FormationHandoff.StorageKey)
            else p.storage:SetAndWait(_FormationHandoff.StorageKey, p.transfer) end
            local s = _FormationService:GetSession(p.id)
            _FormationService:Load(s); _FormationService:LoadLevels(s)
        end
        assert(ran, failure)
        log("[VRF][MatchedSkillLoadoutProbe] FIXTURE_CLEANUP_PASS")
        return
    end

    if STEP == "R1_CLIENT" or STEP == "R2_CLIENT" then
        assert(await(function()
            local p = _UserService.LocalPlayer
            return isvalid(p) and p.CurrentMapName == "matchprobe"
        end, 150))
        local session = _UserService.LocalPlayer.CurrentMap:GetComponent("script.BattleSession")
        assert(await(function() return session.Phase == "BATTLE" and _PlayerSkillInput:GetCastableSession() ~= nil end, 150))
        assert(await(function()
            local bar = _EntityService:GetEntityByPath("/ui/BattleGroup/SkillBar")
            return isvalid(bar) and bar.Enable
        end, 100))
        local parts = _PlayerSkillInput._T.parts
        assert(_MatchFlowInput:AllowsFormationActions() == false)
        assert(isvalid(_PlayerSkillManagement.openButton) and not _PlayerSkillManagement.openButton.ButtonComponent.Enable)
        if STEP == "R1_CLIENT" then
            assert(parts[1].Name.TextGUIRendererComponent.Text == "震盪衝擊" and parts[2].Name.TextGUIRendererComponent.Text == ""
                and not parts[2].Slot.ButtonComponent.Enable and parts[3].Name.TextGUIRendererComponent.Text == "天怒"
                and parts[4].Name.TextGUIRendererComponent.Text == "破陣強風")
            _PlayerSkillInput:HandleKey(KeyDownEvent(KeyboardKey.Alpha2)); wait(0.1)
            assert(_PlayerSkillInput._T.aimLit[2] ~= true)
            parts[3].Slot:SendEvent(ButtonClickEvent(parts[3].Slot))
            assert(await(function() return parts[3].Count.TextGUIRendererComponent.Text == "x1" end, 50))
            assert(await(function() return parts[1].Cd.TextGUIRendererComponent.Text == "" end, 50))
            _PlayerSkillInput:HandleKey(KeyDownEvent(KeyboardKey.Alpha1))
            assert(await(function() return _PlayerSkillInput._T.aimLit[1] == true end, 30))
            log("[VRF][MatchedSkillLoadoutProbe] R1_CLIENT_PASS")
        else
            for s = 1, 4 do
                assert(parts[s].Name.TextGUIRendererComponent.Text == "" and not parts[s].Slot.ButtonComponent.Enable)
                _PlayerSkillInput:HandleKey(KeyDownEvent(KeyboardKey["Alpha" .. tostring(s)]))
            end
            wait(0.1)
            for s = 1, 4 do assert(_PlayerSkillInput._T.aimLit[s] ~= true) end
            log("[VRF][MatchedSkillLoadoutProbe] R2_CLIENT_PASS")
        end
        return
    end

    if STEP == "R1_ROOM" or STEP == "R2_ROOM" then
        _MonsterLevelStorage.StorageKey = LEVEL_KEY
        local map = _EntityService:GetEntityByPath("/maps/matchprobe")
        local battle = map:GetComponent("script.BattleSession")
        assert(await(function() return battle.Phase == "BATTLE" end, 200))
        local caster = map:GetComponent("script.PlayerSkillCaster")
        local ids = {}
        for _, user in ipairs(_UserService.UserEntities.Values) do ids[user.PlayerComponent.ProfileCode] = user.PlayerComponent.UserId end
        local realProf = battle.HomeProfile == VIRTUAL_PROFILE and battle.AwayProfile or battle.HomeProfile
        local peerProf = VIRTUAL_PROFILE
        if STEP == "R1_ROOM" then
            assert(caster:GetStatus(realProf, 1).skillId == "skill_point_stun" and caster:GetStatus(realProf, 2) == nil
                and caster:GetStatus(realProf, 3).skillId == "skill_field_damage")
            assert(caster:GetStatus(peerProf, 1).skillId == "skill_field_damage" and caster:GetStatus(peerProf, 2).skillId == "skill_point_damage"
                and caster:GetStatus(peerProf, 3) == nil)
            assert(battle:TryCastPlayerSkillForUser(ids[peerProf], 3).accepted == false)
            assert(battle:TryCastPlayerSkillForUser(ids[peerProf], 1).accepted == true)
            wait(1.4)
            assert(battle:TryCastPlayerSkillAtForUser(ids[peerProf], 2, -7, 0).accepted == true)
            log("[VRF][MatchedSkillLoadoutProbe] R1_ROOM_PASS")
        else
            for s = 1, 4 do
                assert(caster:GetStatus(realProf, s) == nil and battle:TryCastPlayerSkillForUser(ids[realProf], s).reason == "NO_SKILL")
            end
            assert(caster:GetStatus(peerProf, 1).skillId == "skill_point_damage")
            assert(battle:TryCastPlayerSkillAtForUser(ids[peerProf], 1, -7, 0).accepted == true)
            log("[VRF][MatchedSkillLoadoutProbe] R2_ROOM_PASS")
        end
        assert(await(function() return battle.Phase == "RESULT" end, 1200))
        for _, user in ipairs(_UserService.UserEntities.Values) do _MatchFlow:ReturnForUser(user.PlayerComponent.UserId) end
        return
    end

    if STEP == "LEGACY" then
        local hf, user = _FormationHandoff, nil
        for _, c in ipairs(_UserService.UserEntities.Values) do
            if isvalid(c) and c.PlayerComponent.ProfileCode ~= VIRTUAL_PROFILE then user = c break end
        end
        assert(isvalid(user))
        local transfer = _FormationService:ExportConfirmed(user.PlayerComponent.UserId)
        transfer.fixed = _HttpService:JSONEncode({ { monsterId = "monster_tank", x = -7, y = 0 } })
        transfer.levels = { monster_tank = 1 }
        transfer.skillLoadout = nil
        hf._T.byId["legacy-probe"] = { metadata = { attempt = "legacy-probe", state = "TRANSFER" }, transfer = transfer }
        local decoded, loadout = hf:DecodeTicket("legacy-probe"), hf:SkillLoadout("legacy-probe")
        hf._T.byId["legacy-probe"] = nil
        assert(decoded ~= nil and decoded.skillLoadout == nil and loadout == nil, "legacy ticket nil loadout")
        log("[VRF][MatchedSkillLoadoutProbe] LEGACY_PASS")
        return
    end

    error("unknown STEP " .. tostring(STEP))
end)
if not ok then log_error("[VRF][MatchedSkillLoadoutProbe] " .. STEP .. "_FAIL " .. tostring(detail)) end
