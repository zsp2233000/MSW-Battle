-- Maker client, fresh Play on formationlobby. Exercise the renderers without writing saves or joining a match.
local function text(entity) return entity.TextGUIRendererComponent.Text end
local function absent(group, paths)
    for _, path in ipairs(paths) do
        assert(not isvalid(_EntityService:GetEntityByPath('/ui/' .. group .. '/' .. path)), path .. ' still exists')
    end
end
local function checkRemovedNodes()
    absent('FormationGroup', {'Editor/Help', 'Editor/Summary'})
    absent('BattleGroup', {'BattleHud/PhaseHint', 'BattleResultPanel/Window/ResultWin/Description',
        'BattleResultPanel/Window/ResultLose/Description', 'BattleResultPanel/Window/ResultDraw/Description',
        'SkillBar/SlotGroup1/Tag1', 'SkillBar/SlotGroup2/Tag2', 'SkillBar/SlotGroup3/Tag3', 'SkillBar/SlotGroup4/Tag4'})
    absent('WorldMapGroup', {'Overlay/Window/Hint', 'Overlay/Window/Side/Note', 'Overlay/Window/Side/FactionLabel'})
    absent('FactionWarGroup', {'TeamPreview/Window/Note'})
    log('[VRF][TextCleanup] removed UI nodes absent')
end
local function await(predicate)
    for _ = 1, 100 do
        if predicate() then return true end
        wait(0.1)
    end
    return false
end
local function checkEditor()
    local lobby, edit = _FormationLobby, _FormationEditSession
    assert(await(function() return edit:View().writable end), 'formation is ready to edit')
    lobby:Travel('formationsim')
    assert(await(function() return lobby._T.mapName == 'formationsim' and edit:View().writable end), 'editor travel completed')
    local oldSnapshot = edit.Snapshot
    local snapshot = {}
    for key, value in pairs(oldSnapshot) do snapshot[key] = value end
    local function loadState(state)
        snapshot.loadState, snapshot.levelLoadState = state, 'READY'
        edit.Snapshot = snapshot
    end
    local editorOk, editorErr = pcall(function()
        loadState('READY')
        lobby:Render()
        local status = lobby:Ui('EditorControls/Status')
        assert(not status.Enable, 'normal editor status hidden: ' .. text(status))
        assert(text(lobby:Ui('Editor/Roster')) == '隊伍 ' .. #edit.Draft .. ' / 6', 'roster count')
        loadState('LOADING')
        lobby:Render()
        assert(status.Enable, 'loading status visible: map=' .. lobby._T.mapName .. ' load=' .. edit:View().loadState)
        loadState('READY')
        lobby:Run({{kind = 'NOTICE', text = '測試通知'}})
        assert(status.Enable and text(status) == '測試通知', 'notice visible')
        lobby:Render()
        assert(not status.Enable, 'normal redraw hides the notice')
    end)
    edit.Snapshot = oldSnapshot
    lobby:Render()
    assert(editorOk, editorErr)
    log('[VRF][TextCleanup] editor visibility and roster PASS')
end
local function check()
    local battle = _BattleUIController
    assert(text(battle.hud:GetChildByName('PlayerLabel')) == '我方', 'player label')
    assert(text(battle.hud:GetChildByName('EnemyLabel')) == '敵方', 'enemy label')
    local caption = battle.resultWindow:GetChildByName('Caption')
    local oldResult = battle.OwnResult
    local captionOk, captionErr = pcall(function()
        battle.OwnResult = 'LOSE'
        local session = {RequireMatchedFormations = false}
        battle:RenderExperienceResult(session, nil, '', false)
        assert(not caption.Enable, 'plain result caption hidden')
        battle:RenderExperienceResult(session, nil, '', true)
        assert(caption.Enable and text(caption) == '測試結果 · 不計入正式結算', 'test battle caption')
    end)
    battle.OwnResult = oldResult
    caption:SetEnable(false)
    assert(captionOk, captionErr)

    local skills = _PlayerSkillInput
    skills:EnsureParts()
    skills:UpdateAimBanner({mode = 'AIMING', slot = 2}, nil)
    assert(text(skills._T.ui.aimText) == '【技能 2】點擊戰場施放', 'normal aim text')
    skills:UpdateAimBanner({mode = 'AIMING', slot = 2}, {shown = true, valid = false})
    assert(text(skills._T.ui.aimText) == '無法施放：請點擊戰場內可移動區域', 'invalid aim text unchanged')
    skills:UpdateAimBanner({mode = 'IDLE'}, nil)
    log('[VRF][TextCleanup] battle labels, captions and aim PASS')

    local war = _FactionWarUI
    local status = war:Ui('FactionChoice/Window/Status')
    war:ShowEntryControls('正在讀取國戰資料…', false)
    assert(status.Enable and text(status) == '正在讀取國戰資料…', 'entry status visible while loading')
    war:ShowEntryResult('CHOOSE')
    assert(not status.Enable, 'normal faction choice hides status')
    war:ShowEntryResult('SAVE_FAILED')
    assert(status.Enable and text(status) == '陣營儲存未確認，請再試一次。', 'save error visible')
    war:ShowEntryResult('ENTERED')
    local mapUI, mapState = _FactionWarMapUI, _FactionWarMapSession._T.state
    local mode = mapState.mode
    local mapOk, mapErr = pcall(function()
        mapState.mode = 'select'
        mapUI:RenderSelection()
        assert(text(mapUI:Ui('Overlay/Window/Side/Header')) == '選擇進攻目標', 'select header')
        mapState.mode = 'view'
        mapUI:RenderSelection()
        assert(text(mapUI:Ui('Overlay/Window/Side/Header')) == '城鎮兵力', 'browse header')
    end)
    mapState.mode = mode
    mapUI:RenderSelection()
    assert(mapOk, mapErr)
    log('[VRF][TextCleanup] world map and faction choice PASS')
    checkEditor()
end
local rendered, renderError = pcall(check)
local removed, removalError = pcall(checkRemovedNodes)
if not rendered then log_error('[VRF][TextCleanup] render failed: ' .. tostring(renderError)) end
if not removed then log_error('[VRF][TextCleanup] node removal failed: ' .. tostring(removalError)) end
if rendered and removed then log('[VRF][TextCleanup] PASS') else log_error('[VRF][TextCleanup] FAIL one or more checks failed') end
