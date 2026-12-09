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
local saved, writes, pending = {}, 0, nil
local readError, writeError = 0, 0
_FormationStorage = {
    Read = function(_, profile, key, complete)
        local raw = saved[profile]
        complete(readError ~= 0 and readError or (raw and 0 or 1000002), key, raw)
    end,
    Swap = function(_, profile, key, expected, raw, complete)
        assert(pending == nil, 'concurrent save on this test profile')
        writes = writes + 1
        pending = function()
            local code = writeError
            if code == 0 then
                assert((saved[profile] or '') == expected)
                saved[profile] = raw
            end
            complete(code)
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
    loadout:RequestDrop(seq, id, slot)
    return inbox[user]
end
assert(open('alice', 1).slots == default)
assert(string.find(inbox.alice.definitions, '測試第五招', 1, true))
assert(open('bob', 1).slots == default)
assert(drop('alice', 2, 'unreleased', 1).slots == nil)
assert(drop('alice', 3, 'fixture_fifth', 5).slots == nil)
assert(drop('alice', 4, 'fixture_fifth', 1).slots == nil)
assert(drop('alice', 5, 'skill_field_damage', 1).slots == nil)
assert(writes == 0, 'invalid, occupied, and same-position operations do not save')
drop('alice', 6, 'skill_field_damage', 0)
assert(drop('alice', 7, 'fixture_fifth', 1).slots == nil, 'same player cannot begin another write')
finish()
assert(inbox.alice.slots == ',skill_point_stun,skill_point_knockback,skill_point_damage')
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
assert(open('alice', 3).slots == 'fixture_fifth,skill_point_stun,skill_point_knockback,skill_point_damage')
local shipped = { rows[1], rows[2], rows[3], rows[4] }
assert(catalog:LoadFrom(dataset(SHIPPED.columns, shipped)))
assert(drop('alice', 4, 'fixture_fifth', 0).reload, 'a stale open catalog cannot change slots')
open('alice', 5)
finish()
local retired = inbox.alice
assert(retired.slots == ',skill_point_stun,skill_point_knockback,skill_point_damage')
assert(string.find(retired.message, '鍵位 1', 1, true))
assert(catalog:LoadFrom(dataset(SHIPPED.columns, rows)))
assert(open('alice', 6).slots == ',skill_point_stun,skill_point_knockback,skill_point_damage', 'republishing does not restore a retired placement')
-- Clear two keys, move an equipped skill into an empty key, then unload the remaining skills.
drop('alice', 7, 'skill_point_damage', 0); finish()
drop('alice', 8, 'skill_point_stun', 1); finish()
assert(inbox.alice.slots == 'skill_point_stun,,skill_point_knockback,')
drop('alice', 9, 'skill_point_stun', 0); finish()
drop('alice', 10, 'skill_point_knockback', 0); finish()
loadout:HandleUserLeave({ UserId = 'alice' })
assert(open('alice', 1).slots == ',,,', 'stored all-empty is not a missing key on relogin')
assert(open('bob', 2).slots == default, 'other profile still has defaults')
readError = 1000004
assert(open('bob', 3).slots == nil, 'a failed read does not allow default edits')
readError = 0
assert(open('bob', 4).slots == default)
saved.B = 'bad payload'
assert(open('bob', 5).slots == nil, 'corrupt save does not become defaults')

-- Client receives a failed save, then a successful save, then the old failure again.
local ui = _PlayerSkillManagement
ui.Render = function() end
ui._T = { pending = 'SAVE', sequence = 8, slots = loadout:Decode('1\t\t\t\t') }
ui:ReceiveDrop(8, '', 'write failed', false)
assert(table.concat(ui._T.slots, ',') == ',,,' and ui._T.message == 'write failed')
ui._T.pending, ui._T.sequence = 'SAVE', 9
ui:ReceiveDrop(9, '1\tskill_field_damage\t\t\t', 'saved', false)
ui:ReceiveDrop(8, '', 'late failure', true)
assert(table.concat(ui._T.slots, ',') == 'skill_field_damage,,,' and ui._T.message == 'saved' and not ui._T.reload)
print('PLAYER_SKILL_LOADOUT_PASS')
