local catalog = _PlayerSkillCatalog
local loadout = _PlayerSkillLoadout
local fifth = copyRow(SHIPPED.rows[1], {SkillId = 'fixture_fifth', Slot = '', DisplayName = '測試第五招'})
local rows = {}
for _, row in ipairs(SHIPPED.rows) do table.insert(rows, row) end
table.insert(rows, fifth)
_ResourceService = {
    GetTypeAndWait = function(_, ruid)
        for _, row in ipairs(rows) do
            if ruid == row.CastSoundRUID then return ResourceType.AudioClip end
        end
        return ResourceType.AnimationClip
    end,
    LoadAnimationClipAndWait = function()
        local frames = {}
        for i = 1, 30 do frames[i] = { Delay = 0.05 } end
        return { Frames = { ToTable = function() return frames end } }
    end,
}
catalog:OnInitialize()
assert(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), catalog.ErrorMessage)
assert(catalog:GetSkill('fixture_fifth').DisplayName == '測試第五招')
assert(catalog:GetSkillBySlot(4).SkillId == 'skill_point_damage')
assert(catalog:GetSkillBySlot(5) == nil)
local saved, reads, writes, pending = {}, 0, 0, nil
local readError, writeError = 0, 0
local mayCommit, lateCommit = false, nil
local storageAlerts = 0
log_warning = function(message)
    if string.find(message, '1000005', 1, true) then storageAlerts = storageAlerts + 1 end
end
local function endStorageCooldown()
    _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 16
end
_FormationStorage = {
    Read = function(_, profile, key, complete)
        reads = reads + 1
        local raw = saved[profile]
        complete(readError ~= 0 and readError or (raw and 0 or 1000002), key, raw)
    end,
    Swap = function(_, profile, key, expected, raw, complete)
        assert(pending == nil, 'concurrent save on this test profile')
        writes = writes + 1
        pending = function()
            local code = writeError
            local commit = function()
                assert((saved[profile] or '') == expected)
                saved[profile] = raw
            end
            if code == 0 then commit() end
            if mayCommit then lateCommit = commit end
            complete(code, mayCommit)
        end
    end,
}
local function finish()
    local complete = assert(pending)
    pending = nil
    complete()
end
local a = { CurrentMapName = 'formationlobby', CurrentMap = { GetComponent = function() return catalog end }, PlayerComponent = { ProfileCode = 'A' } }
local b = { CurrentMapName = 'formationlobby', CurrentMap = a.CurrentMap, PlayerComponent = { ProfileCode = 'B' } }
local online = { alice = a, bob = b }
_UserService = { GetUserEntityByUserId = function(_, id) return online[id] end }
local inbox = {}
local decode = function(raw) return raw ~= '' and table.concat(loadout:Decode(raw), ',') or nil end
loadout.ReceiveOpen = function(_, seq, slots, definitions, message, user)
    inbox[user] = { slots = decode(slots), definitions = definitions, message = message, seq = seq }
end
loadout.ReceiveDrop = function(_, seq, slots, message, reload, user)
    inbox[user] = { slots = decode(slots), message = message, seq = seq, reload = reload }
end
local default = 'skill_field_damage,skill_point_stun,skill_point_knockback,skill_point_damage'
local function open(user, seq)
    senderUserId = user
    loadout:RequestOpen(seq)
    return inbox[user]
end
local function drop(user, seq, id, slot)
    senderUserId = user
    local previous = inbox[user]
    loadout:RequestDrop(seq, previous.slots and previous.seq or -previous.seq, id, slot)
    return inbox[user]
