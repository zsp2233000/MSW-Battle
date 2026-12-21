-- #156 integration rules over lowered production mLua scripts.
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

local sharedEncodedStore = {}
local realRequestOpen, realRequestDrop, realRequestState = _PlayerSkillLoadout.RequestOpen, _PlayerSkillLoadout.RequestDrop, _PlayerSkillLoadout.RequestState

local function newHarness()
    local h = {
        now = 1000,
        serverNow = 1000,
        transfers = {},
        skillSaves = {},
        readSkillError = 0,
        writeSkillError = 0,
        pendingSkillWrite = nil,
        levelError = 0,
        notifications = {},
        timers = {},
        toasts = {},
        localUser = "alice",
    }

    local catalog = _PlayerSkillCatalog
    local fifth = copyRow(SHIPPED.rows[1], { SkillId = "fixture_fifth", Slot = "", DisplayName = "第五秘技", Damage = "35", CooldownSeconds = "5", UsesPerMatch = "3",
        CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" })
    local skillRows = {}
    for _, row in ipairs(SHIPPED.rows) do table.insert(skillRows, row) end
    table.insert(skillRows, fifth)

    _ResourceService = {
        GetTypeAndWait = function(_, ruid)
            for _, row in ipairs(skillRows) do
                if ruid == row.CastSoundRUID then return ResourceType.AudioClip end
            end
            return ResourceType.AnimationClip
        end,
        LoadAnimationClipAndWait = function()
            local frames = {}
            for i = 1, 30 do frames[i] = { Delay = 0.05 } end
            return { Frames = { ToTable = function() return frames end } }
        end,
    }

    Environment = { IsMakerPlay = function() return true end, IsPublishedPlay = function() return false end, IsPCPlatform = function() return true end }
    isvalid = function(v) return v ~= nil end
    log = function() end
    log_error = function(msg) error(msg) end
    DateTime = { UtcNow = setmetatable({}, { __index = function(_, k) if k == "Elapsed" then return h.now end end }) }
    _UtilLogic = setmetatable({
        _guid = 0,
        NewGuid = function(self) self._guid = self._guid + 1; return string.format("%032x", self._guid) end,
    }, {
        __index = function(_, k)
            if k == "ServerElapsedSeconds" then return h.serverNow end
            if k == "ElapsedSeconds" then return h.now / 1000 end
        end
    })

    local monsterCatalog = {
        GetProfile = function(_, id) return id == "monster_tank" and { ModelId = "battleunit", MonsterId = "monster_tank", MonsterName = "Tank" } or nil end,
        ValidateUnits = function(_, units) return units end,
        GetEffectOffset = function() return { x = 0, y = 0 } end,
        IsLoaded = true,
        ErrorMessage = "",
    }

    local lobbyMap = { GetComponent = function(_, name) return catalog end }
    local users = {
        alice = { Id = "u1", CurrentMapName = "formationlobby", CurrentMap = lobbyMap, PlayerComponent = { UserId = "alice", ProfileCode = "PA" } },
        bob = { Id = "u2", CurrentMapName = "formationlobby", CurrentMap = lobbyMap, PlayerComponent = { UserId = "bob", ProfileCode = "PB" } },
    }
    h.users = users
    _UserService = setmetatable({
        UserEntities = { Values = { users.alice, users.bob } },
        GetUserEntityByUserId = function(_, uid) return users[uid] end,
    }, {
        __index = function(_, k)
            if k == "LocalPlayer" then return users[h.localUser] end
        end
    })

    _RoomService = { RoomKey = "__main__", IsInstanceRoom = function() return false end }
    _WorldInstanceService = { WorldInstanceId = "w1" }
    local function copyValue(v)
        if type(v) ~= "table" then return v end
        local res = {}
        for k, x in pairs(v) do res[k] = copyValue(x) end
        return res
    end
    local encodedStore = sharedEncodedStore
    _HttpService = {
        JSONEncode = function(_, v)
            table.insert(encodedStore, copyValue(v))
            return "J:" .. tostring(#encodedStore)
        end,
        JSONDecode = function(_, s)
            if type(s) == "table" then return copyValue(s) end
            local idx = string.match(tostring(s), "^J:([%w_]+)$")
            local key = tonumber(idx) or idx
            assert(key and encodedStore[key], "invalid encoded json ref: " .. tostring(s))
            return copyValue(encodedStore[key])
        end,
    }

    local activeUnits = {
        PA = { { monsterId = "monster_tank", x = -3.25, y = -1.25 } },
        PB = { { monsterId = "monster_tank", x = -3.25, y = -1.25 } },
    }
    _FormationService = {
        StandbyBusy = function() return false end,
        SaveTimeoutSeconds = 2,
        GetCatalog = function() return monsterCatalog end,
        ProfileOwnedBy = function(_, uid, profile) return users[uid] ~= nil and users[uid].PlayerComponent.ProfileCode == profile end,
        ActiveFormation = function(_, uid)
            local profile = users[uid].PlayerComponent.ProfileCode
            local units = activeUnits[profile]
            if units == nil then return nil end
            return { profile = profile, units = units, slotId = 1, count = #units, revision = 1 }
        end,
        ExportConfirmed = function()
            return { coordinateSchema = 2, confirmedRaw = "", saved = "J:saved", editSlot = 1 }
        end,
        ImportConfirmed = function() return true end,
    }
    encodedStore.saved = { schema = 2, activeSlot = 1, revision = 1, slots = { ["1"] = { id = 1, revision = 1, units = activeUnits.PA } } }
    _FormationSchema.ValidateDocument = function(_, d) return d end
    _FormationSchema.ValidateUnits = function(_, u) return u end
    local skillStorageKey = _PlayerSkillLoadout.StorageKey
    _FormationStorage = documentFixture {
        Read = function(_, profile, key, complete)
            if key == _PlayerEconomyStorage.StorageKey then
                local raw = h.economy and h.economy[profile]
                local code = h.economyError or (raw and 0 or 1000002)
                complete(code, key, code == 0 and raw or nil)
            elseif key == skillStorageKey then
                local raw = h.skillSaves[profile]
                local code = h.readSkillError ~= 0 and h.readSkillError or (raw and 0 or 1000002)
                complete(code, key, code == 0 and raw or nil)
            elseif key == _FormationHandoff.StorageKey then
                local raw = h.transfers[profile]
                complete(raw and 0 or 1000002, key, raw)
            end
        end,
        BeginExclusive = function(_, owner, key, complete)
            assert(key == _PlayerEconomyStorage.StorageKey)
            if h.economyLocked then complete(_DocumentCodes.BusyStatus, nil)
            else complete(_DocumentCodes.OkStatus, { profile = owner, key = key }) end
        end,
        EndExclusive = function() end,
        Swap = function(_, profile, key, expected, raw, complete)
            h.pendingSkillWrite = function()
                local code = h.writeSkillError
                if code == 0 then h.skillSaves[profile] = raw end
                if h.skillWriteMayCommit then
                    h.landSkillWrite = function() h.skillSaves[profile] = raw end
                end
                complete(code, h.skillWriteMayCommit)
            end
        end,
        Write = function(_, profile, key, expected, raw, complete)
            h.transfers[profile] = raw
            complete(0)
        end,
    }
    _MonsterLevelStorage = {
        Read = function(_, _, complete)
            complete(_DocumentCodes:Status(h.levelError), { monsters = { monster_tank = { level = 2 } } })
        end,
    }
    _FactionWarGuard = { WaitSeconds = 10, RetrySeconds = 1, Rosters = {}, Profile = function() return "guard:none" end, IsGuardProfile = function() return false end }
    _FactionWarAttack = { IsResolving = function() return false end, Snapshot = function() return {} end, Stamped = function(_, m) return m end }
    _FactionWarTownDocument = { TownNames = {}, StanceName = function() return "" end }
    _FactionWarLanding = { IsJudging = function() return false end, LoginReadySeconds = 1, WaitWhile = function() return true end, Judge = function() end }
    _FactionWar = { TravelPending = function() return false end, IsTown = function() return false end }
    _AbsentResult = { Standing = function() return "" end, Deliver = function() end }
    _TestBattleService = { ConsumeLobbyReturn = function() return false end }
    _UIToast = { ShowMessage = function(_, msg) table.insert(h.toasts, msg) end }
    _FormationEditSession = { Snapshot = { loadState = "READY", pending = false, saved = { activeSlot = 1 } }, ConfirmKind = "", Busy = function() return false end, Unconfirmed = function() return false end, HasValidActive = function() return true end }
    _FormationLobby = { Render = function() end, Travel = function() end }
    _TimerService = { SetTimerOnce = function() return 1 end, ClearTimer = function() end }

    catalog:OnInitialize()
    assert(catalog:LoadFrom(dataset(SHIPPED.columns, skillRows)), catalog.ErrorMessage)
    _PlayerSkillLoadout:OnBeginPlay()
    _FormationHandoff:OnBeginPlay()
    _MatchQueueLocal:OnBeginPlay()
    _MatchFlow:OnBeginPlay()
    _MatchRuntime:UseRuntime({
        RoomKey = function() return _RoomService.RoomKey end,
        IsInstanceRoom = function() return _RoomService:IsInstanceRoom() end,
        WorldId = function() return "w1" end,
        User = function(_, uid) return users[uid] end,
        Users = function() return { users.alice, users.bob } end,
        Now = function() return h.now end,
        Pause = function() end,
        After = function(_, sec, fn) table.insert(h.timers, { fn = fn }); return #h.timers end,
        CancelTimer = function() end,
        CreateMatchRoom = function(_, key)
            local roomObj = { key = key, moved = {}, IsValid = function() return true end }
            h.createdRooms = h.createdRooms or {}
            h.createdRooms[key] = roomObj
            return roomObj
        end,
        SendReady = function(_, _, _, done) done(true) end,
    })
    _MatchFlow:UseAdapters(_MatchQueueLocal, {
        FindRoom = function(_, key) return h.createdRooms and h.createdRooms[key] or nil end,
        MoveToMatch = function(_, room, uid)
            room.moved[uid] = true
            h.movedUsers = h.movedUsers or {}
            h.movedUsers[uid] = room.key
            return true
        end,
        MoveToLobby = function() return true end,
        MoveToTown = function() return true end,
    })
    _MatchFlow.ReceiveState = function(_, snap, uid)
        table.insert(h.notifications, { uid = uid, snapshot = snap })
        if uid == h.localUser then _MatchFlowInput:Observe(snap) end
    end

    -- Minimal UI stubs for PlayerSkillManagement and MatchFlowInput.
    local function node()
        return { Enable = true, ButtonComponent = { Enable = true }, TextGUIRendererComponent = {},
            SetEnable = function(self, value) self.Enable = value end,
            ConnectEvent = function() return 1 end,
            DisconnectEvent = function() end,
            GetChildByName = function() return nil end }
    end
    _EntityService = { GetEntityByPath = function() return nil end }
    _InputService = node()
    _PlayerSkillManagement.overlay = node()
    h.openButton = node()
    _PlayerSkillManagement.openButton = h.openButton
    _PlayerSkillManagement._T = {}
    _PlayerSkillManagementState:Reset()
    _OverlayCoordinator._T.layers = {}
    _PlayerSkillManagement:OnBeginPlay()
    function _PlayerSkillLoadout:RequestOpen(seq)
        senderUserId = h.localUser
        h.editorPredecessor = seq
        return realRequestOpen(self, seq)
    end
    function _PlayerSkillLoadout:RequestDrop(seq, pred, afterRollback, skillId, dest)
        senderUserId = h.localUser
        h.editorPredecessor = seq
        return realRequestDrop(self, seq, pred, afterRollback, skillId, dest)
    end
    local realRequestQueue = _MatchFlow.RequestQueue
    function _MatchFlow:RequestQueue(cmd)
        senderUserId = h.localUser
        return realRequestQueue(self, cmd)
    end
    local realRequestCancel = _MatchFlow.RequestCancel
    function _MatchFlow:RequestCancel(attempt)
        senderUserId = h.localUser
        return realRequestCancel(self, attempt)
    end
    function _PlayerSkillLoadout:RequestState()
        senderUserId = h.localUser
        return realRequestState(self)
    end
    _PlayerSkillLoadout.ReceiveOpen = function(_, seq, ok, slots, defs, msg, uid)
        if uid == h.localUser then _PlayerSkillManagement:ReceiveOpen(seq, ok, slots, defs, msg) end
    end
    _PlayerSkillLoadout.ReceiveDrop = function(_, seq, ok, slots, msg, reload, unconfirmed, uid)
        if uid == h.localUser then _PlayerSkillManagement:ReceiveDrop(seq, ok, slots, msg, reload, unconfirmed) end
    end
    _PlayerSkillLoadout.ReceiveState = function(_, state, uid)
        if uid == h.localUser then _PlayerSkillManagementState:ReceiveServerState(state) end
    end

    _MatchFlowInput.root = node("MatchRoot")
    _MatchFlowInput.status = node("MatchStatus")
    _MatchFlowInput.action = node("MatchAction")
    _MatchFlowInput:OnBeginPlay()
    _MatchFlowInput._T.panel = node("Match")
    function h.placeSkill(id, slot)
        local edit = assert(_PlayerSkillManagementState:Place(id, slot))
        _PlayerSkillLoadout:RequestDrop(edit.sequence, edit.predecessor, edit.afterRollback, edit.skillId, edit.destination)
    end

    function h.finishSkillWrite()
        local cb = assert(h.pendingSkillWrite, "expected pending skill write")
        h.pendingSkillWrite = nil
        cb()
    end

    return h
end

-- Slice 1: Unconfirmed skill saves block queueing both in UI explanation and on server.
do
    local h = newHarness()
    _PlayerSkillManagement:Open()
    h.placeSkill("skill_field_damage", 2)
    local savingView = _MatchFlowInput:View()
    check(not savingView.enabled and savingView.label == "處理中…" and savingView.text ~= "",
        "UI disables queue and explains waiting while skill save is in flight")
    _MatchFlow:QueueForUser("alice")
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.notifications[#h.notifications].snapshot.reasonCode == "SKILL_LOADOUT_PENDING",
        "server refuses queue while skill save is in flight")

    h.writeSkillError = 1000004
    h.finishSkillWrite()
    h.writeSkillError = 0
    local unconfirmedView = _MatchFlowInput:View()
    check(not unconfirmedView.enabled and unconfirmedView.label == "需確認技能" and unconfirmedView.text ~= "",
        "UI disables queue and explains waiting after unconfirmed timeout")
    _MatchFlow:QueueForUser("alice")
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.notifications[#h.notifications].snapshot.reasonCode == "SKILL_LOADOUT_PENDING",
        "server refuses queue while unconfirmed skill reload is needed")

    -- Reload clears block; storage read error during QueueForUser also refuses cleanly.
    _PlayerSkillManagement:Load()
    check(_MatchFlowInput:View().enabled and _MatchFlowInput:View().label == "開始配對", "reloading skill configuration restores queue availability")
    h.readSkillError = 1000004
    _MatchFlow:QueueForUser("alice")
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.notifications[#h.notifications].snapshot.reasonCode == "SKILL_LOADOUT_READ_FAILED",
        "server refuses queue when confirmed loadout storage read fails")
    h.readSkillError = 0
end

-- Relogging as the same profile cannot queue or overwrite its unresolved save.
do
    local h = newHarness()
    _PlayerSkillManagement:Open()
    h.placeSkill("skill_field_damage", 2)
    check(h.pendingSkillWrite ~= nil, "the original connection submitted an asynchronous write")
    local lobbyMap = h.users.alice.CurrentMap
    _PlayerSkillLoadout:HandleUserLeave({ UserId = "alice" })
    h.users.alice = nil
    h.users.relogin = { Id = "u3", CurrentMapName = "formationlobby", CurrentMap = lobbyMap,
        PlayerComponent = { UserId = "relogin", ProfileCode = "PA" } }
    h.localUser = "relogin"
    _PlayerSkillManagement._T = {}
    _PlayerSkillManagementState:Reset()
    _OverlayCoordinator._T.layers = {}
    _PlayerSkillManagement:OnBeginPlay()
    _PlayerSkillManagement:OnUpdate(0.016)

    local function checkQueueBlocked(message)
        _MatchFlow:QueueForUser("relogin")
        local reason = h.notifications[#h.notifications].snapshot.reasonCode
        check(reason == "SKILL_LOADOUT_PENDING" and h.transfers.PA == nil, message .. " (" .. tostring(reason) .. ")")
    end
    checkQueueBlocked("a new connection cannot queue while the previous connection's write is pending")
    _PlayerSkillManagement:Open()
    checkQueueBlocked("reopening on a new connection cannot replace the active save")

    h.writeSkillError, h.skillWriteMayCommit = 1000004, true
    h.finishSkillWrite()
    h.writeSkillError, h.skillWriteMayCommit, h.readSkillError = 0, false, 1000004
    _PlayerSkillManagement:Load()
    checkQueueBlocked("a failed reload cannot unlock matchmaking")
    h.readSkillError = 0
    _PlayerSkillManagement:Load()
    checkQueueBlocked("even a successful read of the old missing key cannot confirm the timed-out write")

    h.landSkillWrite()
    _PlayerSkillManagement:Load()
    _MatchFlow:QueueForUser("relogin")
    local ticketId = _MatchFlow:TicketIdForUser("relogin")
    check(ticketId ~= "" and table.concat(_FormationHandoff:SkillLoadout(ticketId), ",")
        == ",skill_field_damage,skill_point_knockback,skill_point_damage", "only the late-confirmed save is frozen into the new ticket")
end

-- #166: queue confirmation and the same queue-time skill levels through renewal and requeue.
do
    local h = newHarness()
    h.economy = { PA = _HttpService:JSONEncode({ schema = 1, mesos = 0, settled = {},
        skillLevels = { skill_field_damage = 3, skill_point_damage = 4, unlisted = 9 } }) }
    h.economyLocked = true
    _MatchFlow:QueueForUser("alice")
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.notifications[#h.notifications].snapshot.reasonCode == "SKILL_LEVELS_PENDING",
        "an unresolved economy write refuses queue registration")
    h.economyLocked, h.economyError = false, 1000004
    _MatchFlow:QueueForUser("alice")
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.notifications[#h.notifications].snapshot.reasonCode == "SKILL_LEVELS_READ_FAILED",
        "unavailable economy refuses queue instead of freezing Lv1")
    h.economyError = nil
    _MatchFlow:QueueForUser("alice")
    local phase = _MatchFlow:PlayerFlow("alice").phase
    local id = assert(phase.handoff.id)
    local levels = _FormationHandoff:SkillSnapshot(id).levels
    check(levels.skill_field_damage == 3 and levels.skill_point_damage == 4 and levels.unlisted == nil,
        "ticket contains confirmed levels for equipped skills only")
    local older = _HttpService:JSONDecode(h.transfers.PA).transfer
    older.skillLevels.skill_field_damage = nil
    check(_FormationHandoff:DecodeTransfer(older, _FormationService:GetCatalog()) == nil,
        "present but incomplete level fields are not interpreted as legacy")
    older.skillLevels = nil
    local legacy = _FormationHandoff:DecodeTransfer(older, _FormationService:GetCatalog())
    check(legacy.skillLoadout[1] == "skill_field_damage" and legacy.skillLevels == nil,
        "previous ticket format keeps its slots with no level map")
    levels.skill_field_damage = 9
    h.economy.PA = _HttpService:JSONEncode({ schema = 1, mesos = 0, settled = {}, skillLevels = { skill_field_damage = 5 } })
    _MatchFlow:ResumeRenew("alice", phase, phase.handoff.data.requestId)
    local renewed = _FormationHandoff:SkillSnapshot(id).levels
    check(renewed.skill_field_damage == 3, "renewal and consumer mutation do not change the frozen ticket")
    _MatchFlow:CancelForUser("alice")
    _MatchFlow:QueueForUser("alice")
    local requeued = _FormationHandoff:SkillSnapshot(_MatchFlow:TicketIdForUser("alice")).levels
    check(requeued.skill_field_damage == 5, "cancel then requeue uses the new confirmed level")
end

-- Slice 2: MatchFlow + FormationHandoff lock loadout at queue start, preserve across renew/seal, update on cancel+requeue, allow explicit all-empty & legacy tickets.
do
    local h = newHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_damage", "", "fixture_fifth", "" })
    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "", "", "", "" }) -- explicit all-empty

    -- Alice queues and renews; late storage change cannot replace her locked queue-time loadout.
    _MatchFlow:QueueForUser("alice")
    check(_MatchFlow:StateForUser("alice") == "QUEUED", "alice enters queue with confirmed skill loadout")
    local ticketA1 = _MatchFlow:TicketIdForUser("alice")
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "skill_point_stun", "", "" })
    local phaseA = _MatchFlow:PlayerFlow("alice").phase
    local oldReqId = phaseA.handoff.data.requestId
    _MatchFlow:ResumeRenew("alice", phaseA, oldReqId)
    check(phaseA.handoff.data.requestId ~= oldReqId, "renew updates queue request id")
    check(table.concat(_FormationHandoff:SkillLoadout(ticketA1), ",") == "skill_point_damage,,fixture_fifth,",
        "renew retains the original queue-time loadout instead of reading latest preferences")

    -- Cancel and re-queue picks up Alice's latest confirmed loadout.
    _MatchFlow:CancelForUser("alice")
    check(_MatchFlow:StateForUser("alice") == "IDLE", "alice cancelled cleanly")
    _MatchFlow:QueueForUser("alice")
    local ticketA2 = _MatchFlow:TicketIdForUser("alice")
    check(ticketA2 ~= ticketA1, "re-queue mints a fresh ticket")
    check(table.concat(_FormationHandoff:SkillLoadout(ticketA2), ",") == "skill_field_damage,skill_point_stun,,",
        "re-queue locks updated loadout")

    -- Bob queues with explicit all-empty loadout alongside a valid formation and pairs with Alice; Seal preserves both loadouts.
    _MatchFlow:QueueForUser("bob")
    local ticketB = _MatchFlow:TicketIdForUser("bob")
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "", "", "", "skill_point_knockback" })
    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "", "" })
    check(_FormationHandoff:SkillLoadout(ticketA2) ~= nil and table.concat(_FormationHandoff:SkillLoadout(ticketA2), ",") == "skill_field_damage,skill_point_stun,,",
        "pairing/seal retains Alice's queue-time loadout even if preferences change afterwards")
    local bobLocked = _FormationHandoff:SkillLoadout(ticketB)
    check(bobLocked ~= nil and #bobLocked == 4 and table.concat(bobLocked, ",") == ",,,",
        "explicit all-empty loadout stays 4 empty strings through seal and never falls back to defaults")

    -- Legacy pre-upgrade ticket created without PlayerSkillLoadout opens validly with SkillLoadout == nil and valid Roster.
    local hLegacy = newHarness()
    _MatchFlow:QueueForUser("alice")
    local legacyTicketId = _MatchFlow:TicketIdForUser("alice")
    local legacy = _HttpService:JSONDecode(hLegacy.transfers.PA)
    legacy.transfer.skillLoadout, legacy.transfer.skillLevels = nil, nil
    local legacyTransfer = _HttpService:JSONEncode(legacy)

    local hUpgrade = newHarness()
    hUpgrade.transfers.PA = legacyTransfer
    local openLegacy = _FormationHandoff:OpenForUser("alice")
    check(openLegacy ~= nil and openLegacy.id == legacyTicketId, "legacy pre-upgrade ticket opens validly after upgrade")
    check(_FormationHandoff:Roster(openLegacy.id) ~= nil and _FormationHandoff:SkillLoadout(openLegacy.id) == nil,
        "legacy ticket supplies formation roster with nil SkillLoadout for catalog fallback")
