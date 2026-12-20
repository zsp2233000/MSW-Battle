-- #157 Slice 1 rules: shared skill catalog & loadout save between formationlobby and all supported towns.
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

Environment = { IsMakerPlay = function() return true end, IsPublishedPlay = function() return false end, IsPCPlatform = function() return true end }
isvalid = function(v) return v ~= nil end
log = function() end
log_warning = function() end
log_error = function(msg) error(msg) end

local rows = {}
for _, row in ipairs(SHIPPED.rows) do table.insert(rows, row) end
local fifth = copyRow(SHIPPED.rows[1], {
    SkillId = "fixture_fifth", Slot = "", DisplayName = "第五秘技", Damage = "35", CooldownSeconds = "5", UsesPerMatch = "3",
    CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = ""
})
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

local catalog = _PlayerSkillCatalog
catalog:OnInitialize()
assert(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), catalog.ErrorMessage)

local lobbyMap = { GetComponent = function(_, name) return name == "script.PlayerSkillCatalog" and catalog or nil end }
local townMapNoCatalog = { GetComponent = function() return nil end }
local users = {
    alice = { Id = "u1", CurrentMapName = "formationlobby", CurrentMap = lobbyMap, Visible = true, PlayerComponent = { UserId = "alice", ProfileCode = "PA" } },
    bob = { Id = "u2", CurrentMapName = "zuoying", CurrentMap = townMapNoCatalog, Visible = true, PlayerComponent = { UserId = "bob", ProfileCode = "PB" } },
}
local localUser = "alice"
_UserService = setmetatable({
    GetUserEntityByUserId = function(_, uid) return users[uid] end,
}, {
    __index = function(_, k)
        if k == "LocalPlayer" then return users[localUser] end
    end
})

local saved, pending = {}, nil
local writeErr = 0
_FormationStorage = documentFixture {
    Read = function(_, profile, key, done)
        local raw = saved[profile]
        done(raw and 0 or 1000002, key, raw)
    end,
    Swap = function(_, profile, key, expected, raw, done)
        pending = function()
            if writeErr == 0 then
                assert((saved[profile] or "") == expected, "expected CAS match")
                saved[profile] = raw
            end
            done(writeErr)
        end
    end,
}
local function finishWrite()
    local cb = assert(pending, "expected pending CAS write")
    pending = nil
    cb()
end

local townPanelOpen, worldMapOpen, matchAllowed = false, false, true
_FormationLobby = { IsTownPanelOpen = function() return townPanelOpen end }
_FactionWar = { TravelPending = function() return false end, IsTown = function(_, name) return _FactionWarTownDocument:IsTown(name) end }
_MatchFlow = { IsBusyForUser = function() return not matchAllowed end }
_MatchFlowInput = { AllowsFormationActions = function() return matchAllowed end }
_FormationHandoff = { IsLocked = function() return false end, IsLockedForUser = function() return not matchAllowed end }

-- Only the adapter's entry buttons and overlay are engine stand-ins.
local function button()
    return { Enable = false, ButtonComponent = { Enable = true },
        SetEnable = function(self, value) self.Enable = value end,
        ConnectEvent = function() return 1 end,
        DisconnectEvent = function() end }
end
local levels = {}
_PlayerEconomyStorage = { Read = function(_, profile, done)
    if not levels then done(_DocumentCodes.InvalidStatus, nil) return end
    done(_DocumentCodes.OkStatus, {skillLevels = levels})
end }
local first, name, detail = button(), {TextGUIRendererComponent = {}}, {TextGUIRendererComponent = {}}
local rowPath = "/ui/SkillManagementGroup/Overlay/Window/Library/Row1"
_EntityService = { GetEntityByPath = function(_, path)
    if path == rowPath then return first end
    if path == rowPath .. "/Name" then return name end
    if path == rowPath .. "/Detail" then return detail end
    if path == "/maps/formationlobby" then return lobbyMap end
end }
_InputService = button()
local lobbyBtn, townBtn = button(), button()
_PlayerSkillManagement.overlay = button()
_PlayerSkillManagement.openButton = lobbyBtn
_PlayerSkillManagement.townButton = townBtn
_PlayerSkillManagement:OnBeginPlay()
local state = _PlayerSkillManagementState

