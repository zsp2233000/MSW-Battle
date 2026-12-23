local function fail(msg)
    error(msg, 2)
end

local function assertEqual(actual, expected, msg)
    if actual ~= expected then
        fail((msg or "assertEqual") .. " expected=" .. tostring(expected) .. " actual=" .. tostring(actual))
    end
end

local function assertTrue(cond, msg)
    if not cond then
        fail(msg or "expected truthy")
    end
end

-- Simple deterministic JSON encoder/decoder for Lua tables in local test harness
local function encodeJson(tbl)
    if type(tbl) ~= "table" then
        if type(tbl) == "string" then
            local escaped = tbl:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\t", "\\t"):gsub("\n", "\\n"):gsub("\r", "\\r")
            return '"' .. escaped .. '"'
        end
        return tostring(tbl)
    end
    local parts = {}
    local keys = {}
    for k in pairs(tbl) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
        parts[#parts + 1] = string.format("%q:%s", k, encodeJson(tbl[k]))
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

local function decodeJson(str)
    if type(str) ~= "string" or str == "" then return nil end
    local res = {}
    for k, v in string.gmatch(str, '"([^"]+)":"([^"]*)"') do
        res[k] = v:gsub("\\t", "\t"):gsub("\\n", "\n"):gsub("\\r", "\r"):gsub('\\\\', "\\")
    end
    return res
end

_HttpService = {
    JSONEncode = function(_, tbl) return encodeJson(tbl) end,
    JSONDecode = function(_, str) return decodeJson(str) end,
}

local function makeHarness()
    local sharedData = {}
    local sharedAvailable = true
    local rooms = {}
    local users = {}
    local currentRoomKey = "static-1"
    local isInstanceRoom = false
    local nextTimerId = 0
    local timers = {}
    local moveFailFor = {}
    local roomCreateFail = false
    local afterCreateRoom = nil
    local deliverRoomEvent = true
    local failSharedDelete = false
    local boardAvailable = true
    DateTime = { UtcNow = { Elapsed = 1000 } }
    local gmProfiles = { ["6Y9NGB"] = true }
    local landingJudgements = {}
    local battleResetCount = 0
    local battleInitCount = 0
    local townBoard = {
        nanzih = { owner = "A", strength = 100 },
        zuoying = { owner = "A", strength = 80 },
        gushan = { owner = "B", strength = 60 },
        yancheng = { owner = "B", strength = 100 },
    }
    local userFactions = {
        ["6Y9NGB"] = "A",
        ["GM_B_PROFILE"] = "B",
    }
    local notifications = {}
    local formationSessions = {}
    local skillSaves = {}
    local skillReadError = 0
    local skillWrites = 0
    local recordedLoadouts = {}
    local handoffLocks = {}
    local warEngaged = {}
    local landingJudging = {}
    local matchFlowOffline = {}
    local matchFlowBusy = {}

    _PlayerSkillLoadout:OnBeginPlay()
    _FormationStorage = documentFixture {
        Read = function(_, profile, key, done)
            if skillReadError ~= 0 then
                done(skillReadError, key, nil)
                return
            end
            local raw = skillSaves[profile]
            if raw == nil then
                done(1000002, key, nil)
            else
                done(0, key, raw)
            end
        end,
        Swap = function(_, profile, key, expected, raw, done)
            skillWrites = skillWrites + 1
            skillSaves[profile] = raw
            done(0)
        end,
    }

    local function validSharedKey(key)
        return type(key) == "string" and #key <= 100 and key:match("^[A-Za-z0-9 _%-]+$") ~= nil
    end

    local sharedMem = {
        SetVariableAndWait = function(_, key, val)
            if not validSharedKey(key) then return { Code = SharedMemoryResultCode.BadRequest } end
            if not sharedAvailable then return { Code = SharedMemoryResultCode.Failed } end
            sharedData[key] = val
            return { Code = SharedMemoryResultCode.OK, Info = { Value = val } }
        end,
        GetVariableAndWait = function(_, key)
            if not validSharedKey(key) then return { Code = SharedMemoryResultCode.BadRequest } end
            if not sharedAvailable then return { Code = SharedMemoryResultCode.Failed } end
            local val = sharedData[key]
            if val == nil then return { Code = SharedMemoryResultCode.NotFound } end
            return { Code = SharedMemoryResultCode.OK, Info = { Value = val } }
        end,
        DeleteVariableAndWait = function(_, key)
            if not validSharedKey(key) then return SharedMemoryResultCode.BadRequest end
            if not sharedAvailable or failSharedDelete then return SharedMemoryResultCode.Failed end
            if sharedData[key] == nil then return SharedMemoryResultCode.NotFound end
            sharedData[key] = nil
            return SharedMemoryResultCode.OK
        end,
    }

    local guidSeq = 0
    _UtilLogic = {
        NewGuid = function()
            guidSeq = guidSeq + 1
            return "guid" .. tostring(guidSeq)
        end,
    }

    _RoomService = {
        RoomKey = currentRoomKey,
        StaticRoomKey = "static-1",
        IsInstanceRoom = function() return isInstanceRoom end,
        GetSharedMemory = function(_, name)
            if not sharedAvailable then return SharedMemoryResultCode.Failed, nil end
            return SharedMemoryResultCode.OK, sharedMem
        end,
        CreateInstanceRoom = function(_, key, mapNames, waitSeconds)
            if roomCreateFail then return nil end
            local roomObj = {
                key = key,
                maps = mapNames,
                waitSeconds = waitSeconds,
                users = {},
                valid = true,
                IsValid = function(self) return self.valid end,
                MoveUser = function(self, userId, mapName)
                    if moveFailFor[userId] then return false end
                    self.users[userId] = mapName
                    if users[userId] then users[userId].CurrentMapName = mapName end
                    return true
                end,
            }
            rooms[key] = roomObj
            if afterCreateRoom ~= nil then afterCreateRoom() end
            return roomObj
        end,
        RequestSendEventToRoomAndWait = function(_, evt, targetRoomKey)
            -- Deliver to static TestBattleService when addressed to static room
            if deliverRoomEvent and targetRoomKey == "static-1" then
                _TestBattleService:HandleTestBattleReturnEvent(evt)
            end
            return SendEventRequestResultCode.OK
        end,
    }

    _GMCommandService = {
        IsGM = function(_, profile) return gmProfiles[profile] == true end,
    }

    _UserService = {
        GetUserEntityByUserId = function(_, userId) return users[userId] end,
    }

    _EntityService = {
        GetEntityByPath = function(_, path)
            return nil
        end,
    }

    _TimerService = {
        SetTimerOnce = function(_, fn, delay)
            nextTimerId = nextTimerId + 1
            timers[nextTimerId] = fn
            return nextTimerId
        end,
        ClearTimer = function(_, id)
            timers[id] = nil
        end,
    }

    _FactionWar = {
        TravelPending = function() return false end,
        IsTown = function(_, mapName)
            return mapName == "nanzih" or mapName == "zuoying" or mapName == "gushan" or mapName == "yancheng"
        end,
        ReadFaction = function(_, profile, done)
            done(userFactions[profile])
        end,
    }

    _FactionWarAttack = {
        IsResolving = function(_, userId) return warEngaged[userId] == true end,
    }

    _FormationService = {
        StandbyBusy = function(_, id)
            local record = _FormationService:GetSession(id)
            return not record or record.pending or (record.uncertain and record.loadState ~= "LOADED")
        end,
        GetSession = function(_, userId) return formationSessions[userId] or { pending = false, loadState = "LOADED" } end,
    }

    _FormationSchema = {
        IsLoadConfirmed = function(_, loadState) return loadState == "LOADED" end,
    }

    _FormationHandoff = {
        IsLockedForUser = function(_, userId) return handoffLocks[userId] == true end,
    }

    _AbsentResult = {
        Deliver = function() end,
    }

    _MatchTransfer = {
        MoveToLobby = function(_, userId)
            if moveFailFor["lobby:" .. userId] or moveFailFor[userId] then return false end
            if users[userId] then users[userId].CurrentMapName = "formationlobby" end
            return true
        end,
        MoveToTown = function(_, userId, town)
            if moveFailFor["town:" .. userId] or moveFailFor[userId] then return false end
            if users[userId] then users[userId].CurrentMapName = town end
            return true
        end,
    }

    -- Patch FactionWarLanding runtime helpers
    _FactionWarLanding:OnBeginPlay()
    _FactionWarLanding.IsJudging = function(_, userId) return landingJudging[userId] == true end
    _FactionWarLanding.ReadBoard = function() return boardAvailable and townBoard or nil end
    _FactionWarLanding.Judge = function(_, userId, info)
        landingJudgements[#landingJudgements + 1] = { userId = userId, kind = info.kind, cause = info.cause, owned = info.owned }
    end

    -- Patch MatchFlow cleanly for static vs instance assertions
    _MatchFlow._T = { players = {}, ended = false }
    _MatchFlow.Player = function(_, userId) return users[userId] end
    _MatchFlow.Recover = function() end
    _MatchFlow.AdvancePending = function() end
    _MatchFlow.PublishState = function() end
    _MatchFlow.IsOffline = function(_, userId) return matchFlowOffline[userId] == true end

    _TestBattleService:OnBeginPlay()
    _TestBattleService.NotifyEnterStatus = function(_, status, targetUserId)
        notifications[#notifications + 1] = { userId = targetUserId, status = status }
    end

    local function newBattleRoomInstance(roomKey)
        local battleSession = {
            Phase = "WAITING",
            SessionGeneration = 0,
            PlayerAlive = 0,
            EnemyAlive = 0,
            InitializeTestBattle = function(self)
                battleInitCount = battleInitCount + 1
                self.Phase = "DEPLOYMENT"
                self.PlayerAlive = 0
                self.EnemyAlive = 0
                self.SessionGeneration = self.SessionGeneration + 1
                return true
            end,
            GetDeploymentOptions = function() return {} end,
            IsBattleActive = function(self) return self.Phase == 'BATTLE' end,
            BindSide = function(_, side, profile, slots)
                local copy = {}
                if slots ~= nil then
                    for i = 1, #slots do copy[i] = slots[i] end
                else
                    copy = nil
                end
                table.insert(recordedLoadouts, { profile = profile, slots = copy })
                return true
            end,
            ResetRosterState = function()
                battleResetCount = battleResetCount + 1
            end,
        }
        local roomComp = {
            _T = {},
            Entity = {
                Name = "testbattle",
                GetComponent = function(_, compType)
                    if compType == "script.BattleSession" or compType == "script.PlayerSkillCaster" then return battleSession end
                    return nil
                end,
            },
        }
        for k, v in pairs(TestBattleRoom) do
            roomComp[k] = v
        end
        roomComp._T = {}
        roomComp.MaxSessionReadAttempts = TestBattleRoom.MaxSessionReadAttempts
        roomComp.SharedMemoryName = TestBattleRoom.SharedMemoryName
        roomComp.OwnerUserId = ""
        roomComp.SessionState = ""
        roomComp.OriginMap = ""

        isInstanceRoom = true
        _RoomService.RoomKey = roomKey
        roomComp:OnBeginPlay()
        isInstanceRoom = false
        _RoomService.RoomKey = currentRoomKey

        return roomComp, battleSession
    end

    local function addUser(userId, profile, mapName)
        users[userId] = {
            Name = userId,
            CurrentMapName = mapName,
            PlayerComponent = { ProfileCode = profile, UserId = userId },
        }
    end

    local function rpcAs(userId, fn)
        local prev = senderUserId
        senderUserId = userId
        local ok, err = pcall(fn)
        senderUserId = prev
        if not ok then error(err, 2) end
    end

    return {
        sharedData = sharedData,
        rooms = rooms,
        timers = timers,
        moveFailFor = moveFailFor,
        townBoard = townBoard,
        gmProfiles = gmProfiles,
        userFactions = userFactions,
        formationSessions = formationSessions,
        skillSaves = skillSaves,
        setSkillReadError = function(code) skillReadError = code end,
        getSkillWrites = function() return skillWrites end,
        recordedLoadouts = recordedLoadouts,
        handoffLocks = handoffLocks,
        warEngaged = warEngaged,
        landingJudging = landingJudging,
        matchFlowOffline = matchFlowOffline,
        notifications = notifications,
        landingJudgements = landingJudgements,
        setInstanceMode = function(val, rk)
            isInstanceRoom = val
            _RoomService.RoomKey = rk or currentRoomKey
        end,
        setMatchFlowBusy = function(userId, val)
            _MatchFlow:PlayerFlow(userId).phase = val and { handoff = { id = "t1" } } or nil
        end,
        setRoomCreateFail = function(val) roomCreateFail = val end,
        disableRoomEvents = function() deliverRoomEvent = false end,
        setAfterCreateRoom = function(fn) afterCreateRoom = fn end,
        setSharedDeleteFailure = function(val) failSharedDelete = val end,
        setBoardAvailable = function(val) boardAvailable = val end,
        newBattleRoomInstance = newBattleRoomInstance,
        addUser = addUser,
        rpcAs = rpcAs,
        runTimers = function()
            local copy = {}
            for id, fn in pairs(timers) do copy[id] = fn end
            for id, fn in pairs(copy) do
                timers[id] = nil
                fn()
            end
        end,
        users = users,
    }
end

-- Test 1: Non-GM rejected everywhere and old route absent from static flow
do
    local h = makeHarness()
    h.addUser("u_player", "NON_GM", "formationlobby")
    h.rpcAs("u_player", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "NOT_GM", "non-GM rejected in lobby")
    assertEqual(next(h.rooms), nil, "non-GM creates no room")
    assertEqual(next(h.sharedData), nil, "non-GM writes no shared memory")

    h.addUser("u_player2", "NON_GM", "nanzih")
    h.rpcAs("u_player2", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "NOT_GM", "non-GM rejected in town")
    assertEqual(next(h.rooms), nil, "non-GM town creates no room")
end

-- Test 2: Standby and busy state rejections without mutating state
do
    local h = makeHarness()
    h.addUser("gm_edit", "6Y9NGB", "formationsim")
    h.rpcAs("gm_edit", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_IN_EDITOR", "editor entry rejected")
    assertEqual(h.users.gm_edit.CurrentMapName, "formationsim", "editor unsaved stay unaffected")

    h.addUser("gm_pend", "6Y9NGB", "formationlobby")
    h.formationSessions.gm_pend = { pending = true, loadState = "LOADED" }
    h.rpcAs("gm_pend", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_FORMATION_BUSY", "pending save rejected")

    h.formationSessions.gm_pend = { pending = false, uncertain = "WRITE_TIMEOUT", loadState = "UNCERTAIN" }
    h.rpcAs("gm_pend", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_FORMATION_BUSY", "uncertain formation rejected")
    h.formationSessions.gm_pend = nil

    h.handoffLocks.gm_pend = true
    h.rpcAs("gm_pend", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_MATCH_BUSY", "handoff lock rejected")
    h.handoffLocks.gm_pend = nil

    h.setMatchFlowBusy("gm_pend", true)
    local beforeQueueReject = #h.notifications
    h.rpcAs("gm_pend", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(#h.notifications, beforeQueueReject + 1, "match queue emits notification")
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_MATCH_BUSY", "match queue rejected")
    h.setMatchFlowBusy("gm_pend", false)

    h.warEngaged.gm_pend = true
    h.rpcAs("gm_pend", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_WAR_BUSY", "faction war engaged rejected")
    h.warEngaged.gm_pend = nil

    h.landingJudging.gm_pend = true
    h.rpcAs("gm_pend", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_LANDING_BUSY", "landing judging rejected")
    h.landingJudging.gm_pend = nil

    assertEqual(next(h.rooms), nil, "no room created for any rejected enter")
end

-- Test 3: Two GMs enter simultaneously with strict isolation and intruder ejection
do
    local h = makeHarness()
    h.gmProfiles["GM_TWO"] = true
    h.userFactions["GM_TWO"] = "B"
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.addUser("gm2", "GM_TWO", "zuoying")

    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    h.rpcAs("gm2", function() _TestBattleService:RequestEnterTestBattle() end)

    local roomKeys = {}
    for k in pairs(h.rooms) do roomKeys[#roomKeys + 1] = k end
    assertEqual(#roomKeys, 2, "two independent rooms created")
    assertTrue(roomKeys[1] ~= roomKeys[2], "distinct roomKeys")

    local rk1, rk2 = roomKeys[1], roomKeys[2]
    if h.rooms[rk1].users.gm2 then
        rk1, rk2 = rk2, rk1
    end
    assertEqual(h.rooms[rk1].users.gm1, "testbattle", "gm1 moved to room1")
    assertEqual(h.rooms[rk2].users.gm2, "testbattle", "gm2 moved to room2")

    local room1, bs1 = h.newBattleRoomInstance(rk1)
    local room2, bs2 = h.newBattleRoomInstance(rk2)
    assertEqual(bs1.Phase, "DEPLOYMENT", "room1 battle session DEPLOYMENT")
    assertTrue(bs1.SessionGeneration >= 1, "room1 session generation incremented")
    assertEqual(bs2.Phase, "DEPLOYMENT", "room2 battle session DEPLOYMENT")

    -- Authorized GM1 enters room1
    h.setInstanceMode(true, rk1)
    room1:HandleUserEnterEvent({ UserId = "gm1" })
    assertEqual(room1.OwnerUserId, "gm1", "room1 bound to gm1")
    assertEqual(room1.SessionState, "READY", "room1 ready")

    -- Intruder GM2 enters GM1 room -> ejected without disrupting GM1
    h.addUser("gm2", "GM_TWO", "testbattle")
    room1:HandleUserEnterEvent({ UserId = "gm2" })
    assertEqual(h.users.gm2.CurrentMapName, "formationlobby", "intruder gm2 ejected out of room1")
    room1:HandleUserLeaveEvent({ UserId = "gm2" })
    assertEqual(room1.OwnerUserId, "gm1", "ejected intruder leave does not affect gm1 session")
    assertTrue(h.sharedData["session_" .. rk1] ~= nil, "gm1 shared memory stays alive")

    -- Intruder calling RequestLeave rejected
    h.rpcAs("gm2", function() room1:RequestLeave() end)
    assertEqual(room1.SessionState, "READY", "intruder RequestLeave rejected")
    h.setInstanceMode(false)
end

-- Test 4: Lobby return works once through SharedMemory even without the cross-room event
do
    local h = makeHarness()
    local userId = "maker:6f91e711-00b0-4b06-9371-bab668412ed1"
    h.disableRoomEvents()
    h.addUser(userId, "6Y9NGB", "formationlobby")
    h.rpcAs(userId, function() _TestBattleService:RequestEnterTestBattle() end)
    local rk = next(h.rooms)
    local room1 = h.newBattleRoomInstance(rk)

    h.setInstanceMode(true, rk)
    room1:HandleUserEnterEvent({ UserId = userId })
    h.rpcAs(userId, function() room1:RequestLeave() end)
    h.setInstanceMode(false)

    assertEqual(h.users[userId].CurrentMapName, "formationlobby", "GM moved back to formationlobby")
    assertEqual(h.sharedData["session_" .. rk], nil, "room shared memory reclaimed on leave")

    _MatchFlow:HandleUserEnterEvent({ UserId = userId })
    h.runTimers()
    assertEqual(#h.landingJudgements, 1, "PlaceAtLogin judged arrival once")
    assertEqual(h.landingJudgements[1].owned, true, "lobby return suppresses town redirect")
    assertEqual(next(h.sharedData), nil, "single-use lobby return marker consumed")

    _MatchFlow:PlaceAtLogin(userId, "login")
    assertEqual(h.landingJudgements[#h.landingJudgements].owned, false, "normal login not suppressed")
end

-- Test 5: Town return resolves owned town vs fallen town capital & failed move retry
do
    local h = makeHarness()
    h.addUser("gm1", "6Y9NGB", "zuoying")
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rk = next(h.rooms)
    local room1 = h.newBattleRoomInstance(rk)

    h.setInstanceMode(true, rk)
    room1:HandleUserEnterEvent({ UserId = "gm1" })

    -- Failed MoveToTown leaves session intact so GM can retry
    h.moveFailFor["town:gm1"] = true
    h.rpcAs("gm1", function() room1:RequestLeave() end)
    assertEqual(room1.SessionState, "LEAVE_FAILED", "leave failure surfaces retryable state")
    assertTrue(h.sharedData["session_" .. rk] ~= nil, "failed leave preserves session")

    -- A town that cannot be confirmed still leaves the session retryable.
    h.moveFailFor["town:gm1"] = nil
    h.setBoardAvailable(false)
    h.rpcAs("gm1", function() room1:RequestLeave() end)
    assertEqual(h.users.gm1.CurrentMapName, "testbattle", "unreadable board cannot send GM to unverified town")
    assertEqual(room1.SessionState, "LEAVE_FAILED", "unreadable town landing is retryable")

    -- Town falls to B before retry succeeds.
    h.setBoardAvailable(true)
    h.townBoard.zuoying.owner = "B"
    h.rpcAs("gm1", function() room1:RequestLeave() end)
    assertEqual(h.users.gm1.CurrentMapName, "nanzih", "fallen town returns faction A GM to nanzih")
    assertEqual(h.sharedData["session_" .. rk], nil, "successful retry reclaims session")
    h.setInstanceMode(false)

    -- Faction B GM from gushan while owned stays gushan; when fallen -> yancheng
    h.gmProfiles["GM_B"] = true
    h.userFactions["GM_B"] = "B"
    h.addUser("gmB", "GM_B", "gushan")
    h.rpcAs("gmB", function() _TestBattleService:RequestEnterTestBattle() end)
    local rkB = nil
    for k, r in pairs(h.rooms) do
        if r.users.gmB ~= nil then rkB = k end
    end
    assertTrue(rkB ~= nil and rkB ~= rk, "gmB receives its own distinct room")
    local roomB = h.newBattleRoomInstance(rkB)
    h.setInstanceMode(true, rkB)
    roomB:HandleUserEnterEvent({ UserId = "gmB" })
    h.rpcAs("gmB", function() roomB:RequestLeave() end)
    assertEqual(h.users.gmB.CurrentMapName, "gushan", "owned town returns to gushan")
    h.setInstanceMode(false)
end

-- Test 6: Failed MoveToLobby clears lobbyReturn so later login is not misrouted, and MatchFlow ignores testbattle room
do
    local h = makeHarness()
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rk = next(h.rooms)
    local room1 = h.newBattleRoomInstance(rk)

    h.setInstanceMode(true, rk)
    -- MatchFlow in testbattle room ignores enter/reconnect/recover
    _MatchFlow:HandleUserEnterEvent({ UserId = "gm1" })
    h.runTimers()
    assertEqual(#h.landingJudgements, 0, "MatchFlow ignores testbattle instance room enter")

    room1:HandleUserEnterEvent({ UserId = "gm1" })
    h.moveFailFor["lobby:gm1"] = true
    h.rpcAs("gm1", function() room1:RequestLeave() end)
    assertEqual(room1.SessionState, "LEAVE_FAILED", "lobby move failure surfaces retry")
    assertEqual(h.sharedData["lobbyReturn_676d31"], nil, "failed MoveToLobby clears SharedMemory lobbyReturn")
    assertEqual(_TestBattleService:ConsumeLobbyReturn("gm1"), false, "failed MoveToLobby clears static lobbyReturn")
    h.setInstanceMode(false)
end

-- Test 7: HandleUserEnterEvent before OnBeginPlay & OnUpdate finishes rebuilding BattleSession
do
    local h = makeHarness()
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rk = next(h.rooms)

    local battleRebuilding = true
    local initCalls = 0
    local bsDelayed = {
        Phase = "WAITING",
        SessionGeneration = 0,
        InitializeTestBattle = function(self)
            initCalls = initCalls + 1
            if battleRebuilding then return false end
            self.Phase = "DEPLOYMENT"
            self.SessionGeneration = self.SessionGeneration + 1
            return true
        end,
        GetDeploymentOptions = function() return {} end,
        BindSide = function() return true end,
        ResetRosterState = function() end,
    }
    local earlyRoom = {
        _T = {},
        MaxSessionReadAttempts = TestBattleRoom.MaxSessionReadAttempts,
        SharedMemoryName = TestBattleRoom.SharedMemoryName,
        OwnerUserId = "",
        SessionState = "",
        OriginMap = "",
        Entity = {
            Name = "testbattle",
            GetComponent = function(_, compType)
                if compType == "script.BattleSession" or compType == "script.PlayerSkillCaster" then return bsDelayed end
                return nil
            end,
        },
    }
    for k, v in pairs(TestBattleRoom) do
        if type(v) == "function" then earlyRoom[k] = v end
    end

    -- HandleUserEnterEvent arrives before OnBeginPlay has run
    h.setInstanceMode(true, rk)
    earlyRoom:HandleUserEnterEvent({ UserId = "gm1" })
    assertEqual(earlyRoom.OwnerUserId, "gm1", "HandleUserEnterEvent loads session before OnBeginPlay")
    assertEqual(h.users.gm1.CurrentMapName, "testbattle", "owner GM not falsely ejected")
    assertEqual(bsDelayed.SessionGeneration, 0, "battle still rebuilding during OnBeginPlay/enter")

    -- OnUpdate finishes BattleSession readiness once rebuilding stops
    battleRebuilding = false
    earlyRoom:OnUpdate(0.016)
    assertEqual(bsDelayed.Phase, "DEPLOYMENT", "OnUpdate completes BattleSession readiness")
    assertEqual(bsDelayed.SessionGeneration, 1, "OnUpdate advances SessionGeneration once ready")

    -- Subsequent OnUpdate ticks are idempotent
    earlyRoom:OnUpdate(0.016)
    assertEqual(bsDelayed.SessionGeneration, 1, "subsequent OnUpdate ticks stay idempotent")
    h.setInstanceMode(false)
end

-- A move between otherwise eligible maps while room creation waits cannot change the recorded origin.
do
    local h = makeHarness()
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.setAfterCreateRoom(function() h.users.gm1.CurrentMapName = "nanzih" end)
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.users.gm1.CurrentMapName, "nanzih", "entry cancelled when original standby map changed")
    assertEqual(next(h.sharedData), nil, "cancelled entry releases room metadata")
end

-- A failed deletion cannot let a lobby return marker suppress an ordinary login again.
do
    local h = makeHarness()
    local uid = "gm1"
    h.addUser(uid, "6Y9NGB", "formationlobby")
    h.rpcAs(uid, function() _TestBattleService:RequestEnterTestBattle() end)
    local rk = next(h.rooms)
    local room = h.newBattleRoomInstance(rk)
    h.setInstanceMode(true, rk)
    h.rpcAs(uid, function() room:RequestLeave() end)
    h.setInstanceMode(false)

    h.setSharedDeleteFailure(true)
    assertEqual(_TestBattleService:ConsumeLobbyReturn(uid), true, "first arrival receives exemption")
    assertEqual(_TestBattleService:ConsumeLobbyReturn(uid), false, "second login cannot reuse marker after failed delete")
    h.setSharedDeleteFailure(false)
    assertEqual(_TestBattleService:ConsumeLobbyReturn(uid), false, "retry cleans up; no second exemption")
    assertEqual(h.sharedData["lobbyReturn_676d31"], nil, "retry removes the stale marker")
end

-- A later login cannot consume an abandoned, expired return.
do
    local h = makeHarness()
    local uid = "gm1"
    h.addUser(uid, "6Y9NGB", "formationlobby")
    h.rpcAs(uid, function() _TestBattleService:RequestEnterTestBattle() end)
    local rk = next(h.rooms)
    local room = h.newBattleRoomInstance(rk)
    h.setInstanceMode(true, rk)
    h.rpcAs(uid, function() room:RequestLeave() end)
    h.setInstanceMode(false)

    DateTime.UtcNow.Elapsed = DateTime.UtcNow.Elapsed + 61000
    assertEqual(_TestBattleService:ConsumeLobbyReturn(uid), false, "expired return is not a login exemption")
    assertEqual(next(h.sharedData), nil, "expired return storage cleaned")
end

-- Deployment RPC must fail closed for another GM, for the owner outside this exact map,
-- and once battle starts. An invalid configured side cannot cause a partial start.
do
    local h = makeHarness()
    local owner, other = "gm1", "gm2"
    h.gmProfiles["OTHER_GM"] = true
    h.addUser(owner, "6Y9NGB", "formationlobby")
    h.addUser(other, "OTHER_GM", "testbattle")
    h.rpcAs(owner, function() _TestBattleService:RequestEnterTestBattle() end)
    local key = next(h.rooms)
    local room, battle = h.newBattleRoomInstance(key)
    h.setInstanceMode(true, key)
    local function actor(x)
        return { TransformComponent = { WorldPosition = Vector3(x, 0, 0) },
            GetComponent = function() return { MonsterId = 'tank' } end }
    end
    local left, right = actor(-3), actor(-4)
    battle.GetMonsterProfile = function() return { ModelId = 'battleunit' } end
    _MonsterProgression = { DefaultLevel = 1 }
    local tiles = {
        ToCellPosition = function(_, position) return position end,
        GetTile = function() return { IsCollidable = false } end,
    }
    _FormationMapLayout.ReferenceTiles = function() return tiles end
    battle.DeploymentMaxUnits = 6
    battle.GetRectTileMapComponent = function() return tiles end
    battle.IsDeploymentOpen = function(self) return self.Phase == "DEPLOYMENT" end
    battle.GetLivingUnits = function(_, side) return side == "PLAYER" and { left } or { right } end
    battle.TryStartBattle = function(self)
        self.Phase = "BATTLE"
        return true
    end
    local function start(user)
        h.rpcAs(user, function() room:RequestDeployment("START", "", "", 0, 0, 0, battle.SessionGeneration) end)
    end

    h.users[other].CurrentMap = room.Entity
    start(other)
    start(owner)
    assertEqual(room.DeploymentFeedback, "", "other GM and absent owner cannot request deployment")
    assertEqual(battle.Phase, "DEPLOYMENT", "untrusted callers do not start")

    h.users[owner].CurrentMap = room.Entity
    start(owner)
    assertEqual(room.DeploymentFeedback, "NOT_DEPLOYABLE", "start revalidates even when both teams are present")
    assertEqual(battle.Phase, "DEPLOYMENT", "invalid roster does not start")
    right.TransformComponent.WorldPosition = Vector3(4, 0, 0)
    start(owner)
    assertEqual(battle.Phase, "BATTLE", "owner can start with two valid teams")
    assertEqual(room.DeploymentFeedback, "STARTED", "started reply")
    h.rpcAs(owner, function() room:RequestDeployment("REMOVE", "PLAYER", "", 1, 0, 0, battle.SessionGeneration) end)
    assertEqual(room.DeploymentFeedback, "STARTED", "an in-combat edit is ignored")
end

-- #155: Entry captures confirmed personal skill loadouts without writes, blocks busy/unreadable saves, and propagates defaults or all-empty slots cleanly.
do
    local h = makeHarness()
    local seenRooms = {}
    local function findNewRoom()
        for k in pairs(h.rooms) do
            if not seenRooms[k] then
                seenRooms[k] = true
                return k
            end
        end
        return nil
    end
    h.addUser("gm1", "6Y9NGB", "formationlobby")

    -- In-flight lobby skill save blocks entry.
    _PlayerSkillLoadout._T.sessions = {}
    _PlayerSkillLoadout._T.profileOperations = { ["6Y9NGB"] = { busy = true, saves = {} } }
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_SKILL_BUSY", "in-flight skill save rejects entry")
    assertEqual(next(h.rooms), nil, "busy skill save creates no room")

    -- Timeout / unconfirmed save also blocks entry.
    _PlayerSkillLoadout._T.profileOperations = { ["6Y9NGB"] = { busy = false, saves = {}, needsReload = true } }
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_SKILL_BUSY", "unconfirmed skill save rejects entry")
    _PlayerSkillLoadout._T.profileOperations = {}

    -- Concurrent lobby skill write triggered during ReadConfirmed reports TEST_BATTLE_SKILL_BUSY instead of UNAVAILABLE.
    local realReadConfirmed = _PlayerSkillLoadout.ReadConfirmed
    _PlayerSkillLoadout.ReadConfirmed = function(self, profile, complete)
        _PlayerSkillLoadout._T.profileOperations[profile] = { busy = true, saves = {} }
        complete(nil, "SKILL_BUSY")
    end
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    _PlayerSkillLoadout.ReadConfirmed = realReadConfirmed
    _PlayerSkillLoadout._T.profileOperations = {}
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_SKILL_BUSY",
        "concurrent save during ReadConfirmed reports TEST_BATTLE_SKILL_BUSY instead of UNAVAILABLE")

    -- Read error or corrupt save refuses entry instead of falling back to Defaults.
    h.setSkillReadError(1000004)
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_UNAVAILABLE", "unreadable skill loadout rejects entry")
    assertEqual(next(h.rooms), nil, "unreadable skill loadout creates no room")
    h.setSkillReadError(0)

    h.skillSaves["6Y9NGB"] = "corrupt payload"
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_UNAVAILABLE", "corrupt skill loadout refuses Defaults fallback")
    assertEqual(next(h.rooms), nil, "corrupt skill loadout creates no room")

    -- Intervening confirmed lobby save during room creation cancels entry instead of committing stale slots.
    h.skillSaves["6Y9NGB"] = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "", "skill_point_damage" })
    _PlayerSkillLoadout._T.sessions = {
        gm1 = { busy = false, saves = {}, sequence = 1, record = { raw = h.skillSaves["6Y9NGB"] } },
    }
    h.setAfterCreateRoom(function()
        _PlayerSkillLoadout._T.sessions.gm1.sequence = 2
        _PlayerSkillLoadout._T.sessions.gm1.record.raw = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_stun", "", "", "" })
    end)
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    h.setAfterCreateRoom(nil)
    local staleRk = findNewRoom()
    assertTrue(staleRk ~= nil and h.rooms[staleRk].users.gm1 == nil, "intervening lobby edit cancels MoveUser with stale loadout")
    assertEqual(h.notifications[#h.notifications].status, "TEST_BATTLE_SKILL_BUSY", "intervening edit reports skill busy status")
    _PlayerSkillLoadout._T.sessions = {}

    -- Missing save reads Defaults into room session with zero storage writes.
    h.skillSaves["6Y9NGB"] = nil
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rkDefault = findNewRoom()
    assertTrue(rkDefault ~= nil, "missing loadout enters using Defaults")
    assertEqual(h.getSkillWrites(), 0, "entry read never writes storage")
    h.newBattleRoomInstance(rkDefault)
    assertEqual(#h.recordedLoadouts, 1, "room applies default loadout to BattleSession")
    assertEqual(table.concat(h.recordedLoadouts[1].slots, ","), table.concat(_PlayerSkillLoadout.Defaults, ","), "default loadout applied")

    -- All-empty save passes four blanks cleanly without falling back to Defaults.
    h.skillSaves["6Y9NGB"] = _PlayerSkillLoadout:EncodeLoadout({ "", "", "", "" })
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rkEmpty = findNewRoom()
    assertTrue(rkEmpty ~= nil, "all-empty loadout enters room")
    h.newBattleRoomInstance(rkEmpty)
    assertEqual(#h.recordedLoadouts, 2, "room applies empty loadout to BattleSession")
    assertEqual(table.concat(h.recordedLoadouts[2].slots, ","), ",,,", "all-empty save stays empty")
    assertEqual(h.getSkillWrites(), 0, "all-empty entry read still writes nothing")

    -- Delayed BattleSession readiness still receives the entry loadout once InitializeTestBattle completes.
    h.skillSaves["6Y9NGB"] = _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "skill_point_stun", "skill_field_damage" })
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rkDelayed = findNewRoom()
    assertTrue(rkDelayed ~= nil, "custom loadout room created")
    local rebuilding = true
    local appliedDelayed = nil
    local bsDelayed = {
        Phase = "WAITING",
        SessionGeneration = 0,
        InitializeTestBattle = function(self)
            if rebuilding then return false end
            self.Phase = "DEPLOYMENT"
            self.SessionGeneration = self.SessionGeneration + 1
            return true
        end,
        GetDeploymentOptions = function() return {} end,
        BindSide = function(_, side, profile, slots)
            appliedDelayed = { profile = profile, slots = slots }
            return true
        end,
        ResetRosterState = function() end,
    }
    local earlyRoom = {
        _T = {},
        MaxSessionReadAttempts = TestBattleRoom.MaxSessionReadAttempts,
        SharedMemoryName = TestBattleRoom.SharedMemoryName,
        OwnerUserId = "",
        OwnerProfile = "",
        SessionState = "",
        OriginMap = "",
        Entity = {
            Name = "testbattle",
            GetComponent = function(_, compType)
                if compType == "script.BattleSession" or compType == "script.PlayerSkillCaster" then return bsDelayed end
                return nil
            end,
        },
    }
    for k, v in pairs(TestBattleRoom) do
        if type(v) == "function" then earlyRoom[k] = v end
    end
    h.setInstanceMode(true, rkDelayed)
    earlyRoom:HandleUserEnterEvent({ UserId = "gm1" })
    assertEqual(appliedDelayed, nil, "loadout waits until BattleSession initialization finishes")
    rebuilding = false
    earlyRoom:OnUpdate(0.016)
    assertTrue(appliedDelayed ~= nil and appliedDelayed.profile == "6Y9NGB", "delayed readiness binds entry loadout")
    assertEqual(table.concat(appliedDelayed.slots, ","), "fixture_fifth,,skill_point_stun,skill_field_damage", "delayed loadout keeps reordered order")
    h.setInstanceMode(false)

    -- Leaving a room, editing the loadout in lobby storage, and re-entering picks up the new loadout;
    -- changing storage while inside the first room leaves that room's captured loadout unchanged across resets.
    h.skillSaves["6Y9NGB"] = _PlayerSkillLoadout:EncodeLoadout({ "skill_point_knockback", "skill_field_damage", "", "skill_point_stun" })
    h.addUser("gm1", "6Y9NGB", "formationlobby")
    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rkFirst = findNewRoom()
    assertTrue(rkFirst ~= nil, "first custom room created")
    local beforeLeaveCount = #h.recordedLoadouts
    local roomFirst, bsFirst = h.newBattleRoomInstance(rkFirst)
    assertEqual(#h.recordedLoadouts, beforeLeaveCount + 1)
    assertEqual(table.concat(h.recordedLoadouts[#h.recordedLoadouts].slots, ","), "skill_point_knockback,skill_field_damage,,skill_point_stun")

    -- Mutating storage while staying in roomFirst cannot mutate roomFirst's already-captured entry loadout.
    h.skillSaves["6Y9NGB"] = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "", "skill_point_damage" })
    roomFirst:EnsureBattleReady()
    assertEqual(#h.recordedLoadouts, beforeLeaveCount + 1, "idempotent EnsureBattleReady retains entry loadout without reloading storage")
    assertEqual(bsFirst.SessionGeneration, 1)

    h.setInstanceMode(true, rkFirst)
    roomFirst:HandleUserEnterEvent({ UserId = "gm1" })
    h.rpcAs("gm1", function() roomFirst:RequestLeave() end)
    h.setInstanceMode(false)
    assertEqual(h.users.gm1.CurrentMapName, "formationlobby", "GM returned to lobby after RequestLeave")

    h.rpcAs("gm1", function() _TestBattleService:RequestEnterTestBattle() end)
    local rkSecond = findNewRoom()
    assertTrue(rkSecond ~= nil, "second custom room created after RequestLeave")
    h.newBattleRoomInstance(rkSecond)
    assertEqual(#h.recordedLoadouts, beforeLeaveCount + 2)
    assertEqual(table.concat(h.recordedLoadouts[#h.recordedLoadouts].slots, ","), "skill_field_damage,,,skill_point_damage",
        "re-entering after RequestLeave captures the updated lobby loadout")
end

print("ALL_TEST_BATTLE_RULES_PASSED")