end

-- Slice 3: Queue and battle lock prevent client & server loadout edits, while cancellation restores editing cleanly.
do
    local h = newHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "skill_point_stun", "skill_point_knockback", "skill_point_damage" })
    _PlayerSkillManagement:Open()
    check(h.openButton.ButtonComponent.Enable and _PlayerSkillManagementState:IsOpen(), "skill management starts editable in idle lobby")

    _MatchFlow:QueueForUser("alice")
    local queuedDrop = assert(_PlayerSkillManagementState:Place("skill_point_damage", 1))
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not h.openButton.ButtonComponent.Enable and not _PlayerSkillManagementState:IsOpen(),
        "queueing closes skill overlay and disables entry button")
    _PlayerSkillManagement:Open()
    check(not _PlayerSkillManagementState:IsOpen(), "skill management refuses to open while queued")
    _PlayerSkillLoadout:RequestDrop(queuedDrop.sequence, queuedDrop.predecessor, queuedDrop.afterRollback, queuedDrop.skillId, queuedDrop.destination)
    check(h.pendingSkillWrite == nil and string.find(h.skillSaves.PA, "^1\tskill_field_damage\t"),
        "server rejects direct RequestDrop while player is queued")

    -- Cancelling restores editing; simulated battle map also blocks edits.
    _MatchFlow:CancelForUser("alice")
    _PlayerSkillManagement:OnUpdate(0.016)
    check(h.openButton.ButtonComponent.Enable, "cancelling matchmaking re-enables skill editing")
    _PlayerSkillManagement:Open()
    check(_PlayerSkillManagementState:IsOpen(), "player can reopen skill management after cancel")
    h.placeSkill("skill_field_damage", 2)
    h.finishSkillWrite()
    check(string.find(h.skillSaves.PA, "^1\t\tskill_field_damage\t"), "post-cancel skill drop succeeds cleanly without forced reload")

    -- In match room: both map guard and handoff lock reject edits.
    h.users.alice.CurrentMapName = "matchprobe"
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not h.openButton.Enable and not _PlayerSkillManagementState:IsOpen(), "entering match room hides skill button and closes overlay")
    local confirmed = assert(h.editorPredecessor)
    _PlayerSkillLoadout:RequestDrop(confirmed + 100, confirmed, false, "skill_field_damage", 1)
    check(h.pendingSkillWrite == nil and string.find(h.skillSaves.PA, "^1\t\tskill_field_damage\t"),
        "server rejects skill edit while in battle")
