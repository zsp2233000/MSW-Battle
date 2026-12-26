-- Maker client. Start in a fresh Play with a standby GM. Run STEP='ENTER',
-- then load tests/test_battle_deployment_helper.lua (or compose with tests/test_battle_probe.cjs)
-- and run STEP='BATTLE' inside testbattle; moving rooms restarts the client script context.
-- Enter and deploy through the authored UI/card/field gestures; never set phase, HP, or results.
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

    assert(STEP == 'BATTLE' or STEP == 'INPUT', 'unknown STEP=' .. tostring(STEP))
    local deploy = _TestBattleUI and _TestBattleUI._T and _TestBattleUI._T._probeDeployHelper
    assert(deploy ~= nil, 'run tests/test_battle_deployment_helper.lua first or compose with tests/test_battle_probe.cjs')
    local ctx = deploy.connect()
    local battle, room = ctx.battle, ctx.room

    local function send(action, faction, monsterId, order, x, y)
        room:RequestDeployment(action, faction or '', monsterId or '', order or 0, x or 0, y or 0, battle.SessionGeneration)
    end

    if STEP == 'INPUT' then
        assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'entry does not seed either team')
        local screen = _UILogic:WorldToScreenPosition(Vector2(-3, 0))
        log('[VRF][TestBattleDeploymentProbe] INPUT_POINT ' .. screen.x .. ',' .. screen.y)
        return
    end

    if battle.PlayerAlive == 1 and battle.EnemyAlive == 0 then
        deploy.await(ctx, 'mouse placement replicated', function() return #deploy.units(ctx, 'PLAYER') == 1 end)
        local placed = deploy.units(ctx, 'PLAYER')[1]
        local position = placed.Entity.TransformComponent.WorldPosition
        assert(math.abs(position.x + 3) < 0.15 and math.abs(position.y) < 0.15, 'pointer placed at the intended world position')
        deploy.cancelPreview(ctx, position.x, position.y)
        assert(battle.PlayerAlive == 1, 'cancelling preview keeps mouse-placed monster')
        deploy.removeUnitAt(ctx, 'PLAYER', placed.MonsterId, position.x, position.y)
        assert(battle.PlayerAlive == 0 and #deploy.units(ctx, 'PLAYER') == 0, 'unarmed right-click removed mouse-placed monster')
        deploy.selectSide(ctx, 'PLAYER')
        log('[VRF][TestBattleDeploymentProbe] INPUT_PASS')
    end

    assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'both teams empty before configuring')
    assert(not deploy.control(ctx, 'Start').ButtonComponent.Enable, 'both empty teams cannot start')
    send('START')
    deploy.expectFeedback(ctx, 'EMPTY_TEAM', { faction = 'PLAYER/ENEMY' })
    assert(battle.Phase == 'DEPLOYMENT', 'empty teams leave phase open')
    log('[VRF][TestBattleDeploymentProbe] EMPTY_PASS')

    -- Story 1: clicking cards selects only without spawning any monster.
    deploy.selectCard(ctx, '血腥哈維')
    wait(0.15)
    assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0 and #deploy.units(ctx) == 0, 'selecting shooter card spawns nothing')
    deploy.selectCard(ctx, '菇菇寶貝')
    wait(0.15)
    assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0 and #deploy.units(ctx) == 0, 'switching card spawns nothing')
    deploy.selectCard(ctx, '血腥哈維')

    -- Story 6: illegal placement checks while armed.
    deploy.selectSide(ctx, 'PLAYER')
    deploy.clickField(ctx, 6, 0)
    deploy.expectFeedback(ctx, 'NOT_DEPLOYABLE', { faction = 'PLAYER', monster = 'monster_shooter', x = 6, y = 0 })
    deploy.clickField(ctx, -16, 0)
    deploy.expectFeedback(ctx, 'OUT_OF_BOUNDS', { faction = 'PLAYER', monster = 'monster_shooter', x = -16, y = 0 })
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
    deploy.clickField(ctx, blocked[1], blocked[2])
    deploy.expectFeedback(ctx, 'BLOCKED', { faction = 'PLAYER', monster = 'monster_shooter', x = blocked[1], y = blocked[2] })
    send('ADD', 'PLAYER', 'not_a_monster', 0, -6, 0)
    deploy.expectFeedback(ctx, 'NO_MONSTER', { faction = 'PLAYER', monster = 'not_a_monster', x = -6, y = 0 })
    assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'invalid adds never spawn')

    -- Story 3 & 6: repeat the same monster card across 6 spots, verify TOO_CLOSE, single empty team, and TEAM_FULL.
    local leftSpots = { -3, -4, -5, -6, -7, -2 }
    local leftEntries = {}
    for index, x in ipairs(leftSpots) do
        leftEntries = deploy.placeUnit(ctx, 'PLAYER', 'monster_shooter', x, 0, leftEntries)
        if index == 1 then
            deploy.clickField(ctx, -3.1, 0)
            deploy.expectFeedback(ctx, 'TOO_CLOSE', { faction = 'PLAYER', monster = 'monster_shooter', x = -3.1, y = 0 })
            assert(not deploy.control(ctx, 'Start').ButtonComponent.Enable, 'one empty team disables start')
            send('START')
            deploy.expectFeedback(ctx, 'EMPTY_TEAM', { faction = 'PLAYER/ENEMY' })
        end
    end
    deploy.clickField(ctx, -9, 0)
    deploy.expectFeedback(ctx, 'TEAM_FULL', { faction = 'PLAYER', monster = 'monster_shooter', x = -9, y = 0 })
    local leftUnits = deploy.units(ctx, 'PLAYER')
    assert(#leftUnits == 6, 'all repeated rows replicated')
    for _, unit in ipairs(leftUnits) do
        assert(unit.MonsterId == 'monster_shooter' and unit.Level == 1 and unit.MaxHp == 120 and unit.Hp == unit.MaxHp, 'repeats use base Lv1 shooter')
    end

    -- Story 4: right-click cancel clears card selection while keeping all deployed monsters.
    deploy.cancelPreview(ctx, 0, 0)
    assert(deploy.verifyRoster(ctx, 'PLAYER', leftEntries), 'cancel preview preserves all 6 left units')
    deploy.clickField(ctx, -9, 0)
    wait(0.15)
    assert(battle.PlayerAlive == 6, 'unarmed empty click spawns nothing')

    -- Story 5: move one shooter (reject TOO_CLOSE first, then valid move), then remove four without disturbing siblings.
    deploy.selectUnitAt(ctx, 'PLAYER', 'monster_shooter', -3, 0)
    deploy.clickField(ctx, -4.1, 0)
    deploy.expectFeedback(ctx, 'TOO_CLOSE', { faction = 'PLAYER', monster = 'monster_shooter', x = -4.1, y = 0 })
    deploy.cancelPreview(ctx, 0, 0)
    assert(deploy.verifyRoster(ctx, 'PLAYER', leftEntries), 'failed move + cancel preserves all 6 shooters')

    deploy.moveUnit(ctx, 'PLAYER', 'monster_shooter', -3, 0, -1, 0)
    assert(deploy.verifyRoster(ctx, 'PLAYER', {
        { monster = 'monster_shooter', x = -1, y = 0 },
        { monster = 'monster_shooter', x = -4, y = 0 },
        { monster = 'monster_shooter', x = -5, y = 0 },
        { monster = 'monster_shooter', x = -6, y = 0 },
        { monster = 'monster_shooter', x = -7, y = 0 },
        { monster = 'monster_shooter', x = -2, y = 0 },
    }), 'move updates only the targeted shooter')

    for index = 6, 3, -1 do
        deploy.removeUnitAt(ctx, 'PLAYER', 'monster_shooter', leftSpots[index], 0)
    end
    assert(deploy.verifyRoster(ctx, 'PLAYER', {
        { monster = 'monster_shooter', x = -4, y = 0 },
        { monster = 'monster_shooter', x = -1, y = 0 },
    }), 'removing specific spots leaves the remaining two shooters intact')

    -- Story 2, 4, 5, 6: switch to Right side, verify illegal deploy/move, cancel, move, remove, and final deploy.
    deploy.selectSide(ctx, 'ENEMY')
    deploy.selectCard(ctx, '短刃龍戰士')
    deploy.clickField(ctx, -6, 0)
    deploy.expectFeedback(ctx, 'NOT_DEPLOYABLE', { faction = 'ENEMY', monster = 'monster_warrior', x = -6, y = 0 })
    assert(battle.EnemyAlive == 0, 'invalid enemy side deploy spawns nothing')

    local rightEntries = deploy.placeUnit(ctx, 'ENEMY', 'monster_warrior', 6, 0, {})
    local rightUnits = deploy.units(ctx, 'ENEMY')
    assert(#rightUnits == 1 and rightUnits[1].MonsterId == 'monster_warrior' and rightUnits[1].Level == 1 and rightUnits[1].MaxHp == 220 and rightUnits[1].Hp == 220, 'right Lv1 warrior deployed')
    deploy.cancelPreview(ctx, 0, 0)
    assert(deploy.verifyRoster(ctx, 'ENEMY', rightEntries), 'cancel preview preserves right warrior')

    deploy.selectUnitAt(ctx, 'ENEMY', 'monster_warrior', 6, 0)
    deploy.clickField(ctx, -6, 0)
    deploy.expectFeedback(ctx, 'NOT_DEPLOYABLE', { faction = 'ENEMY', monster = 'monster_warrior', x = -6, y = 0 })
    deploy.cancelPreview(ctx, 0, 0)
    deploy.moveUnit(ctx, 'ENEMY', 'monster_warrior', 6, 0, 7, 0)

    deploy.removeUnitAt(ctx, 'ENEMY', 'monster_warrior', 7, 0)
    assert(battle.EnemyAlive == 0, 'right warrior removed')
    deploy.await(ctx, 'right removal closes start again', function()
        return not deploy.control(ctx, 'Start').ButtonComponent.Enable
    end)

    deploy.placeUnit(ctx, 'ENEMY', 'monster_warrior', 7, 0, {})
    deploy.ensureUnarmed(ctx)
    deploy.await(ctx, 'both sides ready', function()
        return battle.PlayerAlive == 2 and battle.EnemyAlive == 1 and deploy.control(ctx, 'Start').ButtonComponent.Enable
            and #deploy.units(ctx, 'ENEMY') == 1 and deploy.units(ctx, 'ENEMY')[1].Level == 1
    end)
    log('[VRF][TestBattleDeploymentProbe] EDIT_PASS')

    local shooter = deploy.units(ctx, 'PLAYER')[1]
    local startX = shooter.Entity.TransformComponent.WorldPosition.x
    deploy.clickStart(ctx)
    deploy.await(ctx, 'combat starts and editing closes', function() return battle.Phase == 'BATTLE' and not ctx.dock.EnabledInHierarchy end)
    send('REMOVE', 'PLAYER', '', shooter.DeploymentOrder)
    send('ADD', 'ENEMY', 'monster_tank', 0, 6, 0)
    deploy.await(ctx, 'live movement and target selection', function()
        local position = shooter.Entity.TransformComponent.WorldPosition
        return position.x > startX + 0.1 and shooter.CurrentTargetName ~= ''
    end)
    assert(battle.PlayerAlive == 2 and battle.EnemyAlive == 1, 'editing RPC does not change either roster during combat')
    deploy.await(ctx, 'shared battle resolves naturally', function() return battle.Phase == 'RESULT' end, 100)
    assert(battle.Result == 'WIN', 'two shooters should defeat one Lv1 warrior from range')
    assert(shooter.AttackSerial > 0, 'automatic attacks executed')
    deploy.await(ctx, 'shared win panel rendered', function() return _BattleUIController.OwnResult == battle.Result end)
    assert(not _BattleUIController.warResult.EnabledInHierarchy, 'no war result displayed')
    assert(not _AbsentResultUI:Ui('Popup').EnabledInHierarchy, 'no previous-match notice opens')
    assert(string.find(_BattleUIController.resultWindow:GetChildByName('Caption').TextGUIRendererComponent.Text, '測試結果', 1, true),
        'ordinary result is clearly marked as a test')
    assert(battle.MatchKey == '' and not battle.RequireMatchedFormations, 'no formal match attached')
    deploy.await(ctx, 'skill controls hidden at result', function() return not _PlayerSkillInput.skillBar.EnabledInHierarchy end)
    log('[VRF][TestBattleDeploymentProbe] NATURAL_PASS result=' .. battle.Result)
    deploy.click(_TestBattleUI.leaveButton.Entity, 'Hud/Leave')
end)

if not ok then log_error('[VRF][TestBattleDeploymentProbe] FAIL ' .. tostring(detail)) end
