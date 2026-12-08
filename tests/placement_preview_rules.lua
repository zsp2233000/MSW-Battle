function Vector2(x, y) return { x = x, y = y } end
Vector3 = setmetatable({ zero = {}, one = {} }, { __call = function(_, x, y, z) return { x = x, y = y, z = z } end })
function Color(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function isvalid(value) return value ~= nil and not value.destroyed end
function log() end
local function near(a, b) return math.abs(a - b) < 0.00001 end
local function tiles(wallX)
    return {
        ToCellPosition = function(_, pos) return pos end,
        GetTile = function(_, pos) return { IsCollidable = pos.x == wallX } end,
    }
end
local reference = tiles(5)
local template = { GetChildByName = function() return { RectTileMapComponent = reference } end }
_EntityService = { GetEntityByPath = function(_, path) if path == '/maps/template' then return template end end }
local actual = tiles(6)
local battle = { GetRectTileMapComponent = function() return actual end }
local layout = _FormationMapLayout
local function zone(x, mode, others) return layout:CheckPlacement(x, 0, others or {}, mode, actual) end
assert(zone(-2.25, 'DEPLOY').reason == '' and zone(3.25, 'DEPLOY_RIGHT').reason == '')
assert(zone(-2, 'DEPLOY_RIGHT').reason == 'NOT_DEPLOYABLE' and zone(3, 'DEPLOY').reason == 'NOT_DEPLOYABLE')
assert(zone(0.5, 'DEPLOY').reason == 'NOT_DEPLOYABLE' and zone(0.5, 'DEPLOY_RIGHT').reason == 'NOT_DEPLOYABLE')
assert(zone(0.5, 'ARENA').reason == '' and zone(-4, 'ARENA').reason == '')
assert(zone(-4, 'DEPLOY').reason == 'NOT_DEPLOYABLE', 'a blocked reflected tile invalidates the left spot')
assert(zone(5, 'DEPLOY_RIGHT').reason == 'NOT_DEPLOYABLE' and zone(6, 'DEPLOY_RIGHT').reason == 'BLOCKED')
assert(zone(15, 'DEPLOY_RIGHT').reason == 'OUT_OF_BOUNDS' and zone(0/0, 'ARENA').reason == 'OUT_OF_BOUNDS')
local close = zone(2.1, 'DEPLOY_RIGHT', {{ x = 4, y = 0 }, { x = 2, y = 0 }})
assert(close.reason == 'TOO_CLOSE' and close.conflict == 2)
assert(zone(2.3, 'DEPLOY_RIGHT', {{ x = 2, y = 0 }}).reason == '')
assert(near(layout:BattlePosition(-2.25, 0, true).x, 3.25) and not layout:CanDeploy(-4, 0))
assert(TestBattleRoom:CheckDeploymentPoint(battle, 'ENEMY', 3.25, 0, {}) == '')
assert(TestBattleRoom:CheckDeploymentPoint(battle, 'PLAYER', -4, 0, {}) == 'NOT_DEPLOYABLE')
assert(TestBattleRoom:CheckDeploymentPoint(battle, 'ENEMY', 6, 0, {}) == 'BLOCKED')
assert(TestBattleRoom:CheckDeploymentPoint(battle, 'OTHER', 3.25, 0, {}) == 'NOT_DEPLOYABLE')
actual = nil
assert(TestBattleRoom:CheckDeploymentPoint(battle, 'ENEMY', 3.25, 0, {}) == 'BLOCKED')

local empty = layout:PreviewLayout({}, 600, 400, 192, 208, 56)
assert(#empty.places == 0 and empty.scale == 1 and empty.portrait == 56)
local one = layout:PreviewLayout({ {x = -9, y = 3} }, 600, 400, 192, 208, 56)
assert(one.places[1].x == 0 and one.places[1].y == 8 and one.portrait == 56)
local units = {{x = -5, y = 0}, {x = -4.8, y = 0.4}, {x = -3, y = 4}}
for _, padding in ipairs({{192, 208}, {160, 150}}) do
    local fitted = layout:PreviewLayout(units, 600, 400, padding[1], padding[2], 56)
    assert(near(fitted.scale, (400 - padding[2]) / 4), 'height is limiting in both panels')
    assert(near(fitted.places[1].x, -fitted.places[3].x) and near(fitted.places[1].y + fitted.places[3].y, 16))
    assert(near(fitted.portrait, 0.4 * fitted.scale * 0.8), 'closest square bounds constrain portrait size')
end

local created, removed = {}, {}
local failOn
_SpawnService = { SpawnByModelId = function(_, model, name, pos, map)
    assert(map ~= nil and (model == 'formationpreview' or model == 'formationrangepreview'))
    if name == failOn then return nil end
    local ent = { Name = name, Parent = map, Enable = true, SpriteRendererComponent = {}, TransformComponent = {}, PixelRendererComponent = {} }
    function ent:SetEnable(value) self.Enable = value end
    function ent:Destroy() self.destroyed = true end
    function ent.PixelRendererComponent:ResetWithColors(w, h, pixels) self.Width, self.Height, self.pixels = w, h, pixels end
    function ent.PixelRendererComponent:GetPixel(x, y) return self.pixels[(y - 1) * self.Width + x] end
    table.insert(created, ent)
    return ent
end }
local effects = 0
_EffectService = {
    PlayEffectAttached = function(_, ruid, attached)
        assert(ruid ~= '' and isvalid(attached))
        effects = effects + 1
        return effects
    end,
    RemoveEffect = function(_, serial) table.insert(removed, serial) end,
}

local preview = _PlacementPreview
local sim, gm = { Name = 'formationsim' }, { Name = 'testbattle' }
local geometry = { bodyOffsetX = 0.2, bodyOffsetY = 0.6, attackRange = 2, attackRangeY = 0.5 }
local spot = Vector3(3.25, 2, 0)
local function verifyRange(info, expectedX, flipped, legal)
    local outline = info.range
    assert(info.visible and info.flipped == flipped and outline.visible)
    assert(near(outline.x, expectedX) and near(outline.y, 2.6) and near(outline.w, 2) and near(outline.h, 1))
    assert(near(outline.border, 0.04) and outline.closed and outline.gaps > 0, 'dashes and closed corners')
    assert((legal and outline.b > outline.r or not legal and outline.r > outline.b), 'outline follows legality')
end
local ghost = preview:Show(sim, 'portrait', geometry, spot, true, 1)
assert(ghost.visible and ghost.legal and ghost.r == ghost.g and ghost.a == 0.55)
verifyRange(preview:Inspect(sim), 4.05, false, true)
local marker = { Name = 'Unit' }
local serial = preview:Select(sim, marker)
assert(serial > 0 and preview:Select(sim, marker) == serial and effects == 1, 'do not restart the loop on same target')
preview:Hide(sim)
assert(not preview:Inspect(sim).visible and #removed == 0, 'hide keeps selection')
assert(preview:Show(sim, 'portrait', geometry, spot, false, 1).g == 0.25)
verifyRange(preview:Inspect(sim), 4.05, false, false)
assert(#created == 5, 'reuse the bars and ghost when tint changes')
preview:Show(sim, 'portrait', {attackRange = 0}, spot, true, 1)
assert(preview:Inspect(sim).visible and not preview:Inspect(sim).range.visible, 'invalid geometry hides stale range')
preview:Show(gm, 'portrait', geometry, spot, false, -1)
verifyRange(preview:Inspect(gm), 2.45, true, false)
for i = 1, 5 do assert(created[i].destroyed, 'map change destroys old visual entities') end
assert(#removed == 1 and removed[1] == serial)
preview:Clear(sim)
assert(preview:Inspect(gm).visible, 'late cleanup cannot touch the new map')
preview:Clear(gm)
for _, ent in ipairs(created) do assert(ent.destroyed) end

failOn = 'PlacementRange3'
preview:Show(gm, 'portrait', geometry, spot, true, -1)
assert(preview:Inspect(gm).visible and not preview:Inspect(gm).range.visible)
local last = #created
assert(created[last].destroyed and created[last-1].destroyed, 'partial outline spawn gets rolled back')
failOn = nil
preview:Show(gm, 'portrait', geometry, spot, true, -1)
assert(#created == last, 'do not retry failed spawning every frame')
preview:Clear(gm)
preview:Show(gm, 'portrait', geometry, spot, true, -1)
verifyRange(preview:Inspect(gm), 2.45, true, true)
print('[VRF][PlacementPreview] local PASS: deployment zones, team fit, mirrored range, tints, selection and cleanup')
