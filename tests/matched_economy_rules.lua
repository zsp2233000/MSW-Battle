-- Offline integration rules for MatchedBattle mesos settlement, receipts, reconnect, and FactionWar town balance (#161).
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

-- Strict JSON codec matching player_economy_rules.lua.
local function jsonEncode(value)
    local kind = type(value)
    if kind == "number" then
        if value % 1 == 0 then return string.format("%.0f", value) end
        return tostring(value)
    elseif kind == "string" then
        return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
    elseif kind == "boolean" then
        return value and "true" or "false"
    elseif kind == "table" then
        local count, isArray = 0, true
        for k, _ in pairs(value) do
            count = count + 1
            if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then isArray = false end
        end
        if count == 0 then error("empty Lua table rejected") end
        if isArray then
            local parts = {}
            for i = 1, count do parts[i] = jsonEncode(value[i]) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k, _ in pairs(value) do table.insert(keys, k) end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do table.insert(parts, jsonEncode(tostring(k)) .. ":" .. jsonEncode(value[k])) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("unsupported type")
end

local function jsonDecode(raw)
    assert(type(raw) == "string")
    local pos = 1
    local function skipWs()
        while pos <= #raw and raw:sub(pos, pos):match("%s") do pos = pos + 1 end
    end
    local parseValue
    local function parseString()
        pos = pos + 1
        local out = {}
        while pos <= #raw do
            local ch = raw:sub(pos, pos)
            if ch == '"' then pos = pos + 1 return table.concat(out)
            elseif ch == "\\" then pos = pos + 1; table.insert(out, raw:sub(pos, pos)); pos = pos + 1
            else table.insert(out, ch); pos = pos + 1 end
        end
        error("unterminated")
    end
    local function parseNumber()
        local s, e = raw:find("^-?%d+%.?%d*", pos)
        pos = e + 1
        return tonumber(raw:sub(s, e))
    end
    local function parseArray()
        pos = pos + 1; skipWs()
        local out = {}
        if raw:sub(pos, pos) == "]" then pos = pos + 1 return out end
        while true do
            skipWs(); table.insert(out, parseValue()); skipWs()
            if raw:sub(pos, pos) == "]" then pos = pos + 1 return out end
            pos = pos + 1
        end
    end
    local function parseObject()
        pos = pos + 1; skipWs()
        local out = {}
        if raw:sub(pos, pos) == "}" then pos = pos + 1 return out end
        while true do
            skipWs(); local k = parseString(); skipWs(); pos = pos + 1; skipWs()
            out[k] = parseValue(); skipWs()
            if raw:sub(pos, pos) == "}" then pos = pos + 1 return out end
            pos = pos + 1
        end
    end
    parseValue = function()
        skipWs()
        local ch = raw:sub(pos, pos)
        if ch == '"' then return parseString()
        elseif ch == "[" then return parseArray()
        elseif ch == "{" then return parseObject()
        elseif ch == "-" or ch:match("%d") then return parseNumber()
        elseif raw:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
        elseif raw:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
        end
        error("unexpected json char")
    end
    return parseValue()
end

_HttpService = {
    JSONEncode = function(_, value) return jsonEncode(value) end,
    JSONDecode = function(_, raw) return jsonDecode(raw) end,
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
_FormationHandoff = { Roster = function() return {} end, SkillLoadout = function() return { "", "", "", "" } end }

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

    _RoomService = { RoomKey = opts.matchKey }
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
check(stH == _DocumentCodes.OkStatus and docH.mesos == 30, "lobby home earns 10 * enemy deaths (30), got " .. tostring(docH and docH.mesos))
check(stA == _DocumentCodes.OkStatus and docA.mesos == 20, "lobby away earns 10 * player deaths (20), got " .. tostring(docA and docA.mesos))
check(#lobby.sentMesos == 2, "each participant receives one targeted mesos receipt")
for _, msg in ipairs(lobby.sentMesos) do
    if msg.userId == "u-home" then
        check(msg.receipt.profile == "p-home" and msg.receipt.status == "SAVED" and msg.receipt.gained == 30 and msg.receipt.mesos == 30, "home receipt has own gained/balance")
    else
        check(msg.receipt.profile == "p-away" and msg.receipt.status == "SAVED" and msg.receipt.gained == 20 and msg.receipt.mesos == 20, "away receipt has own gained/balance")
    end
end

-- 2. Reconnect resends mesos receipt without re-settling.
lobby.match:HandleResultReconnect({ UserId = "u-home" })
lobby.match:OnUpdate(0.3)
check(#lobby.sentMesos == 3 and lobby.sentMesos[3].userId == "u-home" and lobby.sentMesos[3].receipt.gained == 30, "reconnect resends home mesos receipt")
stH, docH = readBalance("p-home")
check(docH.mesos == 30, "reconnect does not double-award")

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

-- 5. Client ReceiveMesosResult rejects wrong profile and wrong matchId.
local clientView = setmetatable({ Entity = { CurrentMap = lobby.map } }, { __index = _MatchedBattle })
_UserService.LocalPlayer = homeUser
clientView:ReceiveMesosResult({ matchId = "m-lobby-draw", profile = "p-home", status = "SAVED", gained = 30, mesos = 30 })
check(clientView.MesosResult.gained == 30, "client accepts matching receipt")
clientView:ReceiveMesosResult({ matchId = "m-lobby-draw", profile = "p-away", status = "SAVED", gained = 999, mesos = 999 })
clientView:ReceiveMesosResult({ matchId = "other-match", profile = "p-home", status = "SAVED", gained = 999, mesos = 999 })
check(clientView.MesosResult.gained == 30, "client rejects foreign profile and wrong matchId")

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
backend:Storage("p-town"):SetAsync(_PlayerEconomyStorage.StorageKey, "{corrupt", function() end)
fw:RequestTownStatus()
check(#townMesosReplies == 3 and townMesosReplies[3].mesos == "讀取失敗", "corrupt economy document reports read failure without crashing")
local _, rawAfter = backend:Storage("p-town"):GetAndWait(_PlayerEconomyStorage.StorageKey)
check(rawAfter == "{corrupt", "town read never overwrites corrupt bytes")

print("[VRF][MatchedEconomy] PASS checks=" .. tostring(checks))
