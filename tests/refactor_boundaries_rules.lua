-- Exercise actual policies with an isolated byte store and a deterministic clock.
Environment = { IsMakerPlay = function() return true end }
local storage = _FormationStorage
storage:UseBackend(_MemoryDocumentStorage:Create())
local function save(expected, bytes)
    local result
    storage:Save('P', 'doc', expected, bytes, false, function(status) result = status end)
    return result
end
local function read()
    local value
    storage:Read('P', 'doc', function(code, key, raw, status)
        assert(code == 0 and key == 'doc' and status == 'OK')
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
print('PASS storage CAS, offline handoff, standby, overlay and editor boundaries')
