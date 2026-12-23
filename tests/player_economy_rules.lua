-- Offline behavior rules for PlayerEconomyRules and PlayerEconomyStorage (#161).
-- Runs through player_economy_local.cjs with real FormationStorage CAS, MemoryDocumentStorage, StorageFaults, and shared json_codec_support.lua.
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

local sentRoomEvents = {}
local sentInstanceEvents = {}
local localRefreshes = {}
SendEventRequestResultCode = { OK = 0 }
PlayerEconomyUpdatedEvent = function() return { ProfileCode = "" } end
_RoomService = {
    StaticRoomKey = "__main__",
    IsInstanceRoom = function() return true end,
    RequestSendEventToRoomAsync = function(_, event, key, cb)
        table.insert(sentRoomEvents, { profile = event.ProfileCode, key = key })
        if cb ~= nil then cb(SendEventRequestResultCode.OK) end
    end,
}
_WorldInstanceService = {
    RequestSendEventToAllWorldInstancesAsync = function(_, event, cb)
        table.insert(sentInstanceEvents, { profile = event.ProfileCode })
        if cb ~= nil then cb(SendEventRequestResultCode.OK) end
    end,
}
_FactionWar = {
    RefreshTownMesosForProfile = function(_, profile) table.insert(localRefreshes, profile) end,
}

local timers = {}
local nextTimer = 0
_TimerService = {
    SetTimerOnce = function(_, fn, _)
        nextTimer = nextTimer + 1
        timers[nextTimer] = fn
        return nextTimer
    end,
    ClearTimer = function(_, id)
        timers[id] = nil
    end,
}
local function drainTimers()
    local guard = 0
    while next(timers) ~= nil do
        guard = guard + 1
        assert(guard <= 50, "timer loop did not settle")
        local ids = {}
        for id, _ in pairs(timers) do table.insert(ids, id) end
        table.sort(ids)
        local fn = timers[ids[1]]
        timers[ids[1]] = nil
        fn()
    end
end

Environment = {
    IsMakerPlay = function() return true end,
    IsPublishedPlay = function() return false end,
}
log = function() end
log_error = function() end

local rules, storage = _PlayerEconomyRules, _PlayerEconomyStorage
local guid = 0
_UtilLogic = { NewGuid = function() guid = guid + 1; return string.format("%032x", guid) end }
DateTime = { UtcNow = { Elapsed = 1000 } }

local function resetBackend()
    timers = {}
    _StorageFaults._T = {}
    local backend = _MemoryDocumentStorage:Create()
    _FormationStorage._T = {}
    _FormationStorage:UseBackend(backend)
    return backend
end

local function readRaw(backend, profile)
    local _, raw = backend:Storage(profile):GetAndWait(storage.StorageKey)
    return raw
end

local function seedRaw(backend, profile, raw)
    backend:Storage(profile):SetAsync(storage.StorageKey, raw, function() end)
end

local function readDoc(profile)
    local outStatus, outDoc, outRaw = nil, nil, nil
    storage:Read(profile, function(status, doc, raw)
        outStatus, outDoc, outRaw = status, doc, raw
    end)
    return outStatus, outDoc, outRaw
end

-- 1. Defaults & validation rules (0 initial mesos, no gameplay cap, 1..10 skill levels).
local def = rules:DefaultDocument()
check(def.schema == 1 and def.mesos == 0 and next(def.skillLevels) == nil and #def.settled == 0, "default document starts at 0 mesos, empty skills and settled")
local def2 = rules:DefaultDocument()
def2.mesos = 99
check(def.mesos == 0, "DefaultDocument returns a fresh table")
check(rules:IsValidMesos(0) and rules:IsValidMesos(9007199254740991), "mesos allows 0 up to safe integer ceiling")
check(not rules:IsValidMesos(-1) and not rules:IsValidMesos(1.5) and not rules:IsValidMesos("10")
    and not rules:IsValidMesos(0 / 0) and not rules:IsValidMesos(math.huge)
    and not rules:IsValidMesos(9007199254740992), "mesos rejects negative, fractional, string, NaN, inf, and unsafe integer")
check(rules:IsValidSkillLevel(1) and rules:IsValidSkillLevel(10), "skill levels accept 1..10")
check(not rules:IsValidSkillLevel(0) and not rules:IsValidSkillLevel(11)
    and not rules:IsValidSkillLevel(2.5) and not rules:IsValidSkillLevel("5"), "skill levels reject outside 1..10 and non-integers")

local emptyEncoded = storage:Encode(def)
check(emptyEncoded == '{"schema":1,"mesos":0,"skillLevels":{},"settled":[]}', "empty document encodes valid empty JSON object and array: " .. tostring(emptyEncoded))
local largeDoc = { schema = 1, mesos = 9007199254740991, skillLevels = { skill_delisted = 7, skill_a = 10 }, settled = { "m-1" } }
local largeEncoded = storage:Encode(largeDoc)
check(string.find(largeEncoded, "9007199254740991", 1, true) ~= nil, "large integer mesos avoids scientific notation")
local decodedLarge = storage:Decode(largeEncoded)
check(decodedLarge ~= nil and decodedLarge.mesos == 9007199254740991 and decodedLarge.skillLevels.skill_delisted == 7, "round-trip preserves large mesos and delisted skill levels")

-- 2. New account Read returns default 0 mesos without writing storage.
local backend = resetBackend()
local st, doc, raw = readDoc("p1")
check(st == _DocumentCodes.OkStatus and doc.mesos == 0 and raw == "", "new account Read returns OK default 0")
check(readRaw(backend, "p1") == nil, "new account Read does not write to storage")

-- #166: the real shared storage guard excludes unconfirmed writes, even if old bytes are readable.
do
    local guarded = resetBackend()
    seedRaw(guarded, "buyer", storage:Encode({ schema = 1, mesos = 100, skillLevels = {}, settled = {} }))
    local nextRaw = storage:Encode({ schema = 1, mesos = 50, skillLevels = { fire = 2 }, settled = {} })
    local lease
    _FormationStorage:BeginExclusive("buyer", storage.StorageKey, function(status, guard)
        assert(status == "OK")
        lease = guard
    end)
    _FormationStorage:KeepUncertain(lease, nextRaw, false)
    local function snapshot() return storage:ReadForMatch("buyer", 2, function() return true end) end
    check(snapshot().failure == "SKILL_LEVELS_PENDING", "still-readable old bytes cannot admit a queue while the CAS is uncertain")
    seedRaw(guarded, "buyer", nextRaw)
    check(snapshot().failure == "SKILL_LEVELS_PENDING", "first retry observes late bytes but does not admit through a held guard")
    check(snapshot().levels.fire == 2, "confirmed late write releases the shared guard and fresh queue sees the upgraded level")
    _StorageFaults:ConfigureMakerFaults(1, 0, 0)
    _FormationStorage:UseBackend(_StorageFaults:Wrap(guarded))
    check(snapshot().failure == "SKILL_LEVELS_READ_FAILED", "transport read failure refuses the queue")
    check(snapshot().levels.fire == 2, "failed read permits a later retry without an orphaned guard")
    local dispatch = guarded.Dispatch
    guarded.Dispatch = function(self, operation, key, perform, complete)
        dispatch(self, operation, key, perform, function(code, loadedKey, raw)
            if operation == "READ" then
                _FormationStorage:BeginExclusive("buyer", storage.StorageKey, function(status, guard)
                    assert(status == "OK")
                    seedRaw(guarded, "buyer", storage:Encode({ schema = 1, mesos = 0, skillLevels = { fire = 3 }, settled = {} }))
                    _FormationStorage:EndExclusive(guard)
                end)
            end
            complete(code, loadedKey, raw)
        end)
    end
    check(snapshot().failure == "SKILL_LEVELS_PENDING", "read is refused if a writer acquires and releases during the read")
    guarded.Dispatch = dispatch
    check(snapshot().levels.fire == 3, "retry starts from the new confirmed version")
    backend = resetBackend()
end

-- 3. Reward calculations: human=10, guard=5, invalid counts rejected.
local humanReward = rules:CalculateMatchReward({ m1 = 2, m2 = 1 }, false)
check(humanReward ~= nil and humanReward.kills == 3 and humanReward.mesos == 30, "human opponent awards 10 mesos per enemy kill")
local guardReward = rules:CalculateMatchReward({ m1 = 2, m2 = 1 }, true)
check(guardReward ~= nil and guardReward.kills == 3 and guardReward.mesos == 15, "guard opponent awards 5 mesos per enemy kill")
local zeroReward = rules:CalculateMatchReward({}, false)
check(zeroReward ~= nil and zeroReward.kills == 0 and zeroReward.mesos == 0, "zero kills computes 0 reward")
check(rules:CalculateMatchReward({ m1 = -1 }, false) == nil, "negative kill count rejected")
check(rules:CalculateMatchReward({ m1 = 1.5 }, false) == nil, "fractional kill count rejected")
check(rules:CalculateMatchReward({ m1 = 7 }, false) == nil, "kill count > 6 rejected")
check(rules:CalculateMatchReward({ [""] = 1 }, false) == nil, "empty monster id rejected")
check(rules:CalculateMatchReward({ m1 = 4, m2 = 3 }, false) == nil, "total kills > 6 rejected")

-- 4. Settle human & guard matches, preserve skillLevels, dedup same matchId.
backend = resetBackend()
seedRaw(backend, "p1", storage:Encode({ schema = 1, mesos = 25, skillLevels = { skill_delisted = 6, skill_meteor = 3 }, settled = { "m-old" } }))
local op1 = storage:Settle("p1", "m-human", { tank = 2, shooter = 1 }, false)
check(op1.status == "SAVED" and op1.gained == 30 and op1.kills == 3 and op1.mesos == 55 and op1.duplicate == false, "human settlement adds 30 mesos atomically")
st, doc = readDoc("p1")
check(st == _DocumentCodes.OkStatus and doc.mesos == 55 and doc.skillLevels.skill_delisted == 6 and doc.skillLevels.skill_meteor == 3, "settlement preserves skill levels including delisted")
check(#doc.settled == 2 and doc.settled[2] == "m-human", "settlement records matchId")

local opDup = storage:Settle("p1", "m-human", { tank = 2, shooter = 1 }, false)
check(opDup.status == "SAVED" and opDup.duplicate == true and opDup.gained == 0 and opDup.mesos == 55, "duplicate matchId does not double-award")
st, doc = readDoc("p1")
check(doc.mesos == 55 and #doc.settled == 2, "storage unchanged on duplicate matchId")

local opGuard = storage:Settle("p1", "m-guard", { tank = 3 }, true)
check(opGuard.status == "SAVED" and opGuard.gained == 15 and opGuard.kills == 3 and opGuard.mesos == 70, "guard settlement adds 5 per kill")

-- Zero-kill match still records matchId and confirms existing balance.
local opZero = storage:Settle("p1", "m-zero", {}, false)
check(opZero.status == "SAVED" and opZero.gained == 0 and opZero.kills == 0 and opZero.mesos == 70, "zero-kill settlement succeeds with 0 gained")

-- 5. FIFO eviction keeps at most 20 settled entries.
backend = resetBackend()
for i = 1, 21 do
    local op = storage:Settle("p2", "m-" .. tostring(i), { slime = 1 }, false)
    check(op.status == "SAVED" and op.mesos == i * 10, "settle #" .. tostring(i))
end
st, doc, raw = readDoc("p2")
check(st == _DocumentCodes.OkStatus and #doc.settled == 20 and doc.settled[1] == "m-2" and doc.settled[20] == "m-21", "settled list keeps latest 20 entries FIFO")
check(#raw <= 4000, "20 settled entries stay well under 4,000 bytes")

-- 6. Corrupt documents fail closed and are NEVER overwritten.
local corruptSamples = {
    "{bad json",
    '{"schema":2,"mesos":0,"skillLevels":{},"settled":[]}',
    '{"schema":1,"mesos":-5,"skillLevels":{},"settled":[]}',
    '{"schema":1,"mesos":0,"skillLevels":{"s":11},"settled":[]}',
    '{"schema":1,"mesos":0,"skillLevels":{"s":0},"settled":[]}',
    '{"schema":1,"mesos":0,"skillLevels":{},"settled":["a","a"]}',
    '{"schema":1,"mesos":0,"skillLevels":{},"settled":[],"extra":1}',
    '{"schema":1,"mesos":0,"skillLevels":{},"settled":["1","2","3","4","5","6","7","8","9","10","11","12","13","14","15","16","17","18","19","20","21"]}',
}
for i, corrupt in ipairs(corruptSamples) do
    backend = resetBackend()
    seedRaw(backend, "bad", corrupt)
    local readSt, readD = readDoc("bad")
    check(readSt == _DocumentCodes.InvalidStatus and readD == nil, "corrupt sample " .. tostring(i) .. " fails closed on Read")
    local opBad = storage:Settle("bad", "m-bad", { slime = 1 }, false)
    check(opBad.status == "FAILED", "corrupt sample " .. tostring(i) .. " fails closed on Settle")
    check(readRaw(backend, "bad") == corrupt, "corrupt sample " .. tostring(i) .. " bytes never overwritten")
end

-- 7. Overflow ceiling and 4,000-byte ceiling fail closed without overwriting.
backend = resetBackend()
seedRaw(backend, "max", storage:Encode({ schema = 1, mesos = 9007199254740990, skillLevels = {}, settled = {} }))
local beforeMax = readRaw(backend, "max")
local opOverflow = storage:Settle("max", "m-over", { slime = 1 }, false)
check(opOverflow.status == "FAILED" and readRaw(backend, "max") == beforeMax, "safe integer overflow fails closed without overwriting")

backend = resetBackend()
local giantSkills = {}
for i = 1, 105 do giantSkills["skill_long_identifier_padding_" .. tostring(i)] = 2 end
local almostFull = storage:Encode({ schema = 1, mesos = 10, skillLevels = giantSkills, settled = {} })
check(#almostFull > 3900 and #almostFull <= 4000, "test fixture sits just under 4000 bytes: " .. tostring(#almostFull))
seedRaw(backend, "full", almostFull)
local opTooBig = storage:Settle("full", "m-very-long-match-identifier-that-pushes-past-the-4000-byte-ceiling-" .. string.rep("x", 60), { slime = 1 }, false)
check(opTooBig.status == "FAILED" and readRaw(backend, "full") == almostFull, "document exceeding 4000 bytes fails closed without overwriting")

-- 8. Fault injection: transient read/write errors retry and preserve original award when lost ack commits.
backend = resetBackend()
_StorageFaults:ConfigureMakerFaults(1, 0, 0)
_FormationStorage:UseBackend(_StorageFaults:Wrap(backend))
local opReadRetry = storage:Settle("p3", "m-retry-read", { slime = 2 }, false)
drainTimers()
check(opReadRetry.status == "SAVED" and opReadRetry.gained == 20 and opReadRetry.mesos == 20 and opReadRetry.attempts >= 2, "transient read error retries cleanly")

-- Lost write ack after real commit: retry sees matchId in settled, no double-award, original gained preserved.
backend = resetBackend()
local droppedOnce = false
local realDispatch = backend.Dispatch
backend.Dispatch = function(self, operation, key, perform, complete)
    if operation == "WRITE" and key == storage.StorageKey and not droppedOnce then
        droppedOnce = true
        realDispatch(self, operation, key, perform, function()
            complete(_DocumentCodes.Timeout, false)
        end)
        return
    end
    realDispatch(self, operation, key, perform, complete)
end
local opLostAck = storage:Settle("p4", "m-lost-ack", { slime = 2 }, false)
drainTimers()
check(opLostAck.status == "SAVED" and opLostAck.duplicate == true and opLostAck.gained == 20 and opLostAck.mesos == 20, "lost ack retry preserves gained without double-awarding")
st, doc = readDoc("p4")
check(doc.mesos == 20 and #doc.settled == 1, "storage holds single 20 meso award after lost ack")

-- Exhausted write failures end FAILED.
backend = resetBackend()
_StorageFaults:ConfigureMakerFaults(0, 10, 0)
_FormationStorage:UseBackend(_StorageFaults:Wrap(backend))
local opExhausted = storage:Settle("p5", "m-fail", { slime = 1 }, false)
drainTimers()
check(opExhausted.status == "FAILED", "exhausted write retries fail cleanly")

-- Concurrent update between Read and Write triggers CAS conflict retry and keeps both updates.
backend = resetBackend()
seedRaw(backend, "p6", storage:Encode({ schema = 1, mesos = 10, skillLevels = {}, settled = {} }))
local injected = false
local innerStorage = backend.Storage
local firstWrite = true
backend.Storage = function(self, owner)
    local bucket = innerStorage(self, owner)
    if not injected then
        injected = true
        local origUpdate = bucket.UpdateAsync
        local origSet = bucket.SetAsync
        bucket.UpdateAsync = function(b, key, expected, rawValue, cb)
            if firstWrite and key == storage.StorageKey then
                firstWrite = false
                origSet(b, key, storage:Encode({ schema = 1, mesos = 100, skillLevels = { s1 = 4 }, settled = { "other" } }), function() end)
                cb(_DocumentCodes.NotFound, key, nil)
                return
            end
            origUpdate(b, key, expected, rawValue, cb)
        end
    end
    return bucket
end
local opCas = storage:Settle("p6", "m-cas", { slime = 2 }, false)
drainTimers()
check(opCas.status == "SAVED" and opCas.gained == 20 and opCas.mesos == 120, "CAS conflict retries from latest balance")
st, doc = readDoc("p6")
check(doc.mesos == 120 and doc.skillLevels.s1 == 4 and #doc.settled == 2, "both concurrent update and settlement survive CAS retry")

-- A spender must not replay against a newly credited balance after a CAS conflict.
firstWrite, injected = true, false
local conflict
storage:Upgrade("p6", "s1", 4, function() return {{SkillId="s1"}} end, function(status) conflict=status end)
check(conflict == "FUNDS", "insufficient balance cannot be charged")
seedRaw(backend, "p6", storage:Encode({ schema=1, mesos=300, skillLevels={s1=4}, settled={} }))
injected = false
storage:Upgrade("p6", "s1", 4, function() return {{SkillId="s1"}} end, function(status) conflict=status end)
drainTimers()
st, doc = readDoc("p6")
check(conflict == _DocumentCodes.ConflictStatus and doc.mesos == 100 and doc.skillLevels.s1 == 4, "CAS loser must reload without charging")

-- 9. Invalid inputs fail immediately; OnEndPlay abandons pending work.
backend = resetBackend()
local opInvalidProfile = storage:Settle("", "m-x", { slime = 1 }, false)
local opInvalidMatch = storage:Settle("p7", "", { slime = 1 }, false)
local opInvalidDeaths = storage:Settle("p7", "m-x", { slime = 7 }, false)
check(opInvalidProfile.status == "FAILED" and opInvalidMatch.status == "FAILED" and opInvalidDeaths.status == "FAILED", "invalid inputs fail immediately")

local held = nil
local heldBackend = _MemoryDocumentStorage:Create()
local origDispatch = heldBackend.Dispatch
heldBackend.Dispatch = function(self, operation, key, perform, complete)
    if operation == "READ" and key == storage.StorageKey then
        held = function() origDispatch(self, operation, key, perform, complete) end
        return
    end
    origDispatch(self, operation, key, perform, complete)
end
_FormationStorage:UseBackend(heldBackend)
local opPending = storage:Settle("p8", "m-pending", { slime = 1 }, false)
check(opPending.status == "PENDING", "held read keeps settlement PENDING")
storage:OnEndPlay()
check(opPending.status == "FAILED", "OnEndPlay marks pending settlement FAILED")
if held ~= nil then held() end
check(opPending.status == "FAILED" and readRaw(heldBackend, "p8") == nil, "late callback after OnEndPlay cannot resurrect or write")

-- 10. Settlement notifies static room and other world instances (and refreshes directly in static room).
sentRoomEvents, sentInstanceEvents, localRefreshes = {}, {}, {}
backend = resetBackend()
_RoomService.IsInstanceRoom = function() return true end
local opNotify = storage:Settle("p9", "m-notify", { slime = 1 }, false)
check(opNotify.status == "SAVED" and #sentRoomEvents == 1 and sentRoomEvents[1].profile == "p9" and sentRoomEvents[1].key == "__main__", "instance settlement sends updated event to static room")
check(#sentInstanceEvents == 1 and sentInstanceEvents[1].profile == "p9", "instance settlement also notifies other world instances")
local opNotifyDup = storage:Settle("p9", "m-notify", { slime = 1 }, false)
check(opNotifyDup.duplicate and #sentRoomEvents == 1, "duplicate settlement without new gain skips redundant notify")
_RoomService.IsInstanceRoom = function() return false end
local opLocalNotify = storage:Settle("p9", "m-notify-local", { slime = 1 }, false)
check(opLocalNotify.status == "SAVED" and #localRefreshes == 1 and localRefreshes[1] == "p9", "static room settlement refreshes town balance directly")

-- #163: quote a published skill and buy exactly the level displayed.
do
    local skill = { SkillId = "fire", Damage = 20, DamagePerLevel = 2 }
    local library = { skill }
    local function buy(level, allowed)
        local status, result
        storage:Upgrade("buyer", "fire", level, function()
            if allowed ~= false then return library end
        end, function(s, r) status, result = s, r end)
        drainTimers()
        return status, result
    end
    backend = resetBackend()
    check(buy(1) == "FUNDS", "new players cannot spend")
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=2250, settled={"match"}, skillLevels={removed=7}}))
    check(buy(1, false) == "LOCKED", "locked player cannot spend")
    library = {}
    check(buy(1) == "UNLISTED", "delisted skill cannot be bought")
    library = {skill}
    for level = 1, 9 do
        local status, result = buy(level)
        check(status == "OK" and result.skillLevels.fire == level + 1, "upgrade once")
        check(buy(level) == "STALE", "replayed click never buys another level")
    end
    st, doc = readDoc("buyer")
    check(doc.mesos == 0 and doc.settled[1] == "match" and doc.skillLevels.removed == 7, "2250 total; history and unlisted levels survive")
    local rows = _SkillUpgrade:Rows(doc, library)
    check(#rows == 1 and rows[1].id == "fire" and rows[1].cost == 0, "only published skills appear")
    local restored = _SkillUpgrade:Rows(doc, {{SkillId="removed", Damage=12, DamagePerLevel=1}})
    check(#restored == 1 and restored[1].level == 7 and restored[1].cost == 350
        and restored[1].damage == 18 and restored[1].nextDamage == 19, "relisted skill resumes stored level and price")
    check(buy(10) == "MAX" and rules:SkillDamage(skill, 10) == 38, "max damage and cap")
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=200, settled={}, skillLevels={}}))
    local dispatch = backend.Dispatch
    backend.Dispatch = function(self, op, key, perform, cb)
        if op == "WRITE" then
            dispatch(self, op, key, perform, function() cb(_DocumentCodes.Timeout, false) end)
        else dispatch(self, op, key, perform, cb) end
    end
    check(buy(1) == _DocumentCodes.TimeoutStatus, "lost acknowledgement requires reread")
    st, doc = readDoc("buyer")
    check(doc.mesos == 150 and doc.skillLevels.fire == 2, "confirmed by reread, not blind repeat")
end

-- A write still waiting to be dispatched cannot buy a level after the request timed out.
do
    backend = resetBackend()
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=100, settled={}, skillLevels={}}))
    local dispatch, held = backend.Dispatch, nil
    backend.Dispatch = function(self, op, key, perform, cb)
        if op == "WRITE" or op == "PREPARE" then
            held = function() dispatch(self, op, key, perform, cb) end
        else
            dispatch(self, op, key, perform, cb)
        end
    end
    local status
    storage:Upgrade("buyer", "fire", 1, function() return {{SkillId="fire"}} end, function(s) status = s end)
    check(held ~= nil and status == nil, "purchase is waiting to dispatch")
    drainTimers()
    check(status == "TIMEOUT", "waiting purchase times out")
    backend.Dispatch = dispatch
    check(storage:ReadForMatch("buyer", 2, function() return true end).levels ~= nil, "confirmed old level can queue")
    held()
    local _, confirmed = readDoc("buyer")
    check(confirmed.mesos == 100 and confirmed.skillLevels.fire == nil, "a closed purchase cannot charge after queue admission")
end

-- An unconfirmed native commit is visible through the persisted document, even without the local writer guard.
do
    backend = resetBackend()
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=100, settled={}, skillLevels={}}))
    local bucket = backend:Storage("buyer")
    local cas, late, writes = bucket.UpdateAsync, nil, 0
    bucket.UpdateAsync = function(self, key, expected, value, reply)
        writes = writes + 1
        if writes ~= 2 then cas(self, key, expected, value, reply) return end
        late = function() cas(self, key, expected, value, function(code) check(code ~= 0, "old native CAS is fenced after recovery") end) end
        reply(_DocumentCodes.Timeout, key, nil)
    end
    local status
    storage:Upgrade("buyer", "fire", 1, function() return {{SkillId="fire"}} end, function(s) status = s end)
    check(status == "TIMEOUT" and late ~= nil, "the dispatched purchase timed out without committing")
    -- A different instance can see the same bytes but has no access to the original local guard or lease.
    backend.ObserveGuard = function() return { status = "OK", version = "" } end
    check(storage:ReadForMatch("buyer", 2, function() return true end).failure == "SKILL_LEVELS_PENDING", "another instance refuses unconfirmed levels")
    DateTime.UtcNow.Elapsed = 60000
    local result, confirmed = readDoc("buyer")
    check(result == "OK" and confirmed.mesos == 100, "explicit reread safely recovers the uncommitted purchase")
    late()
    check(storage:ReadForMatch("buyer", 2, function() return true end).levels.fire == nil, "fresh queue sees unchanged levels")
    storage:Upgrade("buyer", "fire", 1, function() return {{SkillId="fire"}} end, function(s) status = s end)
    local _, upgraded = readDoc("buyer")
    check(status == "OK" and upgraded.skillLevels.fire == 2 and upgraded.mesos == 50, "fresh purchase succeeds once after reconciliation")
end

-- A late prepare has not submitted any debit. It can cancel its own marker immediately.
do
    backend = resetBackend()
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=100, settled={}, skillLevels={}}))
    local dispatch, acknowledge = backend.Dispatch, nil
    backend.Dispatch = function(self, op, key, perform, cb)
        if op == "PREPARE" then
            return dispatch(self, op, key, perform, function(code) acknowledge = function() cb(code) end end)
        end
        dispatch(self, op, key, perform, cb)
    end
    local status
    storage:Upgrade("buyer", "fire", 1, function() return {{SkillId="fire"}} end, function(s) status = s end)
    check(acknowledge ~= nil, "native prepare saved but ack is held")
    drainTimers()
    check(status == "TIMEOUT", "lost prepare ack expires the request")
    acknowledge()
    local confirmedStatus, confirmed = readDoc("buyer")
    check(confirmedStatus == "OK" and confirmed.mesos == 100 and not confirmed.skillLevels.fire,
        "late prepare acknowledgement cancels the reservation before expiry without debiting")
