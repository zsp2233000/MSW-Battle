-- server_main after formation_handoff_fixture_runtime_probe.lua. Mutates only hf2601.
local previousTimeout = _FormationService.SaveTimeoutSeconds
local ok, detail = pcall(function()
    local player
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if user.PlayerComponent.ProfileCode == 'hf2601' then player = user break end
    end
    assert(isvalid(player), 'dedicated player joined')
    local userId, profile = player.PlayerComponent.UserId, player.PlayerComponent.ProfileCode
    local function fresh()
        local ticket = _FormationHandoff:Read(profile)
        assert(ticket ~= nil and (ticket.data == nil or ticket.data.state == 'CANCELLED' or ticket.data.state == 'RETURNED'), 'no live ticket')
        assert(not _FormationHandoff:IsLockedForUser(userId), 'terminal ticket is not an edit lock')
        return ticket
    end
    local function reserve()
        local ticket = fresh()
        local attempt, requestId = _UtilLogic:NewGuid(), _UtilLogic:NewGuid()
        assert(_FormationHandoff:Reserve(userId, ticket, { attempt = attempt, requestId = requestId, source = _WorldInstanceService.WorldInstanceId, adapter = 'local' }), 'reserve confirmed active formation')
        assert(ticket.data.state == 'QUEUED' and ticket.data.attempt == attempt and ticket.data.transfer == nil, 'reservation exposes metadata only')
        assert(_FormationHandoff:IsLockedForUser(userId), 'reservation locks editing before its first storage wait returns')
        return ticket
    end
    local function close(ticket, terminal)
        if terminal == 'CANCELLED' then
            assert(_FormationHandoff:CancelEntry(userId, ticket), 'cancellation confirmed')
        else
            assert(_FormationHandoff:FinishReturn(userId, ticket) ~= nil, 'restoration and cleanup confirmed')
        end
        assert(not _FormationHandoff:IsLockedForUser(userId), 'confirmed terminal record releases the lock')
    end

    local queued = reserve()
    local frozen = _FormationHandoff:Roster(queued.id)[1].x
    local renewed = _UtilLogic:NewGuid()
    assert(_FormationHandoff:Renew(userId, queued, renewed), 'renew the same frozen attempt')
    assert(queued.data.state == 'QUEUED' and queued.data.requestId == renewed and queued.data.attempt == queued.id, 'renewal changes only the queue request')
    assert(_FormationHandoff:Roster(queued.id)[1].x == frozen, 'renewal keeps the queue-time roster')
    assert(_FormationHandoff:FinishReturn(userId, queued) == nil, 'a queue cannot be closed as returned')
    close(queued, 'CANCELLED')
    log('[VRF][HandoffLifecycle] PASS renewal retains the fixed roster and confirmed cancellation unlocks')

    local committing = reserve()
    local matched = { key = 'local-lifecycle', home = profile, away = 'hf2602', homeAttempt = committing.data.requestId, awayAttempt = 'peer', homeSource = committing.data.source, awaySource = 'other', differentSources = false }
    _FormationService.SaveTimeoutSeconds = 1
    _StorageFaults:ConfigureMakerFaults(0, 0, 2.5)
    local barrierSeen = false
    local final = _FormationHandoff:FinalizeMatch(userId, committing, {
        resolve = function() return matched end, eligible = function() return true end, lifetime = 900,
        exclusive = function(write)
            -- Time this observation from commit, not from the earlier seal/read waits.
            _TimerService:SetTimerOnce(function()
                barrierSeen = not _FormationHandoff:CanCancel(committing)
            end, 0.1)
            return write()
        end,
    })
    assert(final == 'HANDOFF_SAVE_FAILED', 'a timed-out commit stays unconfirmed')
    assert(barrierSeen, 'the commit intent cannot be cancelled before its acknowledgement')
    assert(committing.data.state == 'COMMITTING' and _FormationHandoff:IsLockedForUser(userId), 'the commit boundary remains locked')
    assert(not _FormationHandoff:CancelEntry(userId, committing), 'an unconfirmed commit cannot return to a cancellable queue')
    assert(not _FormationHandoff:Reconcile(userId, committing), 'old bytes do not accept the commit')
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    _FormationService.SaveTimeoutSeconds = previousTimeout
    wait(3)
    assert(_FormationHandoff:ResumeTransfer(userId, committing, matched, 900), 'late durable bytes are reconciled before transfer')
    assert(committing.data.state == 'TRANSFER' and committing.data.matchKey == matched.key and committing.data.warpIssued ~= true, 'commit reaches transfer without issuing warp')
    assert(_FormationHandoff:Roster(committing.id)[1].x == frozen, 'commit keeps the queue-time roster')
    log('[VRF][HandoffLifecycle] PASS failed commit retries without cancellation or movement')

    _StorageFaults:ConfigureMakerFaults(0, 1, 0)
    local function eligible() return true end
    assert(_FormationHandoff:EnterMatch(userId, committing, eligible, function()
        error('unconfirmed admission must not move')
    end) == 'ADMISSION_SAVE_FAILED')
    assert(committing.data.state == 'TRANSFER' and _FormationHandoff:IsLockedForUser(userId), 'failed admission retains transfer')
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    assert(_FormationHandoff:EnterMatch(userId, committing, eligible, function()
        assert(committing.data.state == 'IN_ROOM', 'admission records the room before the move')
        return false
    end) == 'ROOM_MOVE_FAILED')
    assert(committing.data.state == 'TRANSFER', 'a failed move returns to transfer')
    assert(_FormationHandoff:EnterMatch(userId, committing, eligible, function() return true end) == 'ROOM_MOVE_OK')
    assert(committing.data.state == 'IN_ROOM', 'a move receipt retains the room')
    log('[VRF][HandoffLifecycle] PASS admission failure and withdrawal stay inside the handoff')

    _StorageFaults:ConfigureMakerFaults(0, 1, 0)
    assert(not _FormationHandoff:ReturnToLobby(userId, committing, function()
        error('an unconfirmed return must not move')
    end).stored, 'an unconfirmed return cannot leave the room')
    assert(committing.data.state == 'IN_ROOM', 'explicit return failure keeps the last confirmed room')
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    local returned = _FormationHandoff:ReturnToLobby(userId, committing, function()
        assert(committing.data.state == 'RETURNING', 'return retry is confirmed before movement')
        return true
    end)
    assert(returned.stored and returned.moved, 'confirmed return may move')
    assert(committing.data.state == 'RETURNING', 'return owns the next lifecycle step')
    close(committing, 'RETURNED')
    log('[VRF][HandoffLifecycle] PASS return failure retains the room and a confirmed return can close')

    local old = reserve()
    _FormationService.SaveTimeoutSeconds = 1
    _StorageFaults:ConfigureMakerFaults(0, 0, 2.5)
    assert(not _FormationHandoff:FailQueue(userId, old), 'a timed-out queue failure stays unconfirmed')
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    _FormationService.SaveTimeoutSeconds = previousTimeout
    local current = _FormationHandoff:Read(profile)
    assert(current ~= nil and _FormationHandoff:CancelEntry(userId, current), 'the late queue write is reconciled by cancellation')
    local newer = reserve()
    assert(not _FormationHandoff:FailQueue(userId, old), 'an old handle cannot change the new ticket')
    wait(3)
    local reloaded = _FormationHandoff:Read(profile)
    assert(reloaded ~= nil and reloaded.id == newer.id and reloaded.data.state == 'QUEUED' and _FormationHandoff:IsLockedForUser(userId), 'the late callback cannot overwrite or unlock the new reservation')
    close(reloaded, 'CANCELLED')
    log('[VRF][HandoffLifecycle] PASS uncertain queue failure and old callbacks stay fenced')
    local recoverable = reserve()
    _StorageFaults:ConfigureMakerFaults(1, 0, 0)
    assert(_FormationHandoff:OpenForUser(userId) == nil, 'failed own read cannot claim a fresh ticket')
    assert(_FormationHandoff:IsLocked(profile), 'failed read retains the edit lock')
    close(recoverable, 'CANCELLED')
    assert(not _FormationHandoff:IsLockedForUser(userId), 'confirmed close clears the failed-read lock')
    log('[VRF][HandoffLifecycle] PASS a confirmed close releases a prior failed-read lock')

end)
_FormationService.SaveTimeoutSeconds = previousTimeout
_StorageFaults:ConfigureMakerFaults(0, 0, 0)
if not ok then log('[VRF][HandoffLifecycle] FAIL '..tostring(detail)) end
