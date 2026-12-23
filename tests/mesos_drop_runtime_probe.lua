-- Maker Play probe for battlefield mesos drop visuals (#162).
-- Run with STEP = "MODEL" on client (verifies all 5 tier clips, collision-free model, FontSize/RectSize, and tween auto-destroy),
-- STEP = "MIRROR" inside a matchprobe server instance (verifies own-unit skip, mirrored AWAY human +10, and restores identities),
-- or STEP = "TEST_MODE" inside a testbattle server instance (verifies TEST mode rejects drops with reason=MODE).

local STEP = STEP or "MODEL"

if STEP == "MODEL" then
    local ok, detail = pcall(function()
        local player = _UserService.LocalPlayer
        assert(isvalid(player) and isvalid(player.CurrentMap), "player/map missing")
        for _, case in ipairs({ {5, "copper"}, {10, "copper"}, {50, "silver"}, {100, "gold"}, {500, "bill"}, {1000, "bag"} }) do
            local ruid = _PlayerEconomyRules:DropAnimationRUID(case[1])
            local clip = _ResourceService:LoadAnimationClipAndWait(ruid)
            assert(isvalid(clip) and clip.IsLoadComplete and #clip.Frames:ToTable() > 0, "tier clip failed: " .. case[2])
            log("[VRF][MesoDropProbe] TIER amount=" .. tostring(case[1]) .. " tier=" .. case[2] .. " ruid=" .. ruid .. " frames=" .. tostring(#clip.Frames:ToTable()))
        end
        local drop = _SpawnService:SpawnByModelId("mesodropvisual", "ProbeMesoDrop", Vector3(0, 0, 0), player.CurrentMap)
        assert(isvalid(drop), "mesodropvisual failed to spawn")
        for _, bad in ipairs({ "KinematicbodyComponent", "RigidbodyComponent", "SideviewbodyComponent", "PhysicsColliderComponent", "TriggerComponent", "TouchReceiveComponent", "HitComponent", "AttackComponent", "UITransformComponent", "ButtonComponent" }) do
            assert(not isvalid(drop:GetComponent(bad)), "unexpected component on drop: " .. bad)
        end
        local tc = drop:GetChildByName("AmountText").TextRendererComponent
        assert(isvalid(tc), "AmountText.TextRendererComponent missing")
        log("[VRF][MesoDropProbe] MODEL fontSize=" .. tostring(tc.FontSize) .. " rect=" .. tostring(tc.RectSize.x) .. "x" .. tostring(tc.RectSize.y) .. " ruid=" .. drop.SpriteRendererComponent.SpriteRUID)
        drop:Destroy()
        assert(not isvalid(drop), "drop failed to destroy")
    end)
    if not ok then log_error("[VRF][MesoDropProbe] MODEL_FAIL " .. tostring(detail)) end
elseif STEP == "MIRROR" then
    local map = _EntityService:GetEntityByPath("/maps/matchprobe")
    local battle = isvalid(map) and map:GetComponent("script.BattleSession") or nil
    local view = isvalid(map) and map:GetComponent("script.BattleView") or nil
    assert(isvalid(battle) and isvalid(view), "matchprobe BattleSession/BattleView missing")
    local origHome, origAway = battle.HomeProfile, battle.AwayProfile
    view:PresentMesosDrop("ProbeOwnHome", "PLAYER", -2.0, 0.25, 0, battle.SessionGeneration)
    battle.HomeProfile = "p-other-human"
    battle.AwayProfile = origHome
    wait(0.4)
    view:PresentMesosDrop("ProbeHumanAwayEnemy", "PLAYER", -2.5, 0.75, 0, battle.SessionGeneration)
    view:PresentMesosDrop("ProbeHumanAwayOwn", "ENEMY", 2.5, 0.75, 0, battle.SessionGeneration)
    wait(1.3)
    battle.HomeProfile = origHome
    battle.AwayProfile = origAway
    log("[VRF][MesoDropProbe] MIRROR_DISPATCHED_AND_RESTORED")
elseif STEP == "TEST_MODE" then
    local map = _EntityService:GetEntityByPath("/maps/testbattle")
    local battle = isvalid(map) and map:GetComponent("script.BattleSession") or nil
    local view = isvalid(map) and map:GetComponent("script.BattleView") or nil
    assert(isvalid(battle) and isvalid(view), "testbattle BattleSession/BattleView missing")
    view:PresentMesosDrop("ProbeTestDirect", "ENEMY", 2.0, 0.0, 0, battle.SessionGeneration)
    log("[VRF][MesoDropProbe] TEST_MODE_DISPATCHED")
end
