-- Single-player Maker in a disposable world; start in a town.
-- server_main: seed; client: town; press E; client: buy.
-- Drag 天怒 to slot 2, click slot 1, drag slot 3 outside; wait for 已儲存 and close.
-- server_main: lobbyMap; client: lobby; server_main: failRead; client: retry.
-- Always run server_main cleanup before stopping.
local step = "seed"
assert(Environment:IsMakerPlay())
local tag = "[VRF][165] "
if step == "seed" or step == "lobbyMap" or step == "failRead" or step == "cleanup" then
    local p = _UserService.UserEntities.Values[1]
    local ds = _DataStorageService:GetUserDataStorage(p.PlayerComponent.ProfileCode)
    local economy, loadout = _PlayerEconomyStorage, _PlayerSkillLoadout
    local key, slots = "I165EconomyProbe", "I165SlotsProbe"
    if step == "seed" then
        assert(economy.StorageKey == "PlayerEconomyV1" and loadout.StorageKey == "PlayerSkillLoadoutV1")
        local npc = _EntityService:GetEntityByPath("/maps/" .. p.CurrentMapName .. "/SkillUpgradeNpc")
        assert(isvalid(npc))
        economy.StorageKey, loadout.StorageKey = key, slots
        assert(ds:SetAndWait(key, economy:Encode({schema=1, mesos=150, skillLevels={}, settled={}})) == 0)
        assert(ds:SetAndWait(slots, loadout:EncodeLoadout(loadout.Defaults)) == 0)
        _TeleportService:TeleportToMapPosition(p, npc.TransformComponent.WorldPosition, p.CurrentMapName)
    elseif step == "lobbyMap" then
        _TeleportService:TeleportToMapPosition(p, Vector3.zero, "formationlobby")
    elseif step == "failRead" then
        assert(economy.StorageKey == key and loadout.StorageKey == slots and p.CurrentMapName == "formationlobby")
        _StorageFaults:ConfigureMakerFaults(1, 0, 0)
    else
        assert(economy.StorageKey == key and loadout.StorageKey == slots)
        _StorageFaults:ConfigureMakerFaults(0, 0, 0)
        local economyCode, slotCode = ds:DeleteAndWait(key), ds:DeleteAndWait(slots)
        assert(economyCode == 0 or economyCode == 1000002)
        assert(slotCode == 0 or slotCode == 1000002)
        economy.StorageKey, loadout.StorageKey = "PlayerEconomyV1", "PlayerSkillLoadoutV1"
    end
    log(tag .. step .. " PASS")
    return
end
assert(step == "town" or step == "buy" or step == "lobby" or step == "retry", "unknown probe step: " .. step)
local m = _PlayerSkillManagement
local function await(predicate, message)
    for _ = 1, 100 do
        if predicate() then return end
        wait(0.1)
    end
    error(message)
end
local function click(button)
    await(function() return button.EnabledInHierarchy and button.ButtonComponent.Enable end, "button unavailable: " .. button.Name)
    button:SendEvent(ButtonClickEvent(button))
end
local function text(path)
    return m:Ui(path).TextGUIRendererComponent.Text
end
local function checkStats(level, damage)
    local row = "Window/Library/Row1/"
    await(function() return m:Ui(row .. "Name").EnabledInHierarchy end, "skill library did not load")
    local title, stats = text(row .. "Name"), text(row .. "Detail")
    log(tag .. step .. " " .. title .. " " .. stats)
    assert(title == "天怒　Lv." .. level and stats == "傷害 " .. damage .. "　冷卻 14 秒　每場 2 次")
end
local function checkSavedSlots()
    for index, expected in ipairs({"震盪衝擊", "天怒", "空鍵位", "高空箭"}) do
        assert(text("Window/Slot" .. index .. "/Name") == expected, "unexpected saved slot " .. index)
    end
end
if step == "town" then
    click(m.townButton)
    checkStats(1, 20)
    m:Close()
elseif step == "buy" then
    click(_SkillUpgrade:Ui("Row1/Buy"))
    await(function() return _SkillUpgrade:Ui("Status").TextGUIRendererComponent.Text == "強化成功" end, "upgrade not confirmed")
    _SkillUpgrade:Close()
    click(m.townButton)
    checkStats(2, 22)
else
    click(m.openButton)
    if step == "retry" then
        local retry = m:Ui("Window/Retry")
        await(function() return retry.EnabledInHierarchy end, "failed level read did not offer retry")
        assert(text("Window/Status") == "讀取技能等級失敗，請重新載入")
        assert(not m:Ui("Window/Library/Row1").EnabledInHierarchy, "failed read displayed stale skills")
        log(tag .. "read error PASS")
        click(retry)
        checkStats(2, 22)
        assert(not retry.EnabledInHierarchy)
    else
        checkStats(2, 22)
    end
    checkSavedSlots()
    m:Close()
end
log(tag .. step .. " PASS")
