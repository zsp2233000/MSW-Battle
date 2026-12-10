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
_FormationStorage = {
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
_FactionWar = { IsTown = function(_, name) return _FactionWarTownDocument:IsTown(name) end }
_MatchFlow = { IsBusyForUser = function() return not matchAllowed end }
_MatchFlowInput = { AllowsFormationActions = function() return matchAllowed end }
_FormationHandoff = { IsLocked = function() return false end, IsLockedForUser = function() return not matchAllowed end }

local nodes = {}
local function node(path, x)
    nodes[path] = {
        Name = path, Enable = false,
        UITransformComponent = { x = x or -100, RectSize = Vector2(2, 2), Pivot = Vector2(0.5, 0.5) },
        TextGUIRendererComponent = { Text = "" },
        SpriteGUIRendererComponent = {},
        ButtonComponent = { Enable = true },
        SetEnable = function(self, v) self.Enable = v end,
        ConnectEvent = function() return 1 end,
        DisconnectEvent = function() end,
    }
    return nodes[path]
end
for i = 1, 4 do
    node("Window/Slot" .. i, i * 10)
    node("Window/Slot" .. i .. "/Name")
    node("Window/Library/Row" .. i, 100 + i * 10)
    node("Window/Library/Row" .. i .. "/Name")
    node("Window/Library/Row" .. i .. "/Detail")
    node("Window/Library/Row" .. i .. "/Badge")
    node("Window/Library/Row" .. i .. "/Icon")
    node("Window/Slot" .. i .. "/Icon")
end
node("Window/Library", 125).UITransformComponent.RectSize = Vector2(60, 10)
node("Overlay", 0); node("Input", 0); node("Ghost"); node("Ghost/Icon"); node("Ghost/Name")
node("Window/Status"); node("Window/Count"); node("Window/Retry"); node("Window/Close"); node("Window/Up"); node("Window/Down")
local worldMapOverlay = { Enable = false }
_EntityService = {
    GetEntityByPath = function(_, path)
        if path == "/maps/formationlobby" then return lobbyMap end
        if path == "/ui/WorldMapGroup/Overlay" then return worldMapOverlay end
        return nodes[path:match("/Overlay/(.*)")]
    end
}
_UILogic = { ScreenToLocalUIPosition = function(_, p, frame) return Vector2(p.x - frame.x, p.y) end }
_InputService = { GetCursorPosition = function() return Vector2(0, 0) end, ConnectEvent = function() return 1 end, DisconnectEvent = function() end }
local vecMt = { __add = function(a, b) return Vector2(a.x + b.x, a.y + b.y) end }
Vector2 = function(x, y) return setmetatable({ x = x, y = y }, vecMt) end
KeyboardKey = { Escape = 27, Mouse1 = 324 }
DataRef = function(r) return r end

local lobbyBtn = node("LobbyBtn")
local townBtn = node("TownBtn")
_PlayerSkillManagement.overlay = nodes.Overlay
_PlayerSkillManagement.openButton = lobbyBtn
_PlayerSkillManagement.townButton = townBtn
_PlayerSkillManagement:OnBeginPlay()

local realOpen, realDrop, realState = _PlayerSkillLoadout.RequestOpen, _PlayerSkillLoadout.RequestDrop, _PlayerSkillLoadout.RequestState
function _PlayerSkillLoadout:RequestOpen(seq) senderUserId = localUser; return realOpen(self, seq) end
function _PlayerSkillLoadout:RequestDrop(seq, pred, afterRollback, skillId, dest) senderUserId = localUser; return realDrop(self, seq, pred, afterRollback, skillId, dest) end
function _PlayerSkillLoadout:RequestState() senderUserId = localUser; return realState(self) end
_PlayerSkillLoadout.ReceiveOpen = function(_, seq, ok, slots, defs, msg, uid) if uid == localUser then _PlayerSkillManagement:ReceiveOpen(seq, ok, slots, defs, msg) end end
_PlayerSkillLoadout.ReceiveDrop = function(_, seq, ok, slots, msg, reload, unconfirmed, uid) if uid == localUser then _PlayerSkillManagement:ReceiveDrop(seq, ok, slots, msg, reload, unconfirmed) end end
_PlayerSkillLoadout.ReceiveState = function(_, state, uid) if uid == localUser then _PlayerSkillManagement:ReceiveServerState(state) end end

local function dropSkill(fromX, toX)
    _PlayerSkillManagement:Grab(1, Vector2(fromX, 0))
    _PlayerSkillManagement:Release(1, Vector2(toX, 0))
end

-- 1. Alice edits in formationlobby, saves to PlayerSkillLoadoutV1.
_PlayerSkillManagement:OnUpdate(0.016)
check(lobbyBtn.Enable and not townBtn.Enable, "in formationlobby only lobby open button is shown")
_PlayerSkillManagement:Open()
dropSkill(10, 110) -- drop onto library row 1 to unequip slot 1
finishWrite()
check(nodes["Window/Slot1/Name"].TextGUIRendererComponent.Text == "空鍵位", "lobby unequipped slot 1")
_PlayerSkillManagement:Close()

-- 2. Alice moves through all 4 towns; shared catalog + save carry over without separate storage.
for _, town in ipairs({ "nanzih", "zuoying", "gushan", "yancheng" }) do
    users.alice.CurrentMapName = town
    users.alice.CurrentMap = townMapNoCatalog
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not lobbyBtn.Enable and townBtn.Enable and townBtn.ButtonComponent.Enable, "in town " .. town .. " only TownOpen is visible")
    _PlayerSkillManagement:Open()
    check(_PlayerSkillManagement._T.open, "skill management opens in " .. town)
    check(nodes["Window/Slot1/Name"].TextGUIRendererComponent.Text == "空鍵位", town .. " sees lobby save")
    _PlayerSkillManagement:Close()
