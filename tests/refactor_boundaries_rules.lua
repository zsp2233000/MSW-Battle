-- Exercise actual policies with an isolated byte store and a deterministic clock.
Environment = { IsMakerPlay = function() return true end, IsPublishedPlay = function() return false end }
local storage = _FormationStorage
local memory = _MemoryDocumentStorage:Create()
storage:UseBackend(_StorageFaults:Wrap(memory))
local function save(expected, bytes)
    local result
    storage:Write('P', 'doc', expected, bytes, function(status) result = status end)
    return result
end
local function read()
    local value
    storage:Read('P', 'doc', function(status, key, raw)
        assert(key == 'doc' and status == 'OK')
        value = raw
    end)
    return value
end
_StorageFaults:ConfigureMakerGuardFailures(1)
assert(save('', 'first') == 'OK')
local lock = storage:LockName('P', 'doc')
assert(storage._T.releases[lock] and read() == 'first' and not storage._T.releases[lock])
assert(save('stale', 'wrong') == 'CONFLICT' and read() == 'first')
local completions = 0
local job = storage:Mutate('P', 'doc', { attempts = 2 }, function(raw)
    if raw == 'first' then assert(save(raw, 'concurrent') == 'OK') end
    return { bytes = raw .. '+edit', value = raw }
end, function(status, baseline)
    assert(status == 'OK' and baseline == 'concurrent')
    completions = completions + 1
end)
assert(job.closed and job.attempts == 2 and completions == 1 and read() == 'concurrent+edit')

-- The transfer reaches storage, but the acknowledgement arrives after the wait budget.
local handoff = _FormationHandoff
handoff:OnBeginPlay()
_FormationService = { SaveTimeoutSeconds = 1 }
_FormationSchema = { IsFinite = function(_, n) return type(n) == 'number' end }
local envelope = { schema = 1, profile = 'P', attempt = 'A', state = 'CANCELLED',
    started = 10, expires = 20, source = 'LOBBY', matchKey = '' }
_HttpService = { JSONDecode = function(_, raw) assert(raw == 'exact'); return envelope end }
local late, pauses = nil, 0
_TimerService = { SetTimerOnce = function(_, callback, delay)
    assert(delay == 2 and late == nil)
    late = callback
    return 1
end }
_MatchRuntime:UseRuntime({ Pause = function(_, seconds)
    assert(seconds == 0.05)
    pauses = pauses + 1
end })
local ticket = assert(handoff:Read('P'))
local record = handoff._T.records.P
record.attempt, ticket.id = 'A', 'A'
record.pending = { raw = 'exact', metadata = envelope }
_StorageFaults:ConfigureMakerSaveResponse(handoff.StorageKey, 'LATE', 2)
assert(handoff:Write(ticket, record, 'exact', envelope) == 'UNCERTAIN')
assert(pauses == 20 and record.pending and not record.writing)
assert(handoff:Reconcile('offline', ticket) and not record.pending and record.raw == 'exact')
local epoch = record.epoch
late()
assert(record.epoch == epoch and ticket.data.state == 'CANCELLED')
_MatchRuntime:UseRuntime(nil)
_StorageFaults:ConfigureMakerSaveResponse(handoff.StorageKey, '', 0)