end
assert(open('alice', 1).slots == default)
assert(string.find(inbox.alice.definitions, '測試第五招', 1, true))
assert(open('bob', 1).slots == default)
assert(drop('alice', 2, 'unreleased', 1).slots == nil)
assert(drop('alice', 3, 'fixture_fifth', 5).slots == nil)
assert(drop('alice', 4, 'fixture_fifth', -1).slots == nil)
assert(drop('alice', 5, 'skill_field_damage', 1).slots == nil)
assert(writes == 0, 'invalid and same-position operations do not save')
drop('alice', 6, 'skill_point_stun', 1)
assert(drop('alice', 7, 'fixture_fifth', 1).slots == nil, 'same player cannot begin another write')
finish()
assert(inbox.alice.slots == 'skill_point_stun,,skill_point_knockback,skill_point_damage', 'replacement clears the original slot without swapping')
drop('alice', 7, 'skill_point_stun', 2)
finish()
drop('alice', 8, 'fixture_fifth', 1)
finish()
assert(inbox.alice.slots == 'fixture_fifth,skill_point_stun,skill_point_knockback,skill_point_damage')
assert(inbox.bob.slots == default, 'only the requester gets the changed configuration')
loadout:HandleUserLeave({ UserId = 'alice' })
assert(open('alice', 1).slots == 'fixture_fifth,skill_point_stun,skill_point_knockback,skill_point_damage')
writeError = 1000005
drop('alice', 2, 'fixture_fifth', 0)
finish()
assert(inbox.alice.slots == nil and string.find(inbox.alice.message, '1000005'))
writeError = 0
local readsAtLimit, writesAtLimit = reads, writes
drop('alice', 3, 'fixture_fifth', 0)
assert(pending == nil and writes == writesAtLimit, 'Credit exhaustion throttles writes')
assert(open('alice', 4).slots == nil and reads == readsAtLimit, 'Credit exhaustion throttles reloads')
assert(storageAlerts == 1, 'one alert while Credit is exhausted')
endStorageCooldown()
assert(open('alice', 5).slots == 'fixture_fifth,skill_point_stun,skill_point_knockback,skill_point_damage')
local shipped = { rows[1], rows[2], rows[3], rows[4] }
assert(catalog:LoadFrom(dataset(SHIPPED.columns, shipped)))
assert(drop('alice', 6, 'fixture_fifth', 0).reload, 'a stale open catalog cannot change slots')
open('alice', 7)
finish()
local retired = inbox.alice
assert(retired.slots == ',skill_point_stun,skill_point_knockback,skill_point_damage')
assert(string.find(retired.message, '鍵位 1', 1, true))
assert(catalog:LoadFrom(dataset(SHIPPED.columns, rows)))
assert(open('alice', 8).slots == ',skill_point_stun,skill_point_knockback,skill_point_damage', 'republishing does not restore a retired placement')
-- Clear two keys, move an equipped skill into an empty key, then unload the remaining skills.
drop('alice', 9, 'skill_point_damage', 0); finish()
drop('alice', 10, 'skill_point_stun', 1); finish()
assert(inbox.alice.slots == 'skill_point_stun,,skill_point_knockback,')
drop('alice', 11, 'skill_point_stun', 0); finish()
drop('alice', 12, 'skill_point_knockback', 0); finish()
loadout:HandleUserLeave({ UserId = 'alice' })
assert(open('alice', 1).slots == ',,,', 'stored all-empty is not a missing key on relogin')
assert(open('bob', 2).slots == default, 'other profile still has defaults')
readError = 1000004
assert(open('bob', 3).slots == nil, 'a failed read does not allow default edits')
readError = 0
assert(open('bob', 4).slots == default)
saved.B = 'bad payload'
assert(open('bob', 5).slots == nil, 'corrupt save does not become defaults')

-- Drive gestures through the client, observe rendered slots and an isolated profile on reopen.
local ui = _PlayerSkillManagement
local nodes = {}
local function node(path, x)
    nodes[path] = { UITransformComponent = { x = x or -100, RectSize = Vector2(2, 2), Pivot = Vector2(0.5, 0.5) },
        TextGUIRendererComponent = {}, SpriteGUIRendererComponent = {},
        SetEnable = function(n, value) n.Enable = value end }
    return nodes[path]
end
for i = 1, 4 do
    node('Window/Slot' .. i, i * 10)
    node('Window/Library/Row' .. i, 100 + i * 10)
end
_EntityService = { GetEntityByPath = function(_, path) return nodes[path:match('/Overlay/(.*)')] end }
_UILogic = { ScreenToLocalUIPosition = function(_, p, frame) return Vector2(p.x - frame.x, p.y) end }
_InputService = { GetCursorPosition = function() return Vector2(20, 0) end, ConnectEvent = function() end }
KeyboardKey = { Escape = 27, Mouse1 = 324 }
DataRef = function(ruid) return ruid end
local vector = { __add = function(p, q) return Vector2(p.x + q.x, p.y + q.y) end }
Vector2 = function(x, y) return setmetatable({ x = x, y = y }, vector) end
ui.overlay = node('Overlay', 0)
ui.openButton = nil
ui:OnBeginPlay()
node('Ghost'); node('Ghost/Icon'); node('Ghost/Name'); node('Window/Status')
for i = 1, 4 do node('Window/Slot' .. i .. '/Name') end
_UserService.LocalPlayer = a
senderUserId = 'alice'
loadout:HandleUserLeave({ UserId = 'alice' })
saved.A = nil
loadout.ReceiveOpen = function(_, seq, slots, definitions, message) ui:ReceiveOpen(seq, slots, definitions, message) end
local lastDropReply
local oldReply, deferReply, deferredReply
loadout.ReceiveDrop = function(_, seq, slots, message, reload)
    lastDropReply = { seq = seq, slots = slots, message = message, reload = reload }
    oldReply = function() ui:ReceiveDrop(seq, slots, message, reload) end
    if deferReply then deferredReply = oldReply else oldReply() end
