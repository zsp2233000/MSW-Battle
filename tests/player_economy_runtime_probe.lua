-- Maker Play isolated-storage-key probe for #161 (PlayerEconomyRules, PlayerEconomyStorage, TownHUD mesos, BattleResult mesos).
-- Run STEP = "SERVER" in server_main (isolates PlayerEconomyStorage.StorageKey to I161Probe20261220, verifies native CAS + dedup + guard + corrupt + retry,
-- keeps mesos=45 for the town HUD check), then STEP = "CLIENT_UI" in client, and finally STEP = "CLEANUP" in server_main.
-- Never touches formal PlayerEconomyV1.

local STEP = STEP or "SERVER"
local PROBE_KEY = PROBE_KEY or "I161Probe20261220"
local BAD_KEY = PROBE_KEY .. "Bad"

local function waitFor(predicate, seconds)
    local deadline = _UtilLogic.ElapsedSeconds + (seconds or 8)
    while not predicate() and _UtilLogic.ElapsedSeconds < deadline do
        wait(0.1)
    end
    return predicate()
end

if STEP == "SERVER" then
    local users = _UserService.UserEntities.Values
    assert(#users >= 1, "[VRF][EconomyProbe] no connected user")
    local player = users[1]
    local profile = player.PlayerComponent.ProfileCode
    local userId = player.PlayerComponent.UserId
    local ds = _DataStorageService:GetUserDataStorage(profile)
    local originalKey = _PlayerEconomyStorage.StorageKey
    _PlayerEconomyStorage._T.probeOriginalKey = originalKey
    local ok, err = pcall(function()
        ds:DeleteAndWait(PROBE_KEY)
        ds:DeleteAndWait(BAD_KEY)
        _PlayerEconomyStorage.StorageKey = PROBE_KEY

        -- 1. Absent key reads default 0 without writing.
        local rDone, rStatus, rDoc = false, nil, nil
        _PlayerEconomyStorage:Read(profile, function(status, doc) rStatus, rDoc, rDone = status, doc, true end)
        assert(waitFor(function() return rDone end, 8), "initial Read timed out")
        assert(rStatus == _DocumentCodes.OkStatus and rDoc.mesos == 0, "expected default 0 mesos")
        local codeAfterRead, rawAfterRead = ds:GetAndWait(PROBE_KEY)
        assert(codeAfterRead == _DocumentCodes.NotFound or rawAfterRead == nil, "Read must not write missing key")

        -- 2. Human settlement (+20), duplicate dedup (+0), guard settlement (+15), zero-kill (+0).
        local op1 = _PlayerEconomyStorage:Settle(profile, "i161-human-1", { tank = 2 }, false)
        assert(waitFor(function() return op1.status ~= "PENDING" end, 10), "human Settle timed out")
        assert(op1.status == "SAVED" and op1.gained == 20 and op1.mesos == 20 and not op1.duplicate, "human Settle failed")

        local opDup = _PlayerEconomyStorage:Settle(profile, "i161-human-1", { tank = 2 }, false)
        assert(waitFor(function() return opDup.status ~= "PENDING" end, 10), "dup Settle timed out")
        assert(opDup.status == "SAVED" and opDup.duplicate and opDup.gained == 0 and opDup.mesos == 20, "dup Settle failed")

        local opGuard = _PlayerEconomyStorage:Settle(profile, "i161-guard-1", { g1 = 2, g2 = 1 }, true)
        assert(waitFor(function() return opGuard.status ~= "PENDING" end, 10), "guard Settle timed out")
        assert(opGuard.status == "SAVED" and opGuard.gained == 15 and opGuard.mesos == 35, "guard Settle failed")

        local opZero = _PlayerEconomyStorage:Settle(profile, "i161-zero-1", {}, false)
        assert(waitFor(function() return opZero.status ~= "PENDING" end, 10), "zero Settle timed out")
        assert(opZero.status == "SAVED" and opZero.gained == 0 and opZero.mesos == 35, "zero Settle failed")

        -- 3. Verify real persisted JSON <= 4000 bytes.
        local gCode, gRaw = ds:GetAndWait(PROBE_KEY)
        assert(gCode == 0 and type(gRaw) == "string" and #gRaw <= 4000, "persisted JSON invalid or >4000 bytes")
        log("[VRF][EconomyProbe] persisted bytes=" .. tostring(#gRaw) .. " raw=" .. gRaw)

        -- 4. Corrupt document fail-closed (no overwrite).
        _PlayerEconomyStorage.StorageKey = BAD_KEY
        assert(ds:SetAndWait(BAD_KEY, "{corrupt") == 0, "failed seeding corrupt doc")
        local bDone, bStatus = false, nil
        _PlayerEconomyStorage:Read(profile, function(status) bStatus, bDone = status, true end)
        assert(waitFor(function() return bDone end, 8) and bStatus == _DocumentCodes.InvalidStatus, "corrupt Read must return INVALID")
        local opBad = _PlayerEconomyStorage:Settle(profile, "i161-bad", { tank = 1 }, false)
        assert(waitFor(function() return opBad.status ~= "PENDING" end, 10) and opBad.status == "FAILED", "corrupt Settle must FAIL")
        local _, rawBad = ds:GetAndWait(BAD_KEY)
        assert(rawBad == "{corrupt", "corrupt bytes must never be overwritten")
        ds:DeleteAndWait(BAD_KEY)

        -- 5. Transient read failure retry via StorageFaults.
        _PlayerEconomyStorage.StorageKey = PROBE_KEY
        _StorageFaults:ConfigureMakerFaults(1, 0, 0)
        local opRetry = _PlayerEconomyStorage:Settle(profile, "i161-retry-1", { tank = 1 }, false)
        assert(waitFor(function() return opRetry.status ~= "PENDING" end, 12), "retry Settle timed out")
        assert(opRetry.status == "SAVED" and opRetry.gained == 10 and opRetry.mesos == 45 and opRetry.attempts >= 2, "retry Settle failed")

        -- Push balance to town HUD if player is in a town; otherwise keep key for town test.
        if _FactionWar:IsTown(player.CurrentMapName) then
            _FactionWar:RequestTownMesosFor(player, userId, player.CurrentMapName, profile)
        end
        log("[VRF][EconomyProbe] SERVER_PASS profile=" .. profile .. " mesos=45 key=" .. PROBE_KEY)
    end)
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    if not ok then
        _PlayerEconomyStorage.StorageKey = originalKey
        ds:DeleteAndWait(PROBE_KEY)
        ds:DeleteAndWait(BAD_KEY)
        log_error("[VRF][EconomyProbe] SERVER_FAIL " .. tostring(err))
    end
elseif STEP == "CLIENT_UI" then
    local player = _UserService.LocalPlayer
    assert(isvalid(player), "no local player")
    local mapName = player.CurrentMapName
    local townHud = _EntityService:GetEntityByPath("/ui/FactionWarGroup/TownHUD")
    local mesosHud = _EntityService:GetEntityByPath("/ui/FactionWarGroup/MesosHUD")
    local mesosLabel = _EntityService:GetEntityByPath("/ui/FactionWarGroup/MesosHUD/Value")
    local resultMesos = _EntityService:GetEntityByPath("/ui/BattleGroup/BattleResultPanel/Window/MesosResult")
    local absentRoot = _EntityService:GetEntityByPath("/ui/AbsentResultGroup")
    assert(isvalid(townHud) and isvalid(mesosHud) and isvalid(mesosLabel), "MesosHUD/Value missing")
    assert(isvalid(resultMesos), "BattleResultPanel/Window/MesosResult missing")
    assert(isvalid(absentRoot), "AbsentResultGroup missing")
    if _FactionWar:IsTown(mapName) then
        assert(townHud.Enable == true, "TownHUD should be visible in town")
        assert(mesosHud.Enable == true, "MesosHUD should be visible in town")
        assert(mesosLabel.TextGUIRendererComponent.Text == "楓幣 45", "expected MesosHUD text '楓幣 45', got: " .. tostring(mesosLabel.TextGUIRendererComponent.Text))
        log("[VRF][EconomyProbe] CLIENT_TOWN_PASS map=" .. mapName .. " text=" .. tostring(mesosLabel.TextGUIRendererComponent.Text))
    else
        assert(townHud.Enable == false, "TownHUD must stay hidden outside towns: " .. mapName)
        assert(mesosHud.Enable == false, "MesosHUD must stay hidden outside towns: " .. mapName)
        log("[VRF][EconomyProbe] CLIENT_NON_TOWN_PASS map=" .. mapName .. " hudEnabled=false mesosHudEnabled=false resultMesosEnabled=" .. tostring(resultMesos.Enable))
    end
elseif STEP == "CLEANUP" then
    local player = _UserService.UserEntities.Values[1]
    if isvalid(player) then
        local ds = _DataStorageService:GetUserDataStorage(player.PlayerComponent.ProfileCode)
        ds:DeleteAndWait(PROBE_KEY)
        ds:DeleteAndWait(BAD_KEY)
    end
    _PlayerEconomyStorage.StorageKey = _PlayerEconomyStorage._T.probeOriginalKey or _PlayerEconomyStorage.StorageKey
    _PlayerEconomyStorage._T.probeOriginalKey = nil
    _StorageFaults:ConfigureMakerFaults(0, 0, 0)
    log("[VRF][EconomyProbe] CLEANUP_PASS key=" .. PROBE_KEY)
end
