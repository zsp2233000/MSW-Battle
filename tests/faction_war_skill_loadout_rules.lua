-- #157 Slice 2 rules: Faction War confirmation & queue skill readiness gate, lock across human/guard queues.
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

local sharedEncodedStore = {}
local ORIG = {
    RequestOpen = _PlayerSkillLoadout.RequestOpen,
    RequestDrop = _PlayerSkillLoadout.RequestDrop,
    RequestState = _PlayerSkillLoadout.RequestState,
    RequestSelect = _FactionWarAttack.RequestSelect,
    RequestAttack = _FactionWarAttack.RequestAttack,
    RequestCancel = _MatchFlow.RequestCancel,
}

local function newWarHarness()
    local h = {
        now = 1000,
        serverNow = 1000,
        transfers = {},
        skillSaves = {},
        townBoard = _FactionWarTownDocument:InitialTowns(),
        factions = { PA = "A", PB = "B" },
        readSkillError = 0,
        writeSkillError = 0,
        pendingSkillWrite = nil,
        levelError = 0,
        notifications = {},
        attackResults = {},
        timers = {},
        toasts = {},
        localUser = "alice",
    }
    -- Give gushan vs zuoying an active border: PA in zuoying (A), PB in gushan (B).
    h.townBoard.zuoying.owner = "A"
    h.townBoard.gushan.owner = "B"

    local catalog = _PlayerSkillCatalog
    local fifth = copyRow(SHIPPED.rows[1], {
        SkillId = "fixture_fifth", Slot = "", DisplayName = "第五秘技", Damage = "35", CooldownSeconds = "5", UsesPerMatch = "3",
        CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = ""
    })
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
    log_warning = function() end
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
        GetProfile = function(_, id)
            return { ModelId = "battleunit", MonsterId = id, MonsterName = id, Hp = 300, AttackDamageMin = 10, AttackDamageMax = 10 }
        end,
        ValidateUnits = function(_, units) return units end,
        GetEffectOffset = function() return { x = 0, y = 0 } end,
        IsLoaded = true,
        ErrorMessage = "",
    }

    local lobbyMap = { GetComponent = function(_, name) return name == "script.PlayerSkillCatalog" and catalog or nil end }
    local emptyMap = { GetComponent = function() return nil end, EnabledInHierarchy = true }
    local townMaps = {
        nanzih = { GetComponent = function() return nil end, GetChildByName = function(_, n) return n == "Gate_zuoying" and { EnabledInHierarchy = true } or nil end },
        zuoying = { GetComponent = function() return nil end, GetChildByName = function(_, n) return (n == "Gate_gushan" or n == "Gate_nanzih") and { EnabledInHierarchy = true } or nil end },
        gushan = { GetComponent = function() return nil end, GetChildByName = function(_, n) return (n == "Gate_zuoying" or n == "Gate_yancheng") and { EnabledInHierarchy = true } or nil end },
        yancheng = { GetComponent = function() return nil end, GetChildByName = function(_, n) return n == "Gate_gushan" and { EnabledInHierarchy = true } or nil end },
    }
    local users = {
        alice = { Id = "u1", CurrentMapName = "zuoying", CurrentMap = townMaps.zuoying, Visible = true, PlayerComponent = { UserId = "alice", ProfileCode = "PA" } },
        bob = { Id = "u2", CurrentMapName = "gushan", CurrentMap = townMaps.gushan, Visible = true, PlayerComponent = { UserId = "bob", ProfileCode = "PB" } },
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
            if key == skillStorageKey then
                local raw = h.skillSaves[profile]
                local code = h.readSkillError ~= 0 and h.readSkillError or (raw and 0 or 1000002)
                complete(code, key, code == 0 and raw or nil)
            elseif key == _FormationHandoff.StorageKey then
                local raw = h.transfers[profile]
                complete(raw and 0 or 1000002, key, raw)
            elseif key == _FactionWar.FactionKey then
                local f = h.factions[profile]
                complete(f and 0 or 1000002, key, f)
            end
        end,
        Swap = function(_, profile, key, expected, raw, complete)
            h.pendingSkillWrite = function()
                local code = h.writeSkillError
                if code == 0 then h.skillSaves[profile] = raw end
                complete(code)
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

    _FactionWarTownDocument._T = {}
    _FactionWarTownDocument.Read = function(_, done) done(h.townBoard) end
    _FactionWar._T = {}
    _FactionWarLanding = { IsJudging = function() return false end, LoginReadySeconds = 1, WaitWhile = function() return true end, Judge = function() end, ReadBoard = function() return h.townBoard end }
    _FactionWarUI = {
        AllyTownColor = Color(0.27, 0.5, 0.88, 1),
        EnemyTownColor = Color(0.84, 0.29, 0.24, 1),
        NeutralTownColor = Color(0.62, 0.6, 0.56, 1),
        TownColor = function() return Color(1, 1, 1, 1) end,
        ShowTownStatus = function() end,
        HighlightedTownName = function(_, t) return t end,
        StanceTownName = function(_, t) return t end,
    }
    _AbsentResult = { Standing = function() return "" end, Deliver = function() end }
    _TestBattleService = { ConsumeLobbyReturn = function() return false end }
    _UIToast = { ShowMessage = function(_, msg) table.insert(h.toasts, msg) end }
    _FormationEditSession = { Snapshot = { loadState = "READY", pending = false, saved = { activeSlot = 1 } }, ConfirmKind = "", Busy = function() return false end, Unconfirmed = function() return false end, HasValidActive = function() return true end }
    _FormationLobby = { Render = function() end, Travel = function() end, IsTownPanelOpen = function() return false end }
    _TimerService = { SetTimerOnce = function() return 1 end, ClearTimer = function() end }

    catalog:OnInitialize()
    assert(catalog:LoadFrom(dataset(SHIPPED.columns, skillRows)), catalog.ErrorMessage)
    _PlayerSkillLoadout:OnBeginPlay()
    _FormationHandoff:OnBeginPlay()
    _MatchQueueLocal:OnBeginPlay()
    _MatchFlow:OnBeginPlay()
    _FactionWar:OnBeginPlay()
    _FactionWarAttack:OnBeginPlay()
    _FactionWarMap._T = { viewers = {}, siegeViewers = {}, waiting = {}, reading = false, readStarted = 0, inflight = {}, again = false, signature = "", links = nil }

    _MatchRuntime:UseRuntime({
        RoomKey = function() return _RoomService.RoomKey end,
        IsInstanceRoom = function() return _RoomService:IsInstanceRoom() end,
        WorldId = function() return "w1" end,
        MatchMap = function() return h.activeRoomMap end,
        User = function(_, uid) return users[uid] end,
        Users = function() return { users.alice, users.bob } end,
        Now = function() return h.now end,
        Pause = function() end,
        After = function(_, sec, fn)
            local token = { fn = fn, cancelled = false }
            table.insert(h.timers, token)
            return token
        end,
        CancelTimer = function(_, token) if type(token) == "table" then token.cancelled = true end end,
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

    -- Minimal UI stubs for PlayerSkillManagement, MatchFlowInput, FactionWarMapUI.
    local skillNodes, mapNodes = {}, {}
    local function mkNode(path, x)
        return {
            Name = path, Enable = true,
            UITransformComponent = { x = x or -100, RectSize = Vector2(2, 2), Pivot = Vector2(0.5, 0.5), anchoredPosition = Vector2(0, 0), UIScale = Vector3(1, 1, 1) },
            TextGUIRendererComponent = { Text = "" },
            SpriteGUIRendererComponent = { Color = Color(1, 1, 1, 1) },
            ButtonComponent = { Enable = true },
            Children = { ToTable = function() return {} end },
            SetEnable = function(self, v) self.Enable = v end,
            ConnectEvent = function() return 1 end,
            DisconnectEvent = function() end,
            GetChildByName = function() return nil end,
        }
    end
    for i = 1, 4 do
        skillNodes["Window/Slot" .. i] = mkNode("Window/Slot" .. i, i * 10)
        skillNodes["Window/Slot" .. i .. "/Name"] = mkNode("Window/Slot" .. i .. "/Name")
        skillNodes["Window/Slot" .. i .. "/Icon"] = mkNode("Window/Slot" .. i .. "/Icon")
        skillNodes["Window/Library/Row" .. i] = mkNode("Window/Library/Row" .. i, 100 + i * 10)
        skillNodes["Window/Library/Row" .. i .. "/Name"] = mkNode("Window/Library/Row" .. i .. "/Name")
        skillNodes["Window/Library/Row" .. i .. "/Detail"] = mkNode("Window/Library/Row" .. i .. "/Detail")
        skillNodes["Window/Library/Row" .. i .. "/Badge"] = mkNode("Window/Library/Row" .. i .. "/Badge")
        skillNodes["Window/Library/Row" .. i .. "/Icon"] = mkNode("Window/Library/Row" .. i .. "/Icon")
    end
    skillNodes["Window/Library"] = mkNode("Window/Library", 125)
    skillNodes["Window/Library"].UITransformComponent.RectSize = Vector2(60, 10)
    for _, p in ipairs({ "Overlay", "Input", "Ghost", "Ghost/Icon", "Ghost/Name", "Window/Status", "Window/Count", "Window/Retry" }) do
        skillNodes[p] = mkNode(p, 0)
    end
    skillNodes.Overlay.Enable = false
    for _, p in ipairs({
        "OpenButton", "Overlay", "Confirm", "Confirm/Window", "Confirm/Window/Title", "Confirm/Window/Origin",
        "Confirm/Window/Target", "Confirm/Window/Note", "Confirm/Window/Status", "Confirm/Window/Yes", "Confirm/Window/No",
        "Message", "Message/Window/Text", "Overlay/Window/Side/Header", "Overlay/Window/Side/Notice",
        "Overlay/Window/Side/Faction", "Overlay/Window/Side/Status",
        "Overlay/Window/Map", "Overlay/Window/Map/Content", "Overlay/Window/Map/Input", "Overlay/Window/Map/Content/Places",
    }) do
        mapNodes[p] = mkNode(p, 0)
    end
    mapNodes.Overlay.Enable = false
    mapNodes.Confirm.Enable = false
    mapNodes.Message.Enable = false
    mapNodes["Overlay/Window/Map"].UITransformComponent.RectSize = Vector2(1500, 810)
    mapNodes["Overlay/Window/Map/Content"].UITransformComponent.RectSize = Vector2(740, 810)

    _EntityService = {
        GetEntityByPath = function(_, path)
            if path == "/maps/matchprobe" and h.activeRoomMap ~= nil then return h.activeRoomMap end
            if path == "/maps/formationlobby" then return lobbyMap end
            if townMaps[path:match("^/maps/(.+)$") or ""] then return townMaps[path:match("^/maps/(.+)$")] end
            if path:match("^/ui/SkillManagementGroup/Overlay/") then return skillNodes[path:match("^/ui/SkillManagementGroup/Overlay/(.*)$")] end
            if path:match("^/ui/SkillManagementGroup/") then return skillNodes[path:match("^/ui/SkillManagementGroup/(.*)$")] end
            if path:match("^/ui/WorldMapGroup/") then return mapNodes[path:match("^/ui/WorldMapGroup/(.*)$")] end
            return nil
        end
    }
    _UILogic = { ScreenToLocalUIPosition = function(_, p, frame) return Vector2(p.x - frame.x, p.y) end }
    _InputService = { GetCursorPosition = function() return Vector2(0, 0) end, ConnectEvent = function() return 1 end, DisconnectEvent = function() end }
    local vecMt = { __add = function(a, b) return Vector2(a.x + b.x, a.y + b.y) end }
    Vector2 = function(x, y) return setmetatable({ x = x, y = y }, vecMt) end
    KeyboardKey = { Escape = 27, Mouse1 = 324, M = 77 }
    DataRef = function(r) return r end

    _PlayerSkillManagement.overlay = skillNodes.Overlay
    _PlayerSkillManagement.openButton = mkNode("OpenSkillBtn")
    _PlayerSkillManagement.townButton = mkNode("TownSkillBtn")
    _PlayerSkillManagementState:Reset()
    _OverlayCoordinator._T.layers = {}
    _PlayerSkillManagement:OnBeginPlay()

    _MatchFlowInput.root = mkNode("MatchRoot")
    _MatchFlowInput.status = mkNode("MatchStatus")
    _MatchFlowInput.action = mkNode("MatchAction")
    _MatchFlowInput:OnBeginPlay()
    _MatchFlowInput._T.panel = mkNode("Match")

    _FactionWarMapSession:Reset()
    _FactionWarMapUI:OnBeginPlay()

    function _PlayerSkillLoadout:RequestOpen(seq) senderUserId = h.localUser; return ORIG.RequestOpen(self, seq) end
    function _PlayerSkillLoadout:RequestDrop(seq, pred, afterRollback, skillId, dest) senderUserId = h.localUser; return ORIG.RequestDrop(self, seq, pred, afterRollback, skillId, dest) end
    function _PlayerSkillLoadout:RequestState() senderUserId = h.localUser; return ORIG.RequestState(self) end
    _PlayerSkillLoadout.ReceiveOpen = function(_, seq, ok, slots, defs, msg, uid) if uid == h.localUser then _PlayerSkillManagement:ReceiveOpen(seq, ok, slots, defs, msg) end end
    _PlayerSkillLoadout.ReceiveDrop = function(_, seq, ok, slots, msg, reload, unconfirmed, uid) if uid == h.localUser then _PlayerSkillManagement:ReceiveDrop(seq, ok, slots, msg, reload, unconfirmed) end end
    _PlayerSkillLoadout.ReceiveState = function(_, state, uid) if uid == h.localUser then _PlayerSkillManagementState:ReceiveServerState(state) end end

    function _FactionWarAttack:RequestSelect() senderUserId = h.localUser; return ORIG.RequestSelect(self) end
    function _FactionWarAttack:RequestAttack(target) senderUserId = h.localUser; return ORIG.RequestAttack(self, target) end
    _FactionWarAttack.ReceiveSelect = function(_, town, status, header, targets, board, uid)
        if uid == h.localUser then _FactionWarMapUI:ShowSelect(town, status, header, targets, board) end
    end
    _FactionWarAttack.ReceiveAttackResult = function(_, result, uid)
        table.insert(h.attackResults, { uid = uid, result = result })
        if uid == h.localUser then _FactionWarMapUI:ShowAttackResult(result) end
    end
    function _MatchFlow:RequestCancel(attempt) senderUserId = h.localUser; return ORIG.RequestCancel(self, attempt) end

    function h.finishSkillWrite()
        local cb = assert(h.pendingSkillWrite, "expected pending skill write")
        h.pendingSkillWrite = nil
        cb()
    end
    h.mapNodes = mapNodes
    return h
end

-- Slice 2.1: Skill confirmation gate in town WarNpc -> target selection -> confirm blocks pending/unconfirmed/read failure and unlocks cleanly after reload.
do
    local h = newWarHarness()
    _PlayerSkillManagement:OnUpdate(0.016)
    -- Open skill editor in zuoying, start an in-flight write, close editor while saving.
    _PlayerSkillManagement:Open()
    _PlayerSkillManagement:Grab(1, Vector2(10, 0))
    _PlayerSkillManagement:Release(1, Vector2(30, 0))
    _PlayerSkillManagement:Close()
    check(_PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_PENDING", "saving state observed in town")

    -- Clicking WarNpc still opens target selection normally, then picking target disables Yes / explains skill saving.
    _FactionWarAttack:RequestSelect()
    _FactionWarMapUI:Pick("gushan")
    _FactionWarMapUI:OnUpdate(0.016)
    check(h.mapNodes["Confirm"].Enable, "confirmation popup shows in town")
    check(not h.mapNodes["Confirm/Window/Yes"].ButtonComponent.Enable, "Confirm Yes disabled while skill save is in flight")
    check(h.mapNodes["Confirm/Window/Status"].TextGUIRendererComponent.Text ~= "", "Confirm status explains pending skill save")

    -- Even direct server AttackFor while busy/unconfirmed refuses without queuing.
    _FactionWarAttack:AttackFor("alice", "gushan")
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.attackResults[#h.attackResults].result == "SKILL_LOADOUT_PENDING",
        "server AttackFor refuses while skill save is in flight")

    -- If CAS write fails unconfirmed, Yes stays blocked until player reloads skill management in town.
    h.writeSkillError = 1000004
    h.finishSkillWrite()
    h.writeSkillError = 0
    _FactionWarMapUI:OnUpdate(0.016)
    check(not h.mapNodes["Confirm/Window/Yes"].ButtonComponent.Enable, "Confirm Yes stays disabled on UNCONFIRMED timeout")
    _FactionWarAttack:AttackFor("alice", "gushan")
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.attackResults[#h.attackResults].result == "SKILL_LOADOUT_PENDING",
        "server AttackFor refuses on UNCONFIRMED")

    _FactionWarMapUI:Decline()
    _FactionWarMapUI:Close()
    _PlayerSkillManagement:Open()
    _PlayerSkillManagement:Close()
    check(_PlayerSkillManagementState:Readiness().code == "", "reopening in town clears UNCONFIRMED state")

    -- Storage read error during war queue also fails closed.
    h.readSkillError = 1000004
    _FactionWarAttack:RequestSelect()
    _FactionWarMapUI:Pick("gushan")
    _FactionWarMapUI:OnUpdate(0.016)
    check(h.mapNodes["Confirm/Window/Yes"].ButtonComponent.Enable, "Confirm Yes re-enabled once confirmed")
    _FactionWarMapUI:ConfirmAttack()
    check(_MatchFlow:StateForUser("alice") == "IDLE" and h.notifications[#h.notifications].snapshot.reasonCode == "SKILL_LOADOUT_READ_FAILED",
        "storage read failure during war QueueForWar fails closed cleanly")
    h.readSkillError = 0
end

-- Slice 2.2: Confirmed war queue locks immutable loadout across waiting, Renew, cancel+requeue, and 10s GuardFire -> Seal -> Commit.
do
    local h = newWarHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_damage", "", "fixture_fifth", "" })
    _FactionWarAttack:RequestSelect()
    _FactionWarMapUI:Pick("gushan")
    _FactionWarMapUI:ConfirmAttack()
    check(_MatchFlow:StateForUser("alice") == "QUEUED", "Alice queues for war from zuoying -> gushan")
    local t1 = _MatchFlow:TicketIdForUser("alice")
    check(table.concat(_FormationHandoff:SkillLoadout(t1), ",") == "skill_point_damage,,fixture_fifth,", "war ticket locks Alice's town loadout")

    -- Attempting to open or drop in town while queued is rejected.
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not _PlayerSkillManagement.townButton.ButtonComponent.Enable, "town skill button disabled while queued")
    _PlayerSkillLoadout:RequestDrop(99, 1, false, "skill_field_damage", 1)
    check(h.pendingSkillWrite == nil, "server rejects skill drop while queued in town")

    -- Direct storage edits while waiting cannot mutate ticket loadout across Renew.
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "", "skill_point_stun" })
    local phaseA = _MatchFlow:PlayerFlow("alice").phase
    _MatchFlow:ResumeRenew("alice", phaseA, phaseA.handoff.data.requestId)
    check(table.concat(_FormationHandoff:SkillLoadout(t1), ",") == "skill_point_damage,,fixture_fifth,", "war ticket retains original loadout across Renew")

    -- Cancelling and re-queueing picks up new town edit and waits 10s -> GuardFire -> Seal -> IN_ROOM!
    _MatchFlow:CancelForUser("alice")
    _PlayerSkillManagement:OnUpdate(0.016)
    check(_PlayerSkillManagement.townButton.ButtonComponent.Enable, "cancel re-enables town skill management")
    _FactionWarAttack:RequestSelect()
    _FactionWarMapUI:Pick("gushan")
    _FactionWarMapUI:ConfirmAttack()
    local t2 = _MatchFlow:TicketIdForUser("alice")
    check(t2 ~= t1 and table.concat(_FormationHandoff:SkillLoadout(t2), ",") == "skill_field_damage,,,skill_point_stun", "re-queue captures updated loadout")

    -- Fire the active guard timer -> seals and enters guard room retaining PA's locked loadout.
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_knockback", "", "", "" })
    local guardTimer = _MatchFlow:PlayerFlow("alice").timers.guard.id
    guardTimer.fn()
    check(_MatchFlow:IsGuard(_MatchFlow:PlayerFlow("alice").phase) and _MatchFlow:StateForUser("alice") == "IN_ROOM",
        "10s guard clock seals and commits war ticket into guard match")
    check(table.concat(_FormationHandoff:SkillLoadout(t2), ",") == "skill_field_damage,,,skill_point_stun",
        "guard match seal retains queue-time loadout despite post-queue storage write")
end

-- Helper to mount a simulated matchprobe BattleSession + MatchedBattle and drive real skill bars, inputs, and ticks.
local function mountBattleRoom(h, matchKey)
    local map = { components = {}, Name = "matchprobe" }
    map.CurrentMap = map
    local catalog = setmetatable({ _T = {} }, { __index = _PlayerSkillCatalog })
    catalog:OnInitialize()
    local caster = setmetatable({ _T = {}, Entity = map }, { __index = _PlayerSkillCaster })
    local session = setmetatable({ _T = {}, Entity = map }, { __index = _BattleSession })
    session.RequireMatchedFormations = true
    session.PlayerSkillDataSetName = "SkillData"
    session.EnemyOpeningDelay = 0
    session.CharacterPosition = Vector3(-6.5, 4.2, 0)
    session.PlayerModelId = "battleunit"
    session.EnemyModelId = "battleunit"
    session.Phase = "WAITING"
    session.Result = ""
    session.MatchKey = ""
    session.HomeProfile = ""
    session.AwayProfile = ""
    session.SessionGeneration = 0
    session.PlayerAlive = 0
    session.EnemyAlive = 0
    session._T.units, session._T.deaths = {}, { PLAYER = {}, ENEMY = {} }
    session._T.pendingDamage, session._T.pendingKnockbacks, session._T.eventHistory = {}, {}, {}
    session._T.initialized, session._T.dataReady, session._T.resultEntered = true, true, false
    session._T.monsterCatalog = {
        GetEffectOffset = function() return { x = 0, y = 0 } end,
        GetProfile = function(_, id)
            return { ModelId = "battleunit", MonsterId = id, MonsterName = id, MonsterType = "TANK", Hp = 300,
                AttackDamageMin = 10, AttackDamageMax = 10, HitEffectRUID = "", StandAnimationRUID = "" }
        end,
    }
    local fifth = copyRow(SHIPPED.rows[1], {
        SkillId = "fixture_fifth", Slot = "", DisplayName = "第五秘技", Damage = "35", CooldownSeconds = "5", UsesPerMatch = "3",
        CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = ""
    })
    local skillRows = {}
    for _, row in ipairs(SHIPPED.rows) do table.insert(skillRows, row) end
    table.insert(skillRows, fifth)
    _DataService = {
        GetTable = function(_, name)
            if name == "SkillData" then return dataset(SHIPPED.columns, skillRows) end
            return nil
        end
    }
    _MonsterProgression = { DefaultLevel = 1, IsValidLevel = function(_, lv) return type(lv) == "number" and lv >= 1 end,
        CalculateStats = function(_, profile) return { MaxHp = profile.Hp or 300, AttackDamageMin = 10, AttackDamageMax = 10 } end }
    _MonsterLevelStorage = { Settle = function(_, _, _, _, cb) if cb then cb(true) end end }

    local tiles = {
        ToCellPosition = function(_, p) return { x = math.floor(p.x), y = math.floor(p.y) } end,
        GetTile = function() return { IsCollidable = false } end,
    }
    h.activeRoomMap = map
    map._T = {}
    map.components["script.MonsterCatalog"] = session._T.monsterCatalog
    function map:GetComponent(typeName)
        if typeName == "script.PlayerSkillCatalog" then return catalog end
        if typeName == "script.PlayerSkillCaster" then return caster end
        if typeName == "script.BattleSession" then return session end
        if typeName == "script.MonsterCatalog" or typeName == "MonsterCatalog" then return session._T.monsterCatalog end
        return self.components[typeName]
    end
    function map:AddComponent(typeName) return self:GetComponent(typeName) end
    local rectEntity = { RectTileMapComponent = tiles, GetComponent = function() return tiles end }
    function map:GetChildByName(name)
        if name == "RectTileMap" then return rectEntity end
        return nil
    end

    _SpawnService = {
        SpawnByModelId = function(_, modelId, name, position, parent)
            local entity = { Name = name, Id = name, CurrentMap = parent, TransformComponent = { WorldPosition = { x = position.x, y = position.y, z = 0 }, Scale = Vector3(1, 1, 1) }, HitComponent = { ColliderOffset = { x = 0, y = 0 } } }
            local unit = { Hp = 300, MaxHp = 300, Level = 1, DeploymentOrder = 1, IsDead = false, CombatState = "IDLE", CurrentTargetName = "" }
            function unit:SetMonsterIdentity(id, mname) self.MonsterId = id; self.MonsterName = mname end
            function unit:SetHitEffectOffset() end
            function unit:Configure(faction, mname, cfg) self.Faction = faction; self.MaxHp = cfg.MaxHp; self.Hp = cfg.MaxHp; return true end
            function unit:ConfigurePresentation() end
            function unit:IsAlive() return not self.IsDead and self.Hp > 0 end
            function unit:ApplyResolvedDamage(amount)
                if amount <= 0 or not self:IsAlive() then return end
                self.Hp = math.max(0, self.Hp - amount)
                if self.Hp <= 0 then self.IsDead = true; session:NotifyDeath(entity) end
            end
            function unit:StopForResult() self.CombatState = "RESULT_STOP" end
            local atk = { CaptureHitPolicy = function() return { allowHitStop = true, hitEffectRUID = "", hitEffectOffsetX = 0, hitEffectOffsetY = 0, knockbackDistance = 0 } end, Advance = function() end, Cancel = function() end }
            function entity:AddComponent() end
            function entity:Destroy() end
            function entity:GetComponent(t)
                if t == "script.BattleUnit" then return unit end
                if t == "script.BattleAttackComposition" then return atk end
                if t == "TransformComponent" then return entity.TransformComponent end
                return nil
            end
            return entity
        end
    }
    _RoomService = { RoomKey = matchKey, IsInstanceRoom = function() return true end }
    session:LoadPlayerSkills()
    local coord = setmetatable({ _T = {}, Entity = { CurrentMap = map }, AdmissionFailed = false, WaitDeadline = 0, AdmissionTimeoutSeconds = 30, AbsentLoadGraceSeconds = 2, SettlementWatchSeconds = 10 }, { __index = _MatchedBattle })
    coord:OnBeginPlay()
    function map:GetFirstChildComponentByTypeName(typeName)
        if typeName == "script.MatchedBattle" then return coord end
        return nil
    end
    return map, session, caster, coord
end

-- Slice 3.1: Real-vs-Real Faction War uses locked personal loadouts for both humans and lets each cast only their slots.
do
    local h = newWarHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_damage", "", "fixture_fifth", "" })
    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "", "skill_point_stun" })

    h.localUser = "alice"
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("gushan"); _FactionWarMapUI:ConfirmAttack()
    h.localUser = "bob"
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("zuoying"); _FactionWarMapUI:ConfirmAttack()
    check(_MatchFlow:StateForUser("alice") == "IN_ROOM" and _MatchFlow:StateForUser("bob") == "IN_ROOM", "real war pair reached IN_ROOM")

    local phaseA, phaseB = _MatchFlow:PlayerFlow("alice").phase, _MatchFlow:PlayerFlow("bob").phase
    local matchKey = phaseA.handoff.data.matchKey
    local map, session, caster, coord = mountBattleRoom(h, matchKey)
    h.users.alice.CurrentMapName, h.users.alice.CurrentMap = "matchprobe", map
    h.users.bob.CurrentMapName, h.users.bob.CurrentMap = "matchprobe", map

    coord:StartMatch(session, {
        key = matchKey, home = "PA", away = "PB",
        homeTicket = phaseA.handoff.id, awayTicket = phaseB.handoff.id,
        homeTown = "zuoying", awayTown = "gushan", guard = false,
    }, nil)
    check(session.Phase == "BATTLE", "real-vs-real war match entered BATTLE")

    local barsA = _SkillWireCodec:Decode(session._T.skillCaster:Snapshot(session:ParticipantSide("PA")).definition, "", "")
    local barsB = _SkillWireCodec:Decode(session._T.skillCaster:Snapshot(session:ParticipantSide("PB")).definition, "", "")
    check(barsA[1] ~= nil and barsA[2] == nil and barsA[3] ~= nil and barsA[4] == nil, "Alice sees her slots 1 and 3")
    check(barsB[1] ~= nil and barsB[2] == nil and barsB[3] == nil and barsB[4] ~= nil, "Bob sees his slots 1 and 4")
    local hudA = projectSkillBar(session._T.skillCaster:Snapshot(session:ParticipantSide("PA")).definition, session._T.skillCaster:Snapshot(session:ParticipantSide("PA")).details, "", h.serverNow)
    local hudB = projectSkillBar(session._T.skillCaster:Snapshot(session:ParticipantSide("PB")).definition, session._T.skillCaster:Snapshot(session:ParticipantSide("PB")).details, "", h.serverNow)
    check(hudA[1].name == "高空箭" and not hudA[2].hasSkill and hudA[3].name == "第五秘技" and not hudA[4].hasSkill, "HUD projection matches Alice slots")
    check(hudB[1].name == "第五秘技" and not hudB[2].hasSkill and not hudB[3].hasSkill and hudB[4].name == "震盪衝擊", "HUD projection matches Bob slots")

    check(session._T.skillCaster:TryCastSkillForUser("alice", 2).reason == "NO_SKILL", "Alice empty slot 2 refuses NO_SKILL")
    check(session._T.skillCaster:TryCastSkillForUser("alice", 3).accepted, "Alice casts slot 3 (fixture_fifth)")
    check(session._T.skillCaster:TryCastSkillForUser("bob", 3).reason == "NO_SKILL", "Bob empty slot 3 refuses NO_SKILL")
    check(session._T.skillCaster:TryCastSkillForUser("bob", 1).accepted, "Bob casts slot 1 (fixture_fifth)")
    h.serverNow = h.serverNow + 2
    session:StepSimulation(2.0)
    check(session._T.skillCaster:TryCastSkillForUser("alice", 1, { x = 7, y = 0 }).accepted, "Alice casts slot 1 POINT skill")
    check(session._T.skillCaster:TryCastSkillForUser("bob", 4, { x = -7, y = 0 }).accepted, "Bob casts slot 4 POINT stun")