end

-- 3. In zuoying, Alice drops fifth skill into slot 1, then returns to formationlobby -> sees exact same save.
_PlayerSkillManagement:Open()
_PlayerSkillManagement:Scroll(1) -- reveal fifth skill in Row4
dropSkill(140, 10)
finishWrite()
check(nodes["Window/Slot1/Name"].TextGUIRendererComponent.Text == "第五秘技", "town save equips fifth skill")
_PlayerSkillManagement:Close()

users.alice.CurrentMapName = "formationlobby"
users.alice.CurrentMap = lobbyMap
_PlayerSkillManagement:OnUpdate(0.016)
_PlayerSkillManagement:Open()
check(nodes["Window/Slot1/Name"].TextGUIRendererComponent.Text == "第五秘技", "formationlobby reads the town's persisted edit")
_PlayerSkillManagement:Close()

-- 4. Town modal overlays (WorldMap / LobbyNpc town panel) and non-supported maps hide town entry and refuse Open().
users.alice.CurrentMapName = "zuoying"
users.alice.CurrentMap = townMapNoCatalog
_PlayerSkillManagement:OnUpdate(0.016)
townPanelOpen = true
_PlayerSkillManagement:OnUpdate(0.016)
check(not townBtn.Enable, "LobbyNpc town panel hides town skill button")
_PlayerSkillManagement:Open()
check(not _PlayerSkillManagement._T.open, "cannot open skill management over LobbyNpc town panel")
townPanelOpen = false
worldMapOverlay.Enable = true
_PlayerSkillManagement:OnUpdate(0.016)
check(not townBtn.Enable, "open world map hides town skill button")
worldMapOverlay.Enable = false
_PlayerSkillManagement:OnUpdate(0.016)
check(townBtn.Enable, "closing world map restores town skill button")

-- 5. Lobby modals hide SkillManagementEntryGroup/Open so GroupOrder=12 never floats above open dialogs.
users.alice.CurrentMapName = "formationlobby"
users.alice.CurrentMap = lobbyMap
local lobbyModals = {}
for _, modalPath in ipairs({ "/ui/GMPanelGroup/Panel", "/ui/MonsterDexGroup/Book", "/ui/AbsentResultGroup/Popup", "/ui/FormationGroup/SavingNotice" }) do
    lobbyModals[modalPath] = { Enable = false }
end
local baseGetEntity = _EntityService.GetEntityByPath
_EntityService.GetEntityByPath = function(self, path)
    if lobbyModals[path] ~= nil then return lobbyModals[path] end
    return baseGetEntity(self, path)
end
for modalPath, modalNode in pairs(lobbyModals) do
    modalNode.Enable = true
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not lobbyBtn.Enable, "lobby modal " .. modalPath .. " hides lobby Open button")
    _PlayerSkillManagement:Open()
    check(not _PlayerSkillManagement._T.open, "cannot open skill management over " .. modalPath)
    modalNode.Enable = false
    _PlayerSkillManagement:OnUpdate(0.016)
    check(lobbyBtn.Enable, "closing " .. modalPath .. " restores lobby Open button")
end
_EntityService.GetEntityByPath = baseGetEntity

-- 6. A save can time out after traveling; the next town keeps the block, error, and last confirmed configuration.
_PlayerSkillManagement:Open()
local confirmedSlot2 = nodes["Window/Slot2/Name"].TextGUIRendererComponent.Text
writeErr = 1000004
dropSkill(20, 110) -- drop onto library row 1 to unequip slot 2
_PlayerSkillManagement:Close()
users.alice.CurrentMapName = "gushan"
_PlayerSkillManagement:OnUpdate(0.016)
check(_PlayerSkillManagement:MatchBlockState() == "SAVING", "crossing towns does not release the pending save gate")
finishWrite()
writeErr = 0
check(_PlayerSkillManagement:MatchBlockState() == "UNCONFIRMED", "timeout in the previous town still blocks queueing")
_PlayerSkillManagement:Open()
check(_PlayerSkillManagement:MatchBlockState() == "", "reopening & loading in gushan clears UNCONFIRMED")
check(nodes["Window/Slot2/Name"].TextGUIRendererComponent.Text == confirmedSlot2, "reopen restores the last confirmed slot")
check(nodes["Window/Status"].TextGUIRendererComponent.Text:find("1000004", 1, true) ~= nil, "reopen explains the save failure in the previous town")
_PlayerSkillManagement:Close()

-- 6. Unsupported maps (formationsim / matchprobe / testbattle) reject both client UI and server Open/Drop.
for _, mapName in ipairs({ "formationsim", "matchprobe", "testbattle" }) do
    users.alice.CurrentMapName = mapName
    _PlayerSkillManagement:OnUpdate(0.016)
    check(not lobbyBtn.Enable and not townBtn.Enable, "no button on " .. mapName)
    check(_PlayerSkillLoadout:EditablePlayer("alice") == nil, "server rejects skill editing on " .. mapName)
end

print("[VRF][TownSkillLoadout] Slice1 PASS checks=" .. tostring(checks))