local realOpen, realDrop, realState = _PlayerSkillLoadout.RequestOpen, _PlayerSkillLoadout.RequestDrop, _PlayerSkillLoadout.RequestState
function _PlayerSkillLoadout:RequestOpen(seq) senderUserId = localUser; return realOpen(self, seq) end
function _PlayerSkillLoadout:RequestDrop(seq, pred, afterRollback, skillId, dest) senderUserId = localUser; return realDrop(self, seq, pred, afterRollback, skillId, dest) end
function _PlayerSkillLoadout:RequestState() senderUserId = localUser; return realState(self) end
_PlayerSkillLoadout.ReceiveOpen = function(_, seq, ok, slots, defs, msg, uid) if uid == localUser then _PlayerSkillManagement:ReceiveOpen(seq, ok, slots, defs, msg) end end
_PlayerSkillLoadout.ReceiveDrop = function(_, seq, ok, slots, msg, reload, unconfirmed, uid) if uid == localUser then _PlayerSkillManagement:ReceiveDrop(seq, ok, slots, msg, reload, unconfirmed) end end
_PlayerSkillLoadout.ReceiveState = function(_, state, uid) if uid == localUser then _PlayerSkillManagementState:ReceiveServerState(state) end end

local function dropSkill(id, destination)
    local edit = assert(state:Place(id, destination))
    _PlayerSkillLoadout:RequestDrop(edit.sequence, edit.predecessor, edit.afterRollback, edit.skillId, edit.destination)
end

-- 1. Alice edits in formationlobby, saves to PlayerSkillLoadoutV1.
_PlayerSkillManagement:OnUpdate(0.016)
check(lobbyBtn.Enable and not townBtn.Enable, "in formationlobby only lobby open button is shown")
_PlayerSkillManagement:Open()
check(name.TextGUIRendererComponent.Text == "天怒　Lv.1", "lobby shows base level")
check(detail.TextGUIRendererComponent.Text == "傷害 20　冷卻 14 秒　每場 2 次", "only current damage and combat stats")
dropSkill(state:View().slots[1], 0)
finishWrite()
check(state:View().slots[1] == "", "lobby unequipped slot 1")
_PlayerSkillManagement:Close()

-- 2. Alice moves through all 4 towns; shared catalog + save carry over without separate storage.
for _, town in ipairs({ "nanzih", "zuoying", "gushan", "yancheng" }) do
    users.alice.CurrentMapName = town
    users.alice.CurrentMap = townMapNoCatalog
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not lobbyBtn.Enable and townBtn.Enable and townBtn.ButtonComponent.Enable, "in town " .. town .. " only TownOpen is visible")
    _PlayerSkillManagement:Open()
    check(_PlayerSkillManagementState:IsOpen(), "skill management opens in " .. town)
    check(state:View().slots[1] == "", town .. " sees lobby save")
    _PlayerSkillManagement:Close()
    levels = false
    _PlayerSkillManagement:Open()
    check(not first.Enable and state:View().retry and not state:View().editable
        and state:View().message:find("技能等級"), "unreadable levels hide stale skills and allow retry")
    levels = {skill_field_damage = 10}
    _PlayerSkillManagement:Load()
    check(first.Enable and name.TextGUIRendererComponent.Text == "天怒　Lv.10"
        and detail.TextGUIRendererComponent.Text == "傷害 38　冷卻 14 秒　每場 2 次", town .. " retry shows current strength")
    levels = {skill_field_damage = 3}
    _PlayerSkillManagement:Close()
end

-- 3. In zuoying, Alice drops fifth skill into slot 1, then returns to formationlobby -> sees exact same save.
_PlayerSkillManagement:Open()
dropSkill(fifth.SkillId, 1)
finishWrite()
check(state:View().slots[1] == fifth.SkillId, "town save equips fifth skill")
_PlayerSkillManagement:Close()

