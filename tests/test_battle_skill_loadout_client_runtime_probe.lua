-- Maker client probe (#155): verifies GM personal skill loadouts inside testbattle using the shared UI deployment helper.
-- Compose with tests/test_battle_probe.cjs loadouts [--step=CUSTOM|EMPTY].
-- Precondition:
--   CUSTOM: entered testbattle with confirmed lobby loadout { "skill_point_damage", "", "skill_field_damage", "skill_point_stun" }.
--   EMPTY:  entered testbattle with confirmed lobby loadout { "", "", "", "" }.
local STEP = 'CUSTOM'

local ok, detail = pcall(function()
    local deploy = _TestBattleUI and _TestBattleUI._T and _TestBattleUI._T._probeDeployHelper
    assert(deploy ~= nil, 'run tests/test_battle_deployment_helper.lua first or compose with tests/test_battle_probe.cjs')
    local ctx = deploy.connect()
    local function await(label, check, seconds)
        return deploy.await(ctx, label, check, seconds)
    end
    local function click(entity)
        return deploy.click(entity, entity and entity.Name or 'button')
    end
    local function pressKey(key)
        _PlayerSkillInput:HandleKey({ key = key })
    end

    local player, map, battle = ctx.player, ctx.map, ctx.battle
    local bar = _PlayerSkillInput.skillBar
    local ui = _TestBattleUI
    local hud = ui.hud
    local profile = player.PlayerComponent.ProfileCode
    assert(not bar.EnabledInHierarchy and battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'empty deployment hides skill bar')

    local function slotNode(prefix, slot)
        return bar:GetChildByName(prefix .. tostring(slot), true)
    end
    local function slotName(slot)
        return slotNode('Name', slot).TextGUIRendererComponent.Text
    end
    local function slotCount(slot)
        return slotNode('Count', slot)
    end
    local function slotView(slot)
        local caster = battle.Entity:GetComponent("script.PlayerSkillCaster")
        local side = caster:InputSnapshot(battle:SkillSideForProfile(profile))
        if side == nil then return {} end -- private snapshot may still be in flight
        local snapshot = _SkillWireCodec:Decode(side.definition, side.details, side.state)
        return _PlayerSkillBarState:SlotView(snapshot, slot, _UtilLogic.ServerElapsedSeconds)
    end
    local function assertCustomSlots()
        assert(slotName(1) == '高空箭' and slotCount(1).EnabledInHierarchy and slotCount(1).TextGUIRendererComponent.Text == 'x3',
            'slot 1 displays reordered point slow skill')
        assert(slotNode('Slot', 1).ButtonComponent.Enable and slotNode('Icon', 1).EnabledInHierarchy, 'slot 1 button and icon enabled')
        assert(slotName(2) == '' and not slotNode('Slot', 2).ButtonComponent.Enable and not slotCount(2).EnabledInHierarchy
            and not slotNode('Icon', 2).EnabledInHierarchy, 'slot 2 renders empty and disabled')
        assert(slotView(2).status == 'EMPTY' and not slotView(2).hasSkill, 'slot 2 view is EMPTY')
        assert(slotName(3) == '天怒' and slotCount(3).EnabledInHierarchy and slotCount(3).TextGUIRendererComponent.Text == 'x2',
            'slot 3 displays reordered field skill')
        assert(slotName(4) == '震盪衝擊' and slotCount(4).EnabledInHierarchy and slotCount(4).TextGUIRendererComponent.Text == 'x2',
            'slot 4 displays reordered point stun')
    end

    if STEP == 'CUSTOM' then
        deploy.configureTeams(ctx, {
            left = {
                { monster = 'monster_shooter', x = -7, y = 0 },
            },
            right = {
                { monster = 'monster_tank', x = 7, y = 0 },
                { monster = 'monster_tank', x = 7, y = 4 },
            },
        })

        local left, near, far
        for _, unit in ipairs(deploy.units(ctx)) do
            if unit.Faction == 'PLAYER' then left = unit
            elseif unit.Entity.TransformComponent.WorldPosition.y < 2 then near = unit
            else far = unit end
        end
        assert(isvalid(left) and isvalid(near) and isvalid(far), 'configured units present for skill loadout checks')

        deploy.clickStart(ctx)
        await('reordered skill bar visible', function()
            return bar.EnabledInHierarchy and isvalid(map:GetChildByName('ViewAvatar_1')) and slotView(1).status == 'READY'
        end)

        assertCustomSlots()
        assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("ENEMY") == nil, 'non-owner reads empty skill bar definition')
        log('[VRF][TestBattleSkillLoadoutProbe] BAR_CUSTOM_PASS ui='
            .. slotName(1) .. '|' .. slotName(2) .. '|' .. slotName(3) .. '|' .. slotName(4))

        -- Pressing empty hotkey 2 sends no cast.
        pressKey(KeyboardKey.Alpha2)
        wait(0.15)
        assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("PLAYER").state == '' and near.Hp == 400 and far.Hp == 400, 'empty key 2 casts nothing')

        -- Reordered field skill in slot 3 hits all right-side enemies and cools properly.
        pressKey(KeyboardKey.Alpha3)
        await('slot 3 spends field use', function() return slotView(3).count == '1' and slotCount(3).TextGUIRendererComponent.Text == 'x1' end)
        assert(slotView(3).cooldownSource == 'SKILL' and slotView(1).cooldownSource == 'SHARED', 'slot 3 own cooldown and slot 1 shared cooldown')
        await('slot 3 hits both right tanks', function() return near.Hp == 380 and far.Hp == 380 end)
        assert(left.Hp == 120, 'reordered field skill leaves player team untouched')
        await('slot 1 ready after shared cooldown', function() return slotView(1).status == 'READY' end)
        assert(slotView(3).status == 'COOLDOWN', 'slot 3 remains cooling individually')
        log('[VRF][TestBattleSkillLoadoutProbe] CAST_FIELD_SLOT3_PASS uses=1 hp=380,380')

        -- Reordered point slow skill in slot 1 aims and hits only the targeted enemy.
        pressKey(KeyboardKey.Alpha1)
        local aim1 = slotNode('Aim', 1)
        await('slot 1 enters aim', function() return aim1.EnabledInHierarchy end)
        local point = near.Entity.TransformComponent.WorldPosition
        _PlayerSkillInput:ConfirmWorldPoint(Vector2(point.x, point.y), false)
        await('slot 1 spends point use', function() return slotView(1).count == '2' and slotCount(1).TextGUIRendererComponent.Text == 'x2' end)
        await('slot 1 hits and slows nearby right tank', function() return near.Hp == 370 and near.SlowActive end)
        assert(not far.SlowActive and far.Hp == 380 and left.Hp == 120 and battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("ENEMY") == nil,
            'reordered point slow targets only the aimed circle and enemy team has no cast')
        log('[VRF][TestBattleSkillLoadoutProbe] CAST_POINT_SLOT1_PASS uses=2 hp=370 slow=true')

        -- Stop + Start within the same room retains entry loadout while resetting uses and cooldowns.
        local generationBeforeStop = battle.SessionGeneration
        click(hud:GetChildByName('Stop'))
        await('stop returns to deployment', function()
            return ui.deployment.EnabledInHierarchy and battle.Phase == 'DEPLOYMENT'
                and battle.SessionGeneration > generationBeforeStop and not bar.EnabledInHierarchy
        end)
        deploy.clickStart(ctx)
        await('restart reenables skill bar with reset uses', function()
            return battle:IsBattleActive() and battle.SessionGeneration > generationBeforeStop
                and bar.EnabledInHierarchy and slotView(1).status == 'READY'
        end)
        assertCustomSlots()
        log('[VRF][TestBattleSkillLoadoutProbe] STOP_START_RESET_PASS generation=' .. tostring(battle.SessionGeneration))
        click(ui.leaveButton.Entity)
        return
    end

    assert(STEP == 'EMPTY', 'unknown STEP=' .. tostring(STEP))
    deploy.configureTeams(ctx, {
        left = {
            { monster = 'monster_shooter', x = -7, y = 0 },
        },
        right = {
            { monster = 'monster_tank', x = 7, y = 0 },
        },
    })
    local near = deploy.units(ctx, 'ENEMY')[1]
    assert(isvalid(near), 'enemy tank replicated')
    deploy.clickStart(ctx)
    local emptyBar
    await('all-empty bar arrives in battle', function()
        local caster = battle.Entity:GetComponent("script.PlayerSkillCaster")
        emptyBar = caster:InputSnapshot(battle:SkillSideForProfile(profile))
        return battle:IsBattleActive() and bar.EnabledInHierarchy and emptyBar ~= nil
    end)
    assert(emptyBar.definition == '' and emptyBar.details == '',
        'all-empty loadout never falls back to defaults')
    for slot = 1, 4 do
        assert(not slotNode('Slot', slot).ButtonComponent.Enable, 'slot ' .. slot .. ' disabled when all-empty')
        assert(slotName(slot) == '' and not slotCount(slot).EnabledInHierarchy and not slotNode('Icon', slot).EnabledInHierarchy,
            'slot ' .. slot .. ' blanks label, count, and icon')
        pressKey(KeyboardKey['Alpha' .. tostring(slot)])
    end
    wait(0.2)
    assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("PLAYER").state == '' and near.Hp == 400, 'all-empty keys trigger no casts or hits')
    log('[VRF][TestBattleSkillLoadoutProbe] ALL_EMPTY_PASS')
    click(ui.leaveButton.Entity)
end)
if not ok then log_error('[VRF][TestBattleSkillLoadoutProbe] FAIL ' .. tostring(detail)) end
