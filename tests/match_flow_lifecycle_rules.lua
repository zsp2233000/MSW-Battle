-- Production MatchFlow and FormationHandoff against in-memory adapters. Interleavings are explicit, not wall-clock sleeps.
local root = _FormationHandoff
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for k, v in pairs(value) do result[k] = copy(v) end
    return result
end

local function fixture()
    local h = { now = 1000, timers = {}, events = {}, raw = {}, writes = {}, requests = {}, rooms = {}, moves = 0 }
    local users = {
        a = { CurrentMapName = "zuoying", PlayerComponent = { ProfileCode = "a", UserId = "a" } },
        b = { CurrentMapName = "nanzih", PlayerComponent = { ProfileCode = "b", UserId = "b" } },
    }
    Environment = { IsMakerPlay = function() return true end }
    isvalid, log, log_error = function(value) return value ~= nil end, function() end, error
    wait = function() error("unexpected storage wait") end
    DateTime = { UtcNow = setmetatable({}, { __index = function() return h.now end }) }
    local guid = 0
    _UtilLogic = { NewGuid = function() guid = guid + 1; return tostring(guid) end }
    _UserService = { GetUserEntityByUserId = function(_, userId) return users[userId] end }
    local documents = {}
    _HttpService = { JSONEncode = function(_, document)
        local token = tostring(#documents + 1)
        table.insert(documents, copy(document))
        return token
    end, JSONDecode = function(_, token) return copy(documents[tonumber(token)]) end }
    _FormationSchema = { IsFinite = function(_, v) return type(v) == "number" end }
    _FormationService = { SaveTimeoutSeconds = 1,
        ProfileOwnedBy = function(_, userId, profile) return userId == profile end,
        ActiveFormation = function(_, userId) return { profile = userId, units = {{ monsterId = "tank" }}, slotId = 1, count = 1, revision = 1 } end,
        ExportConfirmed = function() return { coordinateSchema = 2, confirmedRaw = "", saved = "{}", editSlot = 1 } end,
        ImportConfirmed = function() return true end }
    _PlayerSkillLoadout = { IsBusyForUser = function() return false end, SealEntry = function() return { bytes = ",,,", current = function() return true end } end }
    function _PlayerSkillLoadout:DecodeSeal() return { valid = true, slots = { "", "", "", "" } } end
    _PlayerEconomyStorage = { ReadForMatch = function() return { levels = {} } end }
    _MonsterLevelStorage = { Read = function(_, _, complete) complete("OK", { monsters = { tank = { level = 3 } } }) end }
    _FormationStorage = documentFixture { Read = function(_, profile, key, complete) complete(0, key, h.raw[profile]) end,
        Write = function(_, profile, _, expected, nextRaw, complete)
            assert(expected == (h.raw[profile] or ""), "CAS based on the observed bytes")
            table.insert(h.writes, copy(documents[tonumber(nextRaw)]))
            local code, applied = 0, true
            if h.fault then code, applied = h.fault(h.writes[#h.writes]); h.fault = nil end
            if applied then h.raw[profile] = nextRaw end
            complete(code)
        end }
    _FactionWarGuard = { WaitSeconds = 10, RetrySeconds = 1, Rosters = { gushan = {} }, Profile = function() return "guard:gushan" end }
    _FactionWarAttack = { IsResolving = function() return false end, Snapshot = function() return {} end, Stamped = function(_, m) return m end }
    _FactionWarLanding = { IsJudging = function() return false end, LoginReadySeconds = 1,
        WaitWhile = function(_, blocked) return not blocked() end,
        Judge = function(_, userId, plan) h.land = { userId, plan } end }
    _FactionWar = { TravelPending = function() return false end, IsTown = function() return true end }
    _AbsentResult = { Standing = function() return "" end }
    _TestBattleService = { ConsumeLobbyReturn = function() return false end }
    local flow = setmetatable({ _T = {} }, { __index = _MatchFlow })
    -- The engine adapter supplies the default boot identity. All scenario I/O uses the test adapter below.
    _RoomService = { RoomKey = "__main__" }
    _WorldInstanceService = { WorldInstanceId = "source" }
    root:OnBeginPlay()
    flow:OnBeginPlay()
    function flow:ReceiveState(snapshot, userId) table.insert(h.events, { snapshot, userId }) end
    _MatchRuntime:UseRuntime({
        RoomKey = function() return "__main__" end, IsInstanceRoom = function() return false end,
        WorldId = function() return "source" end, User = function(_, id) return users[id] end,
        Users = function() return { users.a, users.b } end,
        Now = function() return h.now end, Pause = function(_, s) h.now = h.now + s * 1000 end,
        After = function(_, seconds, fn)
            local job = { at = h.now + seconds * 1000, fire = fn }
            table.insert(h.timers, job)
            return #h.timers
        end,
        CancelTimer = function(_, id) h.timers[id].cancelled = true end,
        CreateMatchRoom = function(_, key)
            assert(h.rooms[key] == nil, "room created once")
            h.rooms[key] = { IsValid = function() return true end }
            return h.rooms[key]
        end,
        SendReady = function(_, key, destination, done)
            assert(destination == "peer-instance")
            h.readyCalls = (h.readyCalls or 0) + 1
            done(h.readyCalls >= 2)
        end,
    })
    h.queue = { Kind = function() return "local" end, Configured = function() return true end,
        Enqueue = function(_, req, deliver)
            h.requests[req.profile] = { req = req, deliver = deliver }
            return { accepted = true, report = "QUEUED_LOCAL" }
        end,
        Cancel = function(_, profile)
            if h.onCancel then return h.onCancel(profile) end
            return true
        end,
        Poll = function() return false end,
        Lookup = function(_, profile) return h.pair ~= nil and h.pair.home == profile and h.pair or nil end,
        Reclaim = function(_, _, data, live) return live and data.state == "QUEUED" and "HELD" or nil end,
        Destinations = function() return { "peer-instance" } end,
        Release = function() end, Withdraw = function() end }
    flow:UseAdapters(h.queue, { FindRoom = function(_, key) return h.rooms[key] end,
        MoveToMatch = function() h.moves = h.moves + 1; return false end })
    function h:enqueue() flow:QueueForWar("a", "zuoying", "gushan"); return self.requests.a end
    function h:fire(job) self.now = math.max(self.now, job.at); job.fire() end
    return flow, h
end

-- Replacement callbacks cannot clear or advance a new attempt. Depart invalidates the same timers, then reconnect reopens commands.
do
    local flow, h = fixture()
    local old = h:enqueue()
    local oldId = flow:TicketIdForUser("a")
    local expiration = h.timers[1]
    assert(expiration.at == 11000 and old.req.live())
    flow:CancelForUser("a")
    assert(expiration.cancelled and not old.req.live() and not _FormationHandoff:IsLockedForUser("a"))
    local fresh = h:enqueue()
    assert(flow:TicketIdForUser("a") ~= oldId and fresh.req.live())
    old.deliver("MATCHED", "")
    h:fire(expiration) -- delayed dispatch even though cancellation won
    assert(flow:StateForUser("a") == "QUEUED" and fresh.req.live() and h.timers[2].cancelled == nil)
    flow:Depart("a", "Disconnect")
    assert(h.timers[2].cancelled and flow:IsOffline("a") and not flow:IsBusyForUser("a"))
    flow:HandleUserReconnectEvent({ UserId = "a" })
    assert(not flow:IsOffline("a") and flow:StateForUser("a") == "IDLE")
    local newer = h:enqueue()
    old.deliver("EXPIRED", "")
    flow:OnEndPlay()
    h:fire(h.timers[3])
    assert(h.timers[3].cancelled and not newer.req.live() and next(h.rooms) == nil)
    print("[VRF][MatchFlowLocal] stale callback, disconnect, reconnect and teardown PASS")
end

-- Duplicate expiration replies replace a timer, not the frozen roster or original guard clock.
do
    local flow, h = fixture()
    local old = h:enqueue()
    local first = flow:StateSnapshot("a", "STATUS")
    old.deliver("EXPIRED", "")
    old.deliver("EXPIRED", "")
    assert(h.timers[2].cancelled and h.timers[3].at == h.timers[2].at)
    h:fire(h.timers[2])
    assert(h.requests.a == old, "retired expiry callback does not renew")
    h:fire(h.timers[3])
    local renewed = h.requests.a
    local snapshot = flow:StateSnapshot("a", "STATUS")
    assert(renewed.req.requestId ~= old.req.requestId and renewed.req.attempt == old.req.attempt)
    assert(snapshot.guardAt == first.guardAt and snapshot.started == first.started and #h.timers == 3)
    old.deliver("MATCHED", "")
    assert(renewed.req.live() and flow:StateForUser("a") == "QUEUED")
    assert(h.writes[1].transfer.fixed == h.writes[#h.writes].transfer.fixed)
    print("[VRF][MatchFlowLocal] expired queue renews once with its original roster and guard clock PASS")
end

-- Match callback arrives while cancellation is in its adapter; the recognized opponent wins.
do
    local flow, h = fixture()
    local req = h:enqueue()
    local guardJob = h.timers[1]
    h.onCancel = function()
        h.pair = { key = "match", home = "a", away = "b", homeAttempt = req.req.requestId, awayAttempt = "peer",
            homeOrigin = "zuoying", awayOrigin = "gushan" }
        req.deliver("MATCHED", "")
        return true
    end
    flow:CancelForUser("a")
    assert(guardJob.cancelled and flow:StateForUser("a") == "TRANSFER" and _FormationHandoff:IsLockedForUser("a"))
    assert(h.writes[#h.writes].matchKey == "match" and h.writes[#h.writes].state == "TRANSFER")
    assert(h.readyCalls == 1 and h.timers[2].at == h.now + 1000)
    h:fire(h.timers[2])
    assert(h.readyCalls == 2 and #h.timers == 2, "native delivery success stops the retry chain")
    h:fire(guardJob)
    assert(h.moves == 0 and next(h.rooms) == nil, "neither the cancelled guard nor a single human entered a room")
    print("[VRF][MatchFlowLocal] cancel vs pairing and room readiness retry PASS")
end

-- Guard withdrawal leads to a stored guard pairing, and a failed move retries without creating another room.
do
    local flow, h = fixture()
    h:enqueue()
    h:fire(h.timers[1])
    assert(h.moves == 1 and flow:StateForUser("a") == "TRANSFER")
    assert(h.writes[#h.writes].match.guard and h.readyCalls == nil)
    local retry = h.timers[2]
    h:fire(retry)
    assert(h.moves == 2)
    local later = h.timers[3]
    flow:ReturnForUser("a")
    assert(later.cancelled and flow:StateForUser("a") == "IDLE" and not _FormationHandoff:IsLockedForUser("a"))
    h:fire(later)
    assert(h.moves == 2 and h.land[2].kind == "RESTORE" and h.land[2].origin == "zuoying")
    print("[VRF][MatchFlowLocal] guard admission, failed move and Stop Entry PASS")
end

-- A second command settles the previous candidate itself. A recovered warp marker never authorizes a second dispatch.
do
    local flow, h = fixture()
    h:enqueue()
    local ticket = root:OpenForUser("a")
    local matching = { key = "commit", home = "a", away = "b", homeAttempt = ticket.data.requestId, homeOrigin = "zuoying", awayOrigin = "gushan" }
    local function eligible() return true end
    h.fault = function() return 1000004, true end
    local final = root:FinalizeMatch("a", ticket, {
        resolve = function() return matching end, lifetime = 900,
    })
    assert(final == "HANDOFF_SAVE_FAILED" and not root:CanCancel(ticket))
    assert(root:ResumeTransfer("a", ticket, matching, 900) and ticket.data.state == "TRANSFER")
    h.fault = function() return 1000004, false end
    local function duplicateWarp() error("an uncertain or recovered marker must not dispatch") end
    assert(not root:DispatchWarp("a", ticket, duplicateWarp).issued)
    local pending = h.writes[#h.writes]
    local repeated = root:DispatchWarp("a", ticket, duplicateWarp)
    assert(not repeated.issued and repeated.previous and ticket.data.warpIssued)
    assert(h.writes[#h.writes].state == pending.state and h.writes[#h.writes].warpIssued)
    assert(root:EnterMatch("a", ticket, eligible, function() return true end) == "ROOM_MOVE_OK")
    h.fault = function() return 1000004, true end
    assert(not root:ReturnToLobby("a", ticket, function() error("unconfirmed return must not move") end).stored)
    local written = #h.writes
    assert(root:ReturnToLobby("a", ticket, nil).stored and #h.writes == written, "already-confirmed return does not write again")
    h.fault = function() return 1000004, true end
    local imports = 0
    _FormationService.ImportConfirmed = function() imports = imports + 1; return true end
    assert(root:FinishReturn("a", ticket) == nil and root:IsLocked("a") and imports == 1)
    local landing = root:FinishReturn("a", ticket)
    assert(landing and landing.origin == "zuoying" and landing.matchKey == "commit" and not root:IsLocked("a") and imports == 1,
        "terminal reconciliation restores landing metadata and does not reimport the formation")
    assert(ticket.data.transfer == nil and ticket.data.entryFailed == nil and ticket.data.state == "RETURNED")
    print("[VRF][HandoffLocal] automatic reconciliation, one-shot warp and confirmed unlock PASS")
end