users.alice.CurrentMapName = "formationlobby"
users.alice.CurrentMap = lobbyMap
_PlayerSkillManagement:OnUpdate(0.016)
_PlayerSkillManagement:Open()
check(state:View().slots[1] == fifth.SkillId, "formationlobby reads the town's persisted edit")
_PlayerSkillManagement:Close()

-- 4. Town modal overlays (WorldMap / LobbyNpc town panel) and non-supported maps hide town entry and refuse Open().
users.alice.CurrentMapName = "zuoying"
users.alice.CurrentMap = townMapNoCatalog
_PlayerSkillManagement:OnUpdate(0.016)
_OverlayCoordinator:Open("TOWN_LOBBY")
_PlayerSkillManagement:OnUpdate(0.016)
check(not townBtn.Enable, "LobbyNpc town panel hides town skill button")
_PlayerSkillManagement:Open()
check(not _PlayerSkillManagementState:IsOpen(), "cannot open skill management over LobbyNpc town panel")
_OverlayCoordinator:Close("TOWN_LOBBY")
_OverlayCoordinator:Open("MAP")
_PlayerSkillManagement:OnUpdate(0.016)
check(not townBtn.Enable, "open world map hides town skill button")
_OverlayCoordinator:Close("MAP")
_PlayerSkillManagement:OnUpdate(0.016)
check(townBtn.Enable, "closing world map restores town skill button")

-- 5. Lobby modals hide SkillManagementEntryGroup/Open so GroupOrder=12 never floats above open dialogs.
users.alice.CurrentMapName = "formationlobby"
users.alice.CurrentMap = lobbyMap
for _, modalPath in ipairs({"GM","DEX","RESULT","SAVING"}) do
    _OverlayCoordinator:SetLayer(modalPath, true)
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not lobbyBtn.Enable, "lobby modal " .. modalPath .. " hides lobby Open button")
    _PlayerSkillManagement:Open()
    check(not _PlayerSkillManagementState:IsOpen(), "cannot open skill management over " .. modalPath)
    _OverlayCoordinator:Close(modalPath)
    _PlayerSkillManagement:OnUpdate(0.016)
    check(lobbyBtn.Enable, "closing " .. modalPath .. " restores lobby Open button")
end


-- 6. A save can time out after traveling; the next town keeps the block, error, and last confirmed configuration.
_PlayerSkillManagement:Open()
local confirmedSlot2 = state:View().slots[2]
writeErr = 1000004
dropSkill(state:View().slots[2], 0)
_PlayerSkillManagement:Close()
users.alice.CurrentMapName = "gushan"
_PlayerSkillManagement:OnUpdate(0.016)
check(_PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_PENDING", "crossing towns does not release the pending save gate")
finishWrite()
writeErr = 0
check(_PlayerSkillManagementState:Readiness().code == "SKILL_LOADOUT_UNCONFIRMED", "timeout in the previous town still blocks queueing")
_PlayerSkillManagement:Open()
check(_PlayerSkillManagementState:Readiness().code == "", "reopening & loading in gushan clears UNCONFIRMED")
check(state:View().slots[2] == confirmedSlot2, "reopen restores the last confirmed slot")
check(state:View().message:find("TIMEOUT", 1, true) ~= nil, "reopen explains the save failure in the previous town")
_PlayerSkillManagement:Close()

-- 6. Unsupported maps (formationsim / matchprobe / testbattle) reject both client UI and server Open/Drop.
for _, mapName in ipairs({ "formationsim", "matchprobe", "testbattle" }) do
    users.alice.CurrentMapName = mapName
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not lobbyBtn.Enable and not townBtn.Enable, "no button on " .. mapName)
    check(_PlayerSkillLoadout:EditablePlayer("alice") == nil, "server rejects skill editing on " .. mapName)
end

print("[VRF][TownSkillLoadout] Slice1 PASS checks=" .. tostring(checks))