end

-- Slice 4: End-to-end MatchFlow -> FormationHandoff -> MatchedBattle:StartMatch verifies both sides' locked bars without reading internal ticket fields.
do
    local h = newHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_damage", "", "fixture_fifth", "" })
    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "", "skill_point_stun" })

    _MatchFlow:QueueForUser("alice")
    _MatchFlow:QueueForUser("bob")
    check(_MatchFlow:StateForUser("alice") == "IN_ROOM" and _MatchFlow:StateForUser("bob") == "IN_ROOM",
        "both players matched and committed through to IN_ROOM")

    local phaseA = _MatchFlow:PlayerFlow("alice").phase
    local phaseB = _MatchFlow:PlayerFlow("bob").phase
    local matchKey = phaseA.handoff.data.matchKey
    h.users.alice.CurrentMapName = "matchprobe"
    h.users.bob.CurrentMapName = "matchprobe"
    _RoomService = { RoomKey = matchKey, IsInstanceRoom = function() return true end }

    -- Inject minimal room admission -> StartMatch -> BattleSession bar check.
    local battleStub = {
        initialized = nil,
    }
    function battleStub:InitializeMatchedBattle(key, a, b)
        local home, away, homeUnits, awayUnits, homeLoadout, awayLoadout = a.profile,b.profile,a.units,b.units,a.loadout,b.loadout
        self.initialized = { key = key, home = home, away = away, homeUnits = homeUnits, awayUnits = awayUnits,
            homeLoadout = homeLoadout, awayLoadout = awayLoadout }
        return true
    end
    function battleStub:SetMatchHooks() end
    _MatchedBattle._T = {}
    _MatchedBattle:OnBeginPlay()
    _MatchedBattle:StartMatch(battleStub, {
        key = matchKey, home = "PA", away = "PB",
        homeTicket = phaseA.handoff.id, awayTicket = phaseB.handoff.id,
        homeTown = "", awayTown = "", guard = false,
    }, nil)
    check(battleStub.initialized ~= nil and not battleStub.initialized.legacy,
        "MatchedBattle dispatches confirmed personal loadouts into matched BattleSession")
    check(table.concat(battleStub.initialized.homeLoadout, ",") == "skill_point_damage,,fixture_fifth,",
        "MatchedBattle delivers home locked loadout")
    check(table.concat(battleStub.initialized.awayLoadout, ",") == "fixture_fifth,,,skill_point_stun",
        "MatchedBattle delivers away locked loadout")