end

-- The scoped Maker injector can fail prepare without affecting reads or normal settlement.
do
    backend = resetBackend()
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=100, settled={}, skillLevels={}}))
    _FormationStorage:UseBackend(_StorageFaults:Wrap(backend))
    _StorageFaults:ConfigureMakerSnapshotResponse(storage.StorageKey, "PREPARE", "FAIL", 0)
    local status
    storage:Upgrade("buyer", "fire", 1, function() return {{SkillId="fire"}} end, function(s) status = s end)
    local confirmedStatus, confirmed = readDoc("buyer")
    check(status == "TIMEOUT" and confirmedStatus == "OK" and confirmed.mesos == 100,
        "prepare fault preserves confirmed bytes")
    local settlement = storage:Settle("buyer", "other-match", {slime=1}, false)
    check(settlement.status == "SAVED" and settlement.mesos == 110, "prepare fault does not leak onto ordinary writes")
end

-- Republishing the library after prepare can withdraw a skill without losing the real refusal reason.
do
    backend = resetBackend()
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=100, settled={}, skillLevels={}}))
    local dispatch, listed = backend.Dispatch, true
    backend.Dispatch = function(self, op, key, perform, cb)
        if op == "WRITE" then listed = false end
        dispatch(self, op, key, perform, cb)
    end
    local status
    storage:Upgrade("buyer", "fire", 1, function() return listed and {{SkillId="fire"}} or {} end,
        function(s) status = s end)
    local confirmedStatus, confirmed = readDoc("buyer")
    check(status == "UNLISTED" and confirmedStatus == "OK" and confirmed.mesos == 100,
        "a skill delisted before final dispatch is reported as unlisted and not charged")
