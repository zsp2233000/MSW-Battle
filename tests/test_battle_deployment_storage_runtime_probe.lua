-- Maker server_main only. Run with STEP='BEFORE' before the GM panel probe, then
-- STEP='AFTER' after the GM returns from testbattle. Read-only; run with one GM and no concurrent war test.
local STEP = 'BEFORE'

local function await(start)
    local result
    start(function(a, b, c) result = { a, b, c } end)
    for _ = 1, 160 do
        if result ~= nil then return table.unpack(result, 1, 3) end
        wait(0.05)
    end
    error('storage read timed out')
end

local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay() and not _RoomService:IsInstanceRoom(), 'Maker server_main only')
    local player
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if isvalid(user) and isvalid(user.PlayerComponent) and _GMCommandService:IsGM(user.PlayerComponent.ProfileCode) then
            assert(player == nil, 'run with a single GM to pin the subject of the comparison')
            player = user
        end
    end
    assert(isvalid(player), 'standby GM is present')
    local profile, userId = player.PlayerComponent.ProfileCode, player.PlayerComponent.UserId
    assert(not _MatchFlow:IsBusyForUser(userId) and not _FormationHandoff:IsLockedForUser(userId), 'no formal pending match')
    local snapshot = { origin = player.CurrentMapName, profile = profile }
    for _, key in ipairs({
        _FormationService.StorageKey, _PlayerSkillLoadout.StorageKey, _MonsterLevelStorage.StorageKey,
        _PlayerEconomyStorage.StorageKey, _FormationHandoff.StorageKey, _AbsentResult.StorageKey,
    }) do
        local code, _, raw = await(function(done) _FormationStorage:Read(profile, key, done) end)
        assert(code == 'OK' or code == 'MISSING', 'read failed for ' .. key .. ': ' .. tostring(code))
        snapshot[key] = raw or false
    end
    local board, raw = await(function(done) _FactionWarTownDocument:ReadTownsRaw(done) end)
    assert(board ~= nil, 'read current war board')
    snapshot.war = raw or false
    local probeKey = 'issue147_probe_' .. userId
    if STEP == 'BEFORE' then
        assert(_TestBattleService:WriteSharedVariable(probeKey, _HttpService:JSONEncode(snapshot)), 'hold read-only comparison in transient memory')
        local levels = snapshot[_MonsterLevelStorage.StorageKey]
        local document = levels and _MonsterLevelStorage:Decode(levels) or nil
        local shooter = document and document.monsters.monster_shooter or nil
        local warrior = document and document.monsters.monster_warrior or nil
        local economyRaw = snapshot[_PlayerEconomyStorage.StorageKey]
        local economy = economyRaw and _PlayerEconomyStorage:Decode(economyRaw) or nil
        local loadoutRaw = snapshot[_PlayerSkillLoadout.StorageKey]
        log('[VRF][TestBattleStorageProbe] BEFORE_PASS shooterLv=' .. tostring(shooter and shooter.level or 1)
            .. ' warriorLv=' .. tostring(warrior and warrior.level or 1)
            .. ' mesos=' .. tostring(economy and economy.mesos or 0)
            .. ' hasLoadout=' .. tostring(loadoutRaw ~= false))
    else
        local encoded = _TestBattleService:ReadSharedVariable(probeKey)
        assert(_TestBattleService:DeleteSharedVariable(probeKey), 'clear transient comparison')
        assert(encoded ~= nil and encoded ~= '', 'run BEFORE first')
        local before = _HttpService:JSONDecode(encoded)
        for key, value in pairs(snapshot) do assert(before[key] == value, 'unexpected change to ' .. key) end
        log('[VRF][TestBattleStorageProbe] AFTER_PASS return map, formations, skill loadout, progress, economy, handoff, absent result and war document unchanged')
    end
end)

if not ok then log_error('[VRF][TestBattleStorageProbe] FAIL ' .. tostring(detail)) end
