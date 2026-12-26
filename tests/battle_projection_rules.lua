-- Run the production viewer policy and presentation components against in-memory native entities.
local function instance(module, entity)
    return setmetatable({ Entity = entity, _T = {} }, { __index = module })
end

local map = { Name = 'arena', components = {}, units = {} }
map.CurrentMap = map
function map:GetComponent(name) return self.components[name] end
function map:GetChildComponentsByTypeName() return self.units end

local function entity(name, x)
    local value = {
        Name = name, Id = name, CurrentMap = map, components = {}, children = {},
        EnabledInHierarchy = true, VisibleInHierarchy = true, Visible = true,
        TransformComponent = { Scale = Vector3(1, 1, 1), WorldPosition = Vector3(x or 0, 0, 0) },
        SpriteRendererComponent = { Color = Color(1, 1, 1, 1), SpriteRUID = '', FlipX = false, OrderInLayer = 2 },
    }
    function value:GetComponent(key) return self.components[key] end
    function value:GetChildByName(key) return self.children[key] end
    function value:SetVisible(visible) self.Visible, self.VisibleInHierarchy = visible, visible end
    function value:ConnectEvent(_, callback) return callback end
    function value:DisconnectEvent() end
    function value:Destroy() self.destroyed = true end
    return value
end

local function hpAnchor()
    local anchor, bar = entity('HPAnchor'), entity('HealthBar')
    anchor.children.HealthBar = bar
    bar.PixelRendererComponent = { ResetWithColors = function(self, width, height, colors) self.fill = colors[width * 4 + 3] end }
    return anchor
end

local spawned = {}
_SpawnService = {}
function _SpawnService:SpawnByModelId(id, name, position, parent)
    assert(parent == map)
    local object = entity(name, position.x)
    if id == 'battleviewavatar' then
        object.AvatarRendererComponent, object.CostumeManagerComponent, object.NameTagComponent = {}, {}, {}
    end
    spawned[name] = object
    return object
end
function _SpawnService:SpawnByEntity(template, name, position, parent)
    assert(template.Name == 'HPAnchor' and name == template.Name)
    local anchor = hpAnchor()
    parent.children[name] = anchor
    return anchor
end

local lastEffect
_EffectService = { PlayEffectAttached = function(_, _, target, offset)
    lastEffect = { target = target, offset = offset }
    return 1
end }
_BattleUIController = { GetHealthBarGeometry = function() return { centerX = 0, top = 1 } end }
_FactionWarGuard = { IsGuardProfile = function() return false end }

local function player(profile, userId)
    local user = entity(profile)
    user.PlayerComponent = { ProfileCode = profile, UserId = userId }
    return user
end
local home, away, outsider = player('home', 'one'), player('away', 'two'), player('other', 'three')
_UserService = { LocalPlayer = home }

local actor = entity('Unit', -2)
actor.children.HPAnchor = hpAnchor()
actor.HitComponent = { ColliderOffset = Vector2(0, 0) }
local unit = { Entity = actor, Faction = 'PLAYER', Hp = 5, MaxHp = 10, StandAnimationRUID = '', UpdateNameTag = function() end }
actor.components['script.BattleUnit'], map.units[1] = unit, unit
local session, view = instance(BattleSession, map), instance(BattleView, map)
-- The existing lowerer skips inline @Sync property declarations.
session.Phase, session.Result, session.MatchKey = "DEPLOYMENT", "", ""
session.HomeProfile, session.AwayProfile = "", ""
local hp, hit, projectile = instance(BattleHPBar, actor), instance(BattleHitEffectPresentation, actor), instance(BattleProjectilePresentation, actor)
map.components['script.BattleSession'], map.components['script.BattleView'] = session, view
view:OnBeginPlay()
hp:OnBeginPlay()

local function step()
    view:OnUpdate(0)
    hp:OnUpdate(0)
end
local function barIsGreen(display, green)
    local anchor = display:GetChildByName('HPAnchor')
    local fill = anchor:GetChildByName('HealthBar').PixelRendererComponent.fill
    assert(anchor.Visible and (green and fill.g > fill.r or not green and fill.r > fill.g), 'visible bar uses viewer-relative color')
    return anchor
end

assert(session:BattleMode() == 'LEGACY' and session:ViewerSide(home) == 'PLAYER' and session:SkillSideForPlayer(home) == '')
step()
assert(view:GetDisplayEntity(actor) == actor, 'legacy retains the original')
barIsGreen(actor, true)

