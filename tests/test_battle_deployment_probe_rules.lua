local function assertEqual(actual, expected, msg)
    if actual ~= expected then
        error((msg or "assertEqual") .. " expected=" .. tostring(expected) .. " actual=" .. tostring(actual), 2)
    end
end

local function assertTrue(cond, msg)
    if not cond then
        error(msg or "expected truthy", 2)
    end
end

local function makeJsonCodec(catalogItems)
    local byJson = {}
    local encoded = "CATALOG_JSON"
    byJson[encoded] = catalogItems
    return {
        JSONEncode = function(_, tbl) return encoded end,
        JSONDecode = function(_, str) return byJson[str] end,
    }
end

local function makeEntity(name, opts)
    opts = opts or {}
    local entity = {
        Name = name,
        Id = opts.id or name,
        Enable = opts.enable ~= false,
        EnabledInHierarchy = false,
        Parent = nil,
        _children = {},
        _listeners = {},
        TransformComponent = opts.transform,
        UITransformComponent = opts.uiTransform,
        ButtonComponent = opts.button,
        TextGUIRendererComponent = opts.text,
        SpriteGUIRendererComponent = opts.sprite,
        ScrollLayoutGroupComponent = opts.scroll,
    }
    entity.Children = {
        ToTable = function()
            local copy = {}
            for _, c in ipairs(entity._children) do copy[#copy + 1] = c end
            return copy
        end,
    }
    local function refreshHierarchy(node, parentActive)
        node.EnabledInHierarchy = parentActive and node.Enable
        for _, child in ipairs(node._children) do
            refreshHierarchy(child, node.EnabledInHierarchy)
        end
    end
    function entity:SetEnable(val)
        self.Enable = val == true
        local parentActive = self.Parent == nil or self.Parent.EnabledInHierarchy
        refreshHierarchy(self, parentActive)
    end
    function entity:AddChild(child)
        child.Parent = self
        self._children[#self._children + 1] = child
        refreshHierarchy(child, self.EnabledInHierarchy)
        return child
    end
    function entity:GetChildByName(targetName, recursive)
        for _, c in ipairs(self._children) do
            if c.Name == targetName then return c end
            if recursive then
                local nested = c:GetChildByName(targetName, true)
                if nested ~= nil then return nested end
            end
        end
        return nil
    end
    function entity:ConnectEvent(evType, fn)
        local key = evType and evType() or {}
        local name = key.__event or tostring(evType)
        self._listeners[name] = self._listeners[name] or {}
        local rec = { fn = fn }
        self._listeners[name][#self._listeners[name] + 1] = rec
        return rec
    end
    function entity:DisconnectEvent(evType, handle)
        local key = evType and evType() or {}
        local name = key.__event or tostring(evType)
        local list = self._listeners[name] or {}
        for i = #list, 1, -1 do
            if list[i] == handle then table.remove(list, i) end
        end
    end
    function entity:SendEvent(ev)
        local name = ev and ev.__event or ""
        for _, rec in ipairs(self._listeners[name] or {}) do
            rec.fn(ev)
        end
    end
    function entity:Clone(newName)
        local cloned = makeEntity(newName, {
            enable = self.Enable,
            button = self.ButtonComponent and { Enable = self.ButtonComponent.Enable } or nil,
            text = self.TextGUIRendererComponent and { Text = self.TextGUIRendererComponent.Text } or nil,
            sprite = self.SpriteGUIRendererComponent and { ImageRUID = self.SpriteGUIRendererComponent.ImageRUID } or nil,
        })
        for _, child in ipairs(self._children) do
            cloned:AddChild(child:Clone(child.Name))
        end
        if self.Parent ~= nil then
            self.Parent:AddChild(cloned)
        end
        return cloned
    end
    function entity:Destroy()
        self.__destroyed = true
        self.Enable = false
        self.EnabledInHierarchy = false
        if self.Parent ~= nil then
            for i = #self.Parent._children, 1, -1 do
                if self.Parent._children[i] == self then table.remove(self.Parent._children, i) end
            end
        end
    end
    refreshHierarchy(entity, true)
    return entity
end

local function makeHarness(options)
    options = options or {}
    local catalog = options.catalog or {
        { id = "monster_shooter", label = "血腥哈維", portrait = "p_shooter", cost = 4 },
        { id = "monster_tank", label = "菇菇寶貝", portrait = "p_tank", cost = 3 },
        { id = "monster_warrior", label = "短刃龍戰士", portrait = "p_warrior", cost = 2 },
    }
    _HttpService = makeJsonCodec(catalog)
    _FactionWarTownDocument = { IsTown = function() return false end }
    _BattleUIController = {
        OwnResult = "",
        SetText = function(_, entity, value)
            if isvalid(entity) and entity.TextGUIRendererComponent then
                entity.TextGUIRendererComponent.Text = value
            end
        end,
    }
    Environment = { IsMakerPlay = function() return true end }
    _UtilLogic = _UtilLogic or { ElapsedSeconds = 0, ServerElapsedSeconds = 0 }

    local uiRoot = makeEntity("TestBattleGroup", { enable = true })
    local hud = uiRoot:AddChild(makeEntity("Hud", { enable = false }))
    local leaveEnt = hud:AddChild(makeEntity("Leave", { enable = true, button = { Enable = true }, text = { Text = "離開測試戰場" } }))
    local statusEnt = hud:AddChild(makeEntity("Status", { enable = true, text = { Text = "測試戰場" } }))
    local stopEnt = hud:AddChild(makeEntity("Stop", { enable = false, button = { Enable = true }, text = { Text = "停止測試" } }))
    local replayEnt = hud:AddChild(makeEntity("Replay", { enable = false, button = { Enable = true }, text = { Text = "重打" } }))
    local editEnt = hud:AddChild(makeEntity("Edit", { enable = false, button = { Enable = true }, text = { Text = "返回配置" } }))
    local cursorPreview = uiRoot:AddChild(makeEntity("CursorPreview", { enable = false, uiTransform = { anchoredPosition = Vector2(0, 0) }, sprite = { ImageRUID = DataRef("") } }))
    local deployment = uiRoot:AddChild(makeEntity("Deployment", { enable = false }))
    deployment:AddChild(makeEntity("Summary", { enable = true, text = { Text = "" } }))
    deployment:AddChild(makeEntity("Feedback", { enable = true, text = { Text = "" } }))
    deployment:AddChild(makeEntity("DeckCount", { enable = false, text = { Text = "已選 0 / 6" } }))
    deployment:AddChild(makeEntity("Left", { enable = true, button = { Enable = true }, text = { Text = "左方" } }))
    deployment:AddChild(makeEntity("Right", { enable = true, button = { Enable = true }, text = { Text = "右方" } }))
    deployment:AddChild(makeEntity("Realtime", { enable = true, button = { Enable = true }, text = { Text = "即時出兵" } }))
    deployment:AddChild(makeEntity("Start", { enable = true, button = { Enable = false }, text = { Text = "開始戰鬥" } }))
    local cards = deployment:AddChild(makeEntity("Cards", { enable = true, scroll = { ResetScrollPosition = function() end } }))
    local template = cards:AddChild(makeEntity("Template", { enable = false, button = { Enable = true }, text = { Text = "" } }))
    template:AddChild(makeEntity("Level", { enable = true, sprite = {}, text = { Text = "Lv.1" } }))
    template:AddChild(makeEntity("Portrait", { enable = true, sprite = { ImageRUID = DataRef("") } }))
    template:AddChild(makeEntity("Selected", { enable = false, sprite = {}, text = { Text = "" } }))

    local spawnedUnits = {}
    local nextOrder = 0
    local battleSession = {
        Phase = "DEPLOYMENT",
        SessionGeneration = 1,
        PlayerAlive = 0,
        EnemyAlive = 0,
        DeploymentMaxUnits = 6,
        Result = "",
        MatchKey = "",
        RequireMatchedFormations = false,
        IsBattleActive = function(self) return self.Phase == "BATTLE" and self.Result == "" end,
    }
    local mapEntity = makeEntity("testbattle", { enable = true })
    local roomComp = {
        CheckDeploymentPoint = function(_, _, faction, x, y)
            if math.abs(x) > 15 or math.abs(y) > 8 then return "OUT_OF_BOUNDS" end
            if (faction == "PLAYER") ~= (x < 0) then return "WRONG_SIDE" end
            return ""
        end,
        SessionState = "READY",
        OwnerUserId = "gm1",
        OwnerProfile = "6Y9NGB",
        OriginMap = "formationlobby",
        DeploymentCatalog = "CATALOG_JSON",
        DeploymentFeedback = "",
        Entity = mapEntity,
    }
    function battleSession:GetTestBattleRoom() return roomComp end
    function battleSession:ViewerSide(player)
        if player == nil or player.CurrentMap ~= mapEntity or player.PlayerComponent.UserId ~= roomComp.OwnerUserId
            or player.PlayerComponent.ProfileCode ~= roomComp.OwnerProfile
            or roomComp.SessionState == "UNAUTHORIZED" or roomComp.SessionState == "RECLAIMED" then return "" end
        return "PLAYER"
    end
    function battleSession:SkillSideForPlayer(player)
        if roomComp.SessionState ~= "READY" and roomComp.SessionState ~= "LEAVE_FAILED" then return "" end
        return self:ViewerSide(player)
    end
    function roomComp:RequestLeave() end
    function roomComp:RequestRoundAction(action, generation) end
    function roomComp:RequestDeployment(action, faction, monsterId, order, x, y)
        if options.dropRequests then
            self.DeploymentFeedback = options.dropFeedback or "DROPPED"
            return
        end
        if action == "START" then
            if battleSession.PlayerAlive == 0 or battleSession.EnemyAlive == 0 then
                self.DeploymentFeedback = "EMPTY_TEAM"
                return
            end
            battleSession.Phase = "BATTLE"
            self.DeploymentFeedback = "STARTED"
            return
        end
        if action == "ADD" then
            if (faction == "PLAYER" and battleSession.PlayerAlive >= battleSession.DeploymentMaxUnits)
                or (faction == "ENEMY" and battleSession.EnemyAlive >= battleSession.DeploymentMaxUnits) then
                self.DeploymentFeedback = "TEAM_FULL"
                return
            end
            if (faction == "PLAYER" and x >= 0.5) or (faction == "ENEMY" and x <= 0.5) then
                self.DeploymentFeedback = "NOT_DEPLOYABLE"
                return
            end
            nextOrder = nextOrder + 1
            local unitEnt = mapEntity:AddChild(makeEntity("Unit_" .. tostring(nextOrder), {
                enable = true,
                transform = { WorldPosition = Vector3(x, y, 0) },
            }))
            local unitComp = {
                Entity = unitEnt,
                Faction = faction,
                MonsterId = monsterId,
                DeploymentOrder = nextOrder,
                Level = 1,
                MaxHp = monsterId == "monster_tank" and 400 or (monsterId == "monster_warrior" and 220 or 120),
                Hp = monsterId == "monster_tank" and 400 or (monsterId == "monster_warrior" and 220 or 120),
                IsAlive = function(u) return u.Hp > 0 and not u.Entity.__destroyed end,
            }
            spawnedUnits[#spawnedUnits + 1] = unitComp
            if faction == "PLAYER" then battleSession.PlayerAlive = battleSession.PlayerAlive + 1
            else battleSession.EnemyAlive = battleSession.EnemyAlive + 1 end
            self.DeploymentFeedback = "ADDED"
            return
        end
        if action == "MOVE" then
            for _, unit in ipairs(spawnedUnits) do
                if unit.DeploymentOrder == order and unit.Faction == faction and unit:IsAlive() then
                    if (faction == "PLAYER" and x >= 0.5) or (faction == "ENEMY" and x <= 0.5) then
                        self.DeploymentFeedback = "NOT_DEPLOYABLE"
                        return
                    end
                    unit.Entity.TransformComponent.WorldPosition = Vector3(x, y, 0)
                    self.DeploymentFeedback = "MOVED"
                    return
                end
            end
            self.DeploymentFeedback = "NO_UNIT"
            return
        end
        if action == "REMOVE" then
            for idx, unit in ipairs(spawnedUnits) do
                if unit.DeploymentOrder == order and unit.Faction == faction and unit:IsAlive() then
                    unit.Hp = 0
                    unit.Entity:Destroy()
                    table.remove(spawnedUnits, idx)
                    if faction == "PLAYER" then battleSession.PlayerAlive = battleSession.PlayerAlive - 1
                    else battleSession.EnemyAlive = battleSession.EnemyAlive - 1 end
                    self.DeploymentFeedback = "REMOVED"
                    return
                end
            end
            self.DeploymentFeedback = "NO_UNIT"
        end
    end

    local caster = setmetatable({ _T = {}, Entity = mapEntity }, { __index = _PlayerSkillCaster })
    function caster:InputSnapshot(side)
        -- These UI probe tests drive the mock round from authored input; network delivery
        -- is tested separately through the real caster in player_skill_rules.lua.
        if side == "PLAYER" then
            return { definition = self.HomeSkillBarDefinition, details = self.HomeSkillBarDetails, state = self.HomeSkillState }
        end
    end
    battleSession.Entity = mapEntity
    function battleSession:SkillSideForProfile(profile)
        return profile == roomComp.OwnerProfile and "PLAYER" or ""
    end
    function mapEntity:GetComponent(typeName)
        if typeName == "script.PlayerSkillCaster" then return caster end
        if typeName == "script.BattleSession" then return battleSession end
        if typeName == "script.TestBattleRoom" then return roomComp end
        return nil
    end
    function mapEntity:GetChildComponentsByTypeName(typeName)
        if typeName == "script.BattleUnit" then
            local active = {}
            for _, u in ipairs(spawnedUnits) do
                if u:IsAlive() then active[#active + 1] = u end
            end
            return active
        end
        return {}
    end

    local player = {
        CurrentMapName = "testbattle",
        CurrentMap = mapEntity,
        PlayerComponent = { UserId = "gm1", ProfileCode = "6Y9NGB" },
    }
    _UserService = { LocalPlayer = player }
    _EntityService = {
        GetEntityByPath = function(_, targetPath)
            if targetPath == "/ui/TestBattleGroup/Deployment" then return deployment end
            return nil
        end,
    }
    _InputService = {
        IsPointerOverUI = function() return false end,
        GetCursorPosition = function() return Vector2(0, 0) end,
    }
    _UILogic = {
        ScreenToUIPosition = function(_, p) return p end,
        ScreenToWorldPosition = function(_, p) return p end,
        WorldToScreenPosition = function(_, p) return p end,
    }

    _TestBattleUI._T = {}
    _TestBattleRealtimeHUD._T = {}
    local toggle = uiRoot:AddChild(makeEntity("Toggle", { enable = true, button = { Enable = true }, text = { Text = "" } }))
    _TestBattleUI.toggleCatalogButton = { Entity = toggle }
    _TestBattleUI.hud = hud
    local realtime = uiRoot:AddChild(makeEntity("RealtimeHud", { enable = false }))
    _TestBattleRealtimeHUD.realtimeHud = realtime
    realtime:AddChild(makeEntity("Leaves", { enable = true, text = { Text = "" } }))
    realtime:AddChild(makeEntity("Clock", { enable = true, text = { Text = "" } }))
    for _, cname in ipairs({ "PlayerCastle", "EnemyCastle" }) do
        local castle = realtime:AddChild(makeEntity(cname, { enable = true, uiTransform = { anchoredPosition = Vector2(0, 0) } }))
        castle:AddChild(makeEntity("Health", { enable = true, text = { Text = "", FontColor = { r = 1, g = 1, b = 1, a = 1 } } }))
    end
    for i = 1, 3 do
        local card = realtime:AddChild(makeEntity("Hand"..i, { enable = false, button = { Enable = true }, sprite = {} }))
        card:AddChild(makeEntity("Label", { enable = true, text = { Text = "" } }))
        card:AddChild(makeEntity("Cost", { enable = true, text = { Text = "" } }))
        card:AddChild(makeEntity("Portrait", { enable = true, sprite = {} }))
    end
    _TestBattleUI.leaveButton = { Entity = leaveEnt, Enable = true }
    _TestBattleUI.statusText = statusEnt.TextGUIRendererComponent
    _TestBattleUI.deployment = deployment
    _TestBattleUI.cursorPreview = cursorPreview
    _TestBattleUI.stopButton = { Entity = stopEnt, Enable = true }
    _TestBattleUI.replayButton = { Entity = replayEnt, Enable = true }
    _TestBattleUI.editButton = { Entity = editEnt, Enable = true }
    _TestBattleRealtimeHUD:OnBeginPlay()
    _TestBattleUI:OnBeginPlay()

    wait = function()
        _TestBattleUI:OnUpdate(0.05)
    end
    -- Initial frame builds cards and renders summary.
    _TestBattleUI:OnUpdate(0.05)

    return {
        map = mapEntity,
        battle = battleSession,
        caster = caster,
        room = roomComp,
        deployment = deployment,
        cards = cards,
        template = template,
        units = spawnedUnits,
    }
end

-- Slice 3a: Load helper and test card selection, dual-side placement, multiple same-monster placements, and diagnostic timeout.
do
    local h = makeHarness()
    _LOAD_DEPLOYMENT_HELPER()
    local deploy = _TestBattleUI._T._probeDeployHelper
    assertTrue(deploy ~= nil, "helper registered on _TestBattleUI._T._probeDeployHelper")

    local ctx = deploy.connect()
    assertEqual(h.battle.PlayerAlive, 0, "starts empty left")
    assertEqual(h.battle.EnemyAlive, 0, "starts empty right")

    -- Story 1: selecting a card highlights only that card and never spawns any unit
    deploy.selectCard(ctx, "monster_shooter")
    assertEqual(h.battle.PlayerAlive, 0, "selecting card does not spawn PLAYER")
    assertEqual(h.battle.EnemyAlive, 0, "selecting card does not spawn ENEMY")

    -- Story 2 & 3: configure left and right teams with repeated same-monster spots
    deploy.configureTeams(ctx, {
        left = {
            { monster = "monster_shooter", x = -7, y = 0 },
            { monster = "monster_shooter", x = -5, y = 2 },
        },
        right = {
            { monster = "monster_tank", x = 7, y = 0 },
            { monster = "monster_tank", x = 7, y = 4 },
        },
    })
    assertEqual(h.battle.PlayerAlive, 2, "two left shooters deployed")
    assertEqual(h.battle.EnemyAlive, 2, "two right tanks deployed")
    assertTrue(h.deployment:GetChildByName("Start").ButtonComponent.Enable, "Start enabled when both teams ready")
end

-- Slice 3b: cancelPreview preserves deployed monsters; moveUnit/removeUnitAt target only the specified spot among same-kind units.
do
    local h = makeHarness()
    _LOAD_DEPLOYMENT_HELPER()
    local deploy = _TestBattleUI._T._probeDeployHelper
    local ctx = deploy.connect()

    deploy.configureTeams(ctx, {
        left = {
            { monster = "monster_shooter", x = -3, y = 0 },
            { monster = "monster_shooter", x = -5, y = 0 },
        },
        right = {
            { monster = "monster_tank", x = 7, y = 0 },
            { monster = "monster_tank", x = 7, y = 4 },
        },
    })

    -- Story 4: select another card then cancel; all 4 deployed units stay untouched
    deploy.selectCard(ctx, "monster_warrior")
    assertTrue(deploy.selectedCard(ctx) ~= nil, "card highlighted before cancel")
    deploy.cancelPreview(ctx, 0, 0)
    assertEqual(deploy.selectedCard(ctx), nil, "card highlight cleared on cancel")
    assertTrue(string.find(deploy.summaryText(ctx), "左鍵選取移位", 1, true) ~= nil, "unarmed summary restored")
    assertTrue(deploy.verifyRoster(ctx, "PLAYER", {
        { monster = "monster_shooter", x = -3, y = 0 },
        { monster = "monster_shooter", x = -5, y = 0 },
    }), "left roster preserved after cancel")
    assertTrue(deploy.verifyRoster(ctx, "ENEMY", {
        { monster = "monster_tank", x = 7, y = 0 },
        { monster = "monster_tank", x = 7, y = 4 },
    }), "right roster preserved after cancel")

    -- Story 5: move one shooter without moving the other shooter
    deploy.moveUnit(ctx, "PLAYER", "monster_shooter", -3, 0, -1, 0)
    assertTrue(deploy.verifyRoster(ctx, "PLAYER", {
        { monster = "monster_shooter", x = -1, y = 0 },
        { monster = "monster_shooter", x = -5, y = 0 },
    }), "only targeted shooter moved; sibling untouched")

    -- Story 5: remove one tank without removing the other tank
    deploy.removeUnitAt(ctx, "ENEMY", "monster_tank", 7, 0)
    assertTrue(deploy.verifyRoster(ctx, "ENEMY", {
        { monster = "monster_tank", x = 7, y = 4 },
    }), "only targeted tank removed; sibling untouched")

    -- Story 7: explicit Start click triggers combat transition
    deploy.clickStart(ctx)
    assertEqual(h.battle.Phase, "BATTLE", "clickStart enters BATTLE")
end

-- Story 9: move and remove timeouts identify faction, monster, and spot
do
    local h = makeHarness()
    _LOAD_DEPLOYMENT_HELPER()
    local deploy = _TestBattleUI._T._probeDeployHelper
    local ctx = deploy.connect({ timeoutSeconds = 0.15 })
    deploy.placeUnit(ctx, "PLAYER", "monster_shooter", -3, 0)
    deploy.cancelPreview(ctx, 0, 0)

    local origReq = h.room.RequestDeployment
    h.room.RequestDeployment = function(self) self.DeploymentFeedback = "DROPPED" end
    local okMove, errMove = pcall(function()
        deploy.moveUnit(ctx, "PLAYER", "monster_shooter", -3, 0, -1, 0)
    end)
    assertTrue(not okMove, "move timeout raises error")
    assertTrue(tostring(errMove):find("PLAYER", 1, true) ~= nil
        and tostring(errMove):find("monster_shooter", 1, true) ~= nil
        and tostring(errMove):find("-1.00", 1, true) ~= nil, "move timeout diagnostic: " .. tostring(errMove))

    deploy.cancelPreview(ctx, 0, 0)
    local okRemove, errRemove = pcall(function()
        deploy.removeUnitAt(ctx, "PLAYER", "monster_shooter", -3, 0)
    end)
    assertTrue(not okRemove, "remove timeout raises error")
    assertTrue(tostring(errRemove):find("PLAYER", 1, true) ~= nil
        and tostring(errRemove):find("monster_shooter", 1, true) ~= nil
        and tostring(errRemove):find("-3.00", 1, true) ~= nil, "remove timeout diagnostic: " .. tostring(errRemove))
    h.room.RequestDeployment = origReq
end

-- Story 9: bounded wait timeout names faction, monsterId, and target spot
do
    makeHarness({ dropRequests = true, dropFeedback = "STILL_WAITING" })
    _LOAD_DEPLOYMENT_HELPER()
    local deploy = _TestBattleUI._T._probeDeployHelper
    local ctx = deploy.connect({ timeoutSeconds = 0.15 })
    local ok, err = pcall(function()
        deploy.placeUnit(ctx, "ENEMY", "monster_tank", 7, 4)
    end)
    assertTrue(not ok, "timeout must raise error")
    local text = tostring(err)
    assertTrue(text:find("ENEMY", 1, true) ~= nil, "timeout identifies faction: " .. text)
    assertTrue(text:find("monster_tank", 1, true) ~= nil, "timeout identifies monster: " .. text)
    assertTrue(text:find("7.00", 1, true) ~= nil and text:find("4.00", 1, true) ~= nil, "timeout identifies spot: " .. text)
end

-- Spec #9: configureTeams / expectFeedback diagnostics expose both sides & attempted spot, and selectUnitAt rejects wrong spot.
do
    local h = makeHarness()
    _LOAD_DEPLOYMENT_HELPER()
    local deploy = _TestBattleUI._T._probeDeployHelper
    local ctx = deploy.connect({ timeoutSeconds = 0.1 })
    deploy.placeUnit(ctx, "PLAYER", "monster_shooter", -4, 0)
    local diag = deploy.formatDiagnostic(ctx, "timeout waiting for configured teams readiness", "PLAYER/ENEMY", "", nil, nil, "")
    assertTrue(diag:find("left=monster_shooter@(-4.00, 0.00)", 1, true) ~= nil, "PLAYER/ENEMY diagnostic shows left units: " .. diag)
    assertTrue(diag:find("right=none", 1, true) ~= nil, "PLAYER/ENEMY diagnostic shows right units: " .. diag)

    local okFb, errFb = pcall(function()
        deploy.expectFeedback(ctx, "IMPOSSIBLE_STATUS", 0.1, { faction = "ENEMY", monster = "monster_tank", x = 6, y = 2 })
    end)
    assertTrue(not okFb, "expectFeedback timeout fails")
    local errFbText = tostring(errFb)
    assertTrue(errFbText:find("faction=ENEMY", 1, true) ~= nil and errFbText:find("monster=monster_tank", 1, true) ~= nil
        and errFbText:find("spot=(6.00, 2.00)", 1, true) ~= nil, "expectFeedback diagnostic carries attempted side/monster/spot: " .. errFbText)

    local okSel, errSel = pcall(function()
        deploy.selectUnitAt(ctx, "PLAYER", "monster_tank", -4, 0)
    end)
    assertTrue(not okSel and tostring(errSel):find("target unit not found at spot", 1, true) ~= nil,
        "selectUnitAt validates target monsterId at spot")
end

-- Client replication teardown guard: half-destroyed BattleUnit (nil DeploymentOrder/Entity) is ignored.
do
    local h = makeHarness()
    _LOAD_DEPLOYMENT_HELPER()
    local deploy = _TestBattleUI._T._probeDeployHelper
    local ctx = deploy.connect()
    deploy.placeUnit(ctx, "PLAYER", "monster_shooter", -4, 0)
    local origList = h.map.GetChildComponentsByTypeName
    function h.map:GetChildComponentsByTypeName(typeName, recursive)
        local list = origList(self, typeName, recursive)
        if typeName == "script.BattleUnit" then
            table.insert(list, { Entity = nil })
            table.insert(list, { Entity = makeEntity("DyingUnit", { enable = true }), DeploymentOrder = nil })
            table.insert(list, {
                Entity = makeEntity("TeardownIsAlive", { enable = true, transform = { WorldPosition = Vector3(0, 0, 0) } }),
                DeploymentOrder = 99,
                MonsterId = "monster_shooter",
                Faction = "PLAYER",
                Level = 1,
                Hp = 120,
                MaxHp = 120,
                IsAlive = function() error("attempt to compare number with nil") end,
            })
        end
        return list
    end
    local units = deploy.units(ctx, "PLAYER")
    assertEqual(#units, 1, "teardown units without numeric DeploymentOrder are ignored cleanly")
end

print("DEPLOYMENT_HELPER_SLICE_A_PASS")

-- Slice 3c: execute the actual skills and rounds probes against the lowered TestBattleUI + harness.
local function hasLog(needle)
    for _, line in ipairs(_TEST_LOGS) do
        if string.find(line, needle, 1, true) ~= nil then return true end
    end
    return false
end

do
    _TEST_LOGS = {}
    local h = makeHarness()
    _LOAD_DEPLOYMENT_HELPER()

    local bar = makeEntity("SkillBar", { enable = false })
    bar:AddChild(makeEntity("Aim4", { enable = false }))
    local slot1Btn = bar:AddChild(makeEntity("Slot1", { enable = true, button = { Enable = true } }))
    local slot4Btn = bar:AddChild(makeEntity("Slot4", { enable = true, button = { Enable = true } }))
    local skillClicks = { slot1 = 0, slot4 = 0, confirmed = 0 }
    slot1Btn:ConnectEvent(ButtonClickEvent, function() skillClicks.slot1 = skillClicks.slot1 + 1 end)
    slot4Btn:ConnectEvent(ButtonClickEvent, function() skillClicks.slot4 = skillClicks.slot4 + 1 end)
    _PlayerSkillInput = {
        skillBar = bar,
        ConfirmWorldPoint = function() skillClicks.confirmed = skillClicks.confirmed + 1 end,
    }
    _UtilLogic = { ServerElapsedSeconds = 100, ElapsedSeconds = 10 }
    local slotStates = {
        [1] = { status = "READY", count = "2", cooldownSource = "" },
        [4] = { status = "READY", count = "3", cooldownSource = "" },
    }
    _SkillWireCodec = { Decode = function() return slotStates end }
    _PlayerSkillBarState = {
        SlotView = function(_, _, slot) return slotStates[slot] end,
    }
    h.caster.HomeSkillBarDefinition = "DEF"
    h.caster.HomeSkillBarDetails = "DET"
    h.caster.HomeSkillState = "H"
    h.caster.AwaySkillState = ""
    function h.battle:ParticipantSide() return "" end

    h.leaveCalled = false
    function h.room:RequestLeave() h.leaveCalled = true end

    local origGetChild = h.map.GetChildByName
    function h.map:GetChildByName(targetName, recursive)
        if targetName == "ViewAvatar_1" and h.battle.Phase == "BATTLE" then
            return { EnabledInHierarchy = true }
        end
        return origGetChild(self, targetName, recursive)
    end

    local origReq = h.room.RequestDeployment
    local startFrame = 0
    function h.room:RequestDeployment(action, faction, monsterId, order, x, y)
        origReq(self, action, faction, monsterId, order, x, y)
        if action == "START" and h.battle.Phase == "BATTLE" then
            bar:SetEnable(true)
            startFrame = 0
        end
    end

    wait = function()
        _TestBattleUI:OnUpdate(0.05)
        if h.battle.Phase == "BATTLE" then
            startFrame = startFrame + 1
            if startFrame == 1 then
                -- Simulate field cast (slot 1)
                slotStates[1] = { status = "COOLDOWN", count = "1", cooldownSource = "SKILL" }
                slotStates[4] = { status = "COOLDOWN", count = "3", cooldownSource = "SHARED" }
                for _, u in ipairs(h.units) do
                    if u.Faction == "ENEMY" then u.Hp = 380 end
                end
            elseif startFrame == 2 then
                slotStates[4] = { status = "READY", count = "3", cooldownSource = "" }
                bar:GetChildByName("Aim4"):SetEnable(true)
            elseif startFrame == 3 then
                bar:GetChildByName("Aim4"):SetEnable(false)
                slotStates[4] = { status = "COOLDOWN", count = "2", cooldownSource = "SKILL" }
                for _, u in ipairs(h.units) do
                    if u.Faction == "ENEMY" and u.Entity.TransformComponent.WorldPosition.y < 2 then
                        u.Hp = 370
                        u.SlowActive = true
                    end
                end
            elseif startFrame == 4 then
                slotStates[1] = { status = "READY", count = "1", cooldownSource = "" }
            elseif startFrame == 5 then
                slotStates[1] = { status = "EXHAUSTED", count = "0", cooldownSource = "SKILL" }
            elseif startFrame == 6 then
                h.battle.Phase = "RESULT"
                h.battle.Result = "WIN"
                h.caster.HomeSkillState = ""
                bar:SetEnable(false)
            end
        end
    end

    _RUN_SKILLS_PROBE()
    assertTrue(not hasLog("ERROR:"), "skills probe emitted no errors: " .. table.concat(_TEST_LOGS, " | "))
    assertTrue(hasLog("[VRF][TestBattleSkillsProbe] FIELD_PASS"), "skills probe passed field cast")
    assertTrue(hasLog("[VRF][TestBattleSkillsProbe] POINT_PASS"), "skills probe passed point slow")
    assertTrue(hasLog("[VRF][TestBattleSkillsProbe] EXHAUSTED_PASS"), "skills probe passed exhausted cap")
    assertTrue(hasLog("[VRF][TestBattleSkillsProbe] RESULT_PASS result=WIN"), "skills probe passed natural result")
    assertTrue(h.leaveCalled, "skills probe clicked leave at end")
    assertEqual(skillClicks.slot1, 2, "skills probe clicked Slot1 twice")
    assertEqual(skillClicks.slot4, 1, "skills probe clicked Slot4 once")
    assertEqual(skillClicks.confirmed, 1, "skills probe confirmed world point once")
end

do
    local function runRoundsScenario(dropTankOnReplay)
        _TEST_LOGS = {}
        local h = makeHarness()
        _LOAD_DEPLOYMENT_HELPER()

        local bar = makeEntity("SkillBar", { enable = false })
        bar:AddChild(makeEntity("Aim2", { enable = false }))
        local slotStates = {
            [1] = { status = "READY", count = "2" },
            [2] = { status = "READY", count = "2" },
        }
        _UtilLogic = { ServerElapsedSeconds = 100, ElapsedSeconds = 10 }
        _SkillWireCodec = { Decode = function() return slotStates end }
        _PlayerSkillBarState = {
            SlotView = function(_, _, slot) return slotStates[slot] end,
        }
        _PlayerSkillInput = {
            skillBar = bar,
            Cast = function(_, slot)
                if slot == 2 then bar:GetChildByName("Aim2"):SetEnable(true)
                elseif slot == 1 then slotStates[1].count = "1" end
            end,
            ConfirmWorldPoint = function()
                bar:GetChildByName("Aim2"):SetEnable(false)
                slotStates[2].count = "1"
                h.caster.HomeSkillState = "PENDING"
            end,
        }
        h.caster.HomeSkillBarDefinition = "DEF"
        h.caster.HomeSkillBarDetails = "DET"
        h.caster.HomeSkillState = ""

        local roundTick = 0
        local battleRound = 0
        local savedRoster = {}
        local deployRpcCount = 0
        local origReq = h.room.RequestDeployment
        function h.room:RequestDeployment(action, faction, monsterId, order, x, y)
            if action == "ADD" then deployRpcCount = deployRpcCount + 1 end
            origReq(self, action, faction, monsterId, order, x, y)
            if action == "START" and h.battle.Phase == "BATTLE" then
                if #savedRoster == 0 then
                    for _, u in ipairs(h.units) do
                        local p = u.Entity.TransformComponent.WorldPosition
                        savedRoster[#savedRoster + 1] = { faction = u.Faction, id = u.MonsterId, x = p.x, y = p.y, hp = u.MaxHp }
                    end
                end
                bar:SetEnable(true)
                battleRound = battleRound + 1
                roundTick = 0
            end
        end

        function h.room:RequestRoundAction(action, generation)
            assertEqual(generation, h.battle.SessionGeneration, "round action uses current generation")
            for _, u in ipairs(h.units) do u.Entity:Destroy() end
            while #h.units > 0 do table.remove(h.units) end
            h.battle.PlayerAlive = 0
            h.battle.EnemyAlive = 0
            for idx, entry in ipairs(savedRoster) do
                if not (dropTankOnReplay and action == "REPLAY" and idx == #savedRoster) then
                    origReq(self, "ADD", entry.faction, entry.id, 0, entry.x, entry.y)
                end
            end
            slotStates[1] = { status = "READY", count = "2" }
            slotStates[2] = { status = "READY", count = "2" }
            h.caster.HomeSkillState = ""
            h.battle.Result = ""
            _BattleUIController.OwnResult = ""
            h.battle.SessionGeneration = h.battle.SessionGeneration + 1
            if action == "REPLAY" then
                h.battle.Phase = "BATTLE"
                bar:SetEnable(true)
                roundTick = 0
                battleRound = battleRound + 1
            else
                h.battle.Phase = "DEPLOYMENT"
                bar:SetEnable(false)
            end
        end

        wait = function(dt)
            _UtilLogic.ElapsedSeconds = _UtilLogic.ElapsedSeconds + (dt or 0.05)
            _TestBattleUI:OnUpdate(0.05)
            if h.battle.Phase == "BATTLE" then
                roundTick = roundTick + 1
                if battleRound == 2 and roundTick >= 370 then
                    for _, u in ipairs(h.units) do
                        if u.Faction == "PLAYER" then u.Hp = 20 end
                    end
                    if roundTick >= 374 then
                        h.battle.Phase = "RESULT"
                        h.battle.Result = "LOSE"
                        _BattleUIController.OwnResult = "LOSE"
                        bar:SetEnable(false)
                    end
                elseif battleRound == 3 and roundTick >= 372 then
                    h.battle.Phase = "RESULT"
                    h.battle.Result = "LOSE"
                    _BattleUIController.OwnResult = "LOSE"
                    bar:SetEnable(false)
                end
            end
        end

        _RUN_ROUNDS_PROBE()
        return deployRpcCount
    end

    local deployCalls = runRoundsScenario(false)
    assertEqual(deployCalls, 3, "rounds probe deployed only the 3 initial actors once before round 1")
    assertTrue(not hasLog("ERROR:"), "rounds probe emitted no errors: " .. table.concat(_TEST_LOGS, " | "))
    assertTrue(hasLog("[VRF][TestBattleRoundsProbe] STOP_PASS"), "rounds probe passed STOP restore")
    assertTrue(hasLog("[VRF][TestBattleRoundsProbe] PAST_STOP_DEADLINE"), "rounds probe passed stop deadline")
    assertTrue(hasLog("[VRF][TestBattleRoundsProbe] PAST_RESULT_DEADLINE"), "rounds probe passed replay deadline")
    assertTrue(hasLog("[VRF][TestBattleRoundsProbe] REPLAY_AND_EDIT_PASS"), "rounds probe passed replay and edit")

    -- Story 8 negative check: if game fails to restore a unit on REPLAY, rounds probe fails instead of re-deploying.
    runRoundsScenario(true)
    assertTrue(hasLog("ERROR:[VRF][TestBattleRoundsProbe] FAIL"), "rounds probe detects broken replay restoration: " .. table.concat(_TEST_LOGS, " | "))
end

-- Execute actual test_battle_deployment_client_runtime_probe.lua (ENTER, INPUT, and BATTLE steps).
do
    _TEST_LOGS = {}
    local h = makeHarness()
    local lobbyClicked, testBattleClicked = false, false
    local lobbyBtn = makeEntity("LobbyBtn", { enable = true, button = { Enable = true } })
    local testBtn = makeEntity("TestBattleBtn", { enable = false, button = { Enable = true } })
    lobbyBtn:ConnectEvent(ButtonClickEvent, function()
        lobbyClicked = true
        testBtn:SetEnable(true)
    end)
    testBtn:ConnectEvent(ButtonClickEvent, function()
        testBattleClicked = true
    end)
    _GMPanel = {
        lobbyButton = { Entity = lobbyBtn, Enable = true },
        testBattleButton = { Entity = testBtn, Enable = true },
    }
    wait = function() _TestBattleUI:OnUpdate(0.05) end
    _RUN_DEPLOYMENT_ENTER_PROBE()
    assertTrue(lobbyClicked and testBattleClicked and hasLog("[VRF][TestBattleDeploymentProbe] ENTRY_REQUEST"),
        "deployment ENTER clicks GM panel entry")

    _TEST_LOGS = {}
    h = makeHarness()
    _LOAD_DEPLOYMENT_HELPER()
    _AbsentResultUI = { Ui = function() return { EnabledInHierarchy = false } end }
    local resultCaption = makeEntity("Caption", { enable = true, text = { Text = "測試結果" } })
    local resultWin = makeEntity("ResultWindow", { enable = false })
    resultWin:AddChild(resultCaption)
    _BattleUIController.warResult = makeEntity("WarResult", { enable = false })
    _BattleUIController.resultWindow = resultWin
    local skillBar = makeEntity("SkillBar", { enable = false })
    _PlayerSkillInput = { skillBar = skillBar }
    h.leaveCalled = false
    function h.room:RequestLeave() h.leaveCalled = true end

    function h.battle:GetRectTileMapComponent()
        return {
            ToCellPosition = function(_, pos) return { x = math.floor(pos.x), y = math.floor(pos.y) } end,
            GetTile = function(_, cell) return { IsCollidable = (cell.x == -15 or cell.y == -8) } end,
        }
    end
    local origReq = h.room.RequestDeployment
    function h.room:RequestDeployment(action, faction, monsterId, order, x, y)
        if h.battle.Phase ~= "DEPLOYMENT" then return end
        if action == "ADD" then
            if monsterId == "not_a_monster" then self.DeploymentFeedback = "NO_MONSTER"; return end
            if x < -14.75 or x > 14.75 or y < -7.75 or y > 7.75 then self.DeploymentFeedback = "OUT_OF_BOUNDS"; return end
            if x == -15 or y <= -7.5 then self.DeploymentFeedback = "BLOCKED"; return end
            for _, u in ipairs(h.units) do
                local p = u.Entity.TransformComponent.WorldPosition
                local dx, dy = p.x - x, p.y - y
                if u.Faction == faction and dx * dx + dy * dy < 0.09 then
                    self.DeploymentFeedback = "TOO_CLOSE"; return
                end
            end
        elseif action == "MOVE" then
            for _, u in ipairs(h.units) do
                if u.DeploymentOrder ~= order and u.Faction == faction then
                    local p = u.Entity.TransformComponent.WorldPosition
                    local dx, dy = p.x - x, p.y - y
                    if dx * dx + dy * dy < 0.09 then
                        self.DeploymentFeedback = "TOO_CLOSE"; return
                    end
                end
            end
        end
        origReq(self, action, faction, monsterId, order, x, y)
    end

    _RUN_DEPLOYMENT_INPUT_PROBE()
    assertTrue(hasLog("[VRF][TestBattleDeploymentProbe] INPUT_POINT"), "deployment INPUT emits screen target")
    local preCtx = _TestBattleUI._T._probeDeployHelper.connect()
    _TestBattleUI._T._probeDeployHelper.placeUnit(preCtx, "PLAYER", "monster_shooter", -3, 0)

    local combatTick = 0
    wait = function()
        _TestBattleUI:OnUpdate(0.05)
        if h.battle.Phase == "BATTLE" then
            combatTick = combatTick + 1
            for _, u in ipairs(h.units) do
                if u.Faction == "PLAYER" then
                    u.Entity.TransformComponent.WorldPosition.x = u.Entity.TransformComponent.WorldPosition.x + 0.15
                    u.CurrentTargetName = "Unit_enemy"
                    u.AttackSerial = (u.AttackSerial or 0) + 1
                end
            end
            if combatTick >= 3 then
                h.battle.Phase = "RESULT"
                h.battle.Result = "WIN"
                _BattleUIController.OwnResult = "WIN"
            end
        end
    end
    _RUN_DEPLOYMENT_BATTLE_PROBE()
    assertTrue(not hasLog("ERROR:"), "deployment BATTLE probe emitted no errors: " .. table.concat(_TEST_LOGS, " | "))
    assertTrue(hasLog("[VRF][TestBattleDeploymentProbe] INPUT_PASS"), "deployment probe passed INPUT cleanup")
    assertTrue(hasLog("[VRF][TestBattleDeploymentProbe] EMPTY_PASS"), "deployment probe passed empty guards")
    assertTrue(hasLog("[VRF][TestBattleDeploymentProbe] EDIT_PASS"), "deployment probe passed card/move/remove edits")
    assertTrue(hasLog("[VRF][TestBattleDeploymentProbe] NATURAL_PASS result=WIN"), "deployment probe passed natural result")
    assertTrue(h.leaveCalled, "deployment probe clicked leave at end")
end

-- #170: drive the bound card and field gestures, recording only outgoing requests.
do
    local h = makeHarness()
    local ui, rtUi, battle = _TestBattleUI, _TestBattleRealtimeHUD, h.battle
    local oldColor = Color
    Color = function(r,g,b,a) return { r=r, g=g, b=b, a=a } end
    local castle = makeEntity("EnemyCastle", { uiTransform = {} })
    local base = Color(1,1,1,1)
    local label = castle:AddChild(makeEntity("Health", { text = { FontColor = base } })).TextGUIRendererComponent
    _UtilLogic.ElapsedSeconds = 10
    rtUi:RenderCastle(castle, 7.5, 0.5, "電腦", 800)
    rtUi:RenderCastle(castle, 7.5, 0.5, "電腦", 793)
    assertEqual(label.Text, "電腦主堡  793 HP", "show the server's remaining HP")
    assertTrue(label.FontColor ~= base, "a castle hit highlights the remaining HP")
    _UtilLogic.ElapsedSeconds = 10.3
    rtUi:RenderCastle(castle, 7.5, 0.5, "電腦", 793)
    assertEqual(label.FontColor, base, "no continued flash without another hit")
    local cancels, requests = 0, {}
    local registeredCanceller = nil
    _PlayerSkillInput = {
        CancelAiming = function() cancels = cancels + 1 end,
        SetSummonCanceller = function(_, cb) registeredCanceller = cb end,
    }
    rtUi:EnsureBound()
    assertTrue(registeredCanceller ~= nil, "realtime HUD registers summon canceller callback with PlayerSkillInput")
    function battle:CheckSummonPoint(faction, x, y)
        if x < -15 or x >= 15 or y < -8 or y >= 8 then return "OUT_OF_BOUNDS" end
        if x >= 0.5 then return "WRONG_HALF" end
        if x < -10 then return "BLOCKED" end
        return ""
    end
    function h.room:RequestSummon(id, x, y, generation, sequence)
        table.insert(requests, {id=id, x=x, y=y, generation=generation, sequence=sequence})
    end
    battle.Phase, battle.Realtime, battle.PlayerLeaves, battle.SummonSequence, battle.SummonResult = "BATTLE", true, 5, 0, ""
    battle.PlayerHand = "monster_shooter,monster_tank,monster_warrior"
    battle.PlayerCastleX, battle.EnemyCastleX, battle.CastleY = -6.5, 7.5, 0.5
    battle.PlayerCastleHP, battle.EnemyCastleHP, battle.SecondsLeft = 800, 800, 180
    rtUi.realtimeHud:SetEnable(true)
    rtUi:RenderHand(battle)
    local card = rtUi.realtimeHud:GetChildByName("Hand2")
    local function selectCard() card:SendEvent(ButtonClickEvent()) end
    selectCard()
    assertEqual(cancels, 1, "hand selection cancels a skill aim")
    registeredCanceller()
    ui:HandleBattlefieldClick(-1,0)
    selectCard()
    battle.SessionGeneration = battle.SessionGeneration + 1
    ui:HandleBattlefieldClick(-1,0)
    rtUi:RenderRealtime(battle, false)
    selectCard()
    ui:HandleBattlefieldClick(0.5,0)
    rtUi:RenderRealtime(battle, false)
    assertTrue(string.find(rtUi.realtimeHud:GetChildByName("Leaves").TextGUIRendererComponent.Text, "請改選左側地面", 1, true) ~= nil,
        "WRONG_HALF click displays half-field hint")
    -- Clicking a blocked/unwalkable tile on the player's own left half displays walkable hint, not half-field hint.
    ui:HandleBattlefieldClick(-12, 0)
    rtUi:RenderRealtime(battle, false)
    assertTrue(string.find(rtUi.realtimeHud:GetChildByName("Leaves").TextGUIRendererComponent.Text, "此位置不可行走", 1, true) ~= nil,
        "left-half BLOCKED click displays unwalkable hint instead of misleading half-field hint")
    -- Clicking outside arena bounds displays OUT_OF_BOUNDS hint cleanly.
    ui:HandleBattlefieldClick(-20, 0)
    rtUi:RenderRealtime(battle, false)
    assertTrue(string.find(rtUi.realtimeHud:GetChildByName("Leaves").TextGUIRendererComponent.Text, "此位置超出戰場", 1, true) ~= nil,
        "left-half OUT_OF_BOUNDS click displays arena bounds hint")
    assertEqual(#requests, 0, "cancelled, stale, midline, out-of-bounds and blocked gestures do not submit")
    ui:HandleBattlefieldClick(0.25,-1.75)
    ui:HandleBattlefieldClick(-1,0)
    assertEqual(#requests, 1, "one point per selection")
    local r = requests[1]
    assertTrue(r.id == "monster_tank" and r.x == 0.25 and r.y == -1.75 and r.sequence == 0
        and r.generation == battle.SessionGeneration, "middle hand sends its identity and unsnapped point")
    local other = rtUi.realtimeHud:GetChildByName("Hand1")
    other:SendEvent(ButtonClickEvent())
    ui:HandleBattlefieldClick(-3,0)
    assertEqual(#requests, 1, "do not arm another card with the unacknowledged sequence")
    -- If a summon packet is dropped or hits STALE without advancing SummonSequence, SummonPending recovers after timeout.
    _UtilLogic.ElapsedSeconds = _UtilLogic.ElapsedSeconds + rtUi.SummonConfirmTimeoutSeconds + 0.1
    assertEqual(rtUi:SummonPending(battle), false, "summon pending lock recovers after confirm timeout")
    other:SendEvent(ButtonClickEvent())
    ui:HandleBattlefieldClick(-3,0)
    assertEqual(#requests, 2, "client can summon again after confirm timeout recovery")
    -- Atomic BattleSession.SummonResult surfaces refusal reason even if TestBattleRoom.SummonFeedback still holds stale "ADDED".
    h.room.SummonFeedback = "ADDED"
    battle.SummonSequence = 1
    battle.SummonResult = "1:NO_LEAVES"
    rtUi:RenderRealtime(battle, false)
    assertTrue(string.find(rtUi.realtimeHud:GetChildByName("Leaves").TextGUIRendererComponent.Text, "楓葉不足", 1, true) ~= nil,
        "atomic BattleSession.SummonResult refusal reason is displayed even when room.SummonFeedback is stale")
    battle.SummonResult = "1:ADDED"
    other:SendEvent(ButtonClickEvent())
    ui:HandleBattlefieldClick(-3,0)
    assertTrue(#requests == 3 and requests[3].sequence == 1, "server acknowledgement enables the next intent")
    battle.SessionGeneration, battle.SummonSequence, battle.SummonResult = battle.SessionGeneration + 1, 0, ""
    selectCard()
    ui:HandleBattlefieldClick(-1,0)
    assertEqual(#requests, 4, "a new round does not wait for the previous reply")
    -- OnEndPlay must unregister summon canceller and NOT re-bind Hand1..3 even if TestBattleUI:OnEndPlay runs afterwards.
    rtUi:OnEndPlay()
    assertEqual(registeredCanceller, nil, "TestBattleRealtimeHUD:OnEndPlay unregisters summon canceller without re-registering")
    assertEqual(rtUi._T.bound, false, "TestBattleRealtimeHUD:OnEndPlay clears bound flag")
    ui:OnEndPlay()
    assertEqual(registeredCanceller, nil, "TestBattleUI:OnEndPlay after HUD OnEndPlay does not re-register summon canceller")
    assertEqual(rtUi._T.bound, false, "TestBattleUI:OnEndPlay after HUD OnEndPlay does not re-bind hand buttons")
    Color = oldColor
end

-- #175 (T8): realtime result actions (same-deck replay, re-select deck, leave), duplicate-click guards, and clean re-entry.
do
    local oldColor = Color
    Color = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
    local fullCatalog = {
        { id = "monster_warrior", label = "短刃龍戰士", portrait = "p1", cost = 2 },
        { id = "monster_monkey", label = "猴子", portrait = "p2", cost = 2 },
        { id = "monster_tank", label = "菇菇寶貝", portrait = "p3", cost = 3 },
        { id = "monster_sun_pixie", label = "日光精靈", portrait = "p4", cost = 3 },
        { id = "monster_moon_pixie", label = "月光精靈", portrait = "p5", cost = 3 },
        { id = "monster_oak_beetle", label = "橡木甲蟲", portrait = "p6", cost = 4 },
        { id = "monster_shooter", label = "血腥哈維", portrait = "p7", cost = 4 },
    }
    local h = makeHarness({ catalog = fullCatalog })
    local ui, battle, room = _TestBattleUI, h.battle, h.room
    battle.PlayerCastleX, battle.EnemyCastleX, battle.CastleY = -6.5, 7.5, 0.5
    battle.PlayerCastleHP, battle.EnemyCastleHP, battle.SecondsLeft = 800, 800, 180
    battle.PlayerLeaves, battle.PlayerHand, battle.SummonSequence = 5, "monster_warrior,monster_monkey,monster_tank", 0

    local roundActions, realtimeRequests, leaveRequests = {}, {}, 0
    function room:RequestRoundAction(action, generation)
        table.insert(roundActions, { action = action, generation = generation })
    end
    function room:RequestRealtime(selection, generation)
        table.insert(realtimeRequests, { selection = selection, generation = generation })
    end
    function room:RequestLeave()
        leaveRequests = leaveRequests + 1
    end

    local replayEnt = ui.replayButton.Entity
    local editEnt = ui.editButton.Entity
    local leaveEnt = ui.leaveButton.Entity
    local startEnt = h.deployment:GetChildByName("Start")
    local deckCountEnt = h.deployment:GetChildByName("DeckCount")
    local leftEnt = h.deployment:GetChildByName("Left")
    local rightEnt = h.deployment:GetChildByName("Right")
    local realtimeBtn = h.deployment:GetChildByName("Realtime")
    local toggleEnt = ui.toggleCatalogButton.Entity

    -- 1) Formation result keeps original labels ("重打" / "返回配置"), replays normally, and returns to formation deployment on Edit.
    _UtilLogic.ElapsedSeconds = 10
    battle.Realtime = false
    battle.Phase = "RESULT"
    battle.Result = "WIN"
    _BattleUIController.OwnResult = "WIN"
    ui:OnUpdate(0.05)
    assertEqual(replayEnt.TextGUIRendererComponent.Text, "重打", "#175 formation result keeps Replay label")
    assertEqual(editEnt.TextGUIRendererComponent.Text, "返回配置", "#175 formation result keeps Edit label")
    assertEqual(leaveEnt.TextGUIRendererComponent.Text, "離開測試戰場", "#175 formation result keeps Leave label")
    replayEnt:SendEvent(ButtonClickEvent())
    replayEnt:SendEvent(ButtonClickEvent())
    assertEqual(#roundActions, 1, "#175 duplicate formation Replay click sends only one RPC")
    assertEqual(roundActions[1].action, "REPLAY", "#175 formation Replay sends REPLAY")
    -- If server drops/ignores a round action, lock recovers after ActionLockSeconds so buttons are never stuck.
    ui:OnUpdate(0.05)
    assertEqual(replayEnt.ButtonComponent.Enable, false, "#175 round action lock disables repeat click while in flight")
    _UtilLogic.ElapsedSeconds = _UtilLogic.ElapsedSeconds + ui.ActionLockSeconds + 0.1
    ui:OnUpdate(0.05)
    assertEqual(editEnt.ButtonComponent.Enable, true, "#175 round action lock recovers after ActionLockSeconds")
    editEnt:SendEvent(ButtonClickEvent())
    editEnt:SendEvent(ButtonClickEvent())
    assertEqual(#roundActions, 2, "#175 duplicate Edit click sends only one RPC")
    assertEqual(roundActions[2].action, "EDIT", "#175 formation Edit sends EDIT")
    battle.SessionGeneration = 2
    battle.Phase = "DEPLOYMENT"
    battle.Result = ""
    _BattleUIController.OwnResult = ""
    ui:OnUpdate(0.05)
    assertEqual(deckCountEnt.Enable, false, "#175 formation Edit stays in formation deployment, not deck picker")
    assertEqual(leftEnt.Enable, true, "#175 formation Edit keeps Left side selector enabled")

    -- 2) Realtime result exposes "同牌組重打", "重新選牌", and "離開測試戰場"; double-clicking Replay sends one RPC and blocks conflicting Edit.
    battle.Realtime = true
    battle.Phase = "BATTLE"
    battle.SessionGeneration = 3
    battle.PlayerCastleHP, battle.EnemyCastleHP = 800, 800
    ui:OnUpdate(0.05)
    -- Trigger castle hit flash before result.
    _UtilLogic.ElapsedSeconds = 20
    battle.EnemyCastleHP = 750
    ui:OnUpdate(0.05)
    battle.Phase = "RESULT"
    battle.Result = "DRAW"
    _BattleUIController.OwnResult = "DRAW"
    ui:OnUpdate(0.05)
    assertTrue(replayEnt.Enable and editEnt.Enable and leaveEnt.Enable, "#175 realtime result shows all three actions")
    assertEqual(replayEnt.TextGUIRendererComponent.Text, "同牌組重打", "#175 realtime result labels Replay as 同牌組重打")
    assertEqual(editEnt.TextGUIRendererComponent.Text, "重新選牌", "#175 realtime result labels Edit as 重新選牌")
    assertEqual(leaveEnt.TextGUIRendererComponent.Text, "離開測試戰場", "#175 realtime result keeps Leave label")
    replayEnt:SendEvent(ButtonClickEvent())
    replayEnt:SendEvent(ButtonClickEvent())
    editEnt:SendEvent(ButtonClickEvent())
    assertEqual(#roundActions, 3, "#175 duplicate Replay and conflicting Edit send only one RPC")
    assertEqual(roundActions[3].action, "REPLAY", "#175 first click wins as REPLAY")
    assertEqual(roundActions[3].generation, 3, "#175 REPLAY targets current generation")

    -- Server transitions to fresh realtime round 4; UI resets realtime HUD and castle flash color.
    battle.SessionGeneration = 4
    battle.Phase = "BATTLE"
    battle.Result = ""
    _BattleUIController.OwnResult = ""
    battle.PlayerCastleHP, battle.EnemyCastleHP, battle.SecondsLeft, battle.PlayerLeaves = 800, 800, 180, 5
    ui:OnUpdate(0.05)
    assertTrue(_TestBattleRealtimeHUD.realtimeHud.Enable and not replayEnt.Enable and not editEnt.Enable, "#175 replay returns to active realtime HUD")
    local enemyCastleHealth = _TestBattleRealtimeHUD.realtimeHud:GetChildByName("EnemyCastle"):GetChildByName("Health").TextGUIRendererComponent
    assertEqual(enemyCastleHealth.Text, "電腦主堡  800 HP", "#175 replay resets castle HP text")
    assertEqual(enemyCastleHealth.FontColor.g, 1, "#175 replay clears previous castle flash color")

    -- 3) Round 4 finishes -> clicking "重新選牌" sends one EDIT RPC and reopens the deck picker at 0 / 6.
    battle.Phase = "RESULT"
    battle.Result = "DRAW"
    _BattleUIController.OwnResult = "DRAW"
    ui:OnUpdate(0.05)
    editEnt:SendEvent(ButtonClickEvent())
    editEnt:SendEvent(ButtonClickEvent())
    assertEqual(#roundActions, 4, "#175 duplicate 重新選牌 click sends only one EDIT RPC")
    assertEqual(roundActions[4].action, "EDIT", "#175 重新選牌 sends EDIT")
    assertEqual(roundActions[4].generation, 4, "#175 重新選牌 targets generation 4")

    battle.SessionGeneration = 5
    battle.Phase = "DEPLOYMENT"
    battle.Realtime = false
    battle.Result = ""
    _BattleUIController.OwnResult = ""
    ui:OnUpdate(0.05)
    assertTrue(h.deployment.Enable and deckCountEnt.Enable, "#175 重新選牌 automatically reopens deck picker")
    assertEqual(deckCountEnt.TextGUIRendererComponent.Text, "已選 0 / 6", "#175 reopened deck picker starts at 0 / 6")
    assertEqual(leftEnt.Enable, false, "#175 reopened deck picker hides Left side button")
    assertEqual(rightEnt.Enable, false, "#175 reopened deck picker hides Right side button")
    assertEqual(toggleEnt.Enable, false, "#175 reopened deck picker hides catalog toggle immediately")
    assertEqual(realtimeBtn.TextGUIRendererComponent.Text, "返回布陣", "#175 reopened deck picker allows returning to formation mode")
    assertEqual(startEnt.ButtonComponent.Enable, false, "#175 Start disabled at 0 / 6")

    -- Select 5 cards -> Start still disabled; 6th card enables Start; double-click Start sends only one RequestRealtime.
    local cardNodes = {}
    for _, child in ipairs(h.cards.Children:ToTable()) do
        if child.Name ~= "Template" then table.insert(cardNodes, child) end
    end
    for i = 1, 5 do cardNodes[i]:SendEvent(ButtonClickEvent()) end
    assertEqual(deckCountEnt.TextGUIRendererComponent.Text, "已選 5 / 6", "#175 5 cards selected")
    assertEqual(startEnt.ButtonComponent.Enable, false, "#175 Start stays disabled with 5 cards")
    startEnt:SendEvent(ButtonClickEvent())
    assertEqual(#realtimeRequests, 0, "#175 clicking disabled Start with 5 cards sends nothing")

    cardNodes[6]:SendEvent(ButtonClickEvent())
    assertEqual(deckCountEnt.TextGUIRendererComponent.Text, "已選 6 / 6", "#175 6 cards selected")
    assertEqual(startEnt.ButtonComponent.Enable, true, "#175 Start enabled at 6 distinct cards")
    startEnt:SendEvent(ButtonClickEvent())
    startEnt:SendEvent(ButtonClickEvent())
    assertEqual(#realtimeRequests, 1, "#175 duplicate Start click in deck picker sends only one RequestRealtime")
    assertEqual(realtimeRequests[1].generation, 5, "#175 RequestRealtime targets reopened generation 5")

    -- Server rejection (INVALID_DECK) unlocks submission; updating a card and resubmitting keeps duplicate-click lock and does not flash stale error on next frame.
    room.DeploymentFeedback = "INVALID_DECK"
    room.DeploymentFeedbackSerial = 1
    ui:OnUpdate(0.05)
    local feedbackEnt = h.deployment:GetChildByName("Feedback")
    assertEqual(feedbackEnt.TextGUIRendererComponent.Text, ui.DeploymentMessages.INVALID_DECK, "#175 INVALID_DECK feedback displayed")
    cardNodes[6]:SendEvent(ButtonClickEvent())
    cardNodes[7]:SendEvent(ButtonClickEvent())
    startEnt:SendEvent(ButtonClickEvent())
    ui:OnUpdate(0.05)
    startEnt:SendEvent(ButtonClickEvent())
    assertEqual(#realtimeRequests, 2, "#175 resubmission after INVALID_DECK stays locked across frames before server reply")
    assertTrue(feedbackEnt.TextGUIRendererComponent.Text ~= ui.DeploymentMessages.INVALID_DECK,
        "#175 stale INVALID_DECK does not flash while updated deck is in flight")
    -- A consecutive second INVALID_DECK in the same generation advances DeploymentFeedbackSerial and re-displays error + unlocks.
    room.DeploymentFeedback = "INVALID_DECK"
    room.DeploymentFeedbackSerial = 2
    ui:OnUpdate(0.05)
    assertEqual(feedbackEnt.TextGUIRendererComponent.Text, ui.DeploymentMessages.INVALID_DECK,
        "#175 consecutive INVALID_DECK in same generation re-displays error via DeploymentFeedbackSerial")
    startEnt:SendEvent(ButtonClickEvent())
    assertEqual(#realtimeRequests, 3, "#175 consecutive INVALID_DECK unlocks immediate resubmission")

    -- Stopping an active realtime round mid-battle reopens the 0 / 6 deck picker with realtime stop message.
    battle.SessionGeneration = 6
    battle.Phase = "BATTLE"
    battle.Realtime = true
    battle.Result = ""
    _BattleUIController.OwnResult = ""
    ui:OnUpdate(0.05)
    local stopEnt = ui.stopButton.Entity
    stopEnt:SendEvent(ButtonClickEvent())
    -- Next frame while STOP RPC is still in flight keeps reopenDeckAfterGeneration intact.
    ui:OnUpdate(0.05)
    battle.SessionGeneration = 7
    battle.Phase = "DEPLOYMENT"
    battle.Realtime = false
    room.DeploymentFeedback = "STOPPED_REALTIME"
    room.DeploymentFeedbackSerial = 3
    ui:OnUpdate(0.05)
    assertTrue(h.deployment.Enable and deckCountEnt.Enable, "#175 stopping realtime mid-round reopens deck picker")
    assertEqual(deckCountEnt.TextGUIRendererComponent.Text, "已選 0 / 6", "#175 stopped realtime reopens at 0 / 6")
    assertEqual(feedbackEnt.TextGUIRendererComponent.Text, ui.DeploymentMessages.STOPPED_REALTIME,
        "#175 stopped realtime shows realtime-specific stop message instead of misleading formation message")

    -- OnEndPlay teardown with deck picker open and partially destroyed child nodes must not error and must disconnect handlers.
    leftEnt:Destroy()
    ui:OnEndPlay()
    assertEqual(ui._T.deck, nil, "#175 OnEndPlay cleanly clears deck picker even when child UI nodes are destroyed")

    -- 4) Leaving from realtime result clears pending deck-reopen state; re-entering a fresh room opens clean deployment.
    local h2 = makeHarness({ catalog = fullCatalog })
    local ui2, battle2, room2 = _TestBattleUI, h2.battle, h2.room
    local leaveRequests2 = 0
    function room2:RequestRoundAction() end
    function room2:RequestLeave() leaveRequests2 = leaveRequests2 + 1 end
    local editEnt2 = ui2.editButton.Entity
    local leaveEnt2 = ui2.leaveButton.Entity
    local deckCountEnt2 = h2.deployment:GetChildByName("DeckCount")
    local leftEnt2 = h2.deployment:GetChildByName("Left")
    battle2.SessionGeneration = 6
    battle2.Phase = "RESULT"
    battle2.Realtime = true
    battle2.Result = "DRAW"
    _BattleUIController.OwnResult = "DRAW"
    ui2:OnUpdate(0.05)
    editEnt2:SendEvent(ButtonClickEvent())
    leaveEnt2:SendEvent(ButtonClickEvent())
    leaveEnt2:SendEvent(ButtonClickEvent())
    assertEqual(leaveRequests2, 1, "#175 duplicate Leave click sends only one RequestLeave")
    -- Leave room (player moved to lobby) then re-enter fresh room.
    local lobbyMap = makeEntity("formationlobby", { enable = true })
    function lobbyMap:GetComponent() return nil end
    _UserService.LocalPlayer.CurrentMap = lobbyMap
    ui2:OnUpdate(0.05)
    assertEqual(ui2.hud.Enable, false, "#175 leaving hides test battle HUD")
    assertEqual(_TestBattleRealtimeHUD.realtimeHud.Enable, false, "#175 leaving hides realtime HUD")
    _UserService.LocalPlayer.CurrentMap = h2.map
    battle2.SessionGeneration = 1
    battle2.Phase = "DEPLOYMENT"
    battle2.Realtime = false
    battle2.Result = ""
    _BattleUIController.OwnResult = ""
    room2.SessionState = "READY"
    room2.DeploymentFeedback = ""
    ui2:OnUpdate(0.05)
    assertTrue(h2.deployment.Enable and not deckCountEnt2.Enable and leftEnt2.Enable,
        "#175 re-entering a fresh room starts clean in ordinary deployment without stale reopenDeck")

    Color = oldColor
end

-- Spec (c).1: BattleUIController shows castle HP and remaining seconds on realtime result instead of "X / 0".
do
    local oldColor = Color
    Color = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
    local bui = _ProductionBattleUIController
    bui._T = {}
    bui.OwnResult = ""
    bui.ResultDisplayDelaySeconds = 0
    local root = makeEntity("BattleGroup", { enable = false })
    local hud = root:AddChild(makeEntity("Hud", { enable = false }))
    local deployment = root:AddChild(makeEntity("Deployment", { enable = false }))
    local configError = root:AddChild(makeEntity("ConfigError", { enable = false }))
    local phaseText = hud:AddChild(makeEntity("Phase", { enable = true, text = { Text = "" } }))
    local playerCount = hud:AddChild(makeEntity("PlayerCount", { enable = true, text = { Text = "" } }))
    local enemyCount = hud:AddChild(makeEntity("EnemyCount", { enable = true, text = { Text = "" } }))
    local resultPanel = root:AddChild(makeEntity("BattleResultPanel", { enable = false }))
    local winEnt = resultPanel:AddChild(makeEntity("ResultWin", { enable = false }))
    local loseEnt = resultPanel:AddChild(makeEntity("ResultLose", { enable = false }))
    local drawEnt = resultPanel:AddChild(makeEntity("ResultDraw", { enable = false }))
    local window = resultPanel:AddChild(makeEntity("Window", { enable = true, uiTransform = { anchoredPosition = Vector2(0, 0), RectSize = Vector2(660, 360) } }))
    local caption = window:AddChild(makeEntity("Caption", { enable = true, text = { Text = "" } }))
    local pStat = window:AddChild(makeEntity("PlayerStat", { enable = true }))
    local pLabel = pStat:AddChild(makeEntity("Label", { enable = true, text = { Text = "我方存活 / 出戰" } }))
    local pVal = pStat:AddChild(makeEntity("ResultPlayerCount", { enable = true, text = { Text = "0 / 0" } }))
    local eStat = window:AddChild(makeEntity("EnemyStat", { enable = true }))
    local eLabel = eStat:AddChild(makeEntity("Label", { enable = true, text = { Text = "敵方存活 / 出戰" } }))
    local eVal = eStat:AddChild(makeEntity("ResultEnemyCount", { enable = true, text = { Text = "0 / 0" } }))
    local warResult = window:AddChild(makeEntity("WarResult", { enable = false, uiTransform = { anchoredPosition = Vector2(0, 0), RectSize = Vector2(560, 146) } }))
    local warOrigin = warResult:AddChild(makeEntity("Origin", { enable = false, uiTransform = { anchoredPosition = Vector2(0, 20) } }))
    local warTarget = warResult:AddChild(makeEntity("Target", { enable = false, uiTransform = { anchoredPosition = Vector2(0, 0) } }))
    local warConclusion = warResult:AddChild(makeEntity("Conclusion", { enable = false, uiTransform = { anchoredPosition = Vector2(0, -20) } }))
    local mesosResult = window:AddChild(makeEntity("MesosResult", { enable = false, text = { Text = "" } }))

    bui.root = root
    bui.hud = hud
    bui.deployment = deployment
    bui.result = resultPanel
    bui.phaseText = phaseText
    bui.playerCount = playerCount
    bui.enemyCount = enemyCount
    bui.configErrorGroup = configError
    bui.resultWin = winEnt
    bui.resultLose = loseEnt
    bui.resultDraw = drawEnt
    bui.resultPlayerCount = pVal
    bui.resultEnemyCount = eVal
    bui.resultWindow = window
    bui.warResult = warResult
    bui.warOrigin = warOrigin
    bui.warTarget = warTarget
    bui.warConclusion = warConclusion
    bui.mesosResult = mesosResult

    _ResourceService = { PreloadAsync = function() end }
    bui:OnBeginPlay()

    local map = makeEntity("testbattle", { enable = true })
    local session = {
        Phase = "RESULT",
        Result = "LOSE",
        Realtime = true,
        SessionGeneration = 2,
        PlayerAlive = 3,
        EnemyAlive = 5,
        InitialPlayerAlive = 0,
        InitialEnemyAlive = 0,
        PlayerCastleHP = 0,
        EnemyCastleHP = 640,
        CastleMaxHP = 800,
        SecondsLeft = 112,
        BattleMode = function() return "TEST" end,
        ViewerSide = function() return "PLAYER" end,
        GetDeployment = function() return nil end,
        GetMapEntity = function() return map end,
    }
    function map:GetComponent(typeName) return typeName == "script.BattleSession" and session or nil end
    function map:GetChildComponentsByTypeName() return {} end
    function map:GetFirstChildComponentByTypeName() return nil end
    _UserService = { LocalPlayer = { CurrentMap = map, PlayerComponent = { ProfileCode = "6Y9NGB" } } }
    _UtilLogic.ElapsedSeconds = 100

    bui:OnUpdate(0.05)
    assertEqual(pLabel.TextGUIRendererComponent.Text, "玩家主堡血量", "realtime result relabels player stat to castle HP")
    assertEqual(eLabel.TextGUIRendererComponent.Text, "電腦主堡血量", "realtime result relabels enemy stat to castle HP")
    assertEqual(pVal.TextGUIRendererComponent.Text, "0 / 800", "realtime result displays player castle HP instead of 3 / 0")
    assertEqual(eVal.TextGUIRendererComponent.Text, "640 / 800", "realtime result displays enemy castle HP instead of 5 / 0")
    assertTrue(string.find(caption.TextGUIRendererComponent.Text, "剩餘 112 秒", 1, true) ~= nil,
        "realtime result caption shows remaining seconds")
    assertEqual(#(bui._T.resultCards or {}), 0, "realtime result hides 6-slot survivor cards so castle HP result stays unobstructed")

    -- Switching back to an ordinary formation test restores original alive/deployed labels and counts.
    session.Realtime = false
    session.SessionGeneration = 3
    session.Result = "WIN"
    session.PlayerAlive, session.InitialPlayerAlive = 2, 3
    session.EnemyAlive, session.InitialEnemyAlive = 0, 2
    bui:OnUpdate(0.05)
    assertEqual(pLabel.TextGUIRendererComponent.Text, "我方存活 / 出戰", "formation result restores player alive/deployed label")
    assertEqual(eLabel.TextGUIRendererComponent.Text, "敵方存活 / 出戰", "formation result restores enemy alive/deployed label")
    assertEqual(pVal.TextGUIRendererComponent.Text, "2 / 3", "formation result restores player alive / initial count")
    assertEqual(eVal.TextGUIRendererComponent.Text, "0 / 2", "formation result restores enemy alive / initial count")
    assertEqual(caption.TextGUIRendererComponent.Text, "測試結果 · 不計入正式結算", "formation result restores standard test caption")
    Color = oldColor
end

print("ALL_TEST_BATTLE_PROBE_RULES_PASSED")