end
local realRequestState = loadout.RequestState
loadout.RequestState = function(self) return realRequestState(self) end
loadout.ReceiveState = function(_, state) ui:ReceiveServerState(state) end
local function gesture(from, to)
    ui:Grab(1, Vector2(from, 0))
    ui:Release(1, Vector2(to or from, 0))
end
local function rendered(slot) return nodes['Window/Slot' .. slot .. '/Name'].TextGUIRendererComponent.Text end
local function ghost() return nodes.Ghost.Enable and nodes['Ghost/Name'].TextGUIRendererComponent.Text or nil end
ui:Open()
local names = { rendered(1), rendered(2), rendered(3), rendered(4) }
local before = writes
gesture(10, 20)
assert(rendered(1) == '空鍵位' and rendered(2) == names[1] and ghost() == names[2])
gesture(80)
assert(ghost() == names[2] and writes == before + 1, 'blank click neither places nor saves')
gesture(30)
assert(rendered(3) == names[2] and ghost() == names[3] and writes == before + 1, 'next placement works before the first save reply')
finish()
assert(writes == before + 2 and ghost() == names[3], 'first acknowledgement starts the second save without changing the held skill')
local repeatFirstReply = oldReply
gesture(10)
assert(rendered(1) == names[3] and ghost() == nil, 'an empty slot accepts the held skill with one click')
repeatFirstReply()
assert(rendered(1) == names[3], 'a stale reply cannot undo later preview')
writeError = 1000005
finish()
writeError = 0
assert(rendered(1) == '空鍵位' and rendered(2) == names[1] and rendered(3) == names[3] and ghost() == nil)
assert(string.find(nodes['Window/Status'].TextGUIRendererComponent.Text, '1000005'))
assert(pending == nil and writes == before + 2, 'a failed save discards dependent moves')
endStorageCooldown()
gesture(20, 30)
ui:HandleKey({ key = KeyboardKey.Mouse1 })
assert(ghost() == nil and ui.overlay.Enable and writes == before + 3)
finish()
gesture(30, 40)
ui:HandleKey({ key = KeyboardKey.Escape })
assert(ghost() == nil and ui.overlay.Enable and writes == before + 4)
ui:HandleKey({ key = KeyboardKey.Escape })
assert(not ui.overlay.Enable)
finish()
ui:Open()
assert(rendered(1) == '空鍵位' and rendered(2) == '空鍵位' and rendered(3) == '空鍵位' and rendered(4) == names[1])

-- Both placements reach storage even if the first acknowledgement has not been delivered.
gesture(120, 40)
gesture(10)
deferReply = true
finish()
local firstReply = deferredReply
deferReply = false
finish()
firstReply()
assert(rendered(1) == names[1] and rendered(4) == names[2] and ghost() == nil)
assert(nodes['Window/Status'].TextGUIRendererComponent.Text == '已儲存')

-- Once admitted, queued writes keep saving across a map departure without the old UI.
gesture(40, 10)
gesture(20)
a.CurrentMapName = 'nanzih'
ui:OnUpdate(0)
assert(not ui.overlay.Enable)
finish(); finish()
a.CurrentMapName = 'formationlobby'
ui:Open()
assert(rendered(1) == names[2] and rendered(2) == names[1] and rendered(4) == '空鍵位')

-- ReadConfirmed reads entry-time loadouts without writing defaults or mutating retired entries.
local confirmed, confirmErr
local function readConfirmed(profile)
    confirmed, confirmErr = nil, nil
    loadout:ReadConfirmed(profile, function(slots, err)
        confirmed, confirmErr = slots, err
    end)
    return confirmed, confirmErr
end
local beforeReads = writes
assert(not loadout:IsBusyForUser('alice') and not loadout:IsBusyForUser('nobody'))
local cSlots = assert(readConfirmed('C'))
assert(table.concat(cSlots, ',') == default and writes == beforeReads, 'missing key reads defaults without writing')
saved.C = loadout:Encode({ '', '', '', '' })
assert(table.concat(assert(readConfirmed('C')), ',') == ',,,' and writes == beforeReads, 'all-empty save reads empty without fallback')
readError = 1000004
assert(readConfirmed('C') == nil and confirmErr ~= '' and confirmErr ~= nil, 'failed read refuses defaults')
readError = 0
saved.C = 'corrupt'
assert(readConfirmed('C') == nil and confirmErr ~= '' and confirmErr ~= nil, 'corrupt save refuses defaults')
saved.C = '1\tretired_skill\t\tskill_point_stun\t'
local retiredRead = assert(readConfirmed('C'))
assert(table.concat(retiredRead, ',') == 'retired_skill,,skill_point_stun,' and saved.C == '1\tretired_skill\t\tskill_point_stun\t' and writes == beforeReads, 'retired skill is left untouched in storage')