end

-- Slice 3.2: Guard Faction War honors human loadout (custom, explicit empty, legacy) and gives guard:town NO skills.
do
    -- Subcase A: custom human loadout + guard:gushan
    local h = newWarHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "skill_point_stun", "" })
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("gushan"); _FactionWarMapUI:ConfirmAttack()
    local phaseA = _MatchFlow:PlayerFlow("alice").phase
    _MatchFlow:PlayerFlow("alice").timers.guard.id.fn()
    local matchKey = phaseA.handoff.data.matchKey
    local map, session, caster, coord = mountBattleRoom(h, matchKey)
    h.users.alice.CurrentMapName, h.users.alice.CurrentMap = "matchprobe", map

    coord:StartMatch(session, {
        key = matchKey, home = "PA", away = "guard:gushan",
        homeTicket = phaseA.handoff.id, awayTicket = "",
        homeTown = "zuoying", awayTown = "gushan", guard = true,
    }, nil)
    check(session.Phase == "BATTLE", "guard war starts battle")
    check(session._T.skillCaster:TryCastSkillForUser("alice", 1).accepted, "human casts own slot 1 against guard")
    check(session._T.skillCaster:TryCastSkillForUser("alice", 2).reason == "NO_SKILL", "human unequipped slot refused against guard")
    check(session._T.skillCaster:Snapshot(session:ParticipantSide("guard:gushan")).definition == "", "guard profile has empty SkillBarDefinition")
    for s = 1, 4 do
        check(caster:GetStatus("guard:gushan", s) == nil, "guard slot " .. s .. " has nil status")
        check(caster:CastForParticipant({ profile = "guard:gushan", side = "ENEMY" }, s, nil).reason == "NO_SKILL", "guard cannot cast slot " .. s)
    end

    -- Subcase B: explicit all-empty human loadout + guard
    local hEmpty = newWarHarness()
    hEmpty.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "", "", "", "" })
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("gushan"); _FactionWarMapUI:ConfirmAttack()
    local phaseEmpty = _MatchFlow:PlayerFlow("alice").phase
    _MatchFlow:PlayerFlow("alice").timers.guard.id.fn()
    local keyEmpty = phaseEmpty.handoff.data.matchKey
    local mapE, sessE, casterE, coordE = mountBattleRoom(hEmpty, keyEmpty)
    hEmpty.users.alice.CurrentMapName, hEmpty.users.alice.CurrentMap = "matchprobe", mapE
    coordE:StartMatch(sessE, {
        key = keyEmpty, home = "PA", away = "guard:gushan",
        homeTicket = phaseEmpty.handoff.id, awayTicket = "",
        homeTown = "zuoying", awayTown = "gushan", guard = true,
    }, nil)
    check(sessE._T.skillCaster:Snapshot(sessE:ParticipantSide("PA")).definition == "", "explicit empty human keeps empty skill bar in guard war")
    check(sessE._T.skillCaster:TryCastSkillForUser("alice", 1).reason == "NO_SKILL", "explicit empty human refuses cast")
    check(sessE._T.skillCaster:Snapshot(sessE:ParticipantSide("guard:gushan")).definition == "", "guard keeps empty skill bar")

    -- Subcase C: legacy pre-upgrade human ticket (skillLoadout == nil) + guard -> human defaults, guard STILL empty!
    local hLegacy = newWarHarness()
    _MatchFlow:QueueForWar("alice", "zuoying", "gushan")
    local legacyPhase = _MatchFlow:PlayerFlow("alice").phase
    _MatchFlow:PlayerFlow("alice").timers.guard.id.fn()
    -- Reopen the same sealed guard pairing from its pre-upgrade envelope.
    local legacy = _HttpService:JSONDecode(hLegacy.transfers.PA)
    legacy.transfer.skillLoadout = nil
    hLegacy.transfers.PA = _HttpService:JSONEncode(legacy)
    local reopened = _FormationHandoff:Read("PA")
    check(reopened and reopened.id == legacyPhase.handoff.id and not _FormationHandoff:SkillLoadout(reopened.id),
        "legacy guard admission has no saved loadout")
    local legacyKey = legacyPhase.handoff.data.matchKey
    local mapL, sessL, casterL, coordL = mountBattleRoom(hLegacy, legacyKey)
    hLegacy.users.alice.CurrentMapName, hLegacy.users.alice.CurrentMap = "matchprobe", mapL
    coordL:StartMatch(sessL, {
        key = legacyKey, home = "PA", away = "guard:gushan",
        homeTicket = legacyPhase.handoff.id, awayTicket = "",
        homeTown = "zuoying", awayTown = "gushan", guard = true,
    }, nil)
    local decodedL = _SkillWireCodec:Decode(sessL._T.skillCaster:Snapshot(sessL:ParticipantSide("PA")).definition, "", "")
    check(decodedL[1] ~= nil and decodedL[2] ~= nil and decodedL[3] ~= nil and decodedL[4] ~= nil, "legacy human ticket in guard war uses catalog defaults")
    check(sessL._T.skillCaster:Snapshot(sessL:ParticipantSide("guard:gushan")).definition == "", "guard in legacy human war STILL has no player skills")
    check(casterL:CastForParticipant({ profile = "guard:gushan", side = "ENEMY" }, 1, nil).reason == "NO_SKILL", "guard cannot cast defaults even when human is legacy")
