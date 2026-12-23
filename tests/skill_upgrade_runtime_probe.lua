-- Single-player Maker Play, enter any faction town. Run steps in order by changing STEP.
-- server_main seed; press E; client buy; server_main fault; client retry (wait 9s);
-- server_main confirm then press E during the 5s match lock; client locked.
-- Always run server_main cleanup (including on assertion failures) before stopping.
local STEP = "seed"
assert(Environment:IsMakerPlay())
if STEP == "buy" or STEP == "retry" or STEP == "locked" then
    if STEP == "buy" then
        local u = _SkillUpgrade
        local p = _UserService.LocalPlayer
        assert(not p.PlayerControllerComponent.Enable and not _OverlayCoordinator:AllowsWorldInput(p))
        local btn = u:Ui("Row1/Buy")
        assert(btn.ButtonComponent.Enable)
        btn:SendEvent(ButtonClickEvent())
        assert(not btn.ButtonComponent.Enable)
        u:Buy(1)
        wait(1)
        log("[VRF][163] " .. u:Ui("Row1/Damage").TextGUIRendererComponent.Text .. " " .. u:Ui("Balance").TextGUIRendererComponent.Text)
        assert(u:Ui("Balance").TextGUIRendererComponent.Text == "楓幣 100")
        assert(_FactionWarUI:Ui("MesosHUD/Value").TextGUIRendererComponent.Text == "楓幣 100")
        assert(u:Ui("Row1/Level").TextGUIRendererComponent.Text == "Lv.2 / 10")
    end
    if STEP == "retry" then
        local u = _SkillUpgrade
        u:Buy(1)
        wait(6)
        assert(u:Ui("Reload").Enable and not u:Ui("Row1/Buy").ButtonComponent.Enable)
        u:Buy(1)
        u:Ui("Reload"):SendEvent(ButtonClickEvent())
        wait(2)
        assert(u:Ui("Balance").TextGUIRendererComponent.Text == "楓幣 0")
        assert(u:Ui("Row1/Level").TextGUIRendererComponent.Text == "Lv.3 / 10")
        assert(u:Ui("Row1/Buy").TextGUIRendererComponent.Text == "楓幣不足")
        u:Close()
        log("[VRF][163] timeout reread PASS")
    end
    if STEP == "locked" then
        assert(_OverlayCoordinator:HudVisible())
        assert(_FactionWarUI:Ui("TownHUD/Notice").Enable)
        assert(_UserService.LocalPlayer.PlayerControllerComponent.Enable)
        log("[VRF][163] blocked PASS")
    end
    return
end
local p = _UserService.UserEntities.Values[1]
local id = p.PlayerComponent.UserId
local profile = p.PlayerComponent.ProfileCode
local ds = _DataStorageService:GetUserDataStorage(profile)
local key = "I163UpgradeProbe"
local storage = _PlayerEconomyStorage

if STEP == "seed" then
    assert(storage.StorageKey == "PlayerEconomyV1" and _FactionWar:IsTown(p.CurrentMapName))
    local npc = _EntityService:GetEntityByPath("/maps/" .. p.CurrentMapName .. "/SkillUpgradeNpc")
    assert(isvalid(npc))
    assert(ds:SetAndWait(key,storage:Encode({schema=1,mesos=150,skillLevels={offShelf=7},settled={"old"}}))==0)
    storage.StorageKey = key
    _TeleportService:TeleportToMapPosition(p,npc.TransformComponent.WorldPosition,p.CurrentMapName)
    log("[VRF][163] seeded " .. p.CurrentMapName .. " block=" .. _StandbyGuard:BlockedBy(id,"UPGRADE",nil))
elseif STEP == "fault" then
    assert(storage.StorageKey == key)
    _StorageFaults:ConfigureMakerSaveResponse(key,"LATE",7)
elseif STEP == "confirm" then
    assert(storage.StorageKey == key)
    local code, raw = ds:GetAndWait(key)
    assert(code == 0)
    local doc = storage:Decode(raw)
    assert(doc.mesos == 0 and doc.skillLevels.skill_field_damage == 3 and doc.skillLevels.offShelf == 7 and doc.settled[1] == "old")
    log("[VRF][163] durable PASS")
    assert(storage.StorageKey == key)
    assert(not _MatchFlow:IsBusyForUser(id))
    _MatchFlow:WithBusy(id, function()
        log("[VRF][163] match busy")
        wait(5)
    end)
elseif STEP == "cleanup" then
    assert(storage.StorageKey == key)
    _StorageFaults:ConfigureMakerSaveResponse(key,"",0)
    storage.StorageKey = "PlayerEconomyV1"
    assert(ds:DeleteAndWait(key)==0)
    log("[VRF][163] cleanup PASS")
end
