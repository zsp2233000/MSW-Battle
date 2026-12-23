-- Maker client. Enter using test_battle_deployment_client_runtime_probe.lua first,
-- then load tests/test_battle_deployment_helper.lua (or compose with tests/test_battle_probe.cjs).
-- Before running, widen only slot 2's delay to 18s in this disposable room (see README).
-- By default drive the very same skill-bar intents as the hotkeys. Set USE_KEYS to
-- true to press 2 at FIRST_CAST_READY and FINAL_CAST_READY, then 1 after replay.
local USE_KEYS = false

local ok, detail = pcall(function()
    local deploy = _TestBattleUI and _TestBattleUI._T and _TestBattleUI._T._probeDeployHelper
    assert(deploy ~= nil, 'run tests/test_battle_deployment_helper.lua first or compose with tests/test_battle_probe.cjs')
    local ctx = deploy.connect()
    local function await(label, predicate, seconds)
        return deploy.await(ctx, label, predicate, seconds)
    end
    local function click(button)
        return deploy.click(button, button and button.Name or 'button')
    end
    local player, map, battle = ctx.player, ctx.map, ctx.battle
    local ui = _TestBattleUI
    local dock, hud, bar = ui.deployment, ui.hud, _PlayerSkillInput.skillBar
    local stop = hud:GetChildByName('Stop')
    local replay = hud:GetChildByName('Replay')
    local edit = hud:GetChildByName('Edit')

    local function left()
        return deploy.units(ctx, 'PLAYER')[1]
    end
    local function sideUnits(moving)
        local units = deploy.units(ctx)
        assert(#units == 3, 'all three actors replicated: count=' .. tostring(#units))
        local found = {}
        for _, unit in ipairs(units) do
            assert(unit.Hp == unit.MaxHp and unit.Level == 1, 'fresh Lv1 HP')
            local p = unit.Entity.TransformComponent.WorldPosition
            local key = unit.Faction .. ':' .. tostring(math.floor(p.y + 0.5))
            found[key] = { x = p.x, y = p.y, id = unit.MonsterId }
        end
        local leftUnit = found['PLAYER:0']
        assert(leftUnit ~= nil and leftUnit.id == 'monster_shooter' and math.abs(leftUnit.y) < 0.15,
            'left start y=' .. tostring(leftUnit and leftUnit.y))
        if moving then
            assert(leftUnit.x >= -7.15 and leftUnit.x <= -5.8,
                'left replay forward x=' .. tostring(leftUnit.x))
        else
            assert(math.abs(leftUnit.x + 7) < 0.25,
                'left start x=' .. tostring(leftUnit.x))
        end
        for _, spec in ipairs({ { key = 'ENEMY:0', y = 0 }, { key = 'ENEMY:4', y = 4 } }) do
            local rightUnit = found[spec.key]
            assert(rightUnit ~= nil and rightUnit.id == 'monster_tank' and math.abs(rightUnit.y - spec.y) < 0.15,
                'right start ' .. spec.key .. ' y=' .. tostring(rightUnit and rightUnit.y))
            if moving then
                assert(rightUnit.x >= 6.2 and rightUnit.x <= 7.15,
                    'right replay forward ' .. spec.key .. ' x=' .. tostring(rightUnit.x))
            else
                assert(math.abs(rightUnit.x - 7) < 0.25,
                    'right start ' .. spec.key .. ' x=' .. tostring(rightUnit.x))
            end
        end
    end
    local function slot(slot)
        local profile = player.PlayerComponent.ProfileCode
        local caster = battle.Entity:GetComponent("script.PlayerSkillCaster")
        local side = caster:InputSnapshot(battle:SkillSideForProfile(profile))
        if side == nil then return {} end -- wait for the new generation's private reply
        local snapshot = _SkillWireCodec:Decode(side.definition, side.details, side.state)
        return _PlayerSkillBarState:SlotView(snapshot, slot, _UtilLogic.ServerElapsedSeconds)
    end
    local function started(generation)
        await('live round controls', function()
            return battle.Phase == 'BATTLE' and battle.SessionGeneration >= generation and stop.EnabledInHierarchy
                and bar.EnabledInHierarchy and #deploy.units(ctx) == 3 and slot(2).status == 'READY'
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

    assert(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'entry starts empty before configuring')
    -- Story 8: configure teams via UI only once before the initial start; STOP/REPLAY/EDIT must restore on their own.
    deploy.configureTeams(ctx, {
        left = {
            { monster = 'monster_shooter', x = -7, y = 0 },
        },
        right = {
            { monster = 'monster_tank', x = 7, y = 0 },
            { monster = 'monster_tank', x = 7, y = 4 },
        },
    })
    sideUnits()
    local first = battle.SessionGeneration
    deploy.clickStart(ctx)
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
    deploy.clickStart(ctx)
    started(first + 1)
    wait(18.4) -- past the previous accepted cast's deadline, despite starting again right away
    assert(slot(2).count == '2' and battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("PLAYER").state == '', 'no previous skill state or spend')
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
    sideUnits(true)
    wait(18.4)
    assert(slot(2).count == '2', 'replay still has full uses after the old deadline')
    log('[VRF][TestBattleRoundsProbe] PAST_RESULT_DEADLINE')
    if not USE_KEYS then _PlayerSkillInput:Cast(1) end
    await('fresh field cast', function() return slot(1).count == '1' end)
    result()
    click(edit)
    await('edit returns to restored configuration', function() return dock.EnabledInHierarchy and battle.Phase == 'DEPLOYMENT' and #deploy.units(ctx) == 3 end)
    sideUnits()
    assert(battle.Result == '' and _BattleUIController.OwnResult == '', 'result cleared when returning to configuration')
    log('[VRF][TestBattleRoundsProbe] REPLAY_AND_EDIT_PASS')
    click(ui.leaveButton.Entity)
end)
if not ok then log_error('[VRF][TestBattleRoundsProbe] FAIL ' .. tostring(detail)) end
