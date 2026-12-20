-- Offline behavior rules for PlayerEconomyRules and PlayerEconomyStorage (#161).
-- Runs through player_economy_local.cjs with real FormationStorage CAS, MemoryDocumentStorage, and StorageFaults.
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

-- Minimal strict JSON codec for Lua so byte counts, empty containers, and corrupt strings behave like native _HttpService.
local function jsonEncode(value)
    local kind = type(value)
    if kind == "number" then
        assert(value == value and value > -math.huge and value < math.huge, "non-finite json number")
        if value % 1 == 0 then return string.format("%d", value) end
        return tostring(value)
    elseif kind == "string" then
        local escaped = value:gsub("\\", "\\\\"):gsub('"', '\\"')
        return '"' .. escaped .. '"'
    elseif kind == "boolean" then
        return value and "true" or "false"
    elseif kind == "table" then
        local count = 0
        local isArray = true
        for k, _ in pairs(value) do
            count = count + 1
            if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then isArray = false end
        end
        if count == 0 then error("empty Lua table rejected like native JSONEncode") end
        if isArray then
            local parts = {}
            for i = 1, count do
                if value[i] == nil then error("sparse array") end
                parts[i] = jsonEncode(value[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k, _ in pairs(value) do table.insert(keys, k) end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do
            table.insert(parts, jsonEncode(tostring(k)) .. ":" .. jsonEncode(value[k]))
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("unsupported json type: " .. kind)
end

local function jsonDecode(raw)
    assert(type(raw) == "string", "json input must be string")
    local pos = 1
    local function skipWs()
        while pos <= #raw and raw:sub(pos, pos):match("%s") do pos = pos + 1 end
    end
    local parseValue
    local function parseString()
        assert(raw:sub(pos, pos) == '"', "expected quote")
        pos = pos + 1
        local out = {}
        while pos <= #raw do
            local ch = raw:sub(pos, pos)
            if ch == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif ch == "\\" then
                pos = pos + 1
                local esc = raw:sub(pos, pos)
                if esc == '"' or esc == "\\" then table.insert(out, esc)
                else error("bad escape") end
                pos = pos + 1
            else
                table.insert(out, ch)
                pos = pos + 1
            end
        end
        error("unterminated string")
    end
    local function parseNumber()
        local s, e = raw:find("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        assert(s == pos, "expected number")
        local n = tonumber(raw:sub(s, e))
        assert(n ~= nil, "invalid number")
        pos = e + 1
        return n
    end
    local function parseArray()
        pos = pos + 1
        skipWs()
        local out = {}
        if raw:sub(pos, pos) == "]" then pos = pos + 1 return out end
        while true do
            skipWs()
            table.insert(out, parseValue())
            skipWs()
            local ch = raw:sub(pos, pos)
            if ch == "]" then pos = pos + 1 return out end
            assert(ch == ",", "expected comma in array")
            pos = pos + 1
        end
    end
    local function parseObject()
        pos = pos + 1
        skipWs()
        local out = {}
        if raw:sub(pos, pos) == "}" then pos = pos + 1 return out end
        while true do
            skipWs()
            local key = parseString()
            skipWs()
            assert(raw:sub(pos, pos) == ":", "expected colon")
            pos = pos + 1
            skipWs()
            out[key] = parseValue()
            skipWs()
            local ch = raw:sub(pos, pos)
            if ch == "}" then pos = pos + 1 return out end
            assert(ch == ",", "expected comma in object")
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
        elseif raw:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil
        end
        error("unexpected json char at " .. tostring(pos))
    end
    local value = parseValue()
    skipWs()
    assert(pos == #raw + 1, "trailing json characters")
    return value
end

_HttpService = {
    JSONEncode = function(_, value) return jsonEncode(value) end,
    JSONDecode = function(_, raw) return jsonDecode(raw) end,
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

print("[VRF][PlayerEconomy] PASS checks=" .. tostring(checks))
