-- Single-player Maker, start in a town. Run seed (server), town (client), press E,
-- buy (client), drag 天怒 to slot 2, click slot 1, drag slot 3 outside, close, lobbyMap (server), lobby (client), then cleanup (server) even on failure.
local step = "seed"
assert(Environment:IsMakerPlay())
local tag = "[VRF][165] "
if step == "seed" or step == "lobbyMap" or step == "cleanup" then
    local p = _UserService.UserEntities.Values[1]
    local ds = _DataStorageService:GetUserDataStorage(p.PlayerComponent.ProfileCode)
    local economy, loadout = _PlayerEconomyStorage, _PlayerSkillLoadout
    local key, slots = "I165EconomyProbe", "I165SlotsProbe"
    if step == "seed" then
        assert(economy.StorageKey == "PlayerEconomyV1" and loadout.StorageKey == "PlayerSkillLoadoutV1")
        local npc = _EntityService:GetEntityByPath("/maps/" .. p.CurrentMapName .. "/SkillUpgradeNpc")
        assert(isvalid(npc))
        assert(ds:SetAndWait(key, economy:Encode({schema=1, mesos=150, skillLevels={}, settled={}})) == 0)
        assert(ds:SetAndWait(slots, loadout:EncodeLoadout(loadout.Defaults)) == 0)
        economy.StorageKey, loadout.StorageKey = key, slots
        _TeleportService:TeleportToMapPosition(p, npc.TransformComponent.WorldPosition, p.CurrentMapName)
    elseif step == "lobbyMap" then
        _TeleportService:TeleportToMapPosition(p, Vector3.zero, "formationlobby")
    else
        assert(economy.StorageKey == key and loadout.StorageKey == slots)
        economy.StorageKey, loadout.StorageKey = "PlayerEconomyV1", "PlayerSkillLoadoutV1"
        assert(ds:DeleteAndWait(key) == 0)
        local code = ds:DeleteAndWait(slots)
        assert(code == 0 or code == 1000002)
    end
    log(tag .. step .. " PASS")
    return
end
assert(step == "town" or step == "buy" or step == "lobby", "unknown probe step: " .. step)
local m = _PlayerSkillManagement
local function check(entry, name, detail)
    assert(entry.EnabledInHierarchy and entry.ButtonComponent.Enable)
    entry:SendEvent(ButtonClickEvent(entry))
    wait(1)
    local row = "Window/Library/Row1/"
    local title = m:Ui(row .. "Name").TextGUIRendererComponent.Text
    local stats = m:Ui(row .. "Detail").TextGUIRendererComponent.Text
    log(tag .. step .. " " .. title .. " " .. stats)
    assert(m:Ui(row .. "Name").EnabledInHierarchy and title == name and stats == detail)
end
if step == "town" then
    check(m.townButton, "天怒　Lv.1", "傷害 20　冷卻 14 秒　每場 2 次")
    m:Close()
elseif step == "buy" then
    local buy = _SkillUpgrade:Ui("Row1/Buy")
    assert(buy.EnabledInHierarchy and buy.ButtonComponent.Enable)
    buy:SendEvent(ButtonClickEvent(buy))
    wait(1)
    assert(_SkillUpgrade:Ui("Row1/Level").TextGUIRendererComponent.Text == "Lv.2 / 10")
    _SkillUpgrade:Close()
    wait(0.3)
    check(m.townButton, "天怒　Lv.2", "傷害 22　冷卻 14 秒　每場 2 次")
elseif step == "lobby" then
    check(m.openButton, "天怒　Lv.2", "傷害 22　冷卻 14 秒　每場 2 次")
    for index, expected in ipairs({"震盪衝擊", "天怒", "空鍵位", "高空箭"}) do
        assert(m:Ui("Window/Slot" .. index .. "/Name").TextGUIRendererComponent.Text == expected)
    end
    log("[VRF][165] drag replace unequip autosave PASS")
    m:Close()
end
log(tag .. step .. " PASS")
