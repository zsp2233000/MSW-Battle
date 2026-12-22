Environment = { IsMakerPlay = function() return true end, IsPublishedPlay = function() return false end }
DateTime = { UtcNow = { Elapsed = 12345 } }
local serial = 0
_UtilLogic = { NewGuid = function() serial = serial + 1 return tostring(serial) end }
isvalid = function(value) return value ~= nil end
_MonsterLevelStorage = { StorageKey = "levels" }
_FormationService = { StorageKey = "formations" }
_FormationHandoff = { StorageKey = "handoff" }
local library = { { SkillId = "A", DisplayName = "Alpha" }, { SkillId = "B", DisplayName = "Beta" } }
local catalog = { IsLoaded = false, GetLibrary = function() return library end }
_PlayerSkillLoadout = {
    ResolveCatalog = function() return catalog end,
    EnsureLoaded = function(_, resolved) resolved.IsLoaded = true return true end,
}
_RoomService = { IsInstanceRoom = function() return false end }
local refreshed
_FactionWar = { RefreshTownMesosForProfile = function(_, profile) refreshed = profile end }
local backend = _MemoryDocumentStorage:Create()
_FormationStorage:UseBackend(_StorageFaults:Wrap(backend))
local profile, gm = "Fixture164", "6Y9NGB"
local function run(kind, expected, fields, actor)
    local command = fields or {}
    command.kind, command.profile = kind, profile
    if expected then command.expected, command.expectedExists = expected.expected, expected.exists end
    local response
    _GMCommandService:Execute(actor or gm, command, function(reply) response = reply end)
    return assert(response)
end
for _, kind in ipairs({"LOAD_ECONOMY", "SAVE_ECONOMY", "RESET_ECONOMY", "DELETE_ECONOMY", "RESTORE_ECONOMY", "FORCE_SAVE_LEVELS", "LIST_AUDIT"}) do
    assert(run(kind, nil, {action = "SAVE_ECONOMY"}, profile).status == "FORBIDDEN")
end
local empty = run("LOAD_ECONOMY")
assert(empty.status == "READY" and not empty.exists and empty.mesos == 0)
assert(#empty.rows == 2 and empty.rows[1].skillId == "A" and empty.rows[2].level == 1)
local function save(fields) return run("SAVE_ECONOMY", empty, fields) end
for _, value in ipairs({-1, 1.5, "10", 9007199254740992}) do
    assert(save({mesos = value}).status == "INVALID_PROGRESS")
end
for _, row in ipairs({{"A", 0}, {"A", 11}, {"A", 1.5}, {"A", "2"}, {"hidden", 5}}) do
    assert(save({rows = {{skillId = row[1], level = row[2]}}}).status == "INVALID_PROGRESS")
end
assert(save({rows = {{skillId = "A", level = 2}, {skillId = "A", level = 3}}}).status == "INVALID_PROGRESS")
_StorageFaults:ConfigureMakerAuditFailures(1)
assert(save({mesos = 7}).status == "AUDIT_FAILED" and not run("LOAD_ECONOMY").exists)
local first = save({mesos = 9007199254740991, rows = {{skillId = "B", level = 10}}})
assert(first.status == "SAVED" and first.mesos == 9007199254740991 and first.rows[2].level == 10)
assert(refreshed == profile and run("DELETE_ECONOMY", first).status == "NOT_CORRUPT")
local function replace(expected, raw)
    _FormationStorage:Write(profile, _PlayerEconomyStorage.StorageKey, expected, raw, function(code) assert(code == "OK") end)
end
local newer = '{"schema":1,"mesos":99,"skillLevels":{"B":7,"hidden":4},"settled":["match"]}'
replace(first.expected, newer)
assert(run("SAVE_ECONOMY", first, {mesos = 8}).status == "CONFLICT")
local forced = run("FORCE_SAVE_LEVELS", first, {action = "SAVE_ECONOMY", mesos = 8})
assert(forced.status == "SAVED" and forced.rows[2].level == 7 and forced.mesos == 8)
assert(_PlayerEconomyStorage:Decode(forced.expected).skillLevels.hidden == 4)
local history = run("LIST_AUDIT").records
assert(#history == 2 and history[1].gm == gm and history[1].timeMs == 12345 and history[1].target == profile)
assert(history[1].key == "PlayerEconomyV1" and history[1].outcome == "SAVED")
local reset = run("RESET_ECONOMY", forced)
assert(reset.mesos == 0 and reset.rows[2].level == 1 and _PlayerEconomyStorage:Decode(reset.expected).settled[1] == "match")
assert(_PlayerEconomyStorage:Decode(reset.expected).skillLevels.hidden == 4, "reset must preserve delisted skills")
local restored = run("RESTORE_ECONOMY", reset, {recordId = history[1].id})
assert(restored.expected == newer)
replace(newer, "broken")
local corrupt = run("LOAD_ECONOMY")
assert(corrupt.status == "CORRUPT" and corrupt.raw == "broken")
assert(run("RESET_ECONOMY", corrupt).status == "INVALID_PROGRESS")
assert(run("SAVE_ECONOMY", corrupt, {mesos = 1}).status == "INVALID_PROGRESS")
local deleted = run("DELETE_ECONOMY", corrupt)
assert(deleted.status == "SAVED" and not deleted.exists and deleted.mesos == 0)
local deletion = run("LIST_AUDIT").records[1]
assert(run("RESTORE_ECONOMY", deleted, {recordId = deletion.id}).raw == "broken")
assert(not run("RESTORE_ECONOMY", corrupt, {recordId = history[2].id}).exists)
-- A live reservation is unavailable (including under force); an expired one can be
-- cleared on load without changing balance or writing an audit entry.
local auditBefore = #run("LIST_AUDIT").records
local reservation = { schema = 1, mesos = 73, skillLevels = {}, settled = {},
    upgradeId = string.rep("a", 32), upgradeUntil = 13000 }
replace("", _PlayerEconomyStorage:Encode(reservation))
assert(run("LOAD_ECONOMY").status == "BUSY", "active reservation must not open an editable snapshot")
assert(run("FORCE_SAVE_LEVELS", nil, {action = "SAVE_ECONOMY", mesos = 2}).status == "BUSY")
assert(#run("LIST_AUDIT").records == auditBefore)
DateTime.UtcNow.Elapsed = 14000
_StorageFaults:ConfigureMakerSnapshotResponse(_PlayerEconomyStorage.StorageKey, "COMPARE", "FAIL", 0)
local failed = run("LOAD_ECONOMY")
assert(failed.status == "TIMEOUT" and failed.reason == "TIMEOUT" and failed.code == _DocumentCodes.Timeout,
    "reconciliation timeout is not a live writer")
_StorageFaults:ConfigureMakerSnapshotResponse("", "", "", 0)
local confirmed = run("LOAD_ECONOMY")
assert(confirmed.status == "READY" and confirmed.mesos == 73 and not _PlayerEconomyStorage:Decode(confirmed.expected).upgradeId)
assert(#run("LIST_AUDIT").records == auditBefore)
assert(run("SAVE_ECONOMY", confirmed, {mesos = 74}).status == "SAVED", "first save after fresh load uses the confirmed snapshot")
print("GM economy rules PASS")
