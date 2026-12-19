-- server_main, fresh Play (Maker only). Verifies server GM gate, standby state checks,
-- shared-memory session isolation across two room keys, read-only town return resolution,
-- and cleans up all temporary shared-memory keys.
assert(Environment:IsMakerPlay(), 'Maker only')

local createdKeys = {}
local ok, detail = pcall(function()
    local user = _UserService.UserEntities.Values[1]
    assert(isvalid(user) and isvalid(user.PlayerComponent), 'local player entity is present')
    local userId = user.PlayerComponent.UserId
    local profile = user.PlayerComponent.ProfileCode
    assert(_GMCommandService:IsGM(profile), 'Maker account must satisfy server GM check')

    -- Non-GM / unknown user rejection
    local function inspect(id)
        return _StandbyGuard:RunGM(id, "TEST_BATTLE", function(lease) return lease end)
    end
    assert(inspect('').blocked == 'NOT_GM', 'empty userId rejected as NOT_GM')
    assert(inspect('__non_gm_probe__').blocked == 'NOT_GM', 'unknown user rejected as NOT_GM')

    local result = inspect(userId)
    for _ = 1, 100 do
        if result.outcome then break end
        wait(0.05)
        result = inspect(userId)
    end
    local standby = assert(result.outcome, tostring(result.blocked))
    assert(standby.profile == profile, 'standby GM identity')
    assert(standby.originMap == 'formationlobby' or _FactionWar:IsTown(standby.originMap), 'originMap is lobby or town')
    assert(_MatchFlow:IsBusyForUser(userId) == false, 'no active match/queue ticket before entry')
    assert(_FormationHandoff:IsLockedForUser(userId) == false, 'no handoff lock before entry')

    -- Two independent room metadata entries in SharedMemory never share session state
    local roomA = 'tb_probe_a_' .. _UtilLogic:NewGuid()
    local roomB = 'tb_probe_b_' .. _UtilLogic:NewGuid()
    local keyA = _TestBattleService:SessionKey(roomA)
    local keyB = _TestBattleService:SessionKey(roomB)
    table.insert(createdKeys, keyA)
    table.insert(createdKeys, keyB)

    local payloadA = _HttpService:JSONEncode({
        sessionId = 'tb-probe-a',
        roomKey = roomA,
        ownerUserId = userId,
        ownerProfile = profile,
        originMap = 'formationlobby',
        originRoomKey = _RoomService.RoomKey or '',
    })
    local payloadB = _HttpService:JSONEncode({
        sessionId = 'tb-probe-b',
        roomKey = roomB,
        ownerUserId = '__gm_two__',
        ownerProfile = profile,
        originMap = 'zuoying',
        originRoomKey = _RoomService.RoomKey or '',
    })
    assert(_TestBattleService:WriteSharedVariable(keyA, payloadA), 'write shared memory keyA')
    assert(_TestBattleService:WriteSharedVariable(keyB, payloadB), 'write shared memory keyB')

    local readA = _TestBattleService:ReadSharedVariable(keyA)
    local readB = _TestBattleService:ReadSharedVariable(keyB)
    assert(readA == payloadA and readB == payloadB, 'independent shared-memory sessions do not collide')

    -- Non-mutating town return resolution check
    local townRes = _FactionWarLanding:ResolveTownReturn(userId, profile, 'zuoying')
    assert(type(townRes) == 'table' and type(townRes.destination) == 'string' and townRes.destination ~= '', 'ResolveTownReturn returns destination')
    assert(_MatchFlow:IsBusyForUser(userId) == false, 'probe creates no formal match ticket')
end)

local cleaned = true
for _, key in ipairs(createdKeys) do
    if not _TestBattleService:DeleteSharedVariable(key) then cleaned = false end
end

if not cleaned then
    log_error('[VRF][TestBattleProbe] FAIL SharedMemory cleanup')
elseif ok then
    log('[VRF][TestBattleProbe] PASS non-GM rejected; standby validated; shared-memory isolated; CLEANUP_PASS')
else
    log_error('[VRF][TestBattleProbe] FAIL ' .. tostring(detail))
end
