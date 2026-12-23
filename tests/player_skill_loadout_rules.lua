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
log_warning = function() end
_FormationStorage = documentFixture {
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
local formatSlots = function(ok, slots) return ok and type(slots) == 'table' and table.concat(slots, ',') or nil end
loadout.ReceiveOpen = function(_, seq, ok, slots, definitions, message, user)
    inbox[user] = { ok = ok, slots = formatSlots(ok, slots), definitions = definitions, message = message, seq = seq }
end
loadout.ReceiveDrop = function(_, seq, ok, slots, message, reload, unconfirmed, user)
    inbox[user] = { ok = ok, slots = formatSlots(ok, slots), message = message, seq = seq, reload = reload, unconfirmed = unconfirmed }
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
    loadout:RequestDrop(seq, previous.seq, not previous.ok, id, slot)
    return inbox[user]
end
local levels = { A = { skill_field_damage = 4 } }
_PlayerEconomyStorage = { Read = function(_, profile, complete)
    if levels[profile] == false then complete(_DocumentCodes.InvalidStatus, nil) return end
    complete(_DocumentCodes.OkStatus, { skillLevels = levels[profile] or {} })
end }
local function assertFieldDamageStats(reply, level, damage)
    for _, def in ipairs(reply.definitions) do
        if def.id == 'skill_field_damage' then
            assert(def.level == level and def.damage == damage, 'current level and damage for 天怒')
            return
        end
    end
    error('missing 天怒')
end
assert(open('alice', 1).slots == default)
assertFieldDamageStats(inbox.alice, 4, 26)
local foundFifth = false
for _, def in ipairs(inbox.alice.definitions) do
    if def.name == '測試第五招' then foundFifth = true end
end
assert(foundFifth, 'definitions table preserves fifth skill metadata')
assert(open('bob', 1).slots == default)
assertFieldDamageStats(inbox.bob, 1, 20)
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
assert(inbox.alice.slots == nil and not inbox.alice.reload and not inbox.alice.unconfirmed and string.find(inbox.alice.message, 'CREDIT'))
writeError = 0
assert(open('alice', 3).slots == 'fixture_fifth,skill_point_stun,skill_point_knockback,skill_point_damage', '1000005 imposes no room-wide cooldown')
local shipped = { rows[1], rows[2], rows[3], rows[4] }
assert(catalog:LoadFrom(dataset(SHIPPED.columns, shipped)))
local staleReply = drop('alice', 4, 'fixture_fifth', 0)
assert(staleReply.reload and not staleReply.unconfirmed and not loadout:IsBusyForUser('alice'),
    'a stale open catalog requests reload without falsely locking matchmaking state')
open('alice', 5)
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

-- Drive the editor's public commands against the real loadout RPC boundary.
local state = _PlayerSkillManagementState
_UserService.LocalPlayer = a
senderUserId = 'alice'
loadout:HandleUserLeave({ UserId = 'alice' })
saved.A = nil
loadout.ReceiveOpen = function(_, seq, ok, slots, definitions, message)
    assert(state:ReceiveOpen(seq, ok, slots, message))
end
local function requestOpen(sequence)
    if sequence == 0 then return end
    loadout:RequestOpen(sequence)
end
local function openEditor() requestOpen(state:Open()) end
local function reload() requestOpen(state:Load()) end
local lastDropReply
local oldReply, deferReply, deferredReply
loadout.ReceiveDrop = function(_, seq, ok, slots, message, reload, unconfirmed)
    lastDropReply = { seq = seq, ok = ok, slots = slots, message = message, reload = reload, unconfirmed = unconfirmed }
    oldReply = function() state:ReceiveDrop(seq, ok, slots, message, reload, unconfirmed) end
    if deferReply then deferredReply = oldReply else oldReply() end
end
local realRequestState = loadout.RequestState
loadout.RequestState = function(self) return realRequestState(self) end
loadout.ReceiveState = function(_, state) _PlayerSkillManagementState:ReceiveServerState(state) end
local lastCommand
local function send(edit)
    lastCommand = edit
    loadout:RequestDrop(edit.sequence, edit.predecessor, edit.afterRollback, edit.skillId, edit.destination)
end
local function slot(index) return assert(state:View().slots)[index] end
local function place(index, destination)
    -- Explicit slot or library identity; no screen-coordinate picking in the rules harness.
    local skill = type(index) == 'number' and slot(index) or index
    assert(state:Pick(skill))
    send(assert(state:Place(skill, destination)))
end
local function placeHeld(destination)
    send(assert(state:Place(assert(state:Held()), destination)))
end
openEditor()
local names = { slot(1), slot(2), slot(3), slot(4) }
local before = writes
place(1, 2)
assert(slot(1) == '' and slot(2) == names[1] and state:Held() == names[2])
-- No placement command on a blank click; the held skill remains available.
assert(state:Held() == names[2] and writes == before + 1, 'blank click neither places nor saves')
placeHeld(3)
assert(slot(3) == names[2] and state:Held() == names[3] and writes == before + 1, 'next placement works before the first save reply')
finish()
assert(writes == before + 2 and state:Held() == names[3], 'first acknowledgement starts the second save without changing the held skill')
local repeatFirstReply = oldReply
placeHeld(1)
assert(slot(1) == names[3] and state:Held() == nil, 'an empty slot accepts the held skill with one click')
repeatFirstReply()
assert(slot(1) == names[3], 'a stale reply cannot undo later preview')
writeError = 1000005
finish()
writeError = 0
assert(slot(1) == '' and slot(2) == names[1] and slot(3) == names[3] and state:Held() == nil)
assert(string.find(state:View().message, 'CREDIT'))
assert(pending == nil and writes == before + 2, 'a failed save discards dependent moves')
place(2, 3)
state:CancelPlacement()
assert(state:Held() == nil and state:IsOpen() and writes == before + 3)
finish()
place(3, 4)
assert(not state:Escape(false), "first Escape only clears the held skill")
assert(state:Held() == nil and state:IsOpen() and writes == before + 4)
assert(state:Escape(false), "second Escape dismisses the editor")
state:Close(false)
assert(not state:IsOpen())
finish()
openEditor()
assert(slot(1) == '' and slot(2) == '' and slot(3) == '' and slot(4) == names[1])

-- Both placements reach storage even if the first acknowledgement has not been delivered.
place('skill_point_stun', 4)
placeHeld(1)
deferReply = true
finish()
local firstReply = deferredReply
deferReply = false
finish()
firstReply()
assert(slot(1) == names[1] and slot(4) == names[2] and state:Held() == nil)
assert(state:View().message == '已儲存')

-- Once admitted, queued writes keep saving across a map departure without the old UI.
place(4, 1)
placeHeld(2)
a.CurrentMapName = 'nanzih'
state:Close(true)
assert(not state:IsOpen())
finish(); finish()
a.CurrentMapName = 'formationlobby'
openEditor()
assert(slot(1) == names[2] and slot(2) == names[1] and slot(4) == '')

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
saved.C = _PlayerSkillLoadout:EncodeLoadout({ '', '', '', '' })
assert(table.concat(assert(readConfirmed('C')), ',') == ',,,' and writes == beforeReads, 'all-empty save reads empty without fallback')
readError = 1000004
assert(readConfirmed('C') == nil and confirmErr ~= '' and confirmErr ~= nil, 'failed read refuses defaults')
readError = 0
saved.C = 'corrupt'
assert(readConfirmed('C') == nil and confirmErr ~= '' and confirmErr ~= nil, 'corrupt save refuses defaults')
saved.C = '1\tretired_skill\t\tskill_point_stun\t'
local retiredRead = assert(readConfirmed('C'))
assert(table.concat(retiredRead, ',') == 'retired_skill,,skill_point_stun,' and saved.C == '1\tretired_skill\t\tskill_point_stun\t' and writes == beforeReads, 'retired skill is left untouched in storage')

openEditor()
assert(not loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "")
place(1, 3)
assert(loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_PENDING", 'in-flight lobby save reports busy')
finish()
assert(not loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "", 'confirmed save clears busy state')
local lateName = slot(3)
writeError, mayCommit = 1000004, true
place(3, 4)
finish()
assert(loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_UNCONFIRMED", 'native timeout remains unconfirmed')
assert(readConfirmed('A') == nil, 'entry cannot snapshot an uncertain profile')
writeError, mayCommit, readError = 0, false, 1000004
reload()
assert(loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_UNCONFIRMED", 'failed reload does not release the gate')
readError = 0
reload()
assert(loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_UNCONFIRMED", 'reading the old bytes does not rule out a late write')
assert(lateCommit); lateCommit(); lateCommit = nil
reload()
assert(not loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "", 'reading the exact late commit unblocks entry')
assert(slot(4) == lateName, 'the editor is loaded from the newly confirmed write')

-- A 1000004 (mayCommit=true) whose write never commits expires after the confirm window rather than locking forever.
writeError, mayCommit = 1000004, true
place(4, 2)
finish()
writeError, mayCommit, lateCommit = 0, false, nil
assert(loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_UNCONFIRMED", 'uncertain write blocks inside confirm window')
reload()
assert(loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_UNCONFIRMED", 'early reload stays blocked inside confirm window')
_UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + loadout.UnconfirmedConfirmWindowSeconds + 1
assert(not loadout:IsBusyForUser('alice'), 'expired unconfirmed guard releases server lockout cleanly')
reload()
assert(_PlayerSkillManagementState:Readiness().code == "" and not state:View().retry,
    'reload after confirm window recovers durable bytes without permanent lockout')

-- Catalog mismatch prompts Retry without setting unconfirmedSave on client.
assert(catalog:LoadFrom(dataset(SHIPPED.columns, shipped)))
place(2, 4)
assert(lastDropReply.reload and not lastDropReply.unconfirmed and state:View().retry and _PlayerSkillManagementState:Readiness().code == "",
    'catalog mismatch shows Retry without falsely blocking client queueing')
assert(catalog:LoadFrom(dataset(SHIPPED.columns, rows)))
reload()
assert(_PlayerSkillManagementState:Readiness().code == "" and not state:View().retry, 'reloading updated catalog clears Retry cleanly')

-- Queue/battle lock disables editing UI and rejects RequestDrop on server, then re-enables clean edits on unlock.
local matchLocked = true
_MatchFlowInput = { AllowsFormationActions = function() return not matchLocked end }
_MatchFlow = { IsBusyForUser = function() return matchLocked end }
_FormationHandoff = { IsLocked = function() return matchLocked end, IsLockedForUser = function() return matchLocked end }
state:CancelPlacement()
local lockedDrop = assert(state:Place('skill_field_damage', 0))
state:Close(false)
local writesBeforeLockedDrop = writes
senderUserId = 'alice'
send(lockedDrop)
assert(writes == writesBeforeLockedDrop and not lastDropReply.ok and not lastDropReply.reload and not lastDropReply.unconfirmed
    and string.find(lastDropReply.message, '配對', 1, true), 'server rejects RequestDrop while queued')
matchLocked = false
openEditor()
-- Race: client sends a drop right before learning the player locked in queue, then queue fails back to IDLE without reopening the UI.
matchLocked = false
local serverLocked = true
_MatchFlow.IsBusyForUser = function() return serverLocked end
_FormationHandoff.IsLocked = function() return serverLocked end
_FormationHandoff.IsLockedForUser = function() return serverLocked end
place(2, 4)
assert(not lastDropReply.ok and not lastDropReply.reload)
serverLocked = false
place(2, 4)
assert(lastCommand.afterRollback, "next command explicitly recovers the rejected predecessor")
finish()
assert(slot(4) == names[1] and slot(2) == '', 'locked drop rejection preserves predecessor sync without reopening UI')

-- Server MATCH_LOCKED during pipelined S1 (busy) + S2 (queued) replies cleanly to S2 and keeps client/server predecessors aligned.
state:CancelPlacement()
openEditor()
assert(not state:View().retry and _PlayerSkillManagementState:Readiness().code == "")
place(4, 2) -- S1 queued & in-flight on server (moves names[1] from occupied Slot 4 to empty Slot 2)
place(2, 1) -- S2 queued behind S1 (moves preview Slot 2 to empty Slot 1)
assert(pending ~= nil and state:Readiness().blocked and slot(1) == names[1], 'S1 in-flight and S2 queued before MATCH_LOCKED')
serverLocked = true
place(1, 3) -- S3 races ahead of client lock and hits MATCH_LOCKED on server with S2 still queued
finish() -- S1 commits cleanly; S2 rollback reply follows immediately
assert(state:Readiness().code == "" and slot(1) == "" and slot(2) == names[1],
    'S2 is never orphaned on MATCH_LOCKED and client releases SAVE lock cleanly after S1')
serverLocked = false
place(2, 4) -- S1 committed Slot 2 = names[1]; move Slot 2 -> empty Slot 4 succeeds without reload
finish()
assert(lastCommand.afterRollback and lastDropReply.ok and not state:View().retry, 'unlocked edit after pipelined MATCH_LOCKED continues without reload mismatch')

-- A definite rejection off-map is processed, not dropped, and is shown when reopening.
local previous = table.concat(assert(readConfirmed('A')), ',')
state:CancelPlacement()
writeError = 1000005
place(4, 2)
state:Close(false)
a.CurrentMapName = 'formationsim'
state:Close(true)
assert(_PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_PENDING", 'the closed editor retains the save in the formation editor')
finish()
writeError = 0
assert(_PlayerSkillManagementState:Readiness().code == "", 'definite rejection releases the pending state')
a.CurrentMapName = 'formationlobby'
openEditor()
assert(string.find(state:View().message, '無法更新技能配置（CREDIT）', 1, true), 'reopen shows the off-map rejection')
assert(slot(4) == names[1], 'failed reload still displays the last confirmed placement')
reload()
assert(table.concat(assert(readConfirmed('A')), ',') == previous and slot(4) == names[1], 'successful reload agrees with the rolled-back display')

-- Retired-skill cleanup 1000004 during RequestOpen immediately syncs client serverState = "UNCONFIRMED" via PushState.
loadout:HandleUserLeave({ UserId = 'alice' })
saved.A = '1\tretired_skill\t\tskill_point_stun\t'
state:Close(false)
writeError, mayCommit = 1000004, true
openEditor()
finish()
writeError, mayCommit, lateCommit = 0, false, nil
assert(loadout:IsBusyForUser('alice') and _PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_UNCONFIRMED",
    'retired-skill cleanup timeout in RequestOpen syncs UNCONFIRMED to client immediately')
_UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + loadout.UnconfirmedConfirmWindowSeconds + 1
reload()
finish()
assert(_PlayerSkillManagementState:Readiness().code == "" and not loadout:IsBusyForUser('alice'),
    'expired retired-skill cleanup timeout reloads cleanly')

_MatchFlowInput, _MatchFlow, _FormationHandoff = nil, nil, nil

print('PLAYER_SKILL_LOADOUT_PASS')