end

-- Slice 5 (#158 Lobby): Absent cloning, late admission (custom & explicit empty), retained reconnect & relogin Rejoin, and stale ticket immunity.
do
    local function newLobbyRoomStub()
        local stub = { started = nil }
        function stub:InitializeMatchedBattle(key, a, b)
            local home, away, homeUnits, awayUnits, homeLoadout, awayLoadout = a.profile,b.profile,a.units,b.units,a.loadout,b.loadout
            self.started = { key = key, home = home, away = away, homeUnits = homeUnits, awayUnits = awayUnits,
                homeLoadout = homeLoadout, awayLoadout = awayLoadout }
            return true
        end
        function stub:SetMatchHooks() end
        return stub
    end

    -- Subcase A & B: Custom and explicit-empty absent side fails move -> starts absent -> late Recover -> Rendezvous -> Admit preserves locked ticket loadout.
    for _, case in ipairs({
        { slots = { "skill_point_stun", "", "fixture_fifth", "skill_point_knockback" }, expect = "skill_point_stun,,fixture_fifth,skill_point_knockback" },
        { slots = { "", "", "", "" }, expect = ",,," },
    }) do
        local h = newHarness()
        h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "skill_point_damage", "" })
        h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout(case.slots)
        _MatchRuntime:UseRuntime({ RoomKey = function() return _RoomService.RoomKey end, IsInstanceRoom = function() return _RoomService:IsInstanceRoom() end,
            WorldId = function() return "w1" end, MatchMap = function() return { GetComponent = function() return nil end, GetFirstChildComponentByTypeName = function() return nil end } end, User = function(_, u) return h.users[u] end,
            Users = function() return { h.users.alice, h.users.bob } end, Now = function() return h.now end, Pause = function() end,
            After = function(_, _, fn) return 1 end, CancelTimer = function() end,
            CreateMatchRoom = function(_, k)
                local roomObj = { key = k, moved = {}, IsValid = function() return true end }
                h.createdRooms = h.createdRooms or {}
                h.createdRooms[k] = roomObj
                return roomObj
            end, SendReady = function(_, _, _, d) d(true) end })
        local moveFail = true
        local origAd = _MatchFlow:TransferAdapter()
        _MatchFlow:UseAdapters(_MatchQueueLocal, {
            FindRoom = function(s, key) return origAd:FindRoom(key) end,
            MoveToMatch = function(s, room, uid) if uid == "bob" and moveFail then return false end return origAd:MoveToMatch(room, uid) end,
            MoveToLobby = function() return true end,
            MoveToTown = function() return true end,
        })
        _MatchFlow:QueueForUser("alice")
        _MatchFlow:QueueForUser("bob")
        local pA, pB = _MatchFlow:PlayerFlow("alice").phase, _MatchFlow:PlayerFlow("bob").phase
        local matchKey = pA.handoff.data.matchKey
        check(pA.handoff.data.state == "IN_ROOM" and pB.handoff.data.state == "TRANSFER", "#158 Lobby absent Bob held at TRANSFER while Alice IN_ROOM")

        h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "skill_point_damage", "", "" })
        _RoomService = { RoomKey = matchKey, IsInstanceRoom = function() return true end }
        local coord, battle = setmetatable({ _T = {}, Entity = {} }, { __index = _MatchedBattle }), newLobbyRoomStub()
        coord:OnBeginPlay()
        local adm = { key = matchKey, home = "PA", away = "PB", homeTicket = pA.handoff.id, awayTicket = "",
            homeTown = "", awayTown = "", guard = false, absent = "away", absentProfile = "PB", pairing = pA.handoff.data.match }
        coord:HoldForAbsent(battle, adm, { h.users.alice }, false)
        coord:HoldForAbsent(battle, adm, { h.users.alice }, true)
        check(battle.started ~= nil and table.concat(battle.started.awayLoadout, ",") == case.expect,
            "#158 Lobby HoldForAbsent clones absent loadout (" .. case.expect .. ") despite newer prefs")

        h.now = (pB.entryDeadline or h.now) + 1000
        moveFail = false
        _RoomService = { RoomKey = "__main__", IsInstanceRoom = function() return false end }
        check(_MatchFlow:LateEntryOpen("bob", pB), "#158 Lobby LateEntryOpen remains open")
        _MatchFlow:Recover("bob")
        local recB = _MatchFlow:PlayerFlow("bob").phase
        check(recB ~= nil and recB.handoff.data.state == "IN_ROOM" and h.movedUsers.bob == matchKey
            and table.concat(_FormationHandoff:SkillLoadout(recB.handoff.id), ",") == case.expect,
            "#158 Lobby late Bob admits IN_ROOM with original frozen ticket loadout")

        local stale = _HttpService:JSONDecode(h.transfers.PB)
        stale.matchKey = "stale-room"
        stale.transfer.skillLoadout = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "", "" })
        h.transfers.PB = _HttpService:JSONEncode(stale)
        local read = _FormationHandoff:OpenForUser("bob")
        check(read ~= nil and read.data.matchKey == "stale-room" and table.concat(battle.started.awayLoadout, ",") == case.expect,
            "#158 rereading a different ticket cannot alter the room's copied loadout")
    end

    -- Retained reconnect and relogin preserve the IN_ROOM ticket's frozen loadout.
    local hR = newHarness()
    hR.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "skill_point_knockback", "" })
    hR.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_stun", "", "", "" })
    _MatchFlow:QueueForUser("alice")
    _MatchFlow:QueueForUser("bob")
    local pA = _MatchFlow:PlayerFlow("alice").phase
    local matchKey = pA.handoff.data.matchKey
    hR.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "", "" })
    _MatchFlow:Depart("alice", "Disconnect")
    _RoomService = { RoomKey = matchKey, IsInstanceRoom = function() return true end }
    _MatchRuntime:UseRuntime({ RoomKey = function() return _RoomService.RoomKey end, IsInstanceRoom = function() return _RoomService:IsInstanceRoom() end,
        WorldId = function() return "w1" end, MatchMap = function() return { GetComponent = function() return nil end, GetFirstChildComponentByTypeName = function() return nil end } end, User = function(_, u) return hR.users[u] end,
        Users = function() return { hR.users.alice, hR.users.bob } end, Now = function() return hR.now end, Pause = function() end,
        After = function(_, _, fn) return 1 end, CancelTimer = function() end,
        CreateMatchRoom = function(_, k) return hR.createdRooms[k] end, SendReady = function(_, _, _, d) d(true) end })
    _MatchFlow:HandleUserReconnectEvent({ UserId = "alice" })
    check(not _MatchFlow:IsOffline("alice") and _MatchFlow:PlayerFlow("alice").phase.handoff.data.state == "IN_ROOM",
        "#158 Lobby retained reconnect restores ticket IN_ROOM")

    local alice2 = { Id = "u1b", CurrentMapName = "formationlobby", PlayerComponent = { UserId = "alice2", ProfileCode = "PA" } }
    hR.users.alice2 = alice2
    _RoomService = { RoomKey = "__main__", IsInstanceRoom = function() return false end }
    _MatchFlow:Recover("alice2")
    check(hR.movedUsers.alice2 == matchKey and table.concat(_FormationHandoff:SkillLoadout(_MatchFlow:PlayerFlow("alice2").phase.handoff.id), ",") == "fixture_fifth,,skill_point_knockback,",
        "#158 Lobby relogin Rejoin routes to running match and keeps frozen PA loadout")

end

-- Slice 6: Concurrent skill write during Reserve:ReadConfirmed reports SKILL_LOADOUT_PENDING instead of SKILL_LOADOUT_READ_FAILED.
do
    local h = newHarness()
    local realReadConfirmed = _PlayerSkillLoadout.ReadConfirmed
    _PlayerSkillLoadout.ReadConfirmed = function(self, profile, complete)
        _PlayerSkillLoadout._T.profileOperations = _PlayerSkillLoadout._T.profileOperations or {}
        _PlayerSkillLoadout._T.profileOperations[profile] = { busy = true, saves = {} }
        complete(nil, "SKILL_BUSY")
    end
    local ok = _MatchFlow:QueueForUser("alice")
    _PlayerSkillLoadout.ReadConfirmed = realReadConfirmed
    _PlayerSkillLoadout._T.profileOperations = {}
    check(not ok and _MatchFlow:StateForUser("alice") == "IDLE"
        and h.notifications[#h.notifications].snapshot.reasonCode == "SKILL_LOADOUT_PENDING",
        "concurrent save during ReadConfirmed classifies failure as SKILL_LOADOUT_PENDING")
end

print("[VRF][MatchedSkillLoadout] PASS checks=" .. tostring(checks))
