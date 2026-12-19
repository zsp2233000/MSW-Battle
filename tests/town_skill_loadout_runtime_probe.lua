-- #157: observe the real UI and battles. See tests/README.md for the player-operated setup.
-- No test changes to faction, settlement, ticket, or player storage keys.
-- TOWN_UI / CONFIRM: client. REAL_ROOM / GUARD_ROOM: the corresponding server_instance_*.
local STEP = "TOWN_UI"
local prefix = "[VRF][TownSkillLoadoutProbe] "

local function await(predicate, attempts)
    for _ = 1, attempts or 100 do
        if predicate() then return true end
        wait(0.1)
    end
    return false
end

local function ui(path)
    local entity = _EntityService:GetEntityByPath("/ui/" .. path)
    assert(isvalid(entity), "missing UI: " .. path)
    return entity
end

local function slots(caster, profile)
    local ids = {}
    for slot = 1, 4 do
        local status = caster:GetStatus(profile, slot)
        ids[slot] = status ~= nil and status.skillId or ""
    end
    return table.concat(ids, ",")
end

local function run()
    assert(Environment:IsMakerPlay(), "Maker Play only")
    if STEP == "TOWN_UI" then
        local town = ui("SkillManagementEntryGroup/TownOpen")
        local lobby = ui("SkillManagementEntryGroup/Open")
        local hud = ui("FactionWarGroup/TownHUD")
        local mapButton = ui("WorldMapGroup/OpenButton")
        local overlay = ui("SkillManagementGroup/Overlay")
        local row = ui("SkillManagementGroup/Overlay/Window/Library/Row1/Name")
        local close = ui("SkillManagementGroup/Overlay/Window/Close")
        assert(await(function()
            return town.EnabledInHierarchy and town.ButtonComponent.Enable and not lobby.EnabledInHierarchy
        end), "town entry visible and ready")
        town:SendEvent(ButtonClickEvent(town))
        assert(await(function()
            return overlay.EnabledInHierarchy and row.TextGUIRendererComponent.Text ~= ""
                and not hud.EnabledInHierarchy and not mapButton.EnabledInHierarchy
        end), "town entry opens the shared skill catalog and hides the background controls")
        close:SendEvent(ButtonClickEvent(close))
        assert(await(function()
            return not overlay.EnabledInHierarchy and hud.EnabledInHierarchy and mapButton.EnabledInHierarchy
        end), "closing restores the town HUD")
    elseif STEP == "CONFIRM" then
        local yes = ui("WorldMapGroup/Confirm/Window/Yes")
        assert(yes.EnabledInHierarchy and yes.ButtonComponent.Enable, "first select an eligible destination with confirmed skills")
        local editor = _PlayerSkillManagementState
        assert(not editor:Readiness().blocked, "run the probe with an idle, confirmed editor")
        local checked, reason = pcall(function()
            for _, state in ipairs({ "SAVING", "UNCONFIRMED" }) do
                editor:ReceiveServerState(state)
                assert(await(function() return not yes.ButtonComponent.Enable end), state .. " blocks confirm")
            end
        end)
        editor:ReceiveServerState("")
        assert(checked, reason)
        assert(await(function() return yes.ButtonComponent.Enable end), "confirmed config can queue")
    elseif STEP == "REAL_ROOM" or STEP == "GUARD_ROOM" then
        local map = _EntityService:GetEntityByPath("/maps/matchprobe")
        local battle = map:GetComponent("script.BattleSession")
        local caster = map:GetComponent("script.PlayerSkillCaster")
        assert(await(function() return battle.Phase == "BATTLE" end), "wait for battle")
        local home, away = slots(caster, battle.HomeProfile), slots(caster, battle.AwayProfile)
        if STEP == "REAL_ROOM" then
            local a, b = "skill_point_stun,,skill_field_damage,skill_point_knockback", "skill_field_damage,skill_point_damage,,"
            assert((home == a and away == b) or (home == b and away == a), "both locked loadouts match the town edits")
        else
            assert(battle.AwayProfile == "guard:gushan", "expected Gushan guard")
            assert(home == "skill_point_damage,,skill_field_damage," and away == ",,,", "human has town loadout and guard has none")
            assert(battle.Entity:GetComponent("script.PlayerSkillCaster"):Snapshot(battle:SkillSideForProfile(battle.AwayProfile)).definition == "", "guard has no skill bar")
            assert(caster:CastForParticipant({ profile = battle.AwayProfile, side = "ENEMY" }, 1, nil).reason == "NO_SKILL", "guard cannot cast")
        end
    else
        error("unknown STEP " .. STEP)
    end
    log(prefix .. STEP .. "_PASS")
end

local ok, detail = pcall(run)
if not ok then log_error(prefix .. STEP .. "_FAIL " .. tostring(detail)) end
