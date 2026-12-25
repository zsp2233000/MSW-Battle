-- Maker client runtime probe for GM Realtime Trial end-to-end acceptance (#176 / #167).
-- Compose via: node tests/test_battle_probe.cjs realtime [--step=ENTER|ROUND1|ROUND2_3]
--   1. STEP='ENTER'    : From formationlobby or town, click GM panel -> TestBattle.
--   2. STEP='ROUND1'   : Pick 6 cards, verify block/cancel/summon (slot-in-place rotation),
--                        skill aim/cancel/cast (castle immunity), active reinforcements through natural RESULT,
--                        and verify result buttons (同牌組重打 / 重新選牌 / 離開測試戰場).
--   3. STEP='ROUND2_3' : Click 同牌組重打 -> uncontested Round 2 baseline -> natural RESULT ->
--                        click 重新選牌 -> auto-reopen 0/6 -> pick new 6-card deck -> Round 3 -> click 離開測試戰場.
local STEP = 'ROUND1'

local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay(), 'Maker Play only')
    local player = _UserService.LocalPlayer
    assert(isvalid(player), 'local player present')

    if STEP == 'ENTER' then
        local panel = _GMPanel
        assert(panel ~= nil, 'GMPanel logic missing')
        local openBtn = nil
        for _ = 1, 100 do
            openBtn = (isvalid(panel.townButton) and panel.townButton.Entity.EnabledInHierarchy and panel.townButton)
                or (isvalid(panel.lobbyButton) and panel.lobbyButton.Entity.EnabledInHierarchy and panel.lobbyButton)
            if isvalid(openBtn) then break end
            wait(0.05)
        end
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
        log('[VRF][RealtimeProbe] ENTER_PASS map=' .. tostring(player.CurrentMapName))
        return
    end

    local deploy = _TestBattleUI._T._probeDeployHelper
    assert(deploy ~= nil, 'compose with node tests/test_battle_probe.cjs realtime')

    local function textOf(entity)
        return isvalid(entity) and isvalid(entity.TextGUIRendererComponent) and entity.TextGUIRendererComponent.Text or ''
    end
    local function splitHand(handCsv)
        local out = {}
        for id in string.gmatch(handCsv or '', '[^,]+') do table.insert(out, id) end
        return out
    end
    local function realtimeHud()
        local hud = _EntityService:GetEntityByPath('/ui/TestBattleGroup/RealtimeHud')
        assert(isvalid(hud), 'RealtimeHud missing')
        return hud
    end
    local function selectDeckAndStart(ctx, deckIds)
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
        local beforeGen = ctx.battle.SessionGeneration
        deploy.click(startBtn, 'Deployment/Start')
        deploy.await(ctx, 'realtime round active', function()
            return ctx.battle.Realtime == true and ctx.battle.Phase == 'BATTLE'
                and ctx.battle.SessionGeneration > beforeGen
                and realtimeHud().EnabledInHierarchy and ctx.battle.PlayerHand ~= ''
        end, 10)
    end

    if STEP == 'ROUND1' then
        local ctx = deploy.connect({ timeoutSeconds = 10 })
        local battle, ui, rtUi = ctx.battle, ctx.ui, _TestBattleRealtimeHUD

        -- 1. Open deck picker, verify 6-card selection & empty-field start.
        deploy.click(deploy.control(ctx, 'Realtime'), 'Deployment/Realtime')
        deploy.await(ctx, 'deck picker opened', function()
            return textOf(deploy.control(ctx, 'DeckCount')) == '已選 0 / 6'
                and not deploy.control(ctx, 'Left').EnabledInHierarchy
                and not deploy.control(ctx, 'Right').EnabledInHierarchy
        end)
        local deck1 = { 'monster_warrior', 'monster_monkey', 'monster_tank', 'monster_shooter', 'monster_oak_beetle', 'monster_star_pixie' }
        selectDeckAndStart(ctx, deck1)
        local r1Gen = battle.SessionGeneration
        local r1Hand = battle.PlayerHand
        local r1Slots = splitHand(r1Hand)
        assert(#r1Slots == 3 and battle.PlayerCastleHP == 800 and battle.EnemyCastleHP == 800
            and battle.PlayerLeaves == 5 and battle.PlayerAlive == 0 and battle.EnemyAlive == 0,
            'round 1 opening state mismatch')
        log('[VRF][RealtimeProbe] R1_OPEN gen=' .. tostring(r1Gen) .. ' hand=' .. r1Hand .. ' leaves=' .. tostring(battle.PlayerLeaves))

        -- 2. Hand1 selection -> enemy-half click blocked -> Escape cancel -> valid left-half summon (in-place slot 1 rotation).
        local rtHud = realtimeHud()
        local hand1 = rtHud:GetChildByName('Hand1')
        deploy.click(hand1, 'RealtimeHud/Hand1')
        wait(0.1)
        assert(rtUi._T.summon ~= nil, 'Hand1 armed summon')
        local chosenId, chosenCost = rtUi._T.summon.id, rtUi._T.summon.cost
        local seq0, leavesBefore = battle.SummonSequence, battle.PlayerLeaves
        ui:HandleBattlefieldClick(3.5, 0.5)
        wait(0.1)
        assert(rtUi._T.summon ~= nil and rtUi._T.summon.blocked == true, 'enemy half click blocked locally')
        assert(string.find(textOf(rtHud:GetChildByName('Leaves')), '請改選左側地面', 1, true) ~= nil, 'blocked ground hint shown')
        assert(battle.SummonSequence == seq0 and battle.PlayerHand == r1Hand and battle.PlayerLeaves >= leavesBefore,
            'blocked click sent no summon and spent no leaves')
        ui:HandleRightClick({ key = KeyboardKey.Escape })
        wait(0.05)
        assert(rtUi._T.summon == nil and battle.SummonSequence == seq0 and battle.PlayerHand == r1Hand and battle.PlayerLeaves >= leavesBefore,
            'Escape cancel spent no leaves and kept hand')

        deploy.click(hand1, 'RealtimeHud/Hand1')
        wait(0.05)
        local leavesAtClick = battle.PlayerLeaves
        ui:HandleBattlefieldClick(-3.5, 0.5)
        deploy.await(ctx, 'first realtime summon spawned and slot 1 rotated', function()
            return battle.SummonSequence > seq0 and battle.PlayerAlive >= 1 and battle.PlayerHand ~= r1Hand
        end, 6)
        local rotated = splitHand(battle.PlayerHand)
        assert(rotated[1] ~= r1Slots[1] and rotated[2] == r1Slots[2] and rotated[3] == r1Slots[3],
            'summon must rotate slot 1 in place while preserving slots 2 and 3')
        assert(battle.PlayerLeaves <= leavesAtClick - chosenCost + 1,
            'summon must deduct card leaf cost (' .. tostring(chosenCost) .. ')')
        log('[VRF][RealtimeProbe] R1_SUMMON_PASS card=' .. chosenId .. ' cost=' .. tostring(chosenCost)
            .. ' leaves=' .. tostring(battle.PlayerLeaves) .. ' newHand=' .. battle.PlayerHand)

        -- 3. Skill aim, Escape cancel, and confirmed point cast aimed at Enemy Castle (asserts castle immunity & zero hand rotation).
        deploy.await(ctx, 'leaves regenerate for aiming skill cast', function()
            return battle.PlayerLeaves >= 2 or battle.Phase == 'RESULT'
        end, 10)
        assert(battle.Phase == 'BATTLE', 'round ended before skill check')
        local si = _PlayerSkillInput
        local aimSlot = 0
        for s = 1, 4 do
            local v = si._T.views and si._T.views[s]
            if v ~= nil and v.hasSkill and v.aims and v.leafCost > 0 and v.leafCost <= battle.PlayerLeaves then
                aimSlot = s
                break
            end
        end
        assert(aimSlot > 0, 'GM loadout must include an affordable aiming skill for skill verification')
        local sView = si._T.views[aimSlot]
        local sCost = sView.leafCost
        local countBefore = tonumber(sView.count) or 0
        local handBeforeSkill = battle.PlayerHand
        local leavesBeforeSkill = battle.PlayerLeaves
        local enemyCastleBefore = battle.EnemyCastleHP
        si:Cast(aimSlot)
        wait(0.1)
        si:HandleKey({ key = KeyboardKey.Escape })
        wait(0.1)
        assert((tonumber(si._T.views[aimSlot].count) or 0) == countBefore
            and battle.PlayerLeaves >= leavesBeforeSkill and battle.PlayerHand == handBeforeSkill,
            'cancelled skill aim spent nothing')
        si:Cast(aimSlot)
        wait(0.1)
        si:ConfirmWorldPoint(Vector2(battle.EnemyCastleX, battle.CastleY), false)
        deploy.await(ctx, 'skill cast use spent', function()
            return (tonumber(si._T.views[aimSlot].count) or 0) == countBefore - 1 or battle.Phase == 'RESULT'
        end, 4)
        wait(0.6)
        assert(battle.PlayerHand == handBeforeSkill, 'skill cast must not rotate monster hand')
        assert(battle.EnemyCastleHP == enemyCastleBefore, 'player skill must never damage opposing castle')
        log('[VRF][RealtimeProbe] R1_SKILL_PASS slot=' .. tostring(aimSlot) .. ' cost=' .. tostring(sCost)
            .. ' castleHP=' .. tostring(battle.EnemyCastleHP))

        -- 4. Play live Round 1 with active reinforcements until natural RESULT, recording AC5 telemetry.
        local summonSpent = chosenCost
        local skillSpent = sCost
        local firstP, firstE = nil, nil
        local reinforcements = 0
        for _ = 1, 550 do
            if battle.Phase == 'RESULT' then break end
            if firstP == nil and battle.PlayerCastleHP < 800 then firstP = 180 - battle.SecondsLeft end
            if firstE == nil and battle.EnemyCastleHP < 800 then firstE = 180 - battle.SecondsLeft end
            if battle.PlayerLeaves >= 5 and rtUi._T.summon == nil and not rtUi:SummonPending(battle) then
                local threatX, threatY = nil, 0.5
                for _, u in ipairs(ctx.map:GetChildComponentsByTypeName('script.BattleUnit', false) or {}) do
                    if isvalid(u) and u.Faction == 'ENEMY' and not u.IsDead and u.Hp > 0 then
                        local pos = u.Entity.TransformComponent.WorldPosition
                        if threatX == nil or pos.x < threatX then threatX, threatY = pos.x, pos.y end
                    end
                end
                local deployX = threatX ~= nil and math.max(-5.8, math.min(-0.3, threatX - 1.0)) or -2.5
                local deployY = math.max(-4.0, math.min(4.0, threatY))
                for idx = 1, 3 do
                    local opt = rtUi._T.handOptions and rtUi._T.handOptions[idx]
                    if opt ~= nil and opt.cost <= battle.PlayerLeaves then
                        local card = rtHud:GetChildByName('Hand' .. tostring(idx))
                        if isvalid(card) and card.EnabledInHierarchy then
                            local seq, prevHand = battle.SummonSequence, battle.PlayerHand
                            deploy.click(card, 'Hand' .. tostring(idx))
                            wait(0.05)
                            ui:HandleBattlefieldClick(deployX, deployY)
                            wait(0.25)
                            if battle.SummonSequence > seq and battle.PlayerHand ~= prevHand then
                                summonSpent = summonSpent + opt.cost
                                reinforcements = reinforcements + 1
                            else
                                ui:HandleRightClick({ key = KeyboardKey.Escape })
                            end
                            break
                        end
                    end
                end
            end
            wait(0.2)
        end
        local repBtn = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Hud/Replay')
        local edBtn = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Hud/Edit')
        local lvBtn = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Hud/Leave')
        deploy.await(ctx, 'R1 result screen visible', function()
            return battle.Phase == 'RESULT' and _BattleUIController.OwnResult ~= ''
                and isvalid(repBtn) and repBtn.EnabledInHierarchy and repBtn.ButtonComponent.Enable
                and isvalid(edBtn) and edBtn.EnabledInHierarchy and edBtn.ButtonComponent.Enable
        end, 10)
        assert(textOf(repBtn) == '同牌組重打' and textOf(edBtn) == '重新選牌' and textOf(lvBtn) == '離開測試戰場',
            'result button labels mismatch')
        assert(textOf(_BattleUIController.resultPlayerCount) == (tostring(battle.PlayerCastleHP) .. ' / ' .. tostring(battle.CastleMaxHP)),
            'realtime result player stat must show castle HP: ' .. textOf(_BattleUIController.resultPlayerCount))
        assert(textOf(_BattleUIController.resultEnemyCount) == (tostring(battle.EnemyCastleHP) .. ' / ' .. tostring(battle.CastleMaxHP)),
            'realtime result enemy stat must show castle HP: ' .. textOf(_BattleUIController.resultEnemyCount))
        local drawReason = battle.Result == 'DRAW'
            and ((battle.PlayerCastleHP <= 0 and battle.EnemyCastleHP <= 0) and '同批雙破' or '180秒時限到期') or '無'
        log('[VRF][RealtimeProbe] R1_PASS gen=' .. tostring(r1Gen) .. ' hand=' .. r1Hand
            .. ' firstP=' .. tostring(firstP or '無') .. ' firstE=' .. tostring(firstE or '無')
            .. ' summonLeaves=' .. tostring(summonSpent) .. ' skillLeaves=' .. tostring(skillSpent)
            .. ' reinforcements=' .. tostring(reinforcements)
            .. ' finish=' .. tostring(180 - battle.SecondsLeft) .. 's result=' .. battle.Result
            .. ' drawReason=' .. drawReason .. ' castles=' .. tostring(battle.PlayerCastleHP) .. '/' .. tostring(battle.EnemyCastleHP))
        return
    end

    if STEP == 'ROUND2_3' then
        assert(player.CurrentMapName == 'testbattle', 'run ROUND2_3 inside testbattle after ROUND1 result')
        local map = player.CurrentMap
        local battle = map:GetComponent('script.BattleSession')
        local room = map:GetComponent('script.TestBattleRoom')
        local ctx = { player = player, map = map, battle = battle, room = room, ui = _TestBattleUI, dock = nil, timeoutSeconds = 10, tolerance = 0.15 }
        local repBtn = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Hud/Replay')
        local edBtn = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Hud/Edit')
        local lvBtn = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Hud/Leave')

        -- 1. Click 同牌組重打 -> clean Round 2 -> observe uncontested baseline to natural RESULT.
        local r1Gen = battle.SessionGeneration
        deploy.click(repBtn, 'Hud/Replay')
        deploy.await(ctx, 'round 2 active', function()
            return battle.Realtime and battle.Phase == 'BATTLE' and battle.SessionGeneration == r1Gen + 1
                and battle.PlayerCastleHP == 800 and battle.EnemyCastleHP == 800
                and battle.PlayerLeaves == 5 and battle.PlayerAlive == 0 and battle.EnemyAlive == 0
        end, 8)
        local r2Gen, r2Hand = battle.SessionGeneration, battle.PlayerHand
        local firstP = nil
        for _ = 1, 350 do
            if battle.Phase == 'RESULT' then break end
            if firstP == nil and battle.PlayerCastleHP < 800 then firstP = 180 - battle.SecondsLeft end
            wait(0.2)
        end
        deploy.await(ctx, 'R2 result screen visible', function()
            return battle.Phase == 'RESULT' and _BattleUIController.OwnResult ~= ''
                and isvalid(edBtn) and edBtn.EnabledInHierarchy and edBtn.ButtonComponent.Enable
        end, 10)
        log('[VRF][RealtimeProbe] R2_PASS gen=' .. tostring(r2Gen) .. ' hand=' .. r2Hand
            .. ' firstP=' .. tostring(firstP or '無') .. ' firstE=無 summonLeaves=0 skillLeaves=0'
            .. ' finish=' .. tostring(180 - battle.SecondsLeft) .. 's result=' .. battle.Result
            .. ' drawReason=' .. (battle.Result == 'DRAW' and '180秒時限到期' or '無')
            .. ' castles=' .. tostring(battle.PlayerCastleHP) .. '/' .. tostring(battle.EnemyCastleHP))

        -- 2. Click 重新選牌 -> auto-reopens deck picker at 0/6 -> pick new 6-card deck -> start Round 3.
        deploy.click(edBtn, 'Hud/Edit')
        deploy.await(ctx, 'deck picker auto-reopened at 0/6', function()
            local dock = _EntityService:GetEntityByPath('/ui/TestBattleGroup/Deployment')
            if not (battle.Phase == 'DEPLOYMENT' and not battle.Realtime and isvalid(dock) and dock.EnabledInHierarchy) then return false end
            ctx.dock = dock
            return textOf(dock:GetChildByName('DeckCount')) == '已選 0 / 6'
        end, 8)
        local deck2 = { 'monster_sun_pixie', 'monster_moon_pixie', 'monster_metal_beetle', 'monster_dark_centaur', 'monster_warrior', 'monster_tank' }
        selectDeckAndStart(ctx, deck2)
        assert(battle.PlayerCastleHP == 800 and battle.EnemyCastleHP == 800
            and battle.PlayerLeaves == 5 and battle.PlayerAlive == 0 and battle.EnemyAlive == 0,
            'round 3 opening state mismatch')
        log('[VRF][RealtimeProbe] R3_OPEN gen=' .. tostring(battle.SessionGeneration) .. ' hand=' .. battle.PlayerHand)

        -- 3. Click 離開測試戰場 -> return cleanly to origin map.
        deploy.click(lvBtn, 'Hud/Leave')
        deploy.await(ctx, 'returned to origin map', function() return player.CurrentMapName ~= 'testbattle' end, 10)
        log('[VRF][RealtimeProbe] LEAVE_PASS map=' .. tostring(player.CurrentMapName))
        return
    end

    error('unknown STEP: ' .. tostring(STEP))
end)

if not ok then
    log_error('[VRF][RealtimeProbe] FAIL ' .. tostring(detail))
end
