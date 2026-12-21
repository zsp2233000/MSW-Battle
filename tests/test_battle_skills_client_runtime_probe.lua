-- Maker client, #148/#150. Enter via STEP='ENTER' in test_battle_deployment_client_runtime_probe.lua first.
-- Load tests/test_battle_deployment_helper.lua (or compose with tests/test_battle_probe.cjs) and run in the empty test room.
-- By default drive the very same skill-bar buttons and point-confirm handler as manual input. Set USE_KEYS to true
-- (or pass --use-keys to test_battle_probe.cjs) to press 1 at FIELD_READY, 4 at POINT_KEY_READY, click POINT_READY, and press 1 at LAST_USE_READY.
-- The probe delegates team deployment to the shared UI helper and drives/observes the casts without mutating combat state.
local USE_KEYS = false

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
    local player, map, battle = ctx.player, ctx.map, ctx.battle
    local bar = _PlayerSkillInput.skillBar
    assert(not bar.EnabledInHierarchy and battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'empty deployment has no skill bar')

    deploy.configureTeams(ctx, {
        left = {
            { monster = 'monster_shooter', x = -7, y = 0 },
        },
        right = {
            { monster = 'monster_tank', x = 7, y = 0 },
            { monster = 'monster_tank', x = 7, y = 4 },
        },
    })

    local profile = player.PlayerComponent.ProfileCode
    local function slotView(slot)
        local caster = battle.Entity:GetComponent("script.PlayerSkillCaster")
        local side = caster:InputSnapshot(battle:SkillSideForProfile(profile))
        if side == nil then return {} end -- private snapshot may still be in flight
        local snapshot = _SkillWireCodec:Decode(side.definition, side.details, side.state)
        return _PlayerSkillBarState:SlotView(snapshot, slot, _UtilLogic.ServerElapsedSeconds)
    end
    local left, near, far
    for _, unit in ipairs(deploy.units(ctx)) do
        if unit.Faction == 'PLAYER' then left = unit
        elseif unit.Entity.TransformComponent.WorldPosition.y < 2 then near = unit
        else far = unit end
    end
    assert(isvalid(left) and isvalid(near) and isvalid(far), 'configured units replicated for skill assertions')

    deploy.clickStart(ctx)
    await('owning GM can cast', function()
        return bar.EnabledInHierarchy and isvalid(map:GetChildByName('ViewAvatar_1')) and slotView(1).status == 'READY'
    end)
    assert(battle.MatchKey == '' and not battle.RequireMatchedFormations and battle:ParticipantSide(profile) == '', 'no matched participant or ticket')
    assert(not isvalid(map:GetChildByName('ViewAvatar_2')), 'right side has no caster avatar')
    assert(slotView(1).count == '2' and slotView(4).count == '3', 'uses are taken from the production catalog')
    log('[VRF][TestBattleSkillsProbe] FIELD_READY')
    if not USE_KEYS then click(bar:GetChildByName('Slot1', true)) end
    await('field spends a use', function() return slotView(1).count == '1' end)
    assert(slotView(1).cooldownSource == 'SKILL' and slotView(4).cooldownSource == 'SHARED', 'field triggers both cooldowns')
    await('field hits both right tanks', function() return near.Hp == 380 and far.Hp == 380 end)
    assert(left.Hp == 120, 'field leaves left unit untouched')
    await('point ready after shared cooldown', function() return slotView(4).status == 'READY' end)
    assert(slotView(1).status == 'COOLDOWN', 'field still cooling individually')
    log('[VRF][TestBattleSkillsProbe] FIELD_PASS left=120 right=380,380 uses=1')
    log('[VRF][TestBattleSkillsProbe] POINT_KEY_READY')
    if not USE_KEYS then click(bar:GetChildByName('Slot4', true)) end
    local aim = bar:GetChildByName('Aim4', true)
    await('point key arms slot 4', function() return aim.EnabledInHierarchy end)
    local point = near.Entity.TransformComponent.WorldPosition
    local screen = _UILogic:WorldToScreenPosition(Vector2(point.x, point.y))
    log('[VRF][TestBattleSkillsProbe] POINT_READY ' .. screen.x .. ',' .. screen.y)
    if not USE_KEYS then _PlayerSkillInput:ConfirmWorldPoint(Vector2(point.x, point.y), false) end
    await('point spends a use', function() return slotView(4).count == '2' end)
    await('point hits and slows only the nearby right tank', function() return near.Hp == 370 and near.SlowActive end)
    assert(not far.SlowActive and far.Hp == 380 and left.Hp == 120 and battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("ENEMY") == nil, 'point does not hit distant enemy or ally; no right-side casts')
    assert(not aim.EnabledInHierarchy and slotView(4).cooldownSource == 'SKILL', 'confirmed aim closes and begins the point cooldown')
    log('[VRF][TestBattleSkillsProbe] POINT_PASS left=120 right=370,380 uses=2 slow=true')
    await('field cooldown expires', function() return slotView(1).status == 'READY' end, 20)
    log('[VRF][TestBattleSkillsProbe] LAST_USE_READY')
    if not USE_KEYS then click(bar:GetChildByName('Slot1', true)) end
    await('field slot reaches the use cap', function() return slotView(1).status == 'EXHAUSTED' end)
    log('[VRF][TestBattleSkillsProbe] EXHAUSTED_PASS count=0')
    await('battle resolves naturally', function() return battle.Phase == 'RESULT' and not bar.EnabledInHierarchy end, 150)
    assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("PLAYER").state == '' and battle.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot("ENEMY") == nil and battle.Result ~= '', 'result clears skill state')
    log('[VRF][TestBattleSkillsProbe] RESULT_PASS result=' .. battle.Result)
    click(_TestBattleUI.leaveButton.Entity)
end)
if not ok then log_error('[VRF][TestBattleSkillsProbe] FAIL ' .. tostring(detail)) end
