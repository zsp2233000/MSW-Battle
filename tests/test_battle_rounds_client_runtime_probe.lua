-- Maker client. Enter using test_battle_deployment_client_runtime_probe.lua first.
-- Before running, widen only slot 2's delay to 18s in this disposable room (see README).
-- By default drive the very same skill-bar intents as the hotkeys. Set USE_KEYS to
-- true to press 2 at FIRST_CAST_READY and FINAL_CAST_READY, then 1 after replay.
local USE_KEYS = false

local function await(label, predicate, seconds)
    for _ = 1, (seconds or 8) * 20 do
        if predicate() then return end
        wait(0.05)
    end
    assert(predicate(), label)
end

local function click(button)
    assert(isvalid(button) and button.EnabledInHierarchy and button.ButtonComponent.Enable, 'button unavailable')
    button:SendEvent(ButtonClickEvent())
end

local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay(), 'Maker only')
    local player = _UserService.LocalPlayer
    assert(player.CurrentMapName == 'testbattle', 'enter via the GM panel first')
    local map = player.CurrentMap
    local battle = map:GetComponent('script.BattleSession')
    local ui = _TestBattleUI
    local dock, hud, bar = ui.deployment, ui.hud, _PlayerSkillInput.skillBar
    local stop = hud:GetChildByName('Stop')
    local replay = hud:GetChildByName('Replay')
    local edit = hud:GetChildByName('Edit')
    local function pick(label)
        for _ = 1, 20 do
            if dock:GetChildByName('Catalog').TextGUIRendererComponent.Text:find(label, 1, true) then return end
            click(dock:GetChildByName('Next'))
            wait(0.05)
        end
        error('catalog has no ' .. label)
    end
    local function left()
        for _, unit in ipairs(map:GetChildComponentsByTypeName('script.BattleUnit', false)) do
            if unit.Faction == 'PLAYER' then return unit end
        end
    end
    local function sideUnits()
        local units = map:GetChildComponentsByTypeName('script.BattleUnit', false)
        assert(#units == 3, 'all three actors replicated')
        local found = {}
        for _, unit in ipairs(units) do
            assert(unit.Hp == unit.MaxHp and unit.Level == 1, 'fresh Lv1 HP')
            local p = unit.Entity.TransformComponent.WorldPosition
            local key = unit.Faction .. ':' .. tostring(math.floor(p.y + 0.5))
            found[key] = { x = p.x, id = unit.MonsterId }
        end
        assert(found['PLAYER:0'].id == 'monster_shooter' and math.abs(found['PLAYER:0'].x + 7) < 0.25, 'left start')
        for _, key in ipairs({'ENEMY:0', 'ENEMY:4'}) do
            assert(found[key].id == 'monster_tank' and math.abs(found[key].x - 7) < 0.25, 'right start')
        end
    end
    local function slot(slot)
        local profile = player.PlayerComponent.ProfileCode
        local snapshot = _PlayerSkillBarState:Decode(battle.SkillBarDefinition, battle.SkillBarDetails, battle:SkillStateForProfile(profile))
        return _PlayerSkillBarState:SlotView(snapshot, slot, _UtilLogic.ServerElapsedSeconds)
    end
    local function started(generation)
        await('live round controls', function()
            return battle.Phase == 'BATTLE' and battle.SessionGeneration >= generation and stop.EnabledInHierarchy
                and bar.EnabledInHierarchy and #map:GetChildComponentsByTypeName('script.BattleUnit', false) == 3
        end)
        assert(not replay.EnabledInHierarchy and not edit.EnabledInHierarchy and not dock.EnabledInHierarchy, 'only stop is available in combat')
        assert(_BattleUIController.OwnResult == '' and slot(2).status == 'READY' and slot(2).count == '2', 'fresh result and skill state')
    end
    local function armAndConfirm(marker, x, y)
        log('[VRF][TestBattleRoundsProbe] ' .. marker)
        if not USE_KEYS then _PlayerSkillInput:Cast(2) end
        await('skill bar arms aim', function() return bar:GetChildByName('Aim2', true).EnabledInHierarchy end)
        _PlayerSkillInput:ConfirmWorldPoint(Vector2(x, y), false)
        await('the formal cast spent one use', function() return slot(2).count == '1' end)
    end
    local function result()
        await('natural result with replay and edit', function()
            return battle.Phase == 'RESULT' and replay.EnabledInHierarchy and edit.EnabledInHierarchy
        end, 120)
        assert(not stop.EnabledInHierarchy and not bar.EnabledInHierarchy and battle.Result ~= '', 'no casts or stop at result')
    end

    await('empty deployment', function() return dock.EnabledInHierarchy and battle.PlayerAlive == 0 and battle.EnemyAlive == 0 end)
    pick('血腥哈維')
    _TestBattleUI:HandleBattlefieldClick(-7, 0)
    await('left roster', function() return battle.PlayerAlive == 1 end)
    click(dock:GetChildByName('Right'))
    pick('菇菇寶貝')
    _TestBattleUI:HandleBattlefieldClick(7, 0)
    await('right roster', function() return battle.EnemyAlive == 1 end)
    _TestBattleUI:HandleBattlefieldClick(7, 4)
    await('second right actor', function() return battle.EnemyAlive == 2 end)
    await('initial roster replicated', function() return #map:GetChildComponentsByTypeName('script.BattleUnit', false) == 3 end)
    sideUnits()
    local first = battle.SessionGeneration
    click(dock:GetChildByName('Start'))
    started(first)
    armAndConfirm('FIRST_CAST_READY', 7, 0)
    click(stop)
    await('stop returns to configuration with no verdict', function()
        return dock.EnabledInHierarchy and battle.Phase == 'DEPLOYMENT' and battle.SessionGeneration > first
            and not bar.EnabledInHierarchy and not stop.EnabledInHierarchy
    end)
    assert(battle.Result == '' and _BattleUIController.OwnResult == '', 'stop produced no result')
    sideUnits()
    log('[VRF][TestBattleRoundsProbe] STOP_PASS')
    click(dock:GetChildByName('Start'))
    started(first + 1)
    wait(18.4) -- past the previous accepted cast's deadline, despite starting again right away
    assert(slot(2).count == '2' and battle.HomeSkillState == '', 'no previous skill state or spend')
    log('[VRF][TestBattleRoundsProbe] PAST_STOP_DEADLINE')

    await('opening for cast just before a natural result', function()
        local unit = left()
        return isvalid(unit) and unit.Hp > 0 and unit.Hp <= 24 and battle.Phase == 'BATTLE'
    end, 120)
    local p = left().Entity.TransformComponent.WorldPosition
    armAndConfirm('FINAL_CAST_READY', math.max(-7, math.min(7, p.x)), math.max(-4, math.min(4, p.y)))
    local closedAt = _UtilLogic.ElapsedSeconds
    result()
    assert(_UtilLogic.ElapsedSeconds - closedAt < 18, 'natural verdict preceded the pending hit')
    local finished = battle.SessionGeneration
    click(replay)
    started(finished + 1)
    sideUnits()
    wait(18.4)
    assert(slot(2).count == '2', 'replay still has full uses after the old deadline')
    log('[VRF][TestBattleRoundsProbe] PAST_RESULT_DEADLINE')
    if not USE_KEYS then _PlayerSkillInput:Cast(1) end
    await('fresh field cast', function() return slot(1).count == '1' end)
    result()
    click(edit)
    await('edit returns to restored configuration', function() return dock.EnabledInHierarchy and battle.Phase == 'DEPLOYMENT' and #map:GetChildComponentsByTypeName('script.BattleUnit', false) == 3 end)
    sideUnits()
    assert(battle.Result == '' and _BattleUIController.OwnResult == '', 'result cleared when returning to configuration')
    log('[VRF][TestBattleRoundsProbe] REPLAY_AND_EDIT_PASS')
    click(ui.leaveButton.Entity)
end)
if not ok then log_error('[VRF][TestBattleRoundsProbe] FAIL ' .. tostring(detail)) end
