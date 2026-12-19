-- Run on Maker server_main with disposable profile mf0501 (confirmed active formation, in formationlobby).
local flow, handoff = _MatchFlow, _FormationHandoff
local userId
local ticket
local ok, failure = pcall(function()
    local player
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if user.PlayerComponent.ProfileCode == "mf0501" then player = user break end
    end
    assert(isvalid(player) and player.CurrentMapName == "formationlobby", "disposable fixture in the lobby")
    userId = player.PlayerComponent.UserId
    assert(not flow:IsBusyForUser(userId) and not handoff:IsLockedForUser(userId), "wait for login before starting")
    flow:QueueForUser(userId)
    local old = flow:PlayerFlow(userId).phase
    assert(flow:StateForUser(userId) == "QUEUED" and old.handoff.data.transfer == nil, "the FIFO owns only ticket metadata")
    flow:CancelForUser(userId)
    assert(flow:StateForUser(userId) == "IDLE" and not handoff:IsLockedForUser(userId), "confirmed cancel releases the attempt")
    flow:QueueForUser(userId)
    local second = flow:TicketIdForUser(userId)
    assert(second ~= old.handoff.id and second ~= "")
    flow:QueueResult(userId, old, old.handoff.data.requestId, "MATCHED", "")
    assert(flow:TicketIdForUser(userId) == second and flow:StateForUser(userId) == "QUEUED", "old match result cannot advance the new attempt")
    local fired = false
    flow:AfterPlayer(userId, "phase-probe", 0.2, function() fired = true end)
    flow:Depart(userId, "Probe")
    wait(0.4)
    assert(not fired and flow:IsOffline(userId) and not handoff:IsLockedForUser(userId), "depart cancels jobs and closes the waiting ticket")
    local event = UserReconnectEvent()
    event.UserId = userId
    _UserService:SendEvent(event)
    for _ = 1, 50 do if not flow:IsOffline(userId) and not flow:IsBusyForUser(userId) then break end wait(0.1) end
    assert(not flow:IsOffline(userId) and flow:StateForUser(userId) == "IDLE", "reconnect starts from the terminal ticket")
    log("[VRF][MatchPhaseProbe] FLOW PASS queue, cancel, stale reply, timer cleanup and reconnect")

    ticket = handoff:OpenForUser(userId)
    local id = _UtilLogic:NewGuid()
    assert(handoff:Reserve(userId, ticket, { attempt = id, requestId = _UtilLogic:NewGuid(), source = _WorldInstanceService.WorldInstanceId, adapter = "local" }))
    local pairing = { key = "phase-probe-" .. id, home = player.PlayerComponent.ProfileCode,
        away = "phase-probe-peer", homeAttempt = ticket.data.requestId }
    local function eligible() return true end
    _StorageFaults:ConfigureMakerFaults(0, 1, 0)
    local final = handoff:FinalizeMatch(userId, ticket, {
        resolve = function() return pairing end, eligible = eligible, lifetime = 900,
        exclusive = function(write) return write() end,
    })
    assert(final == "HANDOFF_SAVE_FAILED" and not handoff:CanCancel(ticket), "uncertain commit still owns the pairing")
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    assert(handoff:ResumeTransfer(userId, ticket, pairing, 900) and ticket.data.state == "TRANSFER", "retry reconciles exact pending bytes")
    assert(handoff:DispatchWarp(userId, ticket, function() return 0 end).issued
        and not handoff:DispatchWarp(userId, ticket, function() error("only one warp allowed") end).issued)
    assert(handoff:EnterMatch(userId, ticket, eligible, function() return false end) == "ROOM_MOVE_FAILED"
        and ticket.data.state == "TRANSFER", "admission and failed move transition")
    assert(handoff:ReturnToLobby(userId, ticket, nil).stored and handoff:ReturnToLobby(userId, ticket, nil).stored)
    assert(handoff:FinishReturn(userId, ticket) and not handoff:IsLockedForUser(userId), "only confirmed close unlocks")
    log("[VRF][MatchPhaseProbe] HANDOFF PASS commit retry, one-shot warp, admission and terminal close")
end)
if not ok then
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    if ticket ~= nil and ticket.data ~= nil then
        if handoff:CanCancel(ticket) then handoff:CancelEntry(userId, ticket)
        elseif handoff:ReturnToLobby(userId, ticket, nil).stored then handoff:FinishReturn(userId, ticket) end
    end
    log_error("[VRF][MatchPhaseProbe] FAIL " .. tostring(failure))
end
