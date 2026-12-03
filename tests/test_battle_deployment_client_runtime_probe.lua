-- Maker client. Start in a fresh Play with a standby GM. Run STEP='ENTER',
-- then STEP='BATTLE' inside testbattle; moving rooms restarts the client script context.
-- Enter through the same button events the player uses; never set phase, HP, or results.
local STEP = 'ENTER'
local function await(description, predicate, frames)
    for _ = 1, frames or 160 do
        if predicate() then return end
        wait(0.05)
    end
    assert(predicate(), description)
end

local function click(entity)
    assert(isvalid(entity) and entity.EnabledInHierarchy and entity.ButtonComponent.Enable, 'button unavailable')
    entity:SendEvent(ButtonClickEvent())
end

local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay(), 'Maker only')
    local player = _UserService.LocalPlayer
    if STEP == 'ENTER' then
        await('GM panel ready', function() return isvalid(_GMPanel.lobbyButton) and _GMPanel.lobbyButton.Entity.EnabledInHierarchy and _GMPanel.lobbyButton.Enable end)
        click(_GMPanel.lobbyButton.Entity)
        await('GM test battle button ready', function()
            local button = _GMPanel.testBattleButton
            return isvalid(button) and button.Entity.EnabledInHierarchy and button.Enable
        end)
        log('[VRF][TestBattleDeploymentProbe] ENTRY_REQUEST')
        click(_GMPanel.testBattleButton.Entity)
        return
    end
    assert((STEP == 'BATTLE' or STEP == 'INPUT') and player.CurrentMapName == 'testbattle', 'run inside testbattle')
    local map = player.CurrentMap
    local battle = map:GetComponent('script.BattleSession')
    local room = map:GetComponent('script.TestBattleRoom')
    await('empty deployment', function() return room.SessionState == 'READY' and battle.Phase == 'DEPLOYMENT' and battle.SessionGeneration > 0 end)
    local dock = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Deployment')
    await('test deployment dock visible', function() return isvalid(dock) and dock.EnabledInHierarchy end)
    local function button(name) return dock:GetChildByName(name) end
    local function send(action, faction, monsterId, order, x, y)
        room:RequestDeployment(action, faction or '', monsterId or '', order or 0, x or 0, y or 0)
    end
    local function expect(status)
        await('deployment feedback ' .. status, function() return room.DeploymentFeedback == status end)
    end
    local function units(faction)
        local found = {}
        for _, unit in ipairs(map:GetChildComponentsByTypeName('script.BattleUnit', false) or {}) do
            if unit.Faction == faction then table.insert(found, unit) end
        end
        return found
    end
    local function selectMonster(label)
        for _ = 1, 50 do
            if string.find(button('Catalog').TextGUIRendererComponent.Text, label, 1, true) then return end
            click(button('Next'))
            wait(0.05)
        end
        error('catalog choice not found: ' .. label)
    end
    local function field(x, y) _TestBattleUI:HandleBattlefieldClick(x, y) end

    if STEP == 'INPUT' then
        assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'entry does not seed either team')
        local screen = _UILogic:WorldToScreenPosition(Vector2(-3, 0))
        log('[VRF][TestBattleDeploymentProbe] INPUT_POINT ' .. screen.x .. ',' .. screen.y)
        return
    end
    if battle.PlayerAlive == 1 and battle.EnemyAlive == 0 then
        await('mouse placement replicated', function() return #units('PLAYER') == 1 end)
        local position = units('PLAYER')[1].Entity.TransformComponent.WorldPosition
        assert(math.abs(position.x + 3) < 0.15 and math.abs(position.y) < 0.15, 'pointer placed at the intended world position')
        click(button('Remove'))
        field(position.x, position.y)
        await('reset input smoke placement', function() return battle.PlayerAlive == 0 end)
        click(button('Left'))
        log('[VRF][TestBattleDeploymentProbe] INPUT_PASS')
    end

    assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'both teams empty before configuring')
    assert(not button('Start').ButtonComponent.Enable, 'both empty teams cannot start')
    send('START')
    expect('EMPTY_TEAM')
    assert(battle.Phase == 'DEPLOYMENT', 'empty teams leave phase open')
    log('[VRF][TestBattleDeploymentProbe] EMPTY_PASS')

    selectMonster('血腥哈維')
    field(6, 0)
    expect('NOT_DEPLOYABLE')
    field(-16, 0)
    expect('OUT_OF_BOUNDS')
    local tiles = battle:GetRectTileMapComponent()
    local blocked
    for x = -14.75, 0.25, 0.5 do
        for y = -7.75, 7.75, 0.5 do
            local tile = tiles:GetTile(tiles:ToCellPosition(Vector3(x, y, 0)))
            if tile == nil or tile.IsCollidable then blocked = {x, y}; break end
        end
        if blocked then break end
    end
    assert(blocked ~= nil, 'test map has an unwalkable point inside its deployment bounds')
    field(blocked[1], blocked[2])
    expect('BLOCKED')
    send('ADD', 'PLAYER', 'not_a_monster', 0, -6, 0)
    expect('NO_MONSTER')
    assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'invalid adds never spawn')

    -- Repeat the exact same catalog choice, then exceed the team limit through the RPC.
    local leftSpots = { -3, -4, -5, -6, -7, -2 }
    for index, x in ipairs(leftSpots) do
        field(x, 0)
        await('left add ' .. index, function() return battle.PlayerAlive == index end)
        if index == 1 then
            field(-3.1, 0)
            expect('TOO_CLOSE')
            assert(not button('Start').ButtonComponent.Enable, 'one empty team disables start')
            send('START')
            expect('EMPTY_TEAM')
        end
    end
    field(-9, 0)
    expect('TEAM_FULL')
    await('all repeated rows replicated', function() return #units('PLAYER') == 6 end)
    for _, unit in ipairs(units('PLAYER')) do
        assert(unit.MonsterId == 'monster_shooter' and unit.Level == 1 and unit.MaxHp == 120 and unit.Hp == unit.MaxHp, 'repeats use base Lv1 shooter')
    end

    click(button('Move'))
    field(-3, 0)
    field(-4.1, 0)
    expect('TOO_CLOSE')
    field(-3, 0)
    field(-1, 0)
    expect('MOVED')
    await('moved to new spot', function()
        for _, unit in ipairs(units('PLAYER')) do if math.abs(unit.Entity.TransformComponent.WorldPosition.x + 1) < 0.02 then return true end end
        return false
    end)
    click(button('Remove'))
    for index = 6, 3, -1 do
        field(leftSpots[index], 0)
        await('left remove ' .. index, function() return battle.PlayerAlive == index - 1 end)
    end

    click(button('Right'))
    selectMonster('短刃龍戰士')
    field(-6, 0)
    expect('NOT_DEPLOYABLE')
    field(6, 0)
    await('right Lv1 warrior deployed', function()
        local unit = units('ENEMY')[1]
        return isvalid(unit) and unit.MonsterId == 'monster_warrior' and unit.Level == 1 and unit.MaxHp == 220 and unit.Hp == 220
    end)
    local enemy = units('ENEMY')[1]
    click(button('Move'))
    field(6, 0)
    field(-6, 0)
    expect('NOT_DEPLOYABLE')
    field(6, 0)
    field(7, 0)
    expect('MOVED')
    await('right warrior moves', function() return math.abs(enemy.Entity.TransformComponent.WorldPosition.x - 7) < 0.02 end)
    click(button('Remove'))
    field(7, 0)
    await('right warrior removed', function() return battle.EnemyAlive == 0 end)
    assert(not button('Start').ButtonComponent.Enable, 'right removal closes start again')
    click(button('Right'))
    field(7, 0)
    await('both sides ready', function() return battle.PlayerAlive == 2 and battle.EnemyAlive == 1 and button('Start').ButtonComponent.Enable end)
    await('right roster replicates', function() return #units('ENEMY') == 1 and units('ENEMY')[1].Level == 1 end)
    log('[VRF][TestBattleDeploymentProbe] EDIT_PASS')

    local shooter = units('PLAYER')[1]
    local startX = shooter.Entity.TransformComponent.WorldPosition.x
    click(button('Start'))
    await('combat starts and editing closes', function() return battle.Phase == 'BATTLE' and not dock.EnabledInHierarchy end)
    send('REMOVE', 'PLAYER', '', shooter.DeploymentOrder)
    send('ADD', 'ENEMY', 'monster_tank', 0, 6, 0)
    await('live movement and target selection', function()
        local position = shooter.Entity.TransformComponent.WorldPosition
        return position.x > startX + 0.1 and shooter.CurrentTargetName ~= ''
    end)
    assert(battle.PlayerAlive == 2 and battle.EnemyAlive == 1, 'editing RPC does not change either roster during combat')
    await('shared battle resolves naturally', function() return battle.Phase == 'RESULT' end, 2000)
    assert(battle.Result == 'WIN', 'two shooters should defeat one Lv1 warrior from range')
    assert(shooter.AttackSerial > 0, 'automatic attacks executed')
    await('shared win panel rendered', function() return _BattleUIController.OwnResult == battle.Result end)
    assert(not _BattleUIController.warResult.EnabledInHierarchy, 'no war result displayed')
    assert(not _AbsentResultUI:Ui('Popup').EnabledInHierarchy, 'no previous-match notice opens')
    assert(string.find(_BattleUIController.resultWindow:GetChildByName('Caption').TextGUIRendererComponent.Text, '測試結果', 1, true),
        'ordinary result is clearly marked as a test')
    assert(battle.MatchKey == '' and not battle.RequireMatchedFormations, 'no formal match attached')
    await('skill controls hidden at result', function() return not _PlayerSkillInput.skillBar.EnabledInHierarchy end)
    log('[VRF][TestBattleDeploymentProbe] NATURAL_PASS result=' .. battle.Result)
    click(_TestBattleUI.leaveButton.Entity)
end)

if not ok then log_error('[VRF][TestBattleDeploymentProbe] FAIL ' .. tostring(detail)) end