-- Persist a disposable sealed ticket through the real document adapter.
local envelopes = {}
function _HttpService:JSONEncode(value)
    table.insert(envelopes, value)
    return tostring(#envelopes)
end
function _HttpService:JSONDecode(value) return envelopes[tonumber(value)] end
_FormationService.ProfileOwnedBy = function(_, user, profile) return user == 'owner' and profile == 'Q' end
local sealed = { schema = 1, profile = 'Q', attempt = 'B', state = 'TRANSFER', started = 10, expires = 20,
    source = 'LOBBY', matchKey = 'M', transfer = { coordinateSchema = 2, saved = '{}', fixed = '[]', confirmedRaw = '{}', editSlot = 1 } }
storage:Write('Q', handoff.StorageKey, '', _HttpService:JSONEncode(sealed), function(status) assert(status == 'OK') end)
local entry = assert(handoff:Read('Q'))
local dispatches = 0
local function warp(profile)
    assert(profile == 'Q' and handoff:Read('Q').data.warpIssued == true)
    dispatches = dispatches + 1
    return 42
end
local dispatched = handoff:DispatchWarp('owner', entry, warp)
assert(dispatched.issued and dispatched.serviceCode == 42)
local repeated = handoff:DispatchWarp('owner', entry, warp)
assert(not repeated.issued and repeated.previous and dispatches == 1)
local function eligible() return true end
_StorageFaults:ConfigureMakerFaults(0, 1, 0)
assert(handoff:EnterMatch('owner', entry, eligible, function() error('unconfirmed entry must not move') end) == 'ADMISSION_SAVE_FAILED')
assert(handoff:EnterMatch('owner', entry, eligible, function()
    assert(entry.data.state == 'IN_ROOM', 'move begins only after durable admission')
    return false
end) == 'ROOM_MOVE_FAILED')
assert(handoff:Read('Q').data.state == 'TRANSFER', 'confirmed failed movement rolls back to transfer')
assert(handoff:EnterMatch('owner', entry, eligible, function() return true end) == 'ROOM_MOVE_OK')
local returned = handoff:ReturnToLobby('owner', entry, function()
    assert(entry.data.state == 'RETURNING')
    return false
end)
assert(returned.stored and not returned.moved and handoff:Read('Q').data.state == 'RETURNING')
-- The audit ring uses the same replacement port, with or without fault decoration.
local audit = _GMOperationLog
local owner = storage:GlobalOwner(audit.StorageKey)
local nextGuid = 0
_UtilLogic.NewGuid = function() nextGuid = nextGuid + 1; return tostring(nextGuid) end
local guard = { profile = 'audit-player', key = 'example', lockName = 'audit-lock' }
local function metadata()
    return { target = guard.profile, key = guard.key, gm = 'test', timeMs = 1, outcome = 'PENDING', beforeExists = true }
end
local function append(status, uncertain)
    local key, bytes
    audit:AppendAudit(guard, metadata(), 'before', 'after', function(result, storedKey, pending, retained)
        assert(result == status and retained == uncertain)
        key, bytes = storedKey, pending
    end)
    return key, bytes
end
_StorageFaults:ConfigureMakerAuditFailures(1)
assert(append('TIMEOUT', false) == nil and storage:ReadNow(owner, guard.profile).status == 'MISSING',
    'the decorator never dispatches the failed transaction')
storage:UseBackend(memory)
_StorageFaults:ConfigureMakerAuditFailures(1)
local key, bytes = append('OK', false)
assert(key == guard.profile .. '_1' and bytes ~= nil)
assert(storage:ReadNow(guard.profile, guard.profile).status == 'MISSING', 'the global cursor is not stored under a player')
local documents = storage:ReadBatch(owner, { guard.profile, key, key .. '_before', key .. '_after' })
assert(documents.status == 'OK' and documents.values[key] == bytes
    and documents.values[key .. '_before'] == 'before' and documents.values[key .. '_after'] == 'after')
local record = _HttpService:JSONDecode(bytes)
local replacement = metadata()
replacement.id, replacement.outcome = record.id, 'SAVED'
audit:CompleteAudit(key, 'stale', replacement, function(status) assert(status ~= 'OK') end)
audit:CompleteAudit(key, bytes, replacement, function(status) assert(status == 'OK') end)
audit:ListAudit(guard.profile, function(status, records)
    assert(status == 'OK' and #records == 1 and records[1].id == record.id and records[1].outcome == 'SAVED')
end)
local snapshot = {}
assert(audit:ReadAuditBefore(guard, record.id, snapshot) == 'OK' and snapshot.exists and snapshot.raw == 'before')
storage:UseBackend(_StorageFaults:Wrap(memory))
assert(append('TIMEOUT', false) == nil and storage:ReadNow(owner, guard.profile).bytes == record.id,
    'direct injection did not consume the fault intended for a decorated adapter')
storage:UseBackend(nil)

-- Nested input owners must restore the original controller, never a guessed default.
local player = { PlayerControllerComponent = { Enable = true } }
_UserService = { LocalPlayer = player, GetUserEntityByUserId = function() return nil end }
_StandbyGuard:OnBeginPlay()
assert(_StandbyGuard:RunGM('missing', 'TEST_BATTLE', function() error('not a GM') end).blocked == 'NOT_GM')
assert(not _StandbyGuard:HasLease('missing'))
local layers = _OverlayCoordinator
layers:OnBeginPlay()
assert(layers:Open('MAP') and not layers:Open('GM'))
layers:SetLayer('MESSAGE', true)
layers:Close('MAP')
assert(not layers:HudVisible() and not player.PlayerControllerComponent.Enable)
layers:Close('MESSAGE')
assert(layers:HudVisible() and player.PlayerControllerComponent.Enable)

-- No entity tree or pointer gestures: replies are processed in submission order.
local state = _PlayerSkillManagementState
assert(not state:Readiness().blocked)
state:ReceiveServerState('SAVING')
state:OnBeginPlay()
assert(state:Readiness().code == 'SKILL_LOADOUT_PENDING')
state:ReceiveServerState('')
local initial = { 'a', 'b', '', '' }
assert(state:ReceiveOpen(state:Open(), true, initial, ''))
local first = assert(state:Place('a', 2))
local second = assert(state:Place('b', 3))
assert(second.predecessor == first.sequence and state:View().slots[3] == 'b')
assert(state:ReceiveDrop(second.sequence, true, {'', 'a', 'b', ''}, '', false, false) == '')
assert(state:Readiness().blocked)
assert(state:ReceiveDrop(first.sequence, false, {}, 'TIMEOUT', true, true) == 'ROLLBACK')
assert(table.concat(state:View().slots, ',') == 'a,b,,' and not state:Held())
assert(state:Readiness().code == 'SKILL_LOADOUT_UNCONFIRMED')
-- GM commands keep numeric wire diagnostics distinct from named presentation reasons.
local listAudit = _GMOperationLog.ListAudit
for _, case in ipairs({
    {status = 'TIMEOUT', code = 1000004, reason = 'TIMEOUT', label = '逾時'},
    {status = 'CREDIT', code = 1000005, reason = 'CREDIT', label = 'Credit 不足'},
    {status = 'FAILED', code = 1000001, label = '1000001'},
}) do
    _GMOperationLog.ListAudit = function(_, profile, reply) reply(case.status, {}) end
    local result
    _GMCommandService:Execute('6Y9NGB', {kind = 'LIST_AUDIT', profile = 'fixture'}, function(response) result = response end)
    assert(result.status == 'STORAGE_ERROR' and result.code == case.code and result.reason == case.reason)
    assert(result.storageStatus == nil, 'internal storage status must not leak into the RPC')
    local banner = _GMPanelText:Describe({status = result.status, lastCommand = 'LIST_AUDIT',
        errorReason = result.reason, diagnosticCode = result.code})
    assert(string.find(banner.message, '（' .. case.label .. '）', 1, true), banner.message)
end
_GMOperationLog.ListAudit = listAudit

-- Navigating the GM panel shows the destination, never a transient progress message.
local view = { item = "ECONOMY", target = "P", loaded = "P", status = "LOADING" }
assert(_GMPanelText:Describe(view).message == "玩家代碼：P")
assert(_GMPanelText:Title(view) == "GM 面板 · 楓幣與技能等級")
view.history, view.status = true, "HISTORY_LOADING"
assert(_GMPanelText:Describe(view).message == "玩家代碼：P")
assert(_GMPanelText:Title(view) == "GM 面板 · 操作紀錄")
view.history, view.online, view.status = false, true, "PLAYERS_LOADING"
assert(_GMPanelText:Describe(view).message == "請選擇在線玩家")
assert(_GMPanelText:Title(view) == "GM 面板 · 在線玩家")
print('PASS storage CAS, offline handoff, standby, overlay and editor boundaries')