end

-- Slice 3.3: Absent human side never lets anyone cast while absent, and late arrival uses absent human's locked ticket loadout.
do
    local h = newWarHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "", "" })
    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_stun", "", "", "" })

    h.localUser = "alice"
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("gushan"); _FactionWarMapUI:ConfirmAttack()
    h.localUser = "bob"
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("zuoying"); _FactionWarMapUI:ConfirmAttack()

    local phaseA = _MatchFlow:PlayerFlow("alice").phase
    local phaseB = _MatchFlow:PlayerFlow("bob").phase
    local matchKey = phaseA.handoff.data.matchKey
    local map, session, caster, coord = mountBattleRoom(h, matchKey)

    -- Alice enters room; Bob stays in gushan (absent).
    h.users.alice.CurrentMapName, h.users.alice.CurrentMap = "matchprobe", map
    local admission = {
        key = matchKey, home = "PA", away = "PB",
        homeTicket = phaseA.handoff.id, awayTicket = "",
        homeTown = "zuoying", awayTown = "gushan", guard = false,
        absent = "away", absentProfile = "PB",
        pairing = phaseA.handoff.data.match,
    }
    coord:HoldForAbsent(session, admission, { h.users.alice }, true)
    check(session.Phase == "BATTLE", "absent-opponent war starts after timeout")
    -- While Bob is outside matchprobe: nobody can cast Bob's skills, and Alice casts only her own slot 1.
    check(session._T.skillCaster:TryCastSkillForUser("bob", 1).reason == "NOT_PARTICIPANT", "absent Bob cannot cast outside matchprobe")
    check(session._T.skillCaster:TryCastSkillForUser("alice", 1).accepted, "present Alice casts her locked slot 1")
    check(session._T.skillCaster:TryCastSkillForUser("alice", 2).reason == "NO_SKILL", "present Alice cannot cast empty slot 2")

    -- Bob arrives LATE in matchprobe: must receive his sealed ticket loadout (slot 1 skill_point_stun only, NOT defaults!).
    h.users.bob.CurrentMapName, h.users.bob.CurrentMap = "matchprobe", map
    local bobBars = _SkillWireCodec:Decode(session._T.skillCaster:Snapshot(session:ParticipantSide("PB")).definition, "", "")
    check(bobBars[1] ~= nil and bobBars[2] == nil and bobBars[3] == nil and bobBars[4] == nil, "late-arriving Bob sees ONLY his locked slot 1, not default 4 skills")
    check(session._T.skillCaster:TryCastSkillForUser("bob", 2).reason == "NO_SKILL", "late-arriving Bob cannot cast unequipped slot 2")
    check(session._T.skillCaster:TryCastSkillForUser("bob", 1, { x = -7, y = 0 }).accepted, "late-arriving Bob casts his locked slot 1")
