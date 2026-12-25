-- Maker client runtime probe for GM Realtime Trial end-to-end acceptance (#176 / #167).
-- Compose via: node tests/test_battle_probe.cjs realtime [--step=ENTER|PLAY]
-- Run STEP='ENTER' from formationlobby or town (with GM panel available), then STEP='PLAY' inside testbattle.
-- Drives only authored UI controls (TestBattleUI, PlayerSkillInput) and records observable round telemetry.
local STEP = 'PLAY'

local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay(), 'Maker Play only')
    local player = _UserService.LocalPlayer
    assert(isvalid(player), 'local player present')

    if STEP == 'ENTER' then
        local panel = _GMPanel
        assert(panel ~= nil, 'GMPanel logic missing')
        local openBtn = (isvalid(panel.townButton) and panel.townButton.Entity.EnabledInHierarchy and panel.townButton)
            or (isvalid(panel.lobbyButton) and panel.lobbyButton.Entity.EnabledInHierarchy and panel.lobbyButton)
        assert(isvalid(openBtn), 'GM panel entry button not visible on map=' .. tostring(player.CurrentMapName))
        openBtn.Entity:SendEvent(ButtonClickEvent())
        for _ = 1, 80 do
            if isvalid(panel.testBattleButton) and panel.testBattleButton.Entity.EnabledInHierarchy and panel.testBattleButton.Enable then break end
            wait(0.05)
        end
        assert(isvalid(panel.testBattleButton) and panel.testBattleButton.Entity.EnabledInHierarchy and panel.testBattleButton.Enable,
            'GM TestBattle entry button unavailable')
        panel.testBattleButton.Entity:SendEvent(ButtonClickEvent())
        for _ = 1, 200 do
            if player.CurrentMapName == 'testbattle' then break end
            wait(0.05)
        end
        assert(player.CurrentMapName == 'testbattle', 'did not warp into testbattle')
        log('[VRF][RealtimeProbe] ENTER_PASS origin=' .. tostring(player.CurrentMapName))
        return
    end

    local deploy = _TestBattleUI._T._probeDeployHelper
    assert(deploy ~= nil, 'compose with node tests/test_battle_probe.cjs realtime')
    local ctx = deploy.connect({ timeoutSeconds = 10 })
    local battle, room, ui = ctx.battle, ctx.room, ctx.ui

    local function realtimeHud()
        local hud = _EntityService:GetEntityByPath('/ui/TestBattleGroup/RealtimeHud')
        assert(isvalid(hud), 'RealtimeHud missing')
        return hud
    end
    local function textOf(entity)
        return isvalid(entity) and isvalid(entity.TextGUIRendererComponent) and entity.TextGUIRendererComponent.Text or ''
    end
    local function selectDeckAndStart(deckIds)
        local startBtn = deploy.control(ctx, 'Start')
        for index, monsterId in ipairs(deckIds) do
            local card = deploy.findCard(ctx, monsterId)
            assert(isvalid(card), 'deck card missing: ' .. monsterId)
            deploy.click(card, 'DeckCard(' .. monsterId .. ')')
            deploy.await(ctx, 'deck count ' .. tostring(index), function()
                return textOf(deploy.control(ctx, 'DeckCount')) == ('已選 ' .. tostring(index) .. ' / 6')
            end)
            if index < 6 then
                assert(not startBtn.ButtonComponent.Enable, 'Start must stay disabled at ' .. tostring(index) .. '/6')
            end
        end
        assert(startBtn.ButtonComponent.Enable, 'Start must enable at 6/6')
        local beforeGen = battle.SessionGeneration
        deploy.click(startBtn, 'Deployment/Start')
        deploy.await(ctx, 'realtime round active', function()
            return battle.Realtime == true and battle.Phase == 'BATTLE' and battle.SessionGeneration > beforeGen
                and realtimeHud().EnabledInHierarchy and battle.PlayerHand ~= ''
        end, 10)
    end

    -- 1. Open realtime deck picker from deployment, verify 6-card selection & empty-field start.
    deploy.click(deploy.control(ctx, 'Realtime'), 'Deployment/Realtime')
    deploy.await(ctx, 'deck picker opened', function()
        return textOf(deploy.control(ctx, 'DeckCount')) == '已選 0 / 6'
            and not deploy.control(ctx, 'Left').EnabledInHierarchy
            and not deploy.control(ctx, 'Right').EnabledInHierarchy
    end)
    local deck1 = { 'monster_warrior', 'monster_monkey', 'monster_tank', 'monster_shooter', 'monster_oak_beetle', 'monster_star_pixie' }
    selectDeckAndStart(deck1)
    local r1Gen = battle.SessionGeneration
    local r1Hand = battle.PlayerHand
    assert(battle.PlayerCastleHP == 800 and battle.EnemyCastleHP == 800 and battle.PlayerLeaves == 5
        and battle.PlayerAlive == 0 and battle.EnemyAlive == 0,
        'round 1 opening state mismatch')
    log('[VRF][RealtimeProbe] ROUND1_START gen=' .. tostring(r1Gen) .. ' hand=' .. r1Hand .. ' leaves=' .. tostring(battle.PlayerLeaves))

    -- 2. Test card selection, right-half block hint, Escape cancel (zero spend/rotation), and valid left-half summon.
    local rtHud = realtimeHud()
    local hand1 = rtHud:GetChildByName('Hand1')
    deploy.click(hand1, 'RealtimeHud/Hand1')
    wait(0.1)
    assert(ui._T.summon ~= nil, 'Hand1 armed summon')
    local chosenId = ui._T.summon.id
    local chosenCost = ui._T.summon.cost
    local leavesBefore = battle.PlayerLeaves
    -- Click enemy half: must block locally and show hint without spending or rotating.
    ui:HandleBattlefieldClick(3.5, 0.5)
    wait(0.1)
    assert(ui._T.summon ~= nil and ui._T.summon.blocked == true, 'enemy half click blocked locally')
    assert(string.find(textOf(rtHud:GetChildByName('Leaves')), '請改選左側地面', 1, true) ~= nil, 'blocked ground hint shown')
    assert(battle.PlayerHand == r1Hand and battle.PlayerLeaves == leavesBefore, 'blocked click spent nothing')
    -- Cancel summon via CancelSummon (same path as Escape/Mouse1).
    ui:CancelSummon()
    wait(0.05)
    assert(ui._T.summon == nil and battle.PlayerHand == r1Hand and battle.PlayerLeaves == leavesBefore, 'cancel summon spent nothing')

    -- Re-arm Hand1 and click valid left-half walkable ground (-3.5, 0.5) -> real spawn, leaf spend, slot-1 rotation!
    deploy.click(hand1, 'RealtimeHud/Hand1')
    wait(0.05)
    local seqBefore = battle.SummonSequence
    ui:HandleBattlefieldClick(-3.5, 0.5)
    deploy.await(ctx, 'first realtime summon spawned and hand rotated', function()
        return battle.SummonSequence > seqBefore and battle.PlayerAlive >= 1 and battle.PlayerHand ~= r1Hand
    end, 6)
    log('[VRF][RealtimeProbe] SUMMON_PASS card=' .. chosenId .. ' cost=' .. tostring(chosenCost)
        .. ' leavesNow=' .. tostring(battle.PlayerLeaves) .. ' newHand=' .. battle.PlayerHand)

    -- 3. Test skill aiming, cancel, and point-skill cast sharing leaves (wait until leaves >= 2).
    deploy.await(ctx, 'leaves regenerate for skill cast', function()
        return battle.PlayerLeaves >= 2 or battle.Phase == 'RESULT'
    end, 10)
    if battle.Phase == 'BATTLE' then
        -- Aim slot 4 (or first aiming slot available), cancel, then cast on battlefield.
        local skillInput = _PlayerSkillInput
        local aimSlot = 0
        for s = 1, 4 do
            local v = skillInput._T.views and skillInput._T.views[s]
            if v ~= nil and v.hasSkill and v.aims and v.leafCost > 0 and v.leafCost <= battle.PlayerLeaves then
                aimSlot = s
                break
            end
        end
        if aimSlot > 0 then
            local handBeforeSkill = battle.PlayerHand
            local leavesBeforeSkill = battle.PlayerLeaves
            skillInput:Cast(aimSlot)
            wait(0.1)
            skillInput:CancelAiming()
            wait(0.1)
            assert(battle.PlayerLeaves == leavesBeforeSkill and battle.PlayerHand == handBeforeSkill, 'cancelled skill aim spent nothing')
            skillInput:Cast(aimSlot)
            wait(0.1)
            skillInput:ConfirmWorldPoint(Vector2(2.0, 0.5), false)
            deploy.await(ctx, 'realtime skill spend confirmed', function()
                return battle.PlayerLeaves < leavesBeforeSkill or battle.Phase == 'RESULT'
            end, 4)
            assert(battle.PlayerHand == handBeforeSkill, 'skill cast did not rotate monster hand')
            log('[VRF][RealtimeProbe] SKILL_PASS slot=' .. tostring(aimSlot) .. ' leavesNow=' .. tostring(battle.PlayerLeaves))
        end
    end

    -- 4. Wait for live computer summons & combat observations (at least 1 computer summon + unit movement).
    deploy.await(ctx, 'computer deploys at least one unit', function()
        return battle.EnemyAlive >= 1 or battle.Phase == 'RESULT'
    end, 8)
    log('[VRF][RealtimeProbe] LIVE_COMBAT playerAlive=' .. tostring(battle.PlayerAlive)
        .. ' enemyAlive=' .. tostring(battle.EnemyAlive)
        .. ' castles=' .. tostring(battle.PlayerCastleHP) .. '/' .. tostring(battle.EnemyCastleHP)
        .. ' secLeft=' .. tostring(battle.SecondsLeft))
    log('[VRF][RealtimeProbe] PLAY_INTERACTION_PASS gen=' .. tostring(r1Gen))
end)

if not ok then
    log_error('[VRF][RealtimeProbe] FAIL ' .. tostring(detail))
end
