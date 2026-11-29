-- Point skill probe (#137), client side. Dispatch in `client` (Play, in any map the local player stands in; no match needed). It drives the production
-- PlayerSkillInput ring and frame code with the same inputs the cursor would give, and reads the real entities back:
--   * the ring is a local entity at the cursor, as wide as the skill's diameter in world units, on the units' layer and just behind them, cyan when legal and red when not;
--   * it hides over the HUD; it is gone with the bar.
-- Outside a battle the real OnUpdate ends any pointing, hides the ring and puts the slot frames out every frame, and every call into the Logic from a script
-- lets a frame pass. So only what stays put is asserted here (picture, size, place, tint, layer, no body, hidden over the HUD); that the ring and the frame
-- are shown while aiming is read from the production logs of the end to end run (tests/player_skill_point_e2e_runtime_probe.lua, tests/README.md).
-- Expect `[VRF][PointProbe] CLIENT PASS`.
local failures = 0
local function check(condition, message)
    if condition then return end
    failures = failures + 1
    log_error("[VRF][PointProbe] FAIL " .. message)
end
local function near(a, b) return math.abs(a - b) < 0.001 end

local logic = _PlayerSkillInput
local function arm()
    logic._T.views = { [4] = { radius = 1.6, aims = true, canRequest = true } }
    local aim = logic:GetAim()
    aim.mode = "AIMING"
    aim.slot = 4
    return aim
end
-- One draw and what the real entity shows right after it.
local function draw(judged)
    local aim = arm()
    logic:ShowRing(judged, aim)
    local ring = logic._T.ring
    if ring == nil or not isvalid(ring.entity) then return nil end
    local entity = ring.entity
    -- Whether it is shown and what is aimed first: reading the other properties lets a frame pass, and the real OnUpdate hides the ring outside a battle.
    local enabled, mode = entity.Enable, aim.mode
    local renderer = entity.SpriteRendererComponent
    local at = entity.TransformComponent.WorldPosition
    local scale = entity.TransformComponent.Scale
    local color = renderer.Color
    return { ring = ring, entity = entity, enabled = enabled, ruid = renderer.SpriteRUID, layer = renderer.SortingLayer, order = renderer.OrderInLayer,
        x = at.x, y = at.y, z = at.z, scale = scale.x, r = color.r, g = color.g, b = color.b, aim = mode }
end

-- The first draws make the ring and read its picture's size (that waits a frame or more in a fresh session, and a picture that is not ready is asked for again
-- half a second later); once it is known every draw is synchronous.
for _ = 1, 30 do
    local first = draw({ shown = true, valid = true, reason = "", x = 0, y = 0, shownX = 1, shownY = 2 })
    if first ~= nil and first.ring.worldWidth > 0 then break end
    wait(0.1)
end
local legal = draw({ shown = true, valid = true, reason = "", x = 0, y = 0, shownX = 1, shownY = 2 })
local refused = draw({ shown = true, valid = false, reason = "BLOCKED", x = 9, y = 0, shownX = 9, shownY = 0 })
local hidden = draw({ shown = false, valid = false, reason = "", x = 0, y = 0, shownX = 3, shownY = 3 })
local back = draw({ shown = true, valid = true, reason = "", x = 0, y = 0, shownX = 3, shownY = 3 })
-- Its place among the pictures of the field: the units' own layer and order, a hair behind them, far in front of the ground (z 1000).
local sample = _SpawnService:SpawnByModelId("battleviewvisual", "RingProbeSample", Vector3(0, 0, 0), _UserService.LocalPlayer.CurrentMap)
local sampleLayer, sampleOrder, sampleZ = nil, nil, nil
local bodyless = nil
if isvalid(sample) then
    sampleLayer, sampleOrder, sampleZ = sample.SpriteRendererComponent.SortingLayer, sample.SpriteRendererComponent.OrderInLayer, sample.TransformComponent.WorldPosition.z
    sample:Destroy()
    if legal ~= nil then
        local ringEntity = legal.entity
        bodyless = not isvalid(ringEntity.KinematicbodyComponent) and not isvalid(ringEntity.TriggerComponent) and not isvalid(ringEntity.RigidbodyComponent)
    end
end
local worldWidth = legal ~= nil and legal.ring.worldWidth or 0

check(legal ~= nil, "the ring entity is made")
if legal ~= nil then
    log("[VRF][PointProbe] legal ruid=" .. tostring(legal.ruid) .. " worldWidth=" .. tostring(worldWidth) .. " scale=" .. tostring(legal.scale) .. " at=" .. tostring(legal.x) .. "," .. tostring(legal.y) .. "," .. tostring(legal.z)
        .. " layer=" .. tostring(legal.layer) .. " order=" .. tostring(legal.order) .. " enabled=" .. tostring(legal.enabled) .. " color=" .. tostring(legal.r) .. "," .. tostring(legal.g) .. "," .. tostring(legal.b))
    check(legal.ruid == logic.RingRUID, "it shows the ring picture")
    check(worldWidth > 0, "the picture's size was read")
    check(near(legal.x, 1) and near(legal.y, 2), "it sits at the cursor")
    check(near(legal.scale * worldWidth, 3.2), "its width is the skill's diameter: twice the radius 1.6, in world units")
    check(legal.r == 1 and legal.g == 1 and legal.b == 1, "legal: untinted, the picture's own bright outline")
    check(bodyless == true, "the ring has no body or trigger: it collides with nothing")
    log("[VRF][PointProbe] refused color=" .. tostring(refused.r) .. "," .. tostring(refused.g) .. "," .. tostring(refused.b) .. " x=" .. tostring(refused.x))
    check(refused.r > refused.g and refused.r > refused.b, "refused: red")
    check(near(refused.x, 9), "and it still follows the cursor")
    check(hidden.enabled == false, "over the HUD the ring is hidden")
    check(near(back.x, 3), "back on the field it follows the cursor again")
    log("[VRF][PointProbe] unit visual layer=" .. tostring(sampleLayer) .. " order=" .. tostring(sampleOrder) .. " z=" .. tostring(sampleZ))
    check(sampleLayer ~= nil and legal.layer == sampleLayer, "the ring is on the units' layer")
    check(legal.order == sampleOrder, "at the units' order")
    check(sampleZ ~= nil and legal.z > sampleZ and legal.z < 1000, "behind a unit at the same order and in front of the ground, so a unit in the circle stays visible")
end

-- The frame behind the aimed slot is there to light.
logic:EnsureParts()
local parts = logic._T.parts and logic._T.parts[4]
check(parts ~= nil and isvalid(parts.Aim), "the slot 4 frame exists")

logic:DestroyRing()
check(logic._T.ring == nil, "the ring goes with the bar")
local last = logic:GetAim()
last.mode = "NONE"
last.slot = 0
if failures == 0 then log("[VRF][PointProbe] CLIENT PASS") else log_error("[VRF][PointProbe] CLIENT FAIL failures=" .. tostring(failures)) end
