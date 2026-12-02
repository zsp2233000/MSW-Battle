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
    local deniedEmpty = _TestBattleService:ValidateEnter('')
    assert(deniedEmpty.ok == false and deniedEmpty.status == 'NOT_GM', 'empty userId rejected as NOT_GM')
    local deniedUnknown = _TestBattleService:ValidateEnter('__non_gm_probe__')
    assert(deniedUnknown.ok == false and deniedUnknown.status == 'NOT_GM', 'unknown user rejected as NOT_GM')

    -- Standby eligibility when local GM stands in lobby or town
    local standby = _TestBattleService:ValidateEnter(userId)
    for _ = 1, 100 do
        if standby.ok then break end
        wait(0.05)
        standby = _TestBattleService:ValidateEnter(userId)
    end
    assert(standby.ok == true and standby.profile == profile, 'standby GM passes ValidateEnter: ' .. tostring(standby.status))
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
