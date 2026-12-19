-- server_main after formation_handoff_fixture_runtime_probe.lua. Mutates only hf2601.
local previousTimeout = _FormationService.SaveTimeoutSeconds
local ok, detail = pcall(function()
    local player
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if user.PlayerComponent.ProfileCode == 'hf2601' then player = user break end
    end
    assert(isvalid(player), 'dedicated player joined')
    local userId, profile = player.PlayerComponent.UserId, player.PlayerComponent.ProfileCode
    local function reserve()
        local ticket = _FormationHandoff:Read(profile)
        assert(ticket ~= nil, 'ticket read')
        assert(_FormationHandoff:Reserve(userId, ticket, {attempt=_UtilLogic:NewGuid(),requestId=_UtilLogic:NewGuid(),source=_WorldInstanceService.WorldInstanceId,adapter='local'}), 'fixture reservation')
        return ticket
    end
    local function finalize(ticket, exclusive)
        local matched = { key = 'local-failure-' .. ticket.id, home = profile, away = 'hf2602',
            homeAttempt = ticket.data.requestId, awayAttempt = 'peer', homeSource = ticket.data.source, awaySource = 'other' }
        return _FormationHandoff:FinalizeMatch(userId, ticket, {
            resolve = function() return matched end, eligible = function() return true end, lifetime = 900,
            exclusive = exclusive or function(write) return write() end,
        })
    end
    local session = _FormationService:GetSession(userId)
    local ticket = reserve()
    local original = _FormationHandoff:Roster(ticket.id)[1].x
    assert(finalize(ticket) == 'SEALED', 'handoff confirmed')
    assert(_FormationHandoff:Roster(ticket.id)[1].x == original, 'the fixed roster is unchanged')
    assert(_FormationHandoff:ReturnToLobby(userId, ticket, nil).stored, 'return confirmed')
    assert(_FormationHandoff:IsLockedForUser(userId), 'locked while the transfer is out')
    local epoch = session.writeEpoch
    _FormationService.SaveTimeoutSeconds = 1
    _StorageFaults:ConfigureMakerFaults(0, 0, 2.5)
    assert(_FormationHandoff:FinishReturn(userId, ticket) == nil, 'timed-out cleanup stays unconfirmed')
    assert(session.writeEpoch > epoch and _FormationHandoff:IsLockedForUser(userId), 'restored, but only durable cleanup unlocks')
    epoch = session.writeEpoch
    assert(_FormationHandoff:FinishReturn(userId, ticket) == nil and session.writeEpoch == epoch,
        'retry while only old bytes are visible cannot reapply the formation or finish cleanup')
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    _FormationService.SaveTimeoutSeconds = previousTimeout
    wait(3)
    assert(_FormationHandoff:FinishReturn(userId, ticket) ~= nil and session.writeEpoch == epoch,
        'a late durable close is acknowledged without applying the formation again')
    assert(not _FormationHandoff:IsLockedForUser(userId), 'confirmed cleanup releases the lock')
    log('[VRF][HandoffFailures] PASS cleanup retries restore confirmed content and close once')

    local old = reserve()
    _FormationService.SaveTimeoutSeconds = 1
    _StorageFaults:ConfigureMakerFaults(0, 0, 2.5)
    assert(not _FormationHandoff:FailQueue(userId, old), 'handoff acknowledgement wait is bounded')
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    _FormationService.SaveTimeoutSeconds = previousTimeout
    local current = _FormationHandoff:Read(profile)
    assert(current ~= nil and _FormationHandoff:CancelEntry(userId, current), 'cancel the uncertain older operation')
    local newer = reserve()
    local sealed = false
    assert(finalize(newer, function()
        sealed = newer.data.state == 'SAVING'
        return false
    end) == 'HANDOFF_SAVE_FAILED' and sealed and _FormationHandoff:CanCancel(newer), 'new reservation sealed before commit')
    assert(_FormationHandoff:IsLockedForUser(userId), 'old cancellation cannot release the new lock')
    wait(3)
    assert(not _FormationHandoff:FailQueue(userId, old), 'stale handle rejected')
    local reloaded = _FormationHandoff:Read(profile)
    assert(reloaded ~= nil and reloaded.id == newer.id, 'late old write cannot overwrite the new reservation')
    assert(_FormationHandoff:CancelEntry(userId, reloaded), 'new fixture closed')
    log('[VRF][HandoffFailures] PASS bounded transfer wait; late old write and stale unlock fenced')
end)
_FormationService.SaveTimeoutSeconds = previousTimeout
_StorageFaults:ConfigureMakerSaveResponse(_FormationService.StorageKey, '', 0)
_StorageFaults:ConfigureMakerFaults(0, 0, 0)
if not ok then log('[VRF][HandoffFailures] FAIL '..tostring(detail)) end
