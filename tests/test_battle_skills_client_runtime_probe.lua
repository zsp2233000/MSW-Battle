-- Maker client, #148. Enter via STEP='ENTER' in test_battle_deployment_client_runtime_probe.lua first.
-- Run this in the empty test room. Press 1 at FIELD_READY and 4 at POINT_KEY_READY.
-- Click the screen point reported at POINT_READY, then press 1 again at LAST_USE_READY.
-- The probe observes the casts; it never casts or drives the battle clock.
local function await(label, check, seconds)
    for _ = 1, (seconds or 8) * 20 do
        if check() then return end
        wait(0.05)
    end
    assert(check(), label)
end

local function click(entity)
    assert(isvalid(entity) and entity.EnabledInHierarchy and entity.ButtonComponent.Enable, 'button unavailable')
    entity:SendEvent(ButtonClickEvent())
end

local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay(), 'Maker only')
    local player = _UserService.LocalPlayer
    assert(player.CurrentMapName == 'testbattle', 'enter via the GM panel first')
    local map = player.CurrentMap
    local battle = map:GetComponent('script.BattleSession')
    local room = map:GetComponent('script.TestBattleRoom')
    local bar = _PlayerSkillInput.skillBar
    local dock = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Deployment')
    await('deployment ready', function() return room.SessionState == 'READY' and dock.EnabledInHierarchy end)
    assert(not bar.EnabledInHierarchy and battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'empty deployment has no skill bar')

    local function button(name) return dock:GetChildByName(name) end
    local function choose(name)
        for _ = 1, 20 do
            if string.find(button('Catalog').TextGUIRendererComponent.Text, name, 1, true) then return end
            click(button('Next'))
            wait(0.05)
        end
        error('monster not found: ' .. name)
    end
    choose('血腥哈維')
    _TestBattleUI:HandleBattlefieldClick(-7, 0)
    await('left roster', function() return battle.PlayerAlive == 1 end)
    click(button('Right'))
    choose('菇菇寶貝')
    _TestBattleUI:HandleBattlefieldClick(7, 0)
    await('first right tank', function() return battle.EnemyAlive == 1 end)
    _TestBattleUI:HandleBattlefieldClick(7, 4)
    await('second right tank', function() return battle.EnemyAlive == 2 end)

    local profile = player.PlayerComponent.ProfileCode
    local function slotView(slot)
        local snapshot = _PlayerSkillBarState:Decode(battle.SkillBarDefinition, battle.SkillBarDetails, battle:SkillStateForProfile(profile))
        return _PlayerSkillBarState:SlotView(snapshot, slot, _UtilLogic.ServerElapsedSeconds)
    end
    local left, near, far
    await('unit entities replicated', function()
        for _, unit in ipairs(map:GetChildComponentsByTypeName('script.BattleUnit', false)) do
            if unit.Faction == 'PLAYER' then left = unit
            elseif unit.Entity.TransformComponent.WorldPosition.y < 2 then near = unit
            else far = unit end
        end
        return isvalid(left) and isvalid(near) and isvalid(far)
    end)
    click(button('Start'))
    await('owning GM can cast', function()
        return bar.EnabledInHierarchy and isvalid(map:GetChildByName('ViewAvatar_1')) and slotView(1).status == 'READY'
    end)
    assert(battle.MatchKey == '' and not battle.RequireMatchedFormations and battle:ParticipantSide(profile) == '', 'no matched participant or ticket')
    assert(not isvalid(map:GetChildByName('ViewAvatar_2')), 'right side has no caster avatar')
    assert(slotView(1).count == '2' and slotView(4).count == '3', 'uses are taken from the production catalog')
    log('[VRF][TestBattleSkillsProbe] FIELD_READY')
    await('field spends a use', function() return slotView(1).count == '1' end)
    assert(slotView(1).cooldownSource == 'SKILL' and slotView(4).cooldownSource == 'SHARED', 'field triggers both cooldowns')
    await('field hits both right tanks', function() return near.Hp == 380 and far.Hp == 380 end)
    assert(left.Hp == 120, 'field leaves left unit untouched')
    await('point ready after shared cooldown', function() return slotView(4).status == 'READY' end)
    assert(slotView(1).status == 'COOLDOWN', 'field still cooling individually')
    log('[VRF][TestBattleSkillsProbe] FIELD_PASS left=120 right=380,380 uses=1')
    log('[VRF][TestBattleSkillsProbe] POINT_KEY_READY')
    local aim = bar:GetChildByName('Aim4', true)
    await('point key arms slot 4', function() return aim.EnabledInHierarchy end)
    local point = near.Entity.TransformComponent.WorldPosition
    local screen = _UILogic:WorldToScreenPosition(Vector2(point.x, point.y))
    log('[VRF][TestBattleSkillsProbe] POINT_READY ' .. screen.x .. ',' .. screen.y)
    await('point spends a use', function() return slotView(4).count == '2' end)
    await('point hits and slows only the nearby right tank', function() return near.Hp == 370 and near.SlowActive end)
    assert(not far.SlowActive and far.Hp == 380 and left.Hp == 120 and battle.AwaySkillState == '', 'point does not hit distant enemy or ally; no right-side casts')
    assert(not aim.EnabledInHierarchy and slotView(4).cooldownSource == 'SKILL', 'confirmed aim closes and begins the point cooldown')
    log('[VRF][TestBattleSkillsProbe] POINT_PASS left=120 right=370,380 uses=2 slow=true')
    await('field cooldown expires', function() return slotView(1).status == 'READY' end, 20)
    log('[VRF][TestBattleSkillsProbe] LAST_USE_READY')
    await('field slot reaches the use cap', function() return slotView(1).status == 'EXHAUSTED' end)
    log('[VRF][TestBattleSkillsProbe] EXHAUSTED_PASS count=0')
    await('battle resolves naturally', function() return battle.Phase == 'RESULT' and not bar.EnabledInHierarchy end, 150)
    assert(battle.HomeSkillState == '' and battle.AwaySkillState == '' and battle.Result ~= '', 'result clears skill state')
    log('[VRF][TestBattleSkillsProbe] RESULT_PASS result=' .. battle.Result)
    click(_TestBattleUI.leaveButton.Entity)
end)
if not ok then log_error('[VRF][TestBattleSkillsProbe] FAIL ' .. tostring(detail)) end
