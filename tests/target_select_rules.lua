-- Target selection (#124) rules: run through target_select_local.cjs. Fakes only; the production bodies run unchanged.
local doc, attack, map, ui = _FactionWarTownDocument, _FactionWarAttack, _FactionWarMap, _FactionWarMapUI
local checks = 0
local function check(condition, message)
    checks = checks + 1
    assert(condition, message)
end

log = function() end
log_warning = function() end
log_error = function() end
isvalid = function(value) return value ~= nil end
DateTime = { UtcNow = { Elapsed = 1000 } }
_WorldInstanceService = { WorldInstanceId = "instance" }
_RoomService = { IsInstanceRoom = function() return false end }

-- Zuoying (A) is attacked from: Nanzih (A capital) is its own, Gushan (B) is adjacent, Yancheng (B capital) is an enemy that is not adjacent.
local board = doc:InitialTowns()
board.gushan.strength = 55
local gates = { ["zuoying>nanzih"] = true, ["zuoying>gushan"] = true, ["gushan>zuoying"] = true, ["gushan>yancheng"] = true }
local reads = 0
doc.Read = function(_, complete) reads = reads + 1; complete(board) end
local factions = { red = "A", blue = "B" }
local players = {}
local function player(id, profile, town) players[id] = { CurrentMapName = town, PlayerComponent = { UserId = id, ProfileCode = profile } } return players[id] end
_UserService = { GetUserEntityByUserId = function(_, id) return players[id] end }
_FactionWar = {
    TravelPending = function() return false end,
    IsTown = function(_, name) return doc:IsTown(name) end,
    FindGate = function(_, origin, destination) return gates[origin .. ">" .. destination] and { gate = destination } or nil end,
    StillIn = function(_, user, id, town) return players[id] == user and user.CurrentMapName == town end,
    ReadFaction = function(_, profile, complete) complete(factions[profile]) end,
}
local engaged, queued = false, {}
_RoomService = { IsInstanceRoom = function() return false end }
_FormationService = { StandbyBusy = function() return false end }
_PlayerSkillLoadout = { IsBusyForUser = function() return false end }
_MatchFlow = { IsOffline = function() return false end, IsBusyForUser = function() return engaged end, StateForUser = function() return engaged and "QUEUED" or "IDLE" end, TargetForUser = function() return engaged and "gushan" or "" end, QueueForWar = function(_, userId, origin, target) table.insert(queued, userId .. ":" .. origin .. ">" .. target); return "RESERVED" end }
_FormationHandoff = { IsLockedForUser = function() return false end }
local judged = {}
_FactionWarLanding = { IsJudging = function() return false end, Judge = function(_, userId, request) table.insert(judged, userId .. ":" .. request.kind .. ":" .. request.town) return false end }

-- The retired attack panel is gone from the server side: no options request, no panel viewers, no panel push.
local realReceiveSelect, realReceiveAttackResult = attack.ReceiveSelect, attack.ReceiveAttackResult
check(attack.RequestOptions == nil and attack.OptionsFor == nil and attack.ReceiveOptions == nil, "the options request and reply are gone")
check(map.WatchPanel == nil and map.RequestPanelClose == nil and map.ReceivePanelBoard == nil and map.PushStrengths == nil, "the panel viewer is gone")

-- The selectable targets are the server's: an adjacent enemy town (a capital included), nothing else.
local list = attack:Targets("zuoying", "A", board)
check(#list == 1 and list[1].town == "gushan" and list[1].strength == 55 and list[1].owner == "B" and list[1].capital == false, "only the adjacent enemy town is a target")
local captured = doc:InitialTowns()
captured.gushan.owner = "A"
local capitalList = attack:Targets("gushan", "A", captured)
check(#capitalList == 1 and capitalList[1].town == "yancheng" and capitalList[1].capital == true, "a capital can be a target, flagged")
for _, id in ipairs(doc.TownOrder) do
    local listed = false
    for _, option in ipairs(list) do listed = listed or option.town == id end
    check(attack:CanTarget("zuoying", id, "A", board) == listed, "CanTarget agrees with the listed targets for " .. id)
end
check(not attack:CanTarget("zuoying", "zuoying", "A", board) and not attack:CanTarget("zuoying", "nanzih", "A", board) and not attack:CanTarget("zuoying", "yancheng", "A", board), "own, departure and far towns are refused")

-- The NPC press: one reply with everything, one read, the viewer registered without another read.
local answers = {}
function attack:ReceiveSelect(town, status, header, targets, mapBoard, userId) table.insert(answers, { town = town, status = status, header = header, targets = targets, board = mapBoard, userId = userId }) end
local function freshMap()
    map._T = { viewers = {}, siegeViewers = {}, waiting = {}, reading = false, readStarted = 0, inflight = {}, again = false, signature = "", links = nil }
end
freshMap()
attack._T.reading = {}
local red = player("red-user", "red", "zuoying")
reads = 0
attack:SelectFor("red-user")
local answer = answers[#answers]
check(reads == 1, "one read of the town table answers the whole selection (the faction read is separate)")
check(answer.status == "READY" and answer.town == "zuoying" and answer.userId == "red-user", "READY for an owner who is not queued")
check(answer.header.town == "zuoying" and answer.header.strength == 100 and answer.header.owner == "A" and answer.header.faction == "A" and answer.header.capital == false, "the departure town and the player's faction")
check(#answer.targets == 1 and answer.targets[1].town == "gushan", "the targets are the server's list")
check(#answer.board.towns == 4 and answer.board.towns[1].id == "nanzih" and answer.board.towns[3].strength == 55 and answer.board.towns[1].capital == true, "the board: every town with owner, strength and capital flag")
check(#answer.board.links == 3 and answer.board.links[1].a == "nanzih" and answer.board.links[1].b == "zuoying" and answer.board.links[3].b == "yancheng", "the links are the authored gates")
check(map._T.viewers["red-user"] ~= nil and next(map._T.siegeViewers) == nil, "a READY player is a map viewer, nothing else")
check(attack._T.reading["red-user"] == nil, "the read is released")

-- Every other status answers with the status alone: no targets, no board, no viewer, no map.
local function statusOnly(label, status, expectedHeader)
    local reply = answers[#answers]
    check(reply.status == status and #reply.targets == 0 and next(reply.board) == nil, label .. ": status " .. status .. " and no targets, no board")
    for key, value in pairs(reply.header) do check(expectedHeader ~= nil and expectedHeader[key] == value, label .. ": header " .. key) end
    for key in pairs(expectedHeader or {}) do check(reply.header[key] ~= nil, label .. ": header " .. key .. " is sent") end
end
freshMap()
engaged = true
attack:SelectFor("red-user")
statusOnly("a queued player", "ENGAGED", { target = "gushan" })
check(next(map._T.viewers) == nil, "a queued player is not made a map viewer, and the answer names the town they are attacking")
engaged = false
factions.red = nil
attack:SelectFor("red-user")
statusOnly("an unreadable faction", "UNAVAILABLE")
factions.red = ""
attack:SelectFor("red-user")
statusOnly("no faction yet", "UNAVAILABLE")
factions.red = "A"
board.zuoying.owner = "B"
judged = {}
attack:SelectFor("red-user")
statusOnly("a fallen departure town", "NOT_OWNED")
check(judged[1] == "red-user:CHECK:zuoying" and next(map._T.viewers) == nil, "the fallen town sends the player to their capital and subscribes nothing")
board.zuoying.owner = "A"
-- An owner of the departure town with no adjacent enemy town has nothing to pick: a status of its own, no map, no viewer.
board.gushan.owner = "A"
judged = {}
attack:SelectFor("red-user")
statusOnly("no adjacent enemy town", "NO_TARGETS")
check(next(map._T.viewers) == nil and #judged == 0, "NO_TARGETS subscribes nothing and judges nothing")
board.gushan.owner = "B"
local before = #answers
players["red-user"].CurrentMapName = "formationlobby"
attack:SelectFor("red-user")
check(#answers == before, "outside a town nobody is answered")
players["red-user"].CurrentMapName = "zuoying"
attack._T.reading["red-user"] = true
attack:SelectFor("red-user")
check(#answers == before, "a press while the earlier one is still being read is ignored")
attack._T.reading["red-user"] = nil
attack:SelectFor("stranger")
check(#answers == before, "an unknown caller gets nothing")

-- The reply and the attack result reach the map's client logic.
local forwarded = {}
local realShowSelect, realShowAttackResult = ui.ShowSelect, ui.ShowAttackResult
ui.ShowSelect = function(_, ...) forwarded.select = { ... } end
ui.ShowAttackResult = function(_, result) forwarded.result = result end
realReceiveSelect(attack, "zuoying", "READY", { town = "zuoying" }, {}, { towns = {} })
check(forwarded.select ~= nil and forwarded.select[1] == "zuoying" and forwarded.select[2] == "READY", "ReceiveSelect hands the answer to the map")
realReceiveAttackResult(attack, "QUEUING")
check(forwarded.result == "QUEUING", "ReceiveAttackResult hands the result to the map")
ui.ShowSelect, ui.ShowAttackResult = realShowSelect, realShowAttackResult

-- The map viewer follows the board after the reply, without another request; leaving ends it.
local mapSent = {}
function map:ReceiveBoard(towns, links, userId) table.insert(mapSent, userId) end
function map:ReceiveFaction() end
function map:ReceiveUnavailable() end
function map:ReceiveSiegeBoard() end
freshMap()
attack:SelectFor("red-user")
board.gushan.strength = 35
reads = 0
map:BoardChanged("room")
check(reads == 1 and #mapSent == 1 and mapSent[1] == "red-user", "a changed board is pushed to the selecting player after one read")
mapSent = {}
map:BoardChanged("room")
check(#mapSent == 0, "an unchanged board is not pushed again")
board.gushan.strength = 15
players["red-user"].CurrentMapName = "formationlobby"
map:BoardChanged("room")
check(map._T.viewers["red-user"] == nil and #mapSent == 0, "a player who left the town is dropped without a push")
players["red-user"].CurrentMapName = "zuoying"
map:WatchMap("red-user", red)
map:WatchMap("stranger", { CurrentMapName = "zuoying", PlayerComponent = {} })
check(map._T.viewers["red-user"] ~= nil and map._T.viewers["stranger"] == nil, "WatchMap registers only a player the server knows, in a town")
map:HandleUserLeaveEvent({ UserId = "red-user" })
check(next(map._T.viewers) == nil, "leaving the room ends it")
freshMap()
reads = 0
map:BoardChanged("room")
check(reads == 0, "nobody looking means nothing to read")
board.gushan.strength = 55

-- The attack request repeats every check on the server.
local results = {}
function attack:ReceiveAttackResult(result, userId) table.insert(results, result) end
attack._T.reading = {}
attack:AttackFor("red-user", "gushan")
check(results[#results] == "QUEUING" and queued[#queued] == "red-user:zuoying>gushan", "an adjacent enemy town is queued")
local queuedBefore = #queued
attack:AttackFor("red-user", "yancheng")
check(results[#results] == "INVALID" and #queued == queuedBefore, "a far enemy town is refused as INVALID")
attack:AttackFor("red-user", "nanzih")
check(results[#results] == "INVALID" and #queued == queuedBefore, "an own town is refused as INVALID")
engaged = true
attack:AttackFor("red-user", "gushan")
check(results[#results] == "ENGAGED" and #queued == queuedBefore, "a queued player is refused as ENGAGED")
engaged = false

-- Drive the client through its published inputs; use no engine UI or private state.
local session = _FactionWarMapSession
local origin, target = "zuoying", "gushan"
local targets = {{ town = target }}
local function ready(town, list)
    return session:SelectReply("READY", { town = town or origin, faction = "A" }, list or targets, {}, true, true, 1000)
end
local function rejected(status)
    return session:SelectReply(status, {}, {}, {}, true, false, 1000)
end
local bounds = { width = 740, height = 810, viewWidth = 1500, viewHeight = 810 }
local function observe(owner, strength, pushed)
    return session:ObserveBoard({ {id = origin, owner = "A", strength = 100}, {id = target, owner = owner, strength = strength} },
        {{a = origin, b = target}}, pushed, 1000)
end
local ui = _FactionWarMapUI
_UserService.LocalPlayer = { CurrentMapName = origin }
DateTime = { UtcNow = { Elapsed = 0 } }
session.AskTimeout = 5
_FactionWar.IsTown = function(_, town) return town == origin end
local command
_FactionWarAttack.RequestSelect = function() command = "SELECT" end
_FactionWar.RequestGate = function() command = "GATE" end
_FormationLobby = { OpenTownPanel = function() command = "LOBBY" end }
local function allowed(kind, now, remote)
    local state = session:View()
    _OverlayCoordinator:SetLayer("MAP", state.open)
    _OverlayCoordinator:SetLayer("MESSAGE", state.message)
    DateTime.UtcNow.Elapsed = now or 0
    command = ""
    local npc = ({ SELECT = _FactionWarNpc, LOBBY = _FactionWarLobbyNpc, GATE = _FactionWarGate })[kind]
    npc.Entity = { Name = "Gate_" .. target }
    npc:HandleInteractionEvent({ InteractionEntity = remote and {} or _UserService.LocalPlayer })
    return command
end
local function blocked(label, now)
    for _, kind in ipairs({"SELECT", "LOBBY", "GATE"}) do
        check(allowed(kind, now) == "", label .. " blocks " .. kind)
    end
end

session:Reset()
check(allowed("SELECT", 0, true) == "", "not the local player's press")
check(allowed("GATE") == "GATE" and allowed("LOBBY") == "LOBBY", "town interactions available")
check(allowed("SELECT") == "SELECT" and _OverlayCoordinator:IsOpen(_OverlayCoordinator.MapRequestLayer), "one press issues one command and claims the request layer")
blocked("unanswered press")
command = ""
session:RequestSelection()
check(command == "" and session:View().awaitingSelection and _OverlayCoordinator:IsOpen(_OverlayCoordinator.MapRequestLayer),
    "a duplicate request cannot release or replace the pending request")
check(not session:Tick(5000), "exact deadline is still waiting")
check(session:Tick(5001) and not _OverlayCoordinator:IsOpen(_OverlayCoordinator.MapRequestLayer) and allowed("GATE", 5001) == "GATE", "timeout releases the actual request layer without the UI")
check(allowed("SELECT", 5001) == "SELECT", "may ask again")
check(session:ReceiveSelection(origin, "UNAVAILABLE", {}, {}, {}).message == "暫時無法讀取國戰資料，請再試一次", "unavailable NPC answer requests a message")
session:Message(true)
blocked("message", 5001)
check(not session:Open(), "map button cannot open behind the message")
check(session:Message(false) and allowed("GATE") == "GATE", "dismissing does not require a map")
for _, status in ipairs({"ENGAGED", "NOT_OWNED", "NO_TARGETS"}) do
    check(rejected(status).message ~= "" and not session:View().open, status .. " shows a message instead of a map")
end
check(session:SelectReply("NOT_OWNED", {}, {}, {}, false, false, 1000).message == "", "another town's reply shows no message")
check(session:SelectReply("READY", {town = origin}, targets, {}, true, false, 1000).kind == "UNWATCH", "READY behind the lobby releases the subscription")

local decision = ready()
check(decision.kind == "READY" and decision.reveal and decision.focus == "ALWAYS", "first selection reveals and focuses")
check(session:View().mode == "select" and session:View().origin == origin, "selection projection")
blocked("map")
check(session:CrestState(target) == "selectable" and session:CrestState(origin) == "dimmed", "only server-listed towns are selectable")
check(not session:Pick(origin) and session:Pick(target), "listed town alone can be picked")
blocked("confirmation")
check(session:CrestState(target) == "selected" and not session:Pick(target), "one pick at a time")
check(session:Decline() and session:View().selected == nil and session:View().open, "No closes only confirmation")
check(session:Pick(target) and session:Confirm() == target and session:View().pending, "Yes provides the target and enters pending")
check(session:Confirm() == "" and not session:Decline(), "duplicate Yes and pending No do nothing")
check(session:AttackReply("UNAVAILABLE") == "RENDER" and session:View().note == "UNAVAILABLE", "retryable refusal keeps the confirmation")
check(session:Confirm() == target and session:AttackReply("ENGAGED") == "RENDER" and session:View().note == "ENGAGED", "engaged refusal is projected")
check(session:Confirm() == target and session:AttackReply("QUEUING") == "CLOSE", "queue closes map")
check(not session:View().open and session:View().selected == nil and session:CrestState(target) == "plain", "close drops pick and returns to plain mode")
check(session:AttackReply("INVALID") == "", "late attack reply does not reopen map")

check(ready().focus == "IF_HIDDEN", "reopening may keep the remembered view")
check(not observe("B", 100, false), "select board is a baseline")
check(session:Pick(target), "pick before push")
check(not observe("B", 75, true) and session:View().selected == target, "strength-only update preserves pick and makes no relist")
check(observe("A", 100, true) and observe("B", 100, true), "both ownership changes request a relist")
check(session:View().refreshing and ready().focus == "" and session:View().refreshing, "first reply preserves view and leaves the second outstanding")
check(rejected("NO_TARGETS").kind == "EMPTY" and not session:View().refreshing, "second reply is an open-map relist too")
check(session:View().open and session:View().selected == nil and session:View().noticeTown == target and session:CrestState(target) == "dimmed", "empty list drops pick and dims")
ready()
check(session:View().noticeKind == "", "restored target clears the lost-target notice")
session:Pick(target)
check(observe("A", 100, true), "ownership change while picked")
ready(origin, {{town = "yancheng"}})
check(session:View().noticeKind == "TARGET" and session:View().noticeTown == target and session:View().selected == nil, "new list invalidates the old target")
check(observe("B", 90, true) and rejected("NOT_OWNED").kind == "EMPTY" and session:View().noticeKind == "ORIGIN", "lost origin dims rather than closing the map")
check(ready("nanzih").focus == "ALWAYS" and session:View().noticeKind == "", "new departure town focuses and clears notice")
session:Pick(target)
session:Confirm()
check(session:AttackReply("INVALID") == "RELIST" and session:View().noticeKind == "REFUSED", "server refusal asks for a new list")
ready("nanzih")
check(session:View().noticeKind == "REFUSED" and session:View().selected == nil, "restoring the target does not hide the refusal")
session:Pick(target)
check(session:View().noticeKind == "", "new pick clears the refusal")
session:Confirm()
observe("A", 100, true)
ready("nanzih", {})
check(session:View().selected == nil and session:AttackReply("QUEUING") == "CLOSE", "late queue after pick invalidation still closes")

ready()
observe("B", 100, false)
observe("A", 50, true)
session:Close()
check(ready().kind == "UNWATCH" and not session:View().open, "late READY relist never reopens the map")
observe("B", 100, false)
ready()
observe("A", 50, true)
session:Close()
check(rejected("UNAVAILABLE").message == nil, "late non-ready relist does not open a message")
ready()
observe("B", 100, true)
session:Close()
check(allowed("SELECT") == "SELECT" and rejected("ENGAGED").message ~= "", "a new NPC press supersedes the relist bookkeeping")
check(session:Open(), "plain view opens independently")
check(ready().focus == "ALWAYS", "switching from view focuses the departure")
check(observe("A", 100, true), "another relist")
decision = rejected("ENGAGED")
check(decision.close and decision.message ~= "" and not session:View().open, "engaged relist closes and requests a message")

-- A single board supplies the rows, frontage, notices and confirmation, even when replies arrive later.
session:Reset()
ready()
observe("B", 75, false)
check(session:SetTown(origin), "first local town update")
check(session:Pick(target), "pick a listed target")
local rows, selection = session:TownRows(), session:Selection(_PlayerSkillManagementState:Readiness())
check(rows[2].here and rows[3].strengthText == "75/100" and rows[3].strengthRatio == 0.75, "rows show town and board strength")
check(math.abs(session:LinkRows()[1].split - 100 / 175) < 0.0001, "frontage uses the same strengths")
check(selection.confirm.target == "目標城 <color=#D64A3D>鼓山</color>　兵力 75 / 100", "confirmation uses the same strength and faction")
check(not session:ReceiveViewFaction("B") and session:View().faction == "A", "late view faction cannot recolor a selection")
check(not observe("B", 55, true) and session:Selection(_PlayerSkillManagementState:Readiness()).confirm.target:find("55 / 100", 1, true) ~= nil, "strength push updates an open confirmation without relisting")
check(observe("A", 100, true), "ownership push triggers a relist")
ready(origin, {})
selection = session:Selection(_PlayerSkillManagementState:Readiness())
check(selection.confirm == nil and selection.notice == "<color=#4580E0>鼓山</color> 已不能進攻" and session:LinkRows()[1].split == 1,
    "the dropped pick and the map use the same post-capture owners")
ready()
observe("B", 100, true)
session:Close()
check(session:Open() and session:FactionLabel() == "讀取中…", "reopen renders a fresh view")
check(ready().kind == nil and session:View().mode == "view" and session:FactionLabel() == "讀取中…",
    "a relist from the previous selection cannot turn a reopened view back into selection")
check(session:BoardAge(3500) == "", "cached board does not replace loading status with a sync time")
observe("B", 65, true)
check(session:BoardAge(3500) == "戰況變動時自動更新・2 秒前同步" and session:BoardAge(3900) == "", "board age only changes once per second")
session:Unavailable("UNREADABLE")
check(session:BoardAge(5000) == "" and session:TownRows()[3].strengthText == "65/100", "failed read leaves cached board and suppresses age")

session:Reset()
session:Open()
check(session:RestoreCamera(bounds), "initial camera")
check(session:View().zoom == 1 and session:View().x == 0 and session:View().y == 0, "first view at overview")
check(not session:Zoom({x = 751, y = 0}, 1, 2, 24, bounds), "wheel outside viewport ignored")
check(session:Zoom({x = 50, y = 30}, 2, 2, 24, bounds), "wheel zoom")
check(session:View().zoom == 4 and session:View().x == -150 and session:View().y == -90, "cursor anchor preserved")
check(session:SetCamera(2, 999, -999, bounds), "clamp after zoom")
check(session:View().x == 0 and session:View().y == -405, "smaller artwork centres, larger artwork stops at edge")
session:Focus({x = 100, y = 50}, 8, bounds)
check(session:View().x == -800 and session:View().y == -400, "focus computes offset and shares clamp")
check(session:TownVisible({x = 100, y = 50}, 1500, 810) and not session:TownVisible({x = 200, y = 50}, 1500, 810), "remembered viewport margin")
session:Close()
session:Open()
session:RestoreCamera(bounds)
check(session:View().zoom == 8 and session:View().x == -800, "reopen restores remembered camera")
session:Zoom({x = 0, y = 0}, -3, 2, 24, bounds)
check(session:View().zoom == 1 and session:View().x == 0 and session:View().y == 0, "zoom down restores overview")
ready()
local points = {{id = origin, x = 0, y = 0}, {id = target, x = 20, y = 0}}
local metrics = {width = 1500, height = 810, reach = 38, minPixels = 24, pixelsPerUnit = 1}
check(session:Hit({x = 10, y = 0}, points, metrics) == "", "ordered tie picks nearest before eligibility filter")
check(session:Hit({x = 11, y = 0}, points, metrics) == target, "nearest eligible crest")
check(session:Hit({x = 44, y = 0}, points, metrics) == target and session:Hit({x = 45, y = 0}, points, metrics) == "", "24 pixel hit radius at overview")
metrics.pixelsPerUnit = 2
check(session:Hit({x = 32, y = 0}, points, metrics) == target and session:Hit({x = 33, y = 0}, points, metrics) == "", "pixel radius scales with density")
check(session:Hit({x = 751, y = 0}, {{id = target, x = 751, y = 0}}, metrics) == "", "outside viewport ignored")
check(session:SetHover(target) and not session:SetHover(target) and session:View().hover == target, "hover projection only changes on a new crest")

session:SetCamera(4, 0, 0, bounds)
local function pointer(x) return { x = x / 2, y = 0, sx = x, sy = 0 } end
session:BeginDrag(-2, pointer(0))
check(not session:View().dragging, "right mouse button does not drag")
session:BeginDrag(2, pointer(0))
check(not session:CanHit(true), "no hover while dragging")
check(not session:Drag(3, pointer(40), bounds) and not session:EndDrag(3, 0, 0, 10).click, "second touch cannot move or release capture")
check(session:Drag(2, pointer(40), bounds) and session:View().x == 20, "drag uses local units")
session:Drag(2, pointer(0), bounds)
check(not session:EndDrag(2, 0, 0, 10).click and session:CanHit(true), "returning drag is not a click; hover resumes")
session:BeginDrag(2, pointer(0))
check(session:EndDrag(2, 10, 0, 10).click, "exact slop is a click in screen pixels")
session:BeginDrag(2, pointer(0))
check(not session:EndDrag(2, 11, 0, 10).click, "release travel counts without a drag event")

local function split(aligned, a, b, first, second)
    return session:FrontlineSplit(aligned, {owner = first or "A", strength = a}, {owner = second or "B", strength = b})
end
check(split(true, 75, 25) == 0.75 and split(true, 0, 100) == 0 and split(true, 100, 0) == 1, "frontline strength uses first town's share, zero gets no sliver")
check(split(true, 0, 0) == 0.5 and split(false, 20, 80) == 1 and split(true, 20, 80, "B", "B") == 1, "zero-zero, unaligned and same-side frontline")

print("[VRF][FactionWarMapSession] rules PASS checks=" .. tostring(checks))