local room = instance(TestBattleRoom, map)
function room:IsServer() return false end
room.OwnerProfile, room.OwnerUserId, room.SessionState = 'home', 'one', 'READY'
map.components['script.TestBattleRoom'] = room
session._T.policy = nil -- simulate a new map instance
assert(session:BattleMode() == 'TEST' and session:ViewerSide(outsider) == '')
room.SessionState = 'LEAVING'
assert(session:ViewerSide(home) == 'PLAYER' and session:SkillSideForPlayer(home) == '', 'owner can still see return status but cannot act')
room.SessionState = 'READY'
step()
assert(view:GetDisplayEntity(actor) == actor, 'test deployment uses the original')
session.Phase = 'BATTLE'
assert(view:GetDisplayEntity(actor) == nil, 'wait for the required proxy instead of drawing on the original')
hp:OnUpdate(0)
assert(not actor:GetChildByName('HPAnchor').Visible, 'original HP is hidden while the proxy is loading')
step()
local proxy = assert(view:GetDisplayEntity(actor))
assert(proxy ~= actor and proxy.TransformComponent.WorldPosition.x == -2, 'test combat uses an unmirrored proxy')
local clone = barIsGreen(proxy, true)
session.SessionGeneration = 2
local damage
actor.DamageSkinSettingComponent = { DamageSkinId = { DataId = 'skin' } }
_DamageSkinService = { Play = function(_, visual, skin, delay, amounts, tween, critical, offset)
    damage = { visual = visual, skin = skin, amount = amounts[1], offset = offset }
end }
view:PresentCastleDamage(actor, 7.5, 0.5, 7, session.SessionGeneration - 1)
assert(not damage, 'ignore delayed damage numbers from the previous siege')
view:PresentCastleDamage(actor, 7.5, 0.5, 7, session.SessionGeneration)
assert(damage and damage.visual == proxy and damage.skin == 'skin' and damage.amount == 7
    and damage.offset.x + proxy.TransformComponent.WorldPosition.x == 7.5
    and damage.offset.y + proxy.TransformComponent.WorldPosition.y == 1.5, 'damage is projected above the castle, not the attacker')
assert(not actor:GetChildByName('HPAnchor').Visible)
session.Phase, session.Result = 'RESULT', 'WIN'
step()
assert(view:GetDisplayEntity(actor) == proxy, 'test result retains the live projection')
session.Phase, session.Result = 'DEPLOYMENT', ''
step()
assert(not isvalid(clone) and view:GetDisplayEntity(actor) == actor, 'returning to deployment releases projected HP')
barIsGreen(actor, true)

session.RequireMatchedFormations, session.Phase = true, 'WAITING'
session._T.policy = nil
assert(session:BattleMode() == 'MATCHED' and session:GetTestBattleRoom() == nil, 'formal match takes precedence')
session.MatchKey, session.HomeProfile = 'match', 'home'
assert(session:ViewerSide(home) == '', 'partially replicated match is not yet viewable')
session.AwayProfile, session.Phase = 'away', 'BATTLE'
assert(session:ViewerSide(home) == 'PLAYER' and session:ViewerSide(away) == 'ENEMY' and session:ViewerSide(outsider) == '')
_UserService.LocalPlayer = away
step()
proxy = assert(view:GetDisplayEntity(actor))
assert(proxy.TransformComponent.WorldPosition.x == 3, 'away view reflects x around 0.5')
barIsGreen(proxy, false)
assert(view:ProjectX(view:ProjectX(6, -1), -1) == 6, 'pointer projection inverts drawing')
hit:PlayAttachedEffect('hit', 'HIT', 0.25, 1)
assert(lastEffect.target == proxy and lastEffect.offset.x == -0.25 and lastEffect.offset.y == 1)
projectile:ShowProjectile('one', 'shot', actor, -5, 0, 2)
projectile:LaunchCastleProjectile('castle', 'shot', Vector2(-6.5, 0.5), -4.5, 0.5, 2)
local ball = assert(spawned.Projectile_castle)
local shot = assert(spawned.Projectile_one)
assert(shot.TransformComponent.WorldPosition.x == 6, 'projectile starts in viewer coordinates')
projectile:OnUpdate(1)
assert(ball.TransformComponent.WorldPosition.x == 7.5, 'a castle shot flies to the projected building centre')
assert(shot.TransformComponent.WorldPosition.x == 4 and not shot.SpriteRendererComponent.FlipX, 'projectile flight and facing share the reflection')

_UserService.LocalPlayer = outsider
step()
projectile:OnUpdate(0)
assert(view:GetDisplayEntity(actor) == nil and shot.destroyed and not actor:GetChildByName('HPAnchor').Visible, 'denied viewer gets no fallback presentation')
print('[VRF][BattleProjection] rules PASS: legacy, test transitions, sealed match sides, HP, effects and flight')
