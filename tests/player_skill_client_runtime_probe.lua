-- #135 player skill 1: the client of the real player. Dispatch in client (not server_main) with STEP set:
--   LOBBY   in the formation lobby, before queueing: no skill bar and nothing castable outside a matched battle.
--   BAR     in the matched battle after player_skill_runtime_probe.lua logged WAIT_KEY: the bottom bar and its first button are shown, and the caster
--           avatars the cast effect will play on stand where this viewer expects them (own on the left, the opponent's on the right).
--           Then press the real 1 key with maker_keyboard_input ["1"].
--   BUTTON  after the server probe logged WAIT_BUTTON: presses the bottom button and the 1 key in the same frame (the click goes through the ButtonComponent,
--           the key through the same handler a KeyDownEvent reaches): the server has to accept one cast and refuse the other.
-- Expected lines: [VRF][PlayerSkillClientProbe] <STEP>_PASS. A moved room resets the client context, so dispatch again in each match.
local STEP = "BAR"
local function await(predicate, tries)
    for _ = 1, tries or 100 do if predicate() then return true end wait(0.1) end
    return false
end
local ok, detail = pcall(function()
    local bar = _EntityService:GetEntityByPath("/ui/BattleGroup/SkillBar")
    local button = isvalid(bar) and bar:GetChildByName("Slot1", true) or nil
    assert(isvalid(bar) and isvalid(button), "the authored skill bar exists: reopen Play if Maker has not imported it yet")
    if STEP == "LOBBY" then
        local player = _UserService.LocalPlayer
        assert(player.CurrentMap.Name == "formationlobby", "run in the formation lobby")
        assert(_PlayerSkillInput:GetCastableSession() == nil, "nothing is castable in the lobby")
        assert(await(function() return bar.Enable == false end), "no skill bar in the lobby")
        log("[VRF][PlayerSkillClientProbe] LOBBY_PASS")
        return
    end
    local player = _UserService.LocalPlayer
    local map = player.CurrentMap
    assert(map.Name == "matchprobe", "run in the matched battle")
    local session = map:GetComponent("script.BattleSession")
    assert(await(function() return session.Phase == "BATTLE" end, 300), "the battle is on")
    if STEP == "BAR" then
        assert(await(function() return _PlayerSkillInput:GetCastableSession() ~= nil end), "this client can cast")
        assert(await(function() return bar.Enable == true end), "the skill bar is shown during the battle")
        assert(button.Enable == true and button.ButtonComponent.Enable == true, "the first button can be pressed")
        assert(bar:GetChildByName("Key1", true).TextGUIRendererComponent.Text == "1", "the slot names its key")
        assert(bar:GetChildByName("Count1", true).TextGUIRendererComponent.Text == "x2" or bar:GetChildByName("Count1", true).TextGUIRendererComponent.Text == "x1", "the slot shows the uses left: " .. bar:GetChildByName("Count1", true).TextGUIRendererComponent.Text)
        assert(bar:GetChildByName("Name1", true).TextGUIRendererComponent.Text ~= "", "the slot shows a name, the table's or the fallback")
        local size = button.UITransformComponent.RectSize
        assert(size.x >= 88 and size.y >= 88, "a touch-sized button")
        local view = map:GetComponent("script.BattleView")
        local mine = view:GetLocalFaction()
        local homeAvatar, awayAvatar = map:GetChildByName("ViewAvatar_1"), map:GetChildByName("ViewAvatar_2")
        assert(await(function() return isvalid(map:GetChildByName("ViewAvatar_1")) and isvalid(map:GetChildByName("ViewAvatar_2")) end), "both caster avatars stand in this view")
        homeAvatar, awayAvatar = map:GetChildByName("ViewAvatar_1"), map:GetChildByName("ViewAvatar_2")
        local own, other = mine == "PLAYER" and homeAvatar or awayAvatar, mine == "PLAYER" and awayAvatar or homeAvatar
        local ownX, otherX = own.TransformComponent.WorldPosition.x, other.TransformComponent.WorldPosition.x
        assert(ownX < 0.5 and otherX > 0.5 and math.abs(ownX + otherX - 1) < 0.001, "own caster on the left, the opponent's its mirror: " .. tostring(ownX) .. " " .. tostring(otherX))
        log("[VRF][PlayerSkillClientProbe] BAR_PASS local=" .. mine .. " ownAvatarX=" .. tostring(ownX) .. " opponentAvatarX=" .. tostring(otherX) .. " button=" .. tostring(size.x) .. "x" .. tostring(size.y)
            .. " (press the 1 key now)")
        return
    end
    if STEP == "BUTTON" then
        assert(_PlayerSkillInput:GetCastableSession() ~= nil, "this client can cast")
        assert(bar.Enable == true, "the bar is shown")
        button:SendEvent(ButtonClickEvent(button))
        _PlayerSkillInput:HandleKey(KeyDownEvent(KeyboardKey.Alpha1))
        log("[VRF][PlayerSkillClientProbe] BUTTON_PASS click sent to " .. button.Name .. " and the 1 key in the same frame")
        return
    end
    error("unknown STEP " .. tostring(STEP))
end)
if not ok then log_error("[VRF][PlayerSkillClientProbe] " .. STEP .. "_FAIL " .. tostring(detail)) end