end

-- Slice 3.4: Absent human with explicit all-empty loadout arrives late -> stays all-empty instead of default 4 skills.
do
    local h = newWarHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "", "" })
    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "", "", "", "" })

    h.localUser = "alice"
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("gushan"); _FactionWarMapUI:ConfirmAttack()
    h.localUser = "bob"
    _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("zuoying"); _FactionWarMapUI:ConfirmAttack()

    local phaseA = _MatchFlow:PlayerFlow("alice").phase
    local matchKey = phaseA.handoff.data.matchKey
    local map, session, caster, coord = mountBattleRoom(h, matchKey)
    h.users.alice.CurrentMapName, h.users.alice.CurrentMap = "matchprobe", map
    coord:HoldForAbsent(session, {
        key = matchKey, home = "PA", away = "PB",
        homeTicket = phaseA.handoff.id, awayTicket = "",
        homeTown = "zuoying", awayTown = "gushan", guard = false,
        absent = "away", absentProfile = "PB",
        pairing = phaseA.handoff.data.match,
    }, { h.users.alice }, true)
    h.users.bob.CurrentMapName, h.users.bob.CurrentMap = "matchprobe", map
    check(session._T.skillCaster:Snapshot(session:ParticipantSide("PB")).definition == "", "explicit all-empty absent Bob keeps empty bar on late arrival")
    for s = 1, 4 do
        check(session._T.skillCaster:TryCastSkillForUser("bob", s).reason == "NO_SKILL", "explicit all-empty late arrival refuses slot " .. s)
    end
