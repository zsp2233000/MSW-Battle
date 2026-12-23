-- Run only in Maker Play. Change STEP before dispatching. Server: SETUP, WEST, EAST, CANCEL, ALLY_EAST, FALL, RETURN_LANDING, CLEANUP. Other steps: client.
-- See tests/README.md for keyboard steps. The server uses isolated board/faction/last-town keys; always run CLEANUP before stopping Play.
local STEP = "SETUP"
local war, board = _FactionWar, _FactionWarTownDocument
local function await(predicate, label)
    for _ = 1, 100 do
        if predicate() then return end
        wait(0.1)
    end
    error(label)
end
local function client()
    return assert(_UserService.LocalPlayer, "local client required")
end
local function onlyServerPlayer()
    local players = _UserService.UserEntities.Values
    assert(#players == 1, "run this step with only the Maker player connected")
    return players[1]
end
local function deleteKeys(profile, keys)
    local storage = _DataStorageService:GetUserDataStorage(profile)
    local code = storage:BatchDeleteAndWait(keys)
    if code ~= 0 then
        -- Some Maker versions report a partial delete for keys the fixture did not write.
        local readCode, pages = storage:BatchGetAndWait(keys)
        assert(_DocumentCodes:ReadStatus(readCode, pages) == "MISSING" or
            (readCode == 0 and pages.IsLastPage and #(pages:GetCurrentPageDatas() or {}) == 0),
            "delete isolated keys, batch code=" .. tostring(code))
    end
end
local function writeBoard(towns)
    local done
    board:WriteTowns(towns, function(ok) done = ok end)
    await(function() return done ~= nil end, "fixture board write timed out")
    assert(done, "fixture board write failed")
end
local function putInLobby(player)
    if player.CurrentMapName ~= "formationlobby" then
        _TeleportService:TeleportToMapPosition(player, Vector3(0, 0, 0), "formationlobby")
    end
    await(function() return player.CurrentMapName == "formationlobby" end, "player not in lobby")
end
local function checkLinks()
    local ui = _FactionWarMapUI
    local function checkBar(slot, a, b, split)
        local base = ui.ViewPath .. "/Content/"
        local path = base .. "Links/Link" .. slot
        local bar, first, second = ui:Ui(path), ui:Ui(path .. "/First"), ui:Ui(path .. "/Second")
        await(function() return bar.EnabledInHierarchy end, "visible link " .. a .. "/" .. b)
        local midpoint = bar.UITransformComponent.anchoredPosition
        local from = ui:Ui(base .. "Towns/" .. a).UITransformComponent.anchoredPosition
        local to = ui:Ui(base .. "Towns/" .. b).UITransformComponent.anchoredPosition
        assert(math.abs(midpoint.x - (from.x + to.x) / 2) < .1 and math.abs(midpoint.y - (from.y + to.y) / 2) < .1,
            "link connects " .. a .. " / " .. b)
        local width = bar.UITransformComponent.RectSize.x
        assert(width > 0 and first.EnabledInHierarchy and second.EnabledInHierarchy == (split < 1), "visible tug-of-war segments")
        assert(math.abs(first.UITransformComponent.RectSize.x / width - split) < .01, "tug-of-war share")
        local ally = first.SpriteGUIRendererComponent.Color
        assert(ally.b > ally.r, "first segment is friendly blue")
        if split < 1 then
            local enemy = second.SpriteGUIRendererComponent.Color
            assert(enemy.r > enemy.b and math.abs(second.UITransformComponent.RectSize.x / width - (1 - split)) < .01, "opposite segment is enemy red")
        end
    end
    checkBar(1, "nanzih", "zuoying", 1)
    checkBar(2, "zuoying", "gushan", .5)
end
local function settled(player, x, y, radius)
    await(function()
        if player.CurrentMapName ~= "zuoying" or not player.RigidbodyComponent:IsOnGround() then return false end
        local p = player.TransformComponent.WorldPosition
        return math.abs(p.x - x) <= radius and math.abs(p.y - y) < 0.03
    end, "player not grounded near " .. x .. "," .. y)
    local p = player.TransformComponent.WorldPosition
    log(string.format("[VRF][Zuoying143] grounded x=%.3f y=%.3f", p.x, p.y))
end

assert(Environment:IsMakerPlay(), "Maker Play required")
if STEP == "SETUP" then
    assert(war._T.zuoyingFixture == nil, "clean the last fixture first")
    local player = onlyServerPlayer()
    local profile = player.PlayerComponent.ProfileCode
    local key = "Zuoying143_" .. _UtilLogic:NewGuid()
    war._T.zuoyingFixture = { faction = war.FactionKey, town = war.TownKey, board = board.TownStorageName,
        handoff = _FormationHandoff.StorageKey, guardWait = _FactionWarGuard.WaitSeconds, profile = profile, key = key }
    war.FactionKey, war.TownKey, board.TownStorageName = key .. "_Faction", key .. "_Town", key .. "_Board"
    _FormationHandoff.StorageKey, _FactionWarGuard.WaitSeconds = key .. "_Handoff", 180
    writeBoard(board:InitialTowns())
    putInLobby(player)
elseif STEP == "FRONTLINE" then
    war:RequestEntry("A")
    settled(client(), 0, -0.15, 0.15)
elseif STEP == "WEST" or STEP == "EAST" then
    local west = STEP == "WEST"
    local player = onlyServerPlayer()
    settled(player, west and -11.5 or 11.5, -0.45, 0.65)
    assert(war:NearGate(player, war:FindGate("zuoying", west and "nanzih" or "gushan")), "server gate distance")
elseif STEP == "ARRIVED" then
    settled(client(), 0, -0.15, 0.15)
elseif STEP == "RETURN_LANDING" then
    assert(war._T.zuoyingFixture, "SETUP first")
    local player = onlyServerPlayer()
    putInLobby(player)
    assert(_FactionWarLanding:Judge(player.PlayerComponent.UserId, { kind = "RESTORE", origin = "zuoying", matchKey = "" }),
        "the static-room return landing uses the friendly origin")
    settled(player, 0, -0.15, 0.15)
elseif STEP == "LOBBY_OPEN" then
    assert(_FormationLobby:IsTownPanelOpen(), "E at LobbyNpc opens 整備隊伍")
    _FormationLobby:CloseTownPanel()
elseif STEP == "SELECT_OPEN" or STEP == "VIEW" or STEP == "QUEUE" then
    local ui = _FactionWarMapUI
    local selecting = STEP ~= "VIEW"
    await(function()
        return ui:Ui("Overlay").EnabledInHierarchy
            and ui:Ui("Overlay/Window/Side/Faction").TextGUIRendererComponent.Text == "A 方"
            and ui:Ui("Overlay/Window/Side/Rows/gushan/Pick").EnabledInHierarchy == selecting
    end, "M opens view mode or E opens selection, and the server has answered with faction A")
    checkLinks()
    assert(not _OverlayCoordinator:AllowsWorldInput(_UserService.LocalPlayer), "an open map blocks repeated NPC interactions")
    if STEP == "QUEUE" then
        ui:Pick("gushan")
        ui:ConfirmAttack()
        await(function() return _FactionWarUI:Ui("SiegePanel").EnabledInHierarchy end, "queue opens the siege panel (an active team is required)")
    else
        ui:Close()
    end
elseif STEP == "LOCKED" then
    local notice = _FactionWarUI:Ui("TownHUD/Notice")
    await(function()
        return notice.EnabledInHierarchy and notice.TextGUIRendererComponent.Text == "請先完成目前的對局或配對操作，再離開城鎮。"
    end, "E at the gate shows the queue-specific denial")
    assert(client().CurrentMapName == "zuoying" and _FactionWarUI:Ui("SiegePanel").EnabledInHierarchy, "gate cannot leave while queued")
elseif STEP == "CANCEL" then
    local userId = onlyServerPlayer().PlayerComponent.UserId
    assert(_FactionWarAttack:IsEngaged(userId), "still queued")
    _MatchFlow:CancelForUser(userId)
    await(function() return not _FactionWarAttack:IsEngaged(userId) end, "queue remains locked after cancellation")
elseif STEP == "ALLY_EAST" then
    assert(war._T.zuoyingFixture, "SETUP first")
    local towns = board:InitialTowns()
    towns.gushan.owner = "A"
    writeBoard(towns)
elseif STEP == "FALL" then
    assert(war._T.zuoyingFixture, "SETUP first")
    local player = onlyServerPlayer()
    settled(player, 11.5, -0.45, 0.65)
    local towns = board:InitialTowns()
    towns.zuoying.owner = "B"
    writeBoard(towns)
    war:AnnounceFall("zuoying", "B")
    await(function() return player.CurrentMapName == "nanzih" end, "fall evacuates the east bank to 楠梓")
elseif STEP == "CLEANUP" then
    local saved = assert(war._T.zuoyingFixture, "SETUP first")
    assert(not _FactionWarAttack:IsEngaged(onlyServerPlayer().PlayerComponent.UserId), "cancel any queue before cleanup")
    -- Wait out the production arrival write before deleting its isolated key.
    await(function() return not war._T.remembering[saved.profile] end, "arrival write still pending")
    deleteKeys(saved.profile, { saved.key .. "_Faction", saved.key .. "_Town", saved.key .. "_Handoff" })
    war.FactionKey, war.TownKey, board.TownStorageName = saved.faction, saved.town, saved.board
    _FormationHandoff.StorageKey, _FactionWarGuard.WaitSeconds = saved.handoff, saved.guardWait
    assert(_DataStorageService:DeleteGlobalDataStorageAndWait(saved.key .. "_Board") == 0, "delete isolated board")
    war._T.zuoyingFixture = nil
else
    error("unknown STEP " .. STEP)
end
log("[VRF][Zuoying143] " .. STEP .. " PASS")
