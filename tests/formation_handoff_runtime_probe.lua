-- server_main, with a dedicated Maker virtual player whose saved active formation is ready.
local ok, detail = pcall(function()
    assert(_FormationHandoff ~= nil, 'FormationHandoff interface is required')
    local player
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if user.PlayerComponent.ProfileCode == 'hf2601' then player = user break end
    end
    assert(isvalid(player), 'requires the dedicated hf2601 virtual player')
    local userId, profile = player.PlayerComponent.UserId, player.PlayerComponent.ProfileCode
    local ticket = _FormationHandoff:Read(profile)
    assert(ticket ~= nil and (ticket.data == nil or ticket.data.state == 'CANCELLED' or ticket.data.state == 'RETURNED'), 'no unfinished fixture match')
    assert(_FormationHandoff:Reserve(userId, ticket, {attempt=_UtilLogic:NewGuid(), requestId=_UtilLogic:NewGuid(), source=_WorldInstanceService.WorldInstanceId, adapter='local'}), 'reserve the confirmed active formation')
    assert(ticket.data.transfer == nil and ticket.raw == nil, 'ticket exposes metadata only')
    local original = _FormationHandoff:Roster(ticket.id)
    assert(original ~= nil and #original == 1 and original[1].x == -3.25, 'known queue-time formation')
    original[1].x = -7.25
    assert(_FormationHandoff:Roster(ticket.id)[1].x == -3.25, 'rosters are detached')
    local session = _FormationService:GetSession(userId)
    local revision = session.saved.slots[tostring(session.editSlot)].revision
    assert(_FormationHandoff:IsLockedForUser(userId), 'a durable reservation owns editing')
    local matched = { key = 'reserve-' .. ticket.id, home = profile, away = 'hf2602', homeAttempt = ticket.data.requestId }
    local sealed = false
    local result = _FormationHandoff:FinalizeMatch(userId, ticket, {
        resolve = function() return matched end, eligible = function() return true end, lifetime = 900,
        exclusive = function()
            -- Observe the sealed boundary without starting a durable match.
            sealed = ticket.data.state == 'SAVING'
            return false
        end,
    })
    assert(sealed and result == 'HANDOFF_SAVE_FAILED' and _FormationHandoff:CanCancel(ticket), 'sealed and still cancellable before commit')
    assert(_FormationHandoff:IsLockedForUser(userId), 'sealing locks editing for this profile')
    assert(_FormationHandoff:Roster(ticket.id)[1].x == -3.25, 'sealing never replaces the queue-time formation')
    assert(session.saved.slots[tostring(session.editSlot)].revision == revision, 'matching writes nothing')
    local capture = _FormationService:ExportConfirmed(userId)
    assert(capture ~= nil and capture.saved ~= nil and capture.drafts == nil and capture.autoSaveMessage == nil, 'the handoff carries confirmed content only')
    assert(_FormationHandoff:CancelEntry(userId, ticket), 'close the fixture reservation')
    assert(not _FormationHandoff:IsLockedForUser(userId), 'closing releases the lock')
    assert(_FormationHandoff:Roster(ticket.id) == nil, 'closed tickets cannot supply a roster')
    log('[VRF][HandoffReserve] PASS metadata-only ticket; immutable detached roster; no automatic save; no unsaved content in the handoff; close')
end)
if not ok then log('[VRF][HandoffReserve] FAIL '..tostring(detail)) end