end

-- #158: Late entry and both reconnect paths preserve the same war battle's skills and cooldowns.
do
    local h = newWarHarness()
    h.skillSaves.PA = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "skill_point_knockback", "" })
    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_stun", "", "", "" })
    local moveFailBob = true
    local origTransfer = _MatchFlow:TransferAdapter()
    _MatchFlow:UseAdapters(_MatchQueueLocal, {
        FindRoom = function(_, k) return origTransfer:FindRoom(k) end,
        MoveToMatch = function(_, r, u) if u == "bob" and moveFailBob then return false end return origTransfer:MoveToMatch(r, u) end,
        MoveToLobby = function() return true end,
        MoveToTown = function() return true end,
    })

    h.localUser = "alice"; _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("gushan"); _FactionWarMapUI:ConfirmAttack()
    h.localUser = "bob"; _FactionWarAttack:RequestSelect(); _FactionWarMapUI:Pick("zuoying"); _FactionWarMapUI:ConfirmAttack()
    local phaseA, phaseB = _MatchFlow:PlayerFlow("alice").phase, _MatchFlow:PlayerFlow("bob").phase
    local matchKey = phaseA.handoff.data.matchKey
    check(phaseB.handoff.data.state == "TRANSFER", "#158 war absent Bob stays TRANSFER in gushan")

    h.skillSaves.PB = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "skill_point_damage", "", "" })
    local map, session, _, coord = mountBattleRoom(h, matchKey)
    h.users.alice.CurrentMapName, h.users.alice.CurrentMap = "matchprobe", map
    coord:HoldForAbsent(session, {
        key = matchKey, home = "PA", away = "PB", homeTicket = phaseA.handoff.id, awayTicket = "",
        homeTown = "zuoying", awayTown = "gushan", guard = false, absent = "away", absentProfile = "PB", pairing = phaseA.handoff.data.match,
    }, { h.users.alice }, true)
    check(session.Phase == "BATTLE" and session._T.skillCaster:TryCastSkillForUser("bob", 1).reason == "NOT_PARTICIPANT", "#158 war absent Bob cannot cast before entering")

    -- Bob enters late via Recover -> LateEntryOpen -> Rendezvous -> Admit and gets frozen slot 1 only.
    h.now = (phaseB.entryDeadline or h.now) + 1000
    moveFailBob = false
    _RoomService = { RoomKey = "__main__", IsInstanceRoom = function() return false end }
    check(_MatchFlow:LateEntryOpen("bob", phaseB), "#158 war LateEntryOpen open")
    _MatchFlow:Recover("bob")
    h.users.bob.CurrentMapName, h.users.bob.CurrentMap = "matchprobe", map
    _RoomService = { RoomKey = matchKey, IsInstanceRoom = function() return true end }
    check(_MatchFlow:PlayerFlow("bob").phase.handoff.data.state == "IN_ROOM" and session._T.skillCaster:TryCastSkillForUser("bob", 1, { x = -7, y = 0 }).accepted
        and session._T.skillCaster:TryCastSkillForUser("bob", 2).reason == "NO_SKILL", "#158 late war Bob casts frozen slot 1 and rejects empty slot 2")

    -- Retained reconnect + relogin Rejoin continue single-clock charges & cooldowns for Alice.
    local cap, prevLog = {}, log
    log = function(m) table.insert(cap, tostring(m)) end
    check(session._T.skillCaster:TryCastSkillForUser("alice", 1).accepted, "#158 war Alice casts slot 1")
    h.serverNow = h.serverNow + 0.2; session:StepSimulation(0.2)
    _MatchFlow:Depart("alice", "Disconnect")
    check(session._T.skillCaster:TryCastSkillForUser("alice", 3).reason == "NOT_PARTICIPANT", "#158 offline war Alice rejects cast")
    check(session._T.skillCaster:BindSide("PLAYER", "PA", { "skill_field_damage", "", "", "" }) == false, "#158 war active battle locks SetPlayerLoadout")
    _MatchFlow:HandleUserReconnectEvent({ UserId = "alice" })
    coord:HandleResultReconnect({ UserId = "alice" })
    check(session._T.skillCaster:TryCastSkillForUser("alice", 3, { x = 0, y = 0 }).reason == "SHARED_COOLDOWN", "#158 retained war reconnect keeps shared GCD")

    local alice2 = { Id = "u1b", CurrentMapName = "zuoying", CurrentMap = map, Visible = true, PlayerComponent = { UserId = "alice2", ProfileCode = "PA" } }
    h.users.alice2 = alice2
    _RoomService = { RoomKey = "__main__", IsInstanceRoom = function() return false end }
    _MatchFlow:Recover("alice2")
    alice2.CurrentMapName, alice2.CurrentMap = "matchprobe", map
    _RoomService = { RoomKey = matchKey, IsInstanceRoom = function() return true end }
    check(h.movedUsers.alice2 == matchKey and session._T.skillCaster:TryCastSkillForUser("alice2", 1).reason == "SHARED_COOLDOWN",
        "#158 war relogin Rejoin routes back and enforces remaining shared GCD")
    h.serverNow = h.serverNow + 0.9; session:StepSimulation(0.9)
    check(session._T.skillCaster:TryCastSkillForUser("alice2", 1).reason == "SKILL_COOLDOWN",
        "#158 war relogin enforces remaining own CD after shared GCD clears")
    check(session._T.skillCaster:TryCastSkillForUser("alice2", 3, { x = 0, y = 0 }).accepted, "#158 war relogin slot 3 casts after shared GCD")
    h.serverNow = h.serverNow + 4.0; session:StepSimulation(4.0)
    check(session._T.skillCaster:TryCastSkillForUser("alice2", 1).accepted, "#158 war relogin slot 1 casts after original 5s CD")

    local sawResume = false
    for _, line in ipairs(cap) do
        if string.find(line, "[VRF][PlayerSkill] RESUME profile=PA", 1, true) then sawResume = true break end
    end
    check(sawResume, "#158 war HandleResultReconnect emits [VRF][PlayerSkill] RESUME")
    log = prevLog
end

print("[VRF][FactionWarSkillLoadout] ALL PASS checks=" .. tostring(checks))
