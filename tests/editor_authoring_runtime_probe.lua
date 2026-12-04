-- Client from formationlobby: authoring values survive renders and map changes; no storage writes.
local l, m = _FormationLobby, _MatchFlowInput
local function await(predicate)
    for _ = 1, 100 do if predicate() then return true end wait(.1) end
    return false
end
local function click(path) l:Ui(path):SendEvent(ButtonClickEvent()) end
local changed = {}
local nameTemplate = l:Ui('Editor/Catalog/Template/MonsterName')
local originalFont = nameTemplate.TextGUIRendererComponent.FontSize
local originalState, originalMessage = m.Snapshot.state, m.Snapshot.reasonCode
local function keepAuthored(entity)
    local transform = entity.UITransformComponent
    local entry = {entity=entity, pos=transform.anchoredPosition, size=transform.RectSize}
    entry.customPos = Vector2(entry.pos.x + 1, entry.pos.y - 1)
    entry.customSize = Vector2(entry.size.x + 2, entry.size.y + 2)
    transform.anchoredPosition, transform.RectSize = entry.customPos, entry.customSize
    table.insert(changed, entry)
end
local function assertAuthored()
    for _, entry in ipairs(changed) do
        local transform = entry.entity.UITransformComponent
        assert(transform.anchoredPosition == entry.customPos and transform.RectSize == entry.customSize,
            entry.entity.Name .. ' authoring geometry was overwritten')
    end
end
local ok, detail = pcall(function()
    assert(await(function() return #(_FormationEditSession.Snapshot.options or {}) > 0 and m._T.panel ~= nil
        and not m._T.pending and not m.Snapshot.busy end), 'catalog and screen ready')
    assert(_UserService.LocalPlayer.CurrentMapName == 'formationlobby', 'start in lobby')
    assert(l:Ui('Lobby').EnabledInHierarchy and not l:Ui('Editor').Enable
        and not l:Ui('EditorControls').Enable and not l:Ui('Editor/Catalog/Template').Enable, 'authoring preview hidden in play')
    assert(#_FormationCatalogCards._T.cards == #_FormationEditSession.Snapshot.options, 'template is excluded from runtime cards')
    for _, path in ipairs({'Status','Retry','ReturnLobby','EditorControls/Status','EditorControls/Retry','EditorControls/Toggle'}) do
        keepAuthored(l:Ui(path))
    end
    assert(not isvalid(m.root:GetChildByName('EditorMatch')), 'the editor has no matchmaking screen')
    for _, screen in ipairs({'Match','BattleMatch'}) do
        local panel = m.root:GetChildByName(screen)
        keepAuthored(panel)
        for _, child in ipairs({'Action','Status'}) do keepAuthored(panel:GetChildByName(child)) end
        assert(not isvalid(panel:GetChildByName('FixedSummary')), screen .. ' has no fixed summary')
    end
    nameTemplate.TextGUIRendererComponent.FontSize = originalFont + 3
    _FormationCatalogCards._T.optionsKey = ''
    _FormationCatalogCards:BuildOptions(_FormationEditSession.Snapshot.options)
    click('Lobby/Edit')
    assert(await(function() return _UserService.LocalPlayer.CurrentMapName == 'formationsim'
        and m._T.panel == nil and not m.root.Enable end), 'matchmaking hidden in the editor on map transition')
    wait(.3)
    for _, card in ipairs(_FormationCatalogCards._T.cards) do
        assert(card.entity:GetChildByName('MonsterName').TextGUIRendererComponent.FontSize == originalFont + 3,
            'generated card inherits authored template font')
    end
    local editorStatus = l:Ui('EditorControls/Status')
    assert(not l:Ui('Status').Enable and not editorStatus.Enable, 'normal editor status is hidden')
    assert(l:Ui('Editor/Roster').TextGUIRendererComponent.Text == '隊伍 ' .. #_FormationEditSession.Draft .. ' / 6', 'roster shows only the count')
    l:Run({{ kind = 'NOTICE', text = '整備測試通知' }})
    assert(editorStatus.EnabledInHierarchy and editorStatus.TextGUIRendererComponent.Text == '整備測試通知', 'editor notice restores the status')
    l:Render()
    assert(not editorStatus.Enable, 'normal redraw hides the notice')
    click('EditorControls/Toggle')
    assert(not l:Ui('Editor').Enable and l:Ui('EditorControls/Toggle').EnabledInHierarchy, 'collapsed panel can be expanded')
    click('EditorControls/Toggle')
    assert(l:Ui('Editor').EnabledInHierarchy and not l:Ui('Editor/Catalog/Template').Enable, 'expand shows generated cards only')
    for _, screen in ipairs({'BattleMatch','Match'}) do
        m:SelectScreen(screen)
        m.Snapshot.state, m.Snapshot.reasonCode = 'RESULT_WIN', ''
        m:Render()
        assert(m._T.panel.Name == screen and m.action == m._T.panel:GetChildByName('Action'), 'action belongs to selected screen')
        assert(m.action.TextGUIRendererComponent.Text == '返回大廳', 'selected action receives state')
        assert(not m.status.Enable and m.status.TextGUIRendererComponent.Text == '', 'normal return status is hidden')
        for _, name in ipairs({'Match','BattleMatch'}) do
            assert(m.root:GetChildByName(name).Enable == (name == screen), 'exactly one screen enabled')
        end
    end
    m.Snapshot.state, m.Snapshot.reasonCode = originalState, originalMessage
    l:Render()
    m:Render()
    assertAuthored()
    click('Editor/Back')
    if l:Ui('ExitConfirm').Enable then click('ExitConfirm/Window/ReturnWithoutSave') end
    assert(await(function() return _UserService.LocalPlayer.CurrentMapName == 'formationlobby'
        and m._T.panel.Name == 'Match' end), 'lobby layout restored on return')
    l:Render()
    assertAuthored()
end)
for _, entry in ipairs(changed) do
    entry.entity.UITransformComponent.anchoredPosition = entry.pos
    entry.entity.UITransformComponent.RectSize = entry.size
end
nameTemplate.TextGUIRendererComponent.FontSize = originalFont
_FormationCatalogCards._T.optionsKey = ''
_FormationCatalogCards:BuildOptions(_FormationEditSession.Snapshot.options)
m.Snapshot.state, m.Snapshot.reasonCode = originalState, originalMessage
m:SelectScreen(m:ScreenFor(_UserService.LocalPlayer.CurrentMapName))
l:Render()
m:Render()
log(ok and '[VRF][EditorAuthoring] PASS preview hidden; authored layout and card fonts retained; screen routing' or '[VRF][EditorAuthoring] FAIL '..tostring(detail))
