-- server_instance_<roomKey> (Maker only). Run after the owning GM enters testbattle.
-- Verifies room ownership, empty DEPLOYMENT BattleSession, intruder rejection, and zero formal match tickets.
assert(Environment:IsMakerPlay(), 'Maker only')
assert(_RoomService:IsInstanceRoom(), 'must run inside testbattle instance room')

local ok, detail = pcall(function()
    local map = _EntityService:GetEntityByPath('/maps/testbattle')
    assert(isvalid(map), '/maps/testbattle exists in instance room')

    ---@type TestBattleRoom
    local room = map:GetComponent('script.TestBattleRoom')
    assert(isvalid(room), 'script.TestBattleRoom attached')
    assert(room.SessionState == 'READY', 'SessionState is READY, got ' .. tostring(room.SessionState))
    assert(room.OwnerUserId ~= '', 'OwnerUserId is populated')
    assert(room.OriginMap == 'formationlobby' or _FactionWar:IsTown(room.OriginMap), 'OriginMap is lobby or town')
    assert(room:IsAuthorizedUser(room.OwnerUserId) == true, 'owning GM is authorized')
    assert(room:IsAuthorizedUser('__intruder_probe__') == false, 'foreign user rejected')

    ---@type BattleSession
    local session = map:GetComponent('script.BattleSession')
    assert(isvalid(session), 'script.BattleSession attached')
    assert(session.RequireMatchedFormations == false, 'testbattle uses unmatched sandbox session')
    assert(session.Phase == 'DEPLOYMENT', 'Phase starts in DEPLOYMENT, got ' .. tostring(session.Phase))
    assert(session.PlayerAlive == 0 and session.EnemyAlive == 0, 'testbattle starts empty (0/0)')
    assert(_MatchFlow:IsBusyForUser(room.OwnerUserId) == false, 'no formal MatchFlow ticket in testbattle')
    assert(_FormationHandoff:IsLockedForUser(room.OwnerUserId) == false, 'no formal handoff lock in testbattle')
end)

if ok then
    log('[VRF][TestBattleRoomProbe] PASS READY; owner isolated; intruder rejected; empty DEPLOYMENT; no match ticket')
else
    log_error('[VRF][TestBattleRoomProbe] FAIL ' .. tostring(detail))
end
