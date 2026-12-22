-- Offline integration rules for MatchedBattle mesos settlement, receipts, reconnect, UI rendering, and FactionWar town balance (#161).
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

SendEventRequestResultCode = { OK = 0 }
PlayerEconomyUpdatedEvent = function() return { ProfileCode = "" } end
_WorldInstanceService = {
    RequestSendEventToAllWorldInstancesAsync = function(_, _, cb) if cb ~= nil then cb(0) end end,
}

local timers, nextTimer = {}, 0
_TimerService = {
    SetTimerOnce = function(_, fn, _) nextTimer = nextTimer + 1; timers[nextTimer] = fn; return nextTimer end,
    ClearTimer = function(_, id) timers[id] = nil end,
}
Environment = { IsMakerPlay = function() return true end, IsPublishedPlay = function() return false end }
isvalid = function(v) return v ~= nil end
log = function() end
log_error = function() end
DateTime = { UtcNow = { Elapsed = 1000 } }

local xpSettles = {}
_MonsterLevelStorage = {
    Settle = function(_, profile, matchId, deaths)
        table.insert(xpSettles, { profile = profile, matchId = matchId, deaths = deaths })
        return { profile = profile, matchId = matchId, status = "SAVED", monsters = {}, levels = {}, deaths = deaths }
    end,
    Finish = function() end,
}
_MonsterProgression = { RequiredExperience = function() return 1 end, CalculateStats = function() return nil end }
_FactionWarGuard = {
    IsGuardProfile = function(_, profile) return string.sub(profile or "", 1, 6) == "guard:" end,
    Roster = function() return {} end,
}
_FactionWarTownDocument = {
    IsTown = function(_, name) return name == "nanzih" or name == "zuoying" or name == "gushan" or name == "yancheng" end,
    Summarize = function() return { status = "EXPIRED", destination = "" } end,
    Read = function(_, cb) cb({ zuoying = { owner = "A", strength = 80 }, gushan = { owner = "B", strength = 90 } }) end,
}
_FactionWarLanding = { Judge = function() end }
_AbsentResult = { Compose = function(_, kind, matchKey, result, receipt) return { kind = kind, id = matchKey, result = result, war = receipt } end,
    Write = function(_, _, _, cb) cb(true) end, Announce = function() end, Clear = function() end }
_FormationHandoff = { Roster = function() return {} end, SkillSnapshot = function() return { loadout = { "", "", "", "" } } end }

local function resetBackend()
    timers = {}
    _StorageFaults._T = {}
    local backend = _MemoryDocumentStorage:Create()
    _FormationStorage._T = {}
    _FormationStorage:UseBackend(backend)
    return backend
end

local function makePlayer(userId, profile, map, mapName)
    return { CurrentMap = map, CurrentMapName = mapName, PlayerComponent = { UserId = userId, ProfileCode = profile } }
end

local function makeRoom(opts)
    local battle = {
        Phase = "WAITING",
        MatchKey = opts.matchKey,
        HomeProfile = opts.home,
        AwayProfile = opts.away,
    }
    local map = {
        GetComponent = function(_, name)
            if name == "script.BattleSession" then return battle end
            return nil
        end,
    }
    local users = {}
    for _, u in ipairs(opts.users or {}) do
        u.CurrentMap = map
        table.insert(users, u)
    end
    local sentMesos = {}
    local sentXp = {}
    local resultHook = nil
    function battle:SetMatchHooks(_, onResult) resultHook = onResult end
    function battle:InitializeMatchedBattle(key, homeSide, awaySide)
        self.MatchKey = key
        self.HomeProfile = homeSide.profile
        self.AwayProfile = awaySide.profile
        self.Phase = "BATTLE"
        return true
    end
    function battle:ParticipantSide(profile)
        if profile == self.HomeProfile then return "PLAYER" end
        if profile == self.AwayProfile then return "ENEMY" end
        return ""
    end
    function battle:IsBattleActive() return self.Phase == "BATTLE" end
    function battle:AbortBattle() self.Phase = "ABORTED" end
    function battle:ResultForProfile(profile)
        if opts.result == "DRAW" then return "DRAW" end
        if profile == self.HomeProfile then return opts.result end
        if profile == self.AwayProfile then return opts.result == "WIN" and "LOSE" or "WIN" end
        return ""
    end
    function battle:ResultReport()
        if self.Phase ~= "RESULT" then return nil end
        return { result = opts.result, deaths = { PLAYER = opts.playerDeaths, ENEMY = opts.enemyDeaths }, roster = { PLAYER = {}, ENEMY = {} } }
    end

    _RoomService = { RoomKey = opts.matchKey, StaticRoomKey = "__main__", IsInstanceRoom = function() return true end,
        RequestSendEventToRoomAsync = function(_, _, _, cb) if cb ~= nil then cb(0) end end }
    _UserService = {
        UserEntities = setmetatable({ Values = users, ContainsKey = function() return false end }, {
            __index = function(_, key) if key == "Count" then return #users end end,
        }),
        GetUserEntityByUserId = function(_, id)
            for _, u in ipairs(users) do if u.PlayerComponent.UserId == id then return u end end
            return nil
        end,
    }
    _MatchFlow = {
        RoomBattleAdmission = function()
            return {
                key = opts.matchKey, home = opts.home, away = opts.away,
                guard = opts.guard == true, homeTown = opts.homeTown or "", awayTown = opts.awayTown or "",
                homeTicket = "t-home", awayTicket = opts.guard and "" or "t-away",
            }
        end,
        PublishState = function() end,
        IsOffline = function() return false end,
        Player = function(_, id)
            for _, u in ipairs(users) do if u.PlayerComponent.UserId == id then return u end end
            return nil
        end,
    }
    _FactionWarAttack = {
        Settle = function(_, _, _, _, _, _, cb)
            cb("EXPIRED", "", { status = opts.warStatus or "EXPIRED" })
        end,
    }
    local match = setmetatable({ _T = {}, Entity = { CurrentMap = map } }, { __index = _MatchedBattle })
    function match:ReceiveExperienceResult(receipt, userId) table.insert(sentXp, { userId = userId, receipt = receipt }) end
    function match:ReceiveMesosResult(receipt, userId) table.insert(sentMesos, { userId = userId, receipt = receipt }) end
    function match:ReceiveWarResultReceipt() end
    match:OnBeginPlay()
    match:OnUpdate(0.3)
    check(battle.Phase == "BATTLE", "room started battle for " .. opts.matchKey)
    return {
        match = match, battle = battle, map = map, users = users,
        sentMesos = sentMesos, sentXp = sentXp,
        fireResult = function()
            battle.Phase = "RESULT"
            if resultHook ~= nil then resultHook() end
            match:OnUpdate(0.3)
        end,
    }
end

local function readBalance(profile)
    local outStatus, outDoc = nil, nil
    _PlayerEconomyStorage:Read(profile, function(status, doc) outStatus, outDoc = status, doc end)
    return outStatus, outDoc
end

-- 1. Lobby human match (DRAW): both sides get 10 per enemy kill; enemy deaths vs player deaths are NOT swapped.
local backend = resetBackend()
backend:Storage("p-home"):SetAsync(_PlayerEconomyStorage.StorageKey,
    _PlayerEconomyStorage:Encode({ schema = 1, mesos = 7, skillLevels = {}, settled = {} }), function() end)
local homeUser = makePlayer("u-home", "p-home", nil, "matchprobe")
local awayUser = makePlayer("u-away", "p-away", nil, "matchprobe")
local lobby = makeRoom({
    matchKey = "m-lobby-draw", home = "p-home", away = "p-away", guard = false,
    result = "DRAW", playerDeaths = { m1 = 2 }, enemyDeaths = { m2 = 3 },
    users = { homeUser, awayUser },
})
lobby.fireResult()
lobby.match:SettleEconomy(lobby.battle) -- duplicate trigger must be ignored
local stH, docH = readBalance("p-home")
local stA, docA = readBalance("p-away")
check(stH == _DocumentCodes.OkStatus and docH.mesos == 37, "home keeps the existing 7 plus 30 earned, got " .. tostring(docH and docH.mesos))
check(stA == _DocumentCodes.OkStatus and docA.mesos == 20, "lobby away earns 10 * player deaths (20), got " .. tostring(docA and docA.mesos))
check(#lobby.sentMesos == 2, "each participant receives one targeted mesos receipt")
for _, msg in ipairs(lobby.sentMesos) do
    check(msg.receipt.kills == nil, "client receipt omits unused kill count")
    if msg.userId == "u-home" then
        check(msg.receipt.profile == "p-home" and msg.receipt.status == "SAVED" and msg.receipt.gained == 30
            and msg.receipt.mesos == 37, "home receipt has own award and new balance")
    else
        check(msg.receipt.profile == "p-away" and msg.receipt.status == "SAVED" and msg.receipt.gained == 20
            and msg.receipt.mesos == 20, "away receipt has own award and new balance")
    end
end

-- 2. Reconnect resends mesos receipt without re-settling.
lobby.match:HandleResultReconnect({ UserId = "u-home" })
lobby.match:OnUpdate(0.3)
check(#lobby.sentMesos == 3 and lobby.sentMesos[3].userId == "u-home" and lobby.sentMesos[3].receipt.gained == 30
    and lobby.sentMesos[3].receipt.mesos == 37, "reconnect resends the same private receipt")
check(lobby.match:MesosReceipt("p-home", { status = "PENDING", gained = 0, mesos = 0 }).mesos == nil,
    "a pending receipt does not claim a zero balance")
stH, docH = readBalance("p-home")
check(docH.mesos == 37, "reconnect does not double-award")

-- 3. War guard match: home gets 5 per kill; guard profile is never settled or written.
backend = resetBackend()
local guardUser = makePlayer("u-g", "p-human", nil, "matchprobe")
local guardRoom = makeRoom({
    matchKey = "m-war-guard", home = "p-human", away = "guard:gushan", guard = true,
    homeTown = "zuoying", awayTown = "gushan", result = "WIN",
    playerDeaths = { m1 = 1 }, enemyDeaths = { g1 = 2, g2 = 1 },
    users = { guardUser },
})
guardRoom.fireResult()
local stG, docG = readBalance("p-human")
check(stG == _DocumentCodes.OkStatus and docG.mesos == 15, "guard opponent awards 5 * 3 = 15 mesos")
local _, guardRaw = backend:Storage("guard:gushan"):GetAndWait(_PlayerEconomyStorage.StorageKey)
check(guardRaw == nil, "guard profile never writes personal economy storage")

-- 4. Expired war result with departed players: both still credited 10 per kill!
backend = resetBackend()
local warUser1 = makePlayer("u-w1", "p-w1", nil, "matchprobe")
local warUser2 = makePlayer("u-w2", "p-w2", nil, "matchprobe")
local warRoom = makeRoom({
    matchKey = "m-war-expired", home = "p-w1", away = "p-w2", guard = false,
    homeTown = "zuoying", awayTown = "gushan", warStatus = "EXPIRED", result = "LOSE",
    playerDeaths = { m1 = 4 }, enemyDeaths = { m2 = 2 },
    users = { warUser1, warUser2 },
})
-- Depart both players before RESULT fires.
warRoom.users[1] = nil
warRoom.users[2] = nil
warRoom.fireResult()
local _, w1 = readBalance("p-w1")
local _, w2 = readBalance("p-w2")
check(w1.mesos == 20 and w2.mesos == 40, "expired war result and departed/absent sides still settle mesos")
local results = warRoom.match:GetMesosResults()
check(results["p-w1"].status == "SAVED" and results["p-w1"].gained == 20, "GetMesosResults exposes home settlement")
check(results["p-w2"].status == "SAVED" and results["p-w2"].gained == 40, "GetMesosResults exposes away settlement")

-- 5. Client ReceiveMesosResult rejects wrong profile, wrong matchId, and stale PENDING after SAVED/FAILED.
local clientView = setmetatable({ Entity = { CurrentMap = lobby.map }, MesosResult = {} }, { __index = _MatchedBattle })
_UserService.LocalPlayer = homeUser
clientView:ReceiveMesosResult({ matchId = "m-lobby-draw", profile = "p-home", status = "SAVED", gained = 30 })
check(clientView.MesosResult.gained == 30, "client accepts matching receipt")
clientView:ReceiveMesosResult({ matchId = "m-lobby-draw", profile = "p-home", status = "PENDING", gained = 0 })
check(clientView.MesosResult.status == "SAVED" and clientView.MesosResult.gained == 30, "late PENDING cannot overwrite SAVED")
clientView:ReceiveMesosResult({ matchId = "m-lobby-draw", profile = "p-away", status = "SAVED", gained = 999 })
clientView:ReceiveMesosResult({ matchId = "other-match", profile = "p-home", status = "SAVED", gained = 999 })
check(clientView.MesosResult.gained == 30, "client rejects foreign profile and wrong matchId")
local failedView = setmetatable({ Entity = { CurrentMap = lobby.map }, MesosResult = {} }, { __index = _MatchedBattle })
failedView:ReceiveMesosResult({ matchId = "m-lobby-draw", profile = "p-home", status = "FAILED", gained = 0 })
failedView:ReceiveMesosResult({ matchId = "m-lobby-draw", profile = "p-home", status = "PENDING", gained = 0 })
check(failedView.MesosResult.status == "FAILED", "late PENDING cannot overwrite FAILED")

-- 6. OnEndPlay marks pending economy settlements FAILED.
local heldBackend = _MemoryDocumentStorage:Create()
local origDispatch = heldBackend.Dispatch
heldBackend.Dispatch = function(self, op, key, perform, complete)
    if op == "READ" and key == _PlayerEconomyStorage.StorageKey then return end
    origDispatch(self, op, key, perform, complete)
end
_FormationStorage:UseBackend(heldBackend)
local absentRoom = makeRoom({
    matchKey = "m-endplay", home = "p-e1", away = "p-e2", guard = false,
    result = "WIN", playerDeaths = {}, enemyDeaths = { m1 = 1 },
    users = { makePlayer("u-e1", "p-e1", nil, "matchprobe") },
})
absentRoom.fireResult()
check(absentRoom.match:GetMesosResults()["p-e1"].status == "PENDING", "held settlement starts PENDING")
check(absentRoom.match:GetMesosResults()["p-e2"].status == "PENDING", "absent side settlement starts PENDING too")
absentRoom.match:OnEndPlay()
check(absentRoom.match:GetMesosResults()["p-e1"].status == "FAILED", "OnEndPlay finishes pending settlement FAILED")
check(absentRoom.match:GetMesosResults()["p-e2"].status == "FAILED", "OnEndPlay finishes absent pending settlement FAILED")

-- 7. FactionWar:RequestTownStatus pushes ReceiveTownMesos (default 0, funded balance, corrupt -> 讀取失敗).
backend = resetBackend()
local townUser = makePlayer("u-town", "p-town", {}, "zuoying")
_UserService = {
    UserEntities = { Values = { townUser } },
    GetUserEntityByUserId = function(_, id) return id == "u-town" and townUser or nil end,
}
local townMesosReplies = {}
local fw = setmetatable({ _T = { gmVisits = {} } }, { __index = _FactionWar })
function fw:ReceiveTownStatus() end
function fw:ReceiveTownMesos(town, mesos, userId)
    table.insert(townMesosReplies, { town = town, mesos = mesos, userId = userId })
end
senderUserId = "u-town"
fw:RequestTownStatus()
check(#townMesosReplies == 1 and townMesosReplies[1].town == "zuoying" and townMesosReplies[1].mesos == "0" and townMesosReplies[1].userId == "u-town", "new town player receives 0 mesos")
backend:Storage("p-town"):SetAsync(_PlayerEconomyStorage.StorageKey, _PlayerEconomyStorage:Encode({ schema = 1, mesos = 135, skillLevels = {}, settled = {} }), function() end)
fw:RequestTownStatus()
check(#townMesosReplies == 2 and townMesosReplies[2].mesos == "135", "funded town player receives updated balance")
backend:Storage("p-town"):SetAsync(_PlayerEconomyStorage.StorageKey, _PlayerEconomyStorage:Encode({
    schema = 1, mesos = 135, skillLevels = {}, settled = {}, upgradeId = string.rep("a", 32), upgradeUntil = 9000,
}), function() end)
fw:RequestTownStatus()
check(#townMesosReplies == 3 and townMesosReplies[3].mesos == "135", "town HUD shows last confirmed balance during an active reservation")
-- The expired reservation is still readable, but a late purchase wins before cancellation reaches storage.
local townBucket = backend:Storage("p-town")
local compareTown = townBucket.UpdateAsync
local lateTownPurchase = _PlayerEconomyStorage:Encode({ schema = 1, mesos = 85, skillLevels = { fire = 2 }, settled = {} })
townBucket.UpdateAsync = function(self, key, expected, value, complete)
    townBucket.UpdateAsync = compareTown
    self:SetAsync(key, lateTownPurchase, function() end)
    compareTown(self, key, expected, value, complete)
end
DateTime.UtcNow.Elapsed = 10000
fw:RequestTownStatus()
check(#townMesosReplies == 4 and townMesosReplies[4].mesos == "85", "HUD rereads when the late purchase wins the expired cancellation CAS")
backend:Storage("p-town"):SetAsync(_PlayerEconomyStorage.StorageKey, "{corrupt", function() end)
fw:RequestTownStatus()
check(#townMesosReplies == 5 and townMesosReplies[5].mesos == "讀取失敗", "corrupt economy document reports read failure without crashing")
local _, rawAfter = backend:Storage("p-town"):GetAndWait(_PlayerEconomyStorage.StorageKey)
check(rawAfter == "{corrupt", "town read never overwrites corrupt bytes")

-- 8. FactionWar mesosSeq drops out-of-order stale reads and refreshes live town players on settlement event.
backend = resetBackend()
_RoomService.IsInstanceRoom = function() return false end
local readCallbacks = {}
local origRead = _PlayerEconomyStorage.Read
_PlayerEconomyStorage.Read = function(_, profile, cb)
    table.insert(readCallbacks, { profile = profile, cb = cb })
end
local seqReplies = {}
local fwSeq = setmetatable({ _T = { gmVisits = {} } }, { __index = _FactionWar })
function fwSeq:ReceiveTownMesos(town, mesos, userId)
    table.insert(seqReplies, { town = town, mesos = mesos, userId = userId })
end
fwSeq:RequestTownMesosFor(townUser, "u-town", "zuoying", "p-town")
fwSeq:HandleRoomPlayerEconomyUpdated({ ProfileCode = "p-town" })
check(#readCallbacks == 2, "settlement event starts a fresh read for live town player")
readCallbacks[2].cb(_DocumentCodes.OkStatus, { schema = 1, mesos = 250, skillLevels = {}, settled = {} })
readCallbacks[1].cb(_DocumentCodes.OkStatus, { schema = 1, mesos = 10, skillLevels = {}, settled = {} })
check(#seqReplies == 1 and seqReplies[1].mesos == "250", "older in-flight balance reply is dropped by mesosSeq")
_PlayerEconomyStorage.Read = origRead

-- 9. BattleUIController:RenderMesosResult renders PENDING/SAVED/FAILED only in MATCHED mode, and FactionWarUI:ShowTownMesos updates TownHUD.
local mesosNode = { Enable = false, TextGUIRendererComponent = { Text = "", FontColor = nil }, SetEnable = function(self, v) self.Enable = v end }
local uiMatched = { MesosResult = {} }
local uiMap = { GetFirstChildComponentByTypeName = function(_, name) return name == "script.MatchedBattle" and uiMatched or nil end }
local uiSession = { MatchKey = "m-ui", GetMapEntity = function() return uiMap end }
local uiCtrl = setmetatable({
    _T = {}, mesosResult = mesosNode, OwnResult = "WIN",
    ResultAccentColor = "ACCENT", ResultLevelUpColor = "GOLD",
}, { __index = _BattleUIController })
_UserService.LocalPlayer = makePlayer("u-ui", "p-ui", uiMap, "matchprobe")
uiCtrl:RenderMesosResult(uiSession, "TEST")
check(mesosNode.Enable == false, "TEST mode hides MesosResult")
uiCtrl:RenderMesosResult(uiSession, "MATCHED")
check(mesosNode.Enable == true and mesosNode.TextGUIRendererComponent.Text == "楓幣結算處理中…" and mesosNode.TextGUIRendererComponent.FontColor == "ACCENT", "missing receipt shows PENDING")
uiMatched.MesosResult = { matchId = "m-ui", profile = "p-ui", status = "FAILED", gained = 0 }
uiCtrl:RenderMesosResult(uiSession, "MATCHED")
check(mesosNode.TextGUIRendererComponent.Text == "楓幣結算失敗", "FAILED status displays failure prompt")
uiMatched.MesosResult = { matchId = "m-ui", profile = "p-ui", status = "SAVED", gained = 0 }
uiCtrl:RenderMesosResult(uiSession, "MATCHED")
check(mesosNode.TextGUIRendererComponent.Text == "本場獲得楓幣 +0" and mesosNode.TextGUIRendererComponent.FontColor == "ACCENT", "SAVED +0 uses accent color")
uiMatched.MesosResult = { matchId = "m-ui", profile = "p-ui", status = "SAVED", gained = 25 }
uiCtrl:RenderMesosResult(uiSession, "MATCHED")
check(mesosNode.TextGUIRendererComponent.Text == "本場獲得楓幣 +25" and mesosNode.TextGUIRendererComponent.FontColor == "GOLD", "SAVED +25 uses reward color")

local hudMesos = { TextGUIRendererComponent = { Text = "" } }
local fwUi = setmetatable({ _T = {}, Ui = function(_, p) return p == "MesosHUD/Value" and hudMesos or nil end }, { __index = _FactionWarUI })
_UserService.LocalPlayer = makePlayer("u-town", "p-town", {}, "zuoying")
fwUi:ShowTownMesos("gushan", "999")
check(hudMesos.TextGUIRendererComponent.Text == "", "ShowTownMesos ignores updates for another town")
fwUi:ShowTownMesos("zuoying", "9007199254740991")
check(hudMesos.TextGUIRendererComponent.Text == "楓幣 9007199254740991", "ShowTownMesos displays full safe balance")

local townHudNode = { Enable = false, SetEnable = function(self, v) self.Enable = v end }
local mesosHudNode = { Enable = false, SetEnable = function(self, v) self.Enable = v end }
_FactionWar = { IsTown = function(_, name) return name == "zuoying" end }
_OverlayCoordinator = { HudVisible = function() return true end, IsOpen = function() return false end, CanOpen = function() return false end, TownLobbyLayer = "TOWN_LOBBY" }
local fwSync = setmetatable({ _T = {}, Ui = function(_, p) return p == "MesosHUD" and mesosHudNode or nil end }, { __index = _FactionWarUI })
fwSync:SyncTownPanel("zuoying", townHudNode)
check(townHudNode.Enable == true and mesosHudNode.Enable == true, "SyncTownPanel enables both TownHUD and MesosHUD in town")
_OverlayCoordinator.HudVisible = function() return false end
fwSync:SyncTownPanel("zuoying", townHudNode)
check(townHudNode.Enable == false and mesosHudNode.Enable == false, "SyncTownPanel hides MesosHUD when overlay owns HUD")
_OverlayCoordinator.HudVisible = function() return true end
fwSync:SyncTownPanel("formationlobby", townHudNode)
check(townHudNode.Enable == false and mesosHudNode.Enable == false, "SyncTownPanel hides MesosHUD outside towns")

print("[VRF][MatchedEconomy] PASS checks=" .. tostring(checks))
