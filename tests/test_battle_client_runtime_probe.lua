-- client (Maker only). Set STEP = "LOBBY" in lobby/town before clicking TestBattle,
-- then STEP = "BATTLE" once inside testbattle (before clicking Hud/Leave).
local STEP = 'LOBBY'

local function await(predicate)
    for _ = 1, 100 do
        if predicate() then return true end
        wait(0.05)
    end
    return predicate()
end

local function click(button)
    button.Entity:SendEvent(ButtonClickEvent())
end

local ok, detail = pcall(function()
    local gm = _GMPanel
    local tbUi = _TestBattleUI
    if STEP == 'LOBBY' then
        assert(await(function() return isvalid(gm.lobbyButton) and gm.lobbyButton.Enable end), 'GM lobby entry ready')
        assert(not tbUi.hud.EnabledInHierarchy, 'TestBattle HUD stays hidden in lobby')

        -- Synthetic non-GM identity denial hides entry; real identity check restores it
        local deniedReq = gm:RequestIdentity()
        gm:Observe(deniedReq, 'IDENTITY', { status = 'FORBIDDEN' })
        assert(await(function() return not gm.lobbyButton.Entity.EnabledInHierarchy end), 'non-GM hides GM panel entry')

        gm:RequestIdentity()
        assert(await(function() return gm.lobbyButton.Entity.EnabledInHierarchy and gm.lobbyButton.Enable end), 'GM identity restores entry')
        click(gm.lobbyButton)
        assert(await(function() return gm.panel.EnabledInHierarchy and isvalid(gm.testBattleButton) and gm.testBattleButton.Enable end), 'GM panel TestBattle button enabled')
        gm:Close()
        log('[VRF][TestBattleClientProbe] LOBBY_PASS')
    elseif STEP == 'BATTLE' then
        local player = _UserService.LocalPlayer
        assert(await(function() return isvalid(player) and player.CurrentMapName == 'testbattle' end), 'local player is inside testbattle')
        assert(await(function() return isvalid(tbUi.hud) and tbUi.hud.EnabledInHierarchy and isvalid(tbUi.leaveButton) and tbUi.leaveButton.Enable end), 'TestBattle leave HUD active')
        assert(string.find(tbUi.statusText.Text, '測試戰場', 1, true) ~= nil, 'status label names 測試戰場')
        assert(not _FormationLobby.root.EnabledInHierarchy, 'FormationGroup hidden in testbattle')
        assert(not _MatchFlowInput.root.EnabledInHierarchy, 'MatchGroup hidden in testbattle')
        assert(not _PlayerSkillInput.skillBar.EnabledInHierarchy, 'SkillBar hidden in testbattle')
        log('[VRF][TestBattleClientProbe] BATTLE_PASS')
    else
        error('unknown STEP=' .. tostring(STEP))
    end
end)

if not ok then
    log_error('[VRF][TestBattleClientProbe] FAIL ' .. tostring(detail))
end