end

-- Definitive final debit refusal can clear the reservation immediately, including a
-- reply arriving after the client timeout. Failed cleanup keeps the fence in place.
for _, scenario in ipairs({ "immediate", "late", "blocked cleanup" }) do
    backend = resetBackend()
    seedRaw(backend, "buyer", storage:Encode({schema=1, mesos=100, settled={}, skillLevels={}}))
    local dispatch, deliver = backend.Dispatch, nil
    backend.Dispatch = function(self, op, key, perform, cb)
        if op == "WRITE" then
            if scenario == "late" then deliver = function() cb(_DocumentCodes.Credit) end
            else cb(_DocumentCodes.Credit) end
        elseif op == "COMPARE" and scenario == "blocked cleanup" then
            cb(_DocumentCodes.Credit)
        else
            dispatch(self, op, key, perform, cb)
        end
    end
    local savedLog, lines = log, {}
    log = function(message) table.insert(lines, message) end
    local replies = {}
    storage:Upgrade("buyer", "fire", 1, function() return {{SkillId="fire"}} end,
        function(s) table.insert(replies, s) end)
    if scenario == "late" then
        drainTimers()
        check(#replies == 1 and replies[1] == "TIMEOUT", "frontend times out before final credit refusal")
        assert(deliver)()
        check(#replies == 1 and table.concat(lines, "\n"):find("status=CREDIT late=true", 1, true),
            "late refusal is logged without sending a duplicate reply")
    elseif scenario == "blocked cleanup" then
        check(#replies == 1 and replies[1] == "BUSY", "a refused cleanup does not claim confirmation")
    else
        check(#replies == 1 and replies[1] == "CREDIT", "confirmed credit refusal is surfaced")
    end
    log = savedLog
    local readStatus, document = readDoc("buyer")
    check(document.mesos == 100 and not document.skillLevels.fire, "credit refusal cannot debit or level up")
    if scenario == "blocked cleanup" then
        check(readStatus == "BUSY" and storage:ReadForMatch("buyer", 2, function() return true end).failure == "SKILL_LEVELS_PENDING",
            "queue remains fenced when cancellation was refused too")
    else
        check(readStatus == "OK" and storage:ReadForMatch("buyer", 2, function() return true end).levels ~= nil,
            "confirmed cancellation releases queue without waiting for expiry")
    end
end

-- Closing the overlay does not unblock lobby/war until a definitive answer or a fresh read.
do
    local overlay = _OverlayCoordinator
    _OverlayCoordinator = { Close = function() end }
    _EntityService = { GetEntityByPath = function() return nil end }
    isvalid = function(entity) return entity ~= nil end
    _SkillUpgrade._T = { sequence = 1, pending = true, purchase = true, unconfirmed = true, town = "zuoying" }
    _SkillUpgrade:Close()
    check(_PlayerSkillManagementState:Readiness().code == "SKILL_LEVELS_PENDING", "closing while purchasing leaves client queue blocked")
    _SkillUpgrade:Receive(1, "TIMEOUT", "", {})
    check(_PlayerSkillManagementState:Readiness().code == "SKILL_LEVELS_PENDING", "timeout with window closed still blocks both queues")
    _SkillUpgrade._T.sequence, _SkillUpgrade._T.pending, _SkillUpgrade._T.purchase = 2, true, false
    _SkillUpgrade:Receive(2, "OK", "100", {})
    check(not _PlayerSkillManagementState:Readiness().blocked, "confirmed reread re-enables queue")
    _SkillUpgrade._T.sequence, _SkillUpgrade._T.pending, _SkillUpgrade._T.purchase, _SkillUpgrade._T.unconfirmed = 3, true, true, true
    _SkillUpgrade:Receive(3, "CREDIT", "", {})
    check(not _PlayerSkillManagementState:Readiness().blocked, "definitive credit refusal re-enables queue even with the overlay closed")
    _OverlayCoordinator = overlay
end

-- Exercise the upgrade RPC with the real standby guard and no client-supplied identity.
do
    local player = { CurrentMapName = "zuoying", PlayerComponent = { ProfileCode = "buyer" } }
    senderUserId = "localUser"
    isvalid = function(entity) return entity ~= nil end
    local queued, handoff, battle = false, false, false
    _MatchFlow = { IsOffline=function() return false end, IsBusyForUser=function() return queued end }
    _FormationHandoff = { IsLockedForUser=function() return handoff end }
    _RoomService.IsInstanceRoom = function() return battle end
    _FactionWarAttack = { IsResolving=function() return false end }
    _FactionWarLanding = { IsJudging=function() return false end }
    _FactionWar.TravelPending = function() return false end
    _FactionWar.IsTown = function(_, name) return name == "zuoying" end
    _PlayerSkillLoadout = { EditablePlayer=function(_, id) if id == senderUserId then return player end end }
    local reply
    _SkillUpgrade.Receive = function(_, seq, status, balance, rows, target)
        check(target == senderUserId and #rows == 0 and balance == "", "lock reply is private and leaks no balance")
        reply = status
    end
    local function denied()
        for _, skillId in ipairs({"", "fire"}) do
            reply = nil
            _SkillUpgrade:Request(1, skillId, 2)
            check(reply == "LOCKED", "both open and buy refused")
        end
    end
    queued = true
    denied()
    queued, handoff = false, true
    denied()
    handoff, battle = false, true
    denied()
end

print("[VRF][PlayerEconomy] PASS checks=" .. tostring(checks))
