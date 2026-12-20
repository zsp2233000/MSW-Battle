-- server_main in Maker; only a synthetic player's save and audit keys are touched.
assert(Environment:IsMakerPlay(), 'Maker only')
local storage, service = _FormationStorage, _GMCommandService
local profile = 'GM164' .. _UtilLogic:NewGuid():gsub('%-', ''):sub(1, 10)
local economyKey = _PlayerEconomyStorage.StorageKey
local gm
for _, player in ipairs(_UserService.Users.Values) do
    if service:IsGM(player.ProfileCode) then gm = player.ProfileCode break end
end
assert(gm and not service:IsGM(profile), 'GM and a unique synthetic player are required')
local datastore = _DataStorageService:GetUserDataStorage(profile)
local audit = _DataStorageService:GetGlobalDataStorage('GMAuditV1')
local function await(predicate)
    for _ = 1, 150 do if predicate() then return true end wait(0.1) end
    return predicate()
end
local function execute(kind, fields, requester)
    local result
    local command = fields or {}
    command.kind, command.profile = kind, profile
    service:Execute(requester or gm, command, function(reply) result = reply end)
    assert(await(function() return result ~= nil end), 'command callback: ' .. kind)
    return result
end
local function read(key)
    local result, raw
    storage:Read(profile, key, function(code, _, value) result, raw = code, value end)
    assert(await(function() return result ~= nil end), 'storage response')
    assert(result == 'OK' or result == 'MISSING', 'storage read: ' .. tostring(result))
    return raw
end
local function write(key, expected, raw)
    local result
    storage:Write(profile, key, expected, raw, function(code) result = code end)
    assert(await(function() return result ~= nil end), 'write callback')
    return result
end
local function expect(kind, loaded, fields)
    fields = fields or {}
    fields.expected, fields.expectedExists = loaded.expected, loaded.exists
    return execute(kind, fields)
end
local ok, detail = pcall(function()
    for _, kind in ipairs({'LOAD_ECONOMY', 'SAVE_ECONOMY', 'RESET_ECONOMY', 'DELETE_ECONOMY', 'RESTORE_ECONOMY'}) do
        assert(execute(kind, nil, profile).status == 'FORBIDDEN', kind)
    end
    local initial = execute('LOAD_ECONOMY')
    assert(initial.status == 'READY' and not initial.exists and initial.mesos == 0 and #initial.rows > 0)
    for _, row in ipairs(initial.rows) do assert(row.level == 1) end
    local edit = {mesos = 123, rows = {{skillId = initial.rows[1].skillId, level = 9}}}
    local saved = expect('SAVE_ECONOMY', initial, edit)
    assert(saved.status == 'SAVED' and saved.mesos == 123 and saved.rows[1].level == 9)
    assert(expect('RESET_ECONOMY', initial).status == 'CONFLICT')
    local reset = execute('FORCE_SAVE_LEVELS', {action = 'RESET_ECONOMY'})
    assert(reset.status == 'SAVED' and reset.mesos == 0 and reset.rows[1].level == 1)
    local record = execute('LIST_AUDIT').records[1]
    assert(record.gm == gm and record.key == economyKey and record.action == 'RESET_ECONOMY')
    local restored = expect('RESTORE_ECONOMY', reset, {recordId = record.id})
    assert(restored.status == 'SAVED' and read(economyKey) == saved.expected)
    local damaged = '{"schema":1,"mesos":-1,"skillLevels":{},"settled":[]}'
    assert(write(economyKey, restored.expected, damaged) == 'OK')
    local broken = execute('LOAD_ECONOMY')
    assert(broken.status == 'CORRUPT' and broken.raw == damaged)
    assert(expect('RESET_ECONOMY', broken).status == 'INVALID_PROGRESS')
    assert(expect('DELETE_ECONOMY', broken).status == 'SAVED' and read(economyKey) == nil)
end)
local function remove(container, key)
    local code = container:DeleteAndWait(key)
    assert(code == 0 or code == 1000002, 'cleanup: ' .. key)
    local readCode, raw = container:GetAndWait(key)
    assert(readCode == 1000002 or (readCode == 0 and raw == nil), 'cleanup confirmed: ' .. key)
end
remove(datastore, economyKey)
local cursorCode, cursor = audit:GetAndWait(profile)
assert(cursorCode == 0 or cursorCode == 1000002, 'read cleanup cursor')
if cursor ~= nil then
    for slot = 1, assert(tonumber(cursor:match('^(%d+):'))) do
        local prefix = profile .. '_' .. slot
        for _, suffix in ipairs({'', '_before', '_after'}) do remove(audit, prefix .. suffix) end
    end
    remove(audit, profile)
end
assert(ok, tostring(detail))
log('[VRF][GM164] PASS permissions; save; conflict; reset; audit; restore; corrupt delete; CLEANUP_PASS')
