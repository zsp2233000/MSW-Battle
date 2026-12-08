-- Maker client. Run EDITOR from a town/lobby, then enter a fresh GM test room (deployment --step=ENTER) and run TEST there.
-- Uses the real preview adapters with explicit world points. Does not save a formation or change town data.
local STAGE = 'EDITOR'

local function await(description, predicate)
    for _ = 1, 160 do
        if predicate() then return end
        wait(0.05)
    end
    assert(predicate(), description)
end

local function inspect(map, direction, legal, point, option)
    local info = _PlacementPreview:Inspect(map)
    local range = info.range
    assert(info.visible and info.flipped == (direction == -1) and range.visible, 'ghost and outline face the same way')
    local rect = _AttackGeometry:Rectangle(point.x, point.y, option.bodyOffsetX, option.bodyOffsetY, direction, option.attackRange, option.attackRangeY)
    assert(math.abs(range.x - rect.x) < 0.0001 and math.abs(range.y - rect.y) < 0.0001, 'outline anchored to attack geometry')
    assert(math.abs(range.w - rect.w) < 0.0001 and math.abs(range.h - rect.h) < 0.0001, 'outline covers exact attack geometry')
    assert(range.gaps > 0 and range.closed and (legal and range.b > range.r or not legal and range.r > range.b), 'dashes and legality color')
end

local pausedInput, pausedDeployment
local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay(), 'Maker only')
    local player = _UserService.LocalPlayer
    if STAGE == 'EDITOR' then
        local origin = player.CurrentMapName
        if origin ~= 'formationsim' then
            _FormationService:RequestOpen()
            await('formation catalog loaded', function()
                return #(_FormationEditSession.Snapshot.options or {}) > 0 and _FormationSchema:IsLoadConfirmed(_FormationEditSession.Snapshot.loadState)
            end)
            _FormationService:RequestTravel('formationsim')
        end
        await('formation editor ready', function() return player.CurrentMapName == 'formationsim' and _FormationEditSession:CanEdit() end)
        local map = player.CurrentMap
        local input = map:GetComponent('script.FormationMapInput')
        pausedInput = input
        input.Enable = false -- prevent the cursor update from moving the outline between the write and the read
        local option = _FormationEditSession:Option('monster_tank')
        assert(option ~= nil, 'catalog includes tank')
        _FormationEditSession:SelectMonster(option.monsterId)
        local point
        for _, x in ipairs({-4, -5, -6, -7, -8}) do
            if _FormationEditSession:CanPlaceAt(x, 0) then point = Vector3(x, 0, 0) break end
        end
        assert(point ~= nil, 'left side has an open point in the current draft')
        assert(input:ShowGhost('PLACE', point.x, point.y).legal)
        inspect(map, 1, true, point, option)
        local invalid = Vector3(4, 0, 0)
        assert(not input:ShowGhost('PLACE', invalid.x, invalid.y).legal)
        inspect(map, 1, false, invalid, option)
        input:RightClick(invalid.x, invalid.y)
        assert(not _PlacementPreview:Inspect(map).visible, 'cancel hides the editor outline')

        local team = {{ x = -5, y = 0 }, { x = -4.8, y = 0.4 }, { x = -3, y = 4 }}
        for _, padding in ipairs({{192, 208}, {_FactionWarTeam.FieldPadX, _FactionWarTeam.FieldPadY}}) do
            local fit = _FormationMapLayout:PreviewLayout(team, 600, 400, padding[1], padding[2], 56)
            assert(fit.scale > 0 and fit.portrait > 0 and fit.places[1].x < fit.places[2].x, 'team preview fit')
        end
        input.Enable, pausedInput = true, nil
        _FormationService:RequestTravel('formationlobby')
        await('returned from editor', function() return player.CurrentMapName == 'formationlobby' end)
        await('editor preview removed', function() return not isvalid(map:GetChildByName('PlacementGhost')) end)
        log('[VRF][PlacementPreviewProbe] EDITOR_PASS origin=' .. origin)
        return
    end

    assert(STAGE == 'TEST' and player.CurrentMapName == 'testbattle', 'run inside a fresh GM test room')
    local map, ui = player.CurrentMap, _TestBattleUI
    await('editable room ready', function() return isvalid(ui:EditableRoom()) end)
    local room, battle = ui:EditableRoom(), map:GetComponent('script.BattleSession')
    local cards = ui.deployment:GetChildByName('Cards')
    local card = cards:GetChildByName('Monster1')
    assert(isvalid(card) and card.EnabledInHierarchy and card.ButtonComponent.Enable, 'authored roster card available')
    ui.deployment:GetChildByName('Right'):SendEvent(ButtonClickEvent())
    card:SendEvent(ButtonClickEvent())
    pausedDeployment = ui.deployment
    ui.deployment = nil -- keep the per-frame cursor update out of the explicit world-point assertions
    local option = ui._T.optionsById[ui._T.monsterId]
    local right, left = Vector3(4, 0, 0), Vector3(-4, 0, 0)
    assert(room:CheckDeploymentPoint(battle, 'ENEMY', right.x, right.y, {}) == '')
    assert(room:CheckDeploymentPoint(battle, 'ENEMY', left.x, left.y, {}) == 'NOT_DEPLOYABLE')
    ui:ShowPlacementPreview(room, battle, right)
    inspect(map, -1, true, right, option)
    ui:ShowPlacementPreview(room, battle, left)
    inspect(map, -1, false, left, option)
    ui:HandleBattlefieldClick(left.x, left.y)
    await('the server also rejects the wrong side', function() return room.DeploymentFeedback == 'NOT_DEPLOYABLE' end)
    ui:HandleBattlefieldClick(right.x, right.y)
    await('the server also accepts the right side', function() return room.DeploymentFeedback == 'ADDED' and battle.EnemyAlive == 1 end)
    ui:RightClick(right.x, right.y)
    assert(not _PlacementPreview:Inspect(map).visible, 'cancel hides GM range')
    ui:HandleBattlefieldClick(right.x, right.y)
    assert(ui._T.selectedUnit ~= nil and ui._T.selectedUnit.faction == 'ENEMY', 'move selects the original unit')
    ui:ShowPlacementPreview(room, battle, right)
    inspect(map, -1, true, right, option)
    ui:RightClick(right.x, right.y)
    assert(ui._T.selectedUnit == nil and not _PlacementPreview:Inspect(map).visible, 'cancel clears GM move preview')
    ui.deployment, pausedDeployment = pausedDeployment, nil
    ui.deployment:GetChildByName('Left'):SendEvent(ButtonClickEvent())
    card:SendEvent(ButtonClickEvent())
    ui:HandleBattlefieldClick(left.x, left.y)
    await('both sides deployed', function() return battle.PlayerAlive == 1 end)
    ui.deployment:GetChildByName('Start'):SendEvent(ButtonClickEvent())
    await('combat clears the preview entities', function()
        return battle.Phase == 'BATTLE' and not isvalid(map:GetChildByName('PlacementGhost'))
    end)
    log('[VRF][PlacementPreviewProbe] TEST_PASS left-facing reflection, legality, placement, selection and round cleanup')
    ui:RequestLeave()
end)
if isvalid(pausedInput) then pausedInput.Enable = true end
if pausedDeployment ~= nil then _TestBattleUI.deployment = pausedDeployment end
if not ok then log_error('[VRF][PlacementPreviewProbe] FAIL ' .. tostring(detail)) end
