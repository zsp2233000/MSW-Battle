-- Point skill probe (#137), server side. Dispatch in `server` (Play, any map; no match needed):
--   * the shipped SkillData loads with the real engine (slot 4 is a castable point skill, its RUIDs and its clip frames are accepted);
--   * the field's own placement rule, asked through the real BattleSession over the real native ground of the template map (the terrain every battlefield shares), judges centres as the ticket says.
-- Expect `[VRF][PointProbe] SERVER PASS`.
local failures = 0
local function check(condition, message)
    if condition then return end
    failures = failures + 1
    log_error("[VRF][PointProbe] FAIL " .. message)
end

local map = _EntityService:GetEntityByPath("/maps/template")
if isvalid(map) and not isvalid(map:GetComponent("script.PlayerSkillCaster")) then
    map:AddComponent("script.PlayerSkillCaster")
end
check(isvalid(map), "template is loaded")
if isvalid(map) then
    local session = map:GetComponent("script.BattleSession")
    check(isvalid(session), "template carries a BattleSession")
    if isvalid(session) then
        local function judge(x, y, expected, label)
            local reason = session.Entity:GetComponent("script.PlayerSkillCaster"):CheckSkillPoint(x, y)
            log("[VRF][PointProbe] centre " .. label .. " (" .. tostring(x) .. "," .. tostring(y) .. ") -> '" .. tostring(reason) .. "'")
            check(reason == expected, label .. " expected '" .. expected .. "' got '" .. tostring(reason) .. "'")
        end
        judge(0, 0, "", "middle of the ground")
        judge(-8, -4, "", "the smallest walkable corner (the minimum edge counts)")
        judge(8.99, 4.99, "", "the far walkable corner, just short of the maximum")
        judge(7, 0, "", "the opponent's half")
        judge(-7, 0, "", "own half")
        judge(9, 0, "BLOCKED", "the wall column past the walkable ground")
        judge(-9, 0, "BLOCKED", "the wall column on the other side")
        judge(0, 5, "BLOCKED", "the wall row above")
        judge(0, -5, "BLOCKED", "the wall row below")
        judge(-15, -8, "BLOCKED", "the smallest edge of the safe frame has no ground")
        judge(15, 0, "OUT_OF_BOUNDS", "the largest edge of the frame is outside")
        judge(0, 8, "OUT_OF_BOUNDS", "the largest edge of the frame is outside (y)")
        judge(20, 0, "OUT_OF_BOUNDS", "far outside")
        judge(0 / 0, 0, "OUT_OF_BOUNDS", "not a number")

        -- The table the match will load: it is validated here by the production catalog, with the real resource service.
        local catalog = map:AddComponent("script.PlayerSkillCatalog")
        catalog = map:GetComponent("script.PlayerSkillCatalog")
        check(isvalid(catalog), "the catalog component is added")
        if isvalid(catalog) then
            local loaded = catalog:Load("SkillData")
            check(loaded == true, "the shipped table loads: " .. tostring(catalog.ErrorMessage))
            local point = catalog:GetSkillBySlot(4)
            check(point ~= nil, "slot 4 exists")
            if point ~= nil then
                log("[VRF][PointProbe] slot 4 id=" .. point.SkillId .. " target=" .. point.TargetType .. " radius=" .. tostring(point.Radius) .. " damage=" .. tostring(point.Damage)
                    .. " frames=" .. tostring(point.HitDelayFrames) .. " seconds=" .. tostring(point.HitDelaySeconds) .. " cooldown=" .. tostring(point.CooldownSeconds) .. " uses=" .. tostring(point.UsesPerMatch))
                check(point.TargetType == "POINT" and point.Radius == 1.6 and point.Damage == 10, "a point skill of radius 1.6 with fixed damage 10")
                check(point.ControlType == "SLOW" and point.SlowRatio == 0.30 and point.SlowSeconds == 2.5, "the formal 30% slow lasts 2.5 seconds")
            end
            -- #139: slot 2 is the point stun, hitting after 8 frames of slot 4's pre-hit clip (0.06 s each).
            local stun = catalog:GetSkillBySlot(2)
            check(stun ~= nil, "slot 2 exists")
            if stun ~= nil then
                log("[VRF][PointProbe] slot 2 id=" .. stun.SkillId .. " target=" .. stun.TargetType .. " radius=" .. tostring(stun.Radius) .. " damage=" .. tostring(stun.Damage)
                    .. " frames=" .. tostring(stun.HitDelayFrames) .. " seconds=" .. tostring(stun.HitDelaySeconds) .. " cooldown=" .. tostring(stun.CooldownSeconds) .. " uses=" .. tostring(stun.UsesPerMatch)
                    .. " stun=" .. tostring(stun.StunSeconds))
                check(stun.SkillId == "skill_point_stun" and stun.TargetType == "POINT" and stun.Radius == 1.4 and stun.Damage == 12, "a point skill of radius 1.4 with fixed damage 12")
                check(stun.ControlType == "STUN" and stun.StunSeconds == 1 and stun.CooldownSeconds == 12 and stun.UsesPerMatch == 2, "the formal 1 s stun, 12 s own cooldown, 2 uses")
                check(math.abs(stun.HitDelaySeconds - 0.48) < 0.001, "the hit lands 0.48 s after the send: " .. tostring(stun.HitDelaySeconds))
            end
            -- #140: slot 3 is the point knockback, hitting after 6 frames of slot 4's pre-hit clip (0.06 s each).
            local knock = catalog:GetSkillBySlot(3)
            check(knock ~= nil, "slot 3 exists")
            if knock ~= nil then
                log("[VRF][PointProbe] slot 3 id=" .. knock.SkillId .. " target=" .. knock.TargetType .. " radius=" .. tostring(knock.Radius) .. " damage=" .. tostring(knock.Damage)
                    .. " frames=" .. tostring(knock.HitDelayFrames) .. " seconds=" .. tostring(knock.HitDelaySeconds) .. " cooldown=" .. tostring(knock.CooldownSeconds) .. " uses=" .. tostring(knock.UsesPerMatch)
                    .. " knockback=" .. tostring(knock.KnockbackDistance))
                check(knock.SkillId == "skill_point_knockback" and knock.TargetType == "POINT" and knock.Radius == 1.4 and knock.Damage == 15, "a point skill of radius 1.4 with fixed damage 15")
                check(knock.ControlType == "KNOCKBACK" and knock.KnockbackDistance == 0.8 and knock.CooldownSeconds == 1 and knock.UsesPerMatch == 10, "the shipped 0.8 push, 1 s own cooldown, 10 uses")
                check(math.abs(knock.HitDelaySeconds - 0.36) < 0.001, "the hit lands 0.36 s after the send: " .. tostring(knock.HitDelaySeconds))
            end
            local caster = map:GetComponent("script.PlayerSkillCaster")
            if isvalid(caster) and loaded then
                assert(session:LoadPlayerSkills())
                assert(caster:BindSide("PLAYER", "probe", nil))
                local bar = caster:Snapshot("PLAYER")
                log("[VRF][PointProbe] bar definition=" .. string.gsub(bar.definition, "\n", ";"))
                check(caster:IsCastable(catalog:GetSkillBySlot(4)), "slot 4 is castable")
                check(caster:IsCastable(catalog:GetSkillBySlot(2)), "slot 2 is castable")
                check(caster:IsCastable(catalog:GetSkillBySlot(3)), "slot 3 is castable")
            end
        end
    end
end
if failures == 0 then log("[VRF][PointProbe] SERVER PASS") else log_error("[VRF][PointProbe] SERVER FAIL failures=" .. tostring(failures)) end