ui:Open()
assert(not loadout:IsBusyForUser('alice') and ui:MatchBlockState() == '')
gesture(10, 30)
assert(loadout:IsBusyForUser('alice') and ui:MatchBlockState() == 'SAVING', 'in-flight lobby save reports busy')
finish()
assert(not loadout:IsBusyForUser('alice') and ui:MatchBlockState() == '', 'confirmed save clears busy state')
local lateName = rendered(3)
writeError, mayCommit = 1000004, true
gesture(30, 40)
finish()
assert(loadout:IsBusyForUser('alice') and ui:MatchBlockState() == 'UNCONFIRMED', 'native timeout remains unconfirmed')
assert(readConfirmed('A') == nil, 'entry cannot snapshot an uncertain profile')
writeError, mayCommit, readError = 0, false, 1000004
ui:Load()
assert(loadout:IsBusyForUser('alice') and ui:MatchBlockState() == 'UNCONFIRMED', 'failed reload does not release the gate')
readError = 0
ui:Load()
assert(loadout:IsBusyForUser('alice') and ui:MatchBlockState() == 'UNCONFIRMED', 'reading the old bytes does not rule out a late write')
assert(lateCommit); lateCommit(); lateCommit = nil
ui:Load()
assert(not loadout:IsBusyForUser('alice') and ui:MatchBlockState() == '', 'reading the exact late commit unblocks entry')
assert(rendered(4) == lateName, 'the editor is loaded from the newly confirmed write')

-- Queue/battle lock disables editing UI and rejects RequestDrop on server, then re-enables clean edits on unlock.
local matchLocked = true
_MatchFlowInput = { AllowsFormationActions = function() return not matchLocked end }
_MatchFlow = { IsBusyForUser = function() return matchLocked end }
_FormationHandoff = { IsLocked = function() return matchLocked end, IsLockedForUser = function() return matchLocked end }
ui.openButton = node('OpenBtn', 0)
ui.openButton.ButtonComponent = { Enable = true }
ui:OnUpdate(0)
assert(not ui.overlay.Enable and not ui.openButton.ButtonComponent.Enable, 'match lock closes overlay and disables entry button')
ui:Open()
assert(not ui.overlay.Enable, 'cannot open skill management while queued or in battle')
local writesBeforeLockedDrop = writes
senderUserId = 'alice'
ui._T.sequence = ui._T.sequence + 1
loadout:RequestDrop(ui._T.sequence, ui._T.tail, 'skill_field_damage', 2)
assert(writes == writesBeforeLockedDrop and lastDropReply.slots == '' and not lastDropReply.reload
    and string.find(lastDropReply.message, '配對', 1, true), 'server rejects RequestDrop while queued')
matchLocked = false
ui:OnUpdate(0)
assert(ui.openButton.ButtonComponent.Enable, 'unlocking re-enables open button')
ui:Open()
-- Race: client sends a drop right before learning the player locked in queue, then queue fails back to IDLE without reopening the UI.
matchLocked = false
local serverLocked = true
_MatchFlow.IsBusyForUser = function() return serverLocked end
_FormationHandoff.IsLocked = function() return serverLocked end
_FormationHandoff.IsLockedForUser = function() return serverLocked end
gesture(20, 40)
assert(lastDropReply.slots == '' and not lastDropReply.reload and ui._T.tail < 0)
serverLocked = false
gesture(20, 40)
finish()
assert(rendered(4) == names[1] and rendered(2) == '空鍵位', 'locked drop rejection preserves tail sync without reopening UI')

-- A definite rejection off-map is processed, not dropped, and is shown when reopening.
local previous = table.concat(assert(readConfirmed('A')), ',')
ui:CancelPlacement()
writeError = 1000005
gesture(40, 20)
ui:Close()
a.CurrentMapName = 'formationsim'
ui:OnUpdate(0)
assert(ui:MatchBlockState() == 'SAVING', 'the closed editor retains the save in the formation editor')
finish()
writeError = 0
assert(ui:MatchBlockState() == '', 'definite rejection releases the pending state')
a.CurrentMapName = 'formationlobby'
ui:OnUpdate(0)
ui:Open()
assert(string.find(nodes['Window/Status'].TextGUIRendererComponent.Text, '儲存技能配置失敗（1000005）', 1, true), 'reopen shows the off-map rejection')
assert(rendered(4) == names[1], 'failed reload still displays the last confirmed placement')
endStorageCooldown()
ui:Load()
assert(table.concat(assert(readConfirmed('A')), ',') == previous and rendered(4) == names[1], 'successful reload agrees with the rolled-back display')
_MatchFlowInput, _MatchFlow, _FormationHandoff = nil, nil, nil
ui.openButton = nil

print('PLAYER_SKILL_LOADOUT_PASS')
