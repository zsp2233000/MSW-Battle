-- #141. Run in client, not the server. Observe the actual authored HUD, not a separate test view.
local STEP = "READY" -- READY, SPENT, HIDDEN, EDITOR, RESULT, or WATCH_HIT
local SIDE = "PLAYER"
local MATCH = "" -- optional expected match key (required for a meaningful reconnect observation)
local DELAYED = false
local TAG = "[VRF][Skill141Client] "

local function await(predicate, seconds)
    for _ = 1, 20 * seconds do
        local value = predicate()
        if value then return value end
        wait(0.05)
    end
end

local function run()
    local bar = _EntityService:GetEntityByPath("/ui/BattleGroup/SkillBar")
    assert(isvalid(bar), "skill bar imported")
    local button = bar:GetChildByName("Slot1", true)
    local count = bar:GetChildByName("Count1", true)
    local cd = bar:GetChildByName("Cd1", true)
    if STEP == "HIDDEN" or STEP == "EDITOR" then
        if STEP == "EDITOR" then
            assert(_UserService.LocalPlayer.CurrentMapName == "formationlobby", "start in the idle lobby")
            assert(await(function() return _FormationLobby:Ui("Lobby/Edit").EnabledInHierarchy end, 10), "team editor entry shown")
            _FormationLobby:Ui("Lobby/Edit"):SendEvent(ButtonClickEvent())
            assert(await(function() return _UserService.LocalPlayer.CurrentMapName == "formationsim" end, 10), "official editor entry")
        end
        assert(await(function() return not bar.EnabledInHierarchy and _PlayerSkillInput:GetCastableSession() == nil end, 2), "no bar or cast outside a participant battle")
        -- Leave the editor open for a real 1 key observation; return with its normal Back button after loading finishes.
        return
    end
    if STEP == "RESULT" then
        assert(await(function()
            return string.sub(_MatchFlowInput.Snapshot.state or "", 1, 7) == "RESULT_" and not bar.EnabledInHierarchy and _PlayerSkillInput:GetCastableSession() == nil
        end, 150), "result replaces the skill bar")
        return
    end
    local session = assert(await(function() return _PlayerSkillInput:GetCastableSession() end, 10), "client in a running battle")
    local profile = _UserService.LocalPlayer.PlayerComponent.ProfileCode
    assert(session:ParticipantSide(profile) == SIDE and (MATCH == "" or session.MatchKey == MATCH), "client faces the correct side of the expected match")
    assert(await(function() return bar.EnabledInHierarchy and button.EnabledInHierarchy end, 3), "slot 1 is visible")
    if STEP == "READY" then
        assert(await(function() return count.TextGUIRendererComponent.Text == "x2" and not cd.Enable end, 3), "fresh two uses and no cooldown")
        assert(bar:GetChildByName("Name1", true).TextGUIRendererComponent.Text == "天怒", "same first skill")
    elseif STEP == "SPENT" then
        assert(await(function() return count.TextGUIRendererComponent.Text == "x1" and cd.EnabledInHierarchy end, 3), "spent one use and still cooling")
        local readyAt = tonumber(session.Entity:GetComponent("script.PlayerSkillCaster"):InputSnapshot(session:SkillSideForProfile(profile)).state:match("^1\t1\t([^\n]+)"))
        local shown = tonumber(cd.TextGUIRendererComponent.Text)
        local remaining = readyAt and readyAt - _UtilLogic.ServerElapsedSeconds or 0
        assert(shown and remaining > 0 and math.abs(shown - math.ceil(remaining)) <= 1, "the shown seconds follow the original deadline")
        assert(shown <= (DELAYED and 60 or 14), "cooldown did not grow")
        log(TAG .. string.format("COOLDOWN shown=%d remaining=%.3f deadline=%.3f", shown, remaining, readyAt))
    elseif STEP == "WATCH_HIT" then
        -- The caster is the peer. Watch the synced HP of our only unit while the peer is away.
        local name = "Match_" .. SIDE .. "_1"
        local map = _UserService.LocalPlayer.CurrentMap
        local entity = assert(await(function() local found = map:GetChildByName(name); return isvalid(found) and found end, 3), "local unit replicated")
        local unit = entity:GetComponent("script.BattleUnit")
        local hp = unit.Hp
        assert(await(function() return unit.Hp ~= hp end, 18), "peer's delayed cast hit this client's unit")
        assert(unit.Hp == hp - 20, "exactly one hit observed by the opponent")
        wait(0.3)
        assert(unit.Hp == hp - 20, "no duplicate hit observed")
        log(TAG .. "HP " .. tostring(hp) .. " -> " .. tostring(unit.Hp))
    else
        error("unknown step " .. STEP)
    end
    log(TAG .. "VIEW side=" .. SIDE .. " match=" .. session.MatchKey)
end

local ok, reason = pcall(run)
if ok then log(TAG .. "PASS " .. STEP) else log_error(TAG .. "FAIL " .. STEP .. " " .. tostring(reason)) end
