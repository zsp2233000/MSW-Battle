-- Player skills inside the production BattleSession (#135): run through player_skill_session_local.cjs. Fakes only: users, battle units that take the damage they
-- are handed, the storage that would settle monster experience. StepSimulation, the damage batch, the death count, the result and the cast entry are the shipped ones.
Environment = { IsMakerPlay = function() return true end }
local offlineUserId = nil
_MatchFlow = { IsOffline = function(_, userId) return userId == offlineUserId end, PublishState = function() end }
_RoomService = { RoomKey = "match-1" }
-- Whatever RUIDs the designer has filled into the shipped table: effects are animation clips, the cast sound an audio clip.
_SoundService = { PlaySoundAtPos = function() end }
_EffectService = { PlayEffect = function() return 1 end }
local soundRuids = {}
for _, row in ipairs(SHIPPED.rows) do if row.CastSoundRUID ~= "" then soundRuids[row.CastSoundRUID] = true end end
_ResourceService = { LoadAnimationClipAndWait = function() local frames = {} for _ = 1, 60 do table.insert(frames, { Delay = 1 / 60 }) end return { Frames = { ToTable = function() return frames end } } end, GetTypeAndWait = function(_, ruid) return soundRuids[ruid] and ResourceType.AudioClip or ResourceType.AnimationClip end }

local prototypes = { ["script.PlayerSkillCatalog"] = _PlayerSkillCatalog, ["script.PlayerSkillCaster"] = _PlayerSkillCaster }
local function instance(proto, entity)
    local object = setmetatable({ _T = {}, Entity = entity }, { __index = proto })
    if object.OnInitialize ~= nil then object:OnInitialize() end
    return object
end
-- The native JSON encoder, enough of it for the documents the match writes: nested tables, arrays, strings and numbers, keys in order.
local function jsonEncode(value)
    if type(value) == "number" then return tostring(value) end
    if type(value) == "string" then
        local escaped = value:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\t", "\\t"):gsub("\n", "\\n"):gsub("\r", "\\r")
        return '"' .. escaped .. '"'
    end
    if type(value) == "table" then
        if #value > 0 then
            local items = {}
            for _, item in ipairs(value) do table.insert(items, jsonEncode(item)) end
            return "[" .. table.concat(items, ",") .. "]"
        end
        local keys = {}
        for key in pairs(value) do table.insert(keys, key) end
        table.sort(keys)
        local parts = {}
        for _, key in ipairs(keys) do table.insert(parts, '"' .. key .. '":' .. jsonEncode(value[key])) end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return tostring(value)
end

-- The settlement of monster experience is the shipped MonsterLevelStorage over an in-memory storage that answers at once: what a side earns is what the
-- production Settle computes from the deaths the session hands it. The calls are recorded so a test can see who was settled, how often and with what.
local settled = {}
local documents = {}
-- Tables a scenario adds for itself, by name, with the shipped columns.
local extraDatasets = {}
local skillDatasets = { GetTable = function(_, name)
    if name == "SkillData" then return dataset(SHIPPED.columns, SHIPPED.rows) end
    if name == "PlayerSkillSlowTestData" then return dataset(SLOW_TEST.columns, SLOW_TEST.rows) end
    if name == "PlayerSkillStunTestData" then return dataset(STUN_TEST.columns, STUN_TEST.rows) end
    if extraDatasets[name] ~= nil then return dataset(SHIPPED.columns, extraDatasets[name]) end
    return nil
end }
_DataService = skillDatasets
_HttpService = { JSONEncode = function(_, value) return jsonEncode(value) end }
_FactionWarGuard = { IsGuardProfile = function(_, profile) return string.sub(profile, 1, 6) == "guard:" end }
_TimerService = { SetTimerOnce = function() return 1 end, ClearTimer = function() end }
_FormationStorage = documentFixture {
    Read = function(_, profile, key, done)
        local raw = documents[profile .. ":" .. key]
        if raw == nil then done(1000002, key, nil) else done(0, key, raw) end
    end,
    Write = function(_, profile, key, _, encoded, done)
        documents[profile .. ":" .. key] = encoded
        done(0)
    end,
}
local shippedSettle = _MonsterLevelStorage.Settle
function _MonsterLevelStorage:Settle(profile, matchKey, deaths)
    local copy = {}
    for id, count in pairs(deaths) do copy[id] = count end
    table.insert(settled, { profile = profile, matchKey = matchKey, deaths = copy })
    return shippedSettle(self, profile, matchKey, deaths)
end

-- The ground of the field as the native tile map answers it: a cell is walkable unless a test marks it blocked or missing. A cell is the whole number step of a world position.
local function groundTiles(blocked, missing)
    local tiles = {}
    function tiles:ToCellPosition(position) return { x = math.floor(position.x), y = math.floor(position.y) } end
    function tiles:GetTile(cell)
        local key = tostring(cell.x) .. "," .. tostring(cell.y)
        if missing[key] then return nil end
        return { IsCollidable = blocked[key] == true }
    end
    return tiles
end

-- A match room: the map entity that owns the components, the users that stand in it, and the session built the way production builds it.
local function newMatch(options)
    options = options or {}
    -- A match starts with an empty storage and no settlement on record, so a match key can be used by every scenario.
    for key in pairs(documents) do documents[key] = nil end
    for index = #settled, 1, -1 do settled[index] = nil end
    local map = { components = {}, Name = "matchprobe" }
    map.CurrentMap = map
    function map:GetComponent(typeName) return self.components[typeName] end
    function map:AddComponent(typeName) self.components[typeName] = instance(prototypes[typeName], self) end
    map.blocked, map.missing = {}, {}
    map.tiles = groundTiles(map.blocked, map.missing)
    function map:GetChildByName(name)
        if name ~= "RectTileMap" then return nil end
        return { GetComponent = function(_, typeName) if typeName == "RectTileMapComponent" then return map.tiles end return nil end }
    end
    local users = {}
    _UserService = {
        UserEntities = { Values = users },
        GetUserEntityByUserId = function(_, id) for _, user in ipairs(users) do if user.PlayerComponent.UserId == id then return user end end return nil end,
    }
    local session = instance(_BattleSession, map)
    map.components["script.BattleSession"] = session
    if not options.legacy then map:AddComponent("script.PlayerSkillCaster") end
    session.RequireMatchedFormations = options.matched ~= false
    session.MatchKey, session.HomeProfile, session.AwayProfile = "match-1", "home", options.away or "away"
    session._T.units, session._T.deaths = {}, { PLAYER = {}, ENEMY = {} }
    session._T.pendingDamage, session._T.pendingKnockbacks, session._T.eventHistory = {}, {}, {}
    session._T.initialized, session._T.dataReady, session._T.resultEntered = true, true, false
    session._T.monsterCatalog = { GetEffectOffset = function() return { x = 0, y = 0 } end, GetProfile = function() return nil end }
    local coordinator = instance(_MatchedBattle, map)
    coordinator:OnBeginPlay()
    coordinator._T.started = session.RequireMatchedFormations
    session:SetMatchHooks(function(userId) return _MatchFlow:IsOffline(userId) end, nil)
    local published = {}
    function coordinator:ReceiveExperienceResult(receipt, userId)
        table.insert(published, { receipt = receipt, userId = userId })
    end
    local match = { map = map, session = session, users = users, coordinator = coordinator, published = published }
    function match:user(id, profile, here)
        local user = { CurrentMap = here == false and {} or map, PlayerComponent = { ProfileCode = profile, UserId = id } }
        table.insert(users, user)
        return user
    end
    -- A fake battle unit. Its attack is scripted: at step N it queues a hit through the same QueueDamage the native HitEvent handler uses.
    function match:unit(name, faction, monsterId, hp, moveSpeed)
        local entity = { Name = name, Id = name }
        local unit = { Hp = hp, MaxHp = hp, IsDead = false, Faction = faction, CombatState = "MOVE", CurrentTargetName = "", applied = {},
            MonsterId = monsterId, MonsterName = name, StandAnimationRUID = "", Level = 1 }
        function unit:IsAlive() return self.IsDead == false and self.Hp > 0 end
        function unit:ApplyResolvedDamage(amount, attacker, allowHitStop, ruid)
            if amount == nil or amount <= 0 or not self:IsAlive() then return end
            self.Hp = math.max(0, self.Hp - amount)
            table.insert(self.applied, { amount = amount, attacker = attacker, allowHitStop = allowHitStop, ruid = ruid })
            if self.Hp <= 0 then
                self.IsDead = true
                session:NotifyDeath(entity)
            end
        end
        function unit:StopForResult() self.CombatState = "RESULT_STOP" end
        local attack = { stepCount = 0 }
        function attack:CaptureHitPolicy() return { allowHitStop = true, hitEffectRUID = "", hitEffectOffsetX = 0, hitEffectOffsetY = 0, knockbackDistance = 0 } end
        function attack:Advance()
            self.stepCount = self.stepCount + 1
            if self.fire ~= nil and self.stepCount == self.fire.step then session:QueueDamage(self.fire.target.entity, self.fire.amount, entity) end
        end
        local transform = { WorldPosition = { x = 0, y = 0 }, Scale = { x = 1, y = 1, z = 1 } }
        entity.TransformComponent, entity.CurrentMap = transform, map
        entity.HitComponent = { ColliderOffset = { x = 0, y = 0 } }
        local motion, movement = nil, nil
        function entity:Destroy() end
        function entity:GetComponent(typeName)
            if typeName == "script.BattleUnit" then return unit end
            if typeName == "script.BattleUnitMotion" then return motion end
            if typeName == "script.BattleAttackComposition" then return attack end
            if typeName == "TransformComponent" then return transform end
            if typeName == "MovementComponent" then return movement end
            return nil
        end
        if moveSpeed ~= nil then
            -- Use the actual unit and pursuit; integrate only the native RectTile movement at the engine boundary.
            unit = instance(_BattleUnit, entity)
            unit.Faction, unit.Hp, unit.MaxHp, unit.MoveSpeed, unit.HitStopDuration = faction, hp, hp, moveSpeed, 0
            motion = instance(_BattleUnitMotion, entity)
            movement = {
                Stop = function(self) self.vx = 0 end,
                MoveToDirection = function(self, direction) self.vx = direction.x * self.InputSpeed / 1.2 end,
            }
            entity.MovementComponent = movement
            unit._T.motion, unit._T.attackExecution = motion, attack
            motion:Configure(unit, session)
            function attack:GetTargetDirection() return -1 end
            function attack:IsTargetInRange() return false end
            function attack:IsTargetInReachColumn() return false end
            function attack:Advance(delta)
                motion:Advance(delta)
                transform.WorldPosition.x = transform.WorldPosition.x + movement.vx * delta
            end
            function attack:Cancel() end
        end
        local record = { entity = entity, unit = unit, attack = attack, faction = faction, monsterId = monsterId, monsterName = monsterId, unitKind = "TANK", dead = false }
        table.insert(session._T.units, record)
        if faction == "PLAYER" then session.PlayerAlive = session.PlayerAlive + 1 else session.EnemyAlive = session.EnemyAlive + 1 end
        return { entity = entity, unit = unit, attack = attack, record = record }
    end
    -- A real fighter (#139): the shipped BattleUnit, BattleUnitMotion and BattleAttackComposition. Only the engine is faked: the native attack (a strike,
    -- or a ball's arrival, queues its hit through QueueDamage as the HitEvent handler does; a tank's blow first reports itself through OnNativeHit, as
    -- AreaAttack does), the collider overlap that decides the attack range (the horizontal distance), and the RectTile body (#140): the movement writes
    -- the body's velocity, and after each step the body moves by velocity times SpeedFactor. The fake body does not stop at tiles, so whatever keeps
    -- a unit out of an obstacle is the production code's own doing.
    local fighters = {}
    function match:fighter(name, faction, monsterId, options)
        local entity = { Name = name, Id = name, CurrentMap = map, HitComponent = { ColliderOffset = { x = 0, y = 0 } } }
        local transform = { WorldPosition = { x = options.x or 0, y = options.y or 0 }, Scale = { x = 1, y = 1, z = 1 } }
        local body = { MoveVelocity = Vector2(0, 0), SpeedFactor = Vector2(1, 1) }
        function body:SetWorldPosition(position) transform.WorldPosition.x, transform.WorldPosition.y = position.x, position.y end
        local movement = { InputSpeed = 1 }
        function movement:Stop() body.MoveVelocity = Vector2(0, 0) end
        function movement:MoveToDirection(direction) body.MoveVelocity = Vector2(direction.x * self.InputSpeed / 1.2, direction.y * self.InputSpeed / 1.2) end
        entity.TransformComponent, entity.MovementComponent, entity.KinematicbodyComponent = transform, movement, body
        local components = { TransformComponent = transform, MovementComponent = movement, KinematicbodyComponent = body }
        function entity:GetComponent(typeName) return components[typeName] end
        function entity:Destroy() end
        local unit, motion, attack = instance(_BattleUnit, entity), instance(_BattleUnitMotion, entity), instance(_BattleAttackComposition, entity)
        local adapter = {}
        function adapter:Configure(execution) self.execution = execution end
        function adapter:ResetTarget() end
        function adapter:ResolveImpact(target)
            if self.execution:UsesProjectile() then self.execution:LaunchProjectile(target) return end
            if options.knockback ~= nil then self.execution:OnNativeHit(self, target) end
            session:QueueDamage(target, self.execution:RollDamage(), entity)
        end
        function adapter:ResolveProjectileArrival(target) session:QueueDamage(target, self.execution:RollDamage(), entity) end
        components["script.BattleUnit"], components["script.BattleUnitMotion"] = unit, motion
        components["script.BattleAttackComposition"] = attack
        components[options.knockback ~= nil and "script.AreaAttack" or "script.SingleTargetAttack"] = adapter
        local range = options.range or 1
        function attack:IsTargetInRange(target) return math.abs(target.TransformComponent.WorldPosition.x - transform.WorldPosition.x) <= range + 0.000001 end
        function attack:IsTargetInReachColumn() return options.column == true end
        local profile = { MonsterType = options.knockback ~= nil and "TANK" or (options.projectile and "SHOOTER" or "ASSAULT"), KnockbackDistance = options.knockback or 0,
            Level = 1, MaxHp = options.hp or 100, MoveSpeed = options.speed or 1,
            AttackDamageMin = 7, AttackDamageMax = 7, AttackIntervalSeconds = 1, AttackRange = range, AttackRangeY = 0.5, RetargetIntervalSeconds = 0.5,
            ImpactDelaySeconds = 0.3, AttackEffectDelaySeconds = 0.3, HitStopDurationSeconds = 0.2, DieAnimationRUID = "",
            ProjectileRUID = options.projectile and string.rep("b", 32) or "", ProjectileSpeed = 2, AttackSoundRUID = "", AttackEffectRUID = "",
            AttackAnimationDurationSeconds = 0.5, HitAnimationDurationSeconds = 0.3 }
        unit:ConfigurePresentation(profile)
        assert(unit:Configure(faction, name, profile, 0), "the fighter is configured")
        local record = { entity = entity, unit = unit, attack = attack, faction = faction, monsterId = monsterId, monsterName = monsterId, unitKind = profile.MonsterType, dead = false }
        table.insert(session._T.units, record)
        if faction == "PLAYER" then session.PlayerAlive = session.PlayerAlive + 1 else session.EnemyAlive = session.EnemyAlive + 1 end
        table.insert(fighters, { transform = transform, body = body })
        return { entity = entity, unit = unit, attack = attack, record = record, position = transform.WorldPosition }
    end
    function match:begin()
        assert(session:LoadPlayerSkills(), "the match loads its skills: " .. tostring(session.ConfigurationError))
        assert(session._T.skillCaster:BindSide("PLAYER",session.HomeProfile,nil))
        assert(session._T.skillCaster:BindSide("ENEMY",session.AwayProfile,nil))
        session.Phase = "BATTLE"
    end
    match.clock = 0
    function match:steps(count)
        for _ = 1, count do
            session:StepSimulation(1 / 60)
            for _, fighter in ipairs(fighters) do
                local velocity, factor = fighter.body.MoveVelocity, fighter.body.SpeedFactor
                fighter.transform.WorldPosition.x = fighter.transform.WorldPosition.x + velocity.x * factor.x / 60
                fighter.transform.WorldPosition.y = fighter.transform.WorldPosition.y + velocity.y * factor.y / 60
            end
            match.clock = match.clock + 1
        end
    end
    function match:stepsTo(clock) assert(clock >= match.clock, "the clock only runs forward"); match:steps(clock - match.clock) end
    return match
end

-- DRAW: a player skill and a monster attack each finish the last unit of a side in the same step. One result, a draw; each death is counted once, for the
-- side of the monster that died, and each human side is settled once with its own dead monster, never with the one its killer had.
do
    local match = newMatch()
    local session = match.session
    match:user("u-home", "home")
    match:user("u-away", "away")
    local lastHome = match:unit("home_last", "PLAYER", "monster_home", 15)
    local lastAway = match:unit("away_last", "ENEMY", "monster_away", 15)
    -- The away monster's blow lands on the 15th step, which is when the home player's skill is due (0.25 s = 15 steps).
    lastAway.attack.fire = { step = 15, target = lastHome, amount = 30 }
    match:begin()
    local cast = session._T.skillCaster:TryCastSkillForUser("u-home", 1)
    check(cast.accepted == true, "the home player's skill is accepted: " .. tostring(cast.reason))
    match:steps(14)
    check(session.Phase == "BATTLE" and lastHome.unit.Hp == 15 and lastAway.unit.Hp == 15, "nothing has landed yet")
    match:steps(1)
    check(lastHome.unit.IsDead and lastAway.unit.IsDead, "both last units fell in the same step")
    check(session.Phase == "RESULT" and session.Result == "DRAW", "the verdict is a draw, decided after the whole batch: " .. session.Result)
    check(session.PlayerAlive == 0 and session.EnemyAlive == 0, "no unit is left on either side")
    check(session._T.deaths.PLAYER.monster_home == 1 and session._T.deaths.ENEMY.monster_away == 1, "each death is counted once, under the side of the monster that died")
    check(lastAway.unit.applied[1].amount == 20 and lastAway.unit.applied[1].allowHitStop == true and lastAway.unit.applied[1].attacker == nil, "the skill's hit is the fixed 20, with no attacker, and it asks for the hit stop")
    check(lastHome.unit.applied[1].amount == 30 and lastHome.unit.applied[1].attacker == lastAway.entity, "the monster's hit keeps its attacker")
    check(session.ResultDeaths == '{"PLAYER":{"monster_home":1},"ENEMY":{"monster_away":1}}', "the result deaths of both sides: " .. session.ResultDeaths)
    check(#settled == 0, "combat itself makes no storage calls")
    local report = session:ResultReport()
    report.deaths.PLAYER.monster_home = 999
    match.coordinator:OnUpdate(0.25)
    check(#settled == 2, "each human side is settled once by the coordinator")
    local byProfile = {}
    for _, record in ipairs(settled) do byProfile[record.profile] = record end
    check(byProfile.home.deaths.monster_home == 1 and byProfile.home.deaths.monster_away == nil, "home earns experience for its own fallen monster only")
    check(byProfile.away.deaths.monster_away == 1 and byProfile.away.deaths.monster_home == nil, "away earns experience for its own fallen monster only, not for the kill it made")
    check(byProfile.home.matchKey == "match-1" and byProfile.away.matchKey == "match-1", "under the match key")
    -- The formal receipts, as the session publishes them: each human side's own fallen monster earns one experience point once (Lv1 needs one point for Lv2),
    -- and neither side is credited with the monster it killed (ADR 0005).
    local receipts = match.coordinator:GetExperienceResults()
    check(receipts.home.status == "SAVED" and receipts.away.status == "SAVED", "both receipts are saved")
    local homeGain, awayGain = receipts.home.monsters.monster_home, receipts.away.monsters.monster_away
    check(homeGain ~= nil and homeGain.gained == 1 and homeGain.before.level == 1 and homeGain.after.level == 2 and homeGain.after.experience == 0, "home: its fallen monster counted once")
    check(awayGain ~= nil and awayGain.gained == 1 and awayGain.before.level == 1 and awayGain.after.level == 2 and awayGain.after.experience == 0, "away: its fallen monster counted once")
    check(receipts.home.monsters.monster_away == nil and receipts.away.monsters.monster_home == nil, "neither receipt carries the monster its side killed")
    check(receipts.home.matchId == "match-1" and receipts.away.matchId == "match-1", "both under the match key")
    match:steps(20)
    match.coordinator:OnUpdate(0.25)
    check(#match.published == 2, "unchanged receipts are not sent twice")
    match.coordinator:HandleResultReconnect({ UserId = "u-home" })
    match.coordinator:OnUpdate(0.25)
    check(#match.published == 3 and match.published[3].userId == "u-home" and match.published[3].receipt.status == "SAVED",
        "a reconnect rearms only the retained participant's receipt")
    check(#settled == 2 and session.Result == "DRAW", "later steps change nothing: one result, no second settlement")
    local again = match.coordinator:GetExperienceResults()
    check(again.home.monsters.monster_home.gained == 1 and again.away.monsters.monster_away.gained == 1, "and no experience is counted twice")
    check(session._T.skillCaster:GetPendingCount() == 0, "nothing is left waiting")
end

-- SKILL KILL: the skill alone takes the last unit of the other side. The unit's own side earns the experience of its death, once; the caster's side earns none for it.
do
    local match = newMatch()
    local session = match.session
    match:user("u-home", "home")
    match:user("u-away", "away")
    match:unit("home_a", "PLAYER", "monster_home", 400)
    local awayLast = match:unit("away_last", "ENEMY", "monster_away", 15)
    match:begin()
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == true, "the skill is cast")
    match:steps(15)
    check(awayLast.unit.IsDead and session.Phase == "RESULT" and session.Result == "WIN", "the skill's hit takes the last enemy and the home side wins: " .. session.Result)
    match.coordinator:OnUpdate(0.25)
    local receipts = match.coordinator:GetExperienceResults()
    check(receipts.away.monsters.monster_away ~= nil and receipts.away.monsters.monster_away.gained == 1, "the fallen monster's own side earns its experience, once")
    check(next(receipts.home.monsters) == nil, "the side that cast the killing skill earns nothing for it")
    check(#settled == 2, "both human sides were settled once")
end

-- A guard's falling roster ends the battle but earns no player storage record.
do
    local match = newMatch({ away = "guard:gushan" })
    match:user("u-home", "home")
    match:unit("home_a", "PLAYER", "monster_home", 400)
    match:unit("guard_a", "ENEMY", "monster_guard", 15)
    match:begin()
    match.session:SetMatchHooks(nil, function() match.coordinator:SettleExperience(match.session) end)
    check(match.session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted, "home can fight the guard")
    match:steps(15)
    check(match.session.Result == "WIN" and #settled == 1 and settled[1].profile == "home", "the result hook settles only the human")
    match.coordinator:OnUpdate(0.25)
    check(#settled == 1 and #match.published == 1 and match.published[1].userId == "u-home", "coordinator neither credits nor publishes to a guard")
end

-- CAST EFFECT: the effect plays where the caster's avatar stands in each viewer's own view, once per accepted cast, mirrored for the viewer on the other side.
do
    local castRuid = string.rep("a", 32)
    local rows = { copyRow(SHIPPED.rows[1], { CastEffectRUID = castRuid }) }
    _DataService = { GetTable = function() return dataset(SHIPPED.columns, rows) end }
    local played = {}
    _EffectService = { PlayEffect = function(_, ruid, entity, position, rotation, scale, loop)
        table.insert(played, { ruid = ruid, entity = entity, x = position.x, y = position.y, scale = scale, loop = loop })
        return #played
    end }
    local function view(viewerProfile, homeAtX, awayAtX, offsetSign)
        local match = newMatch()
        local home = match:user("u-home", "home")
        local away = match:user("u-away", "away")
        match:user("u-spectator", "spectator")
        match:unit("home_1", "PLAYER", "monster_home", 400)
        match:unit("away_1", "ENEMY", "monster_away", 400)
        match:begin()
        local avatars = {
            { entity = { Name = "ViewAvatar_1", TransformComponent = { WorldPosition = { x = homeAtX, y = 4.2, z = 0 } } } },
            { entity = { Name = "ViewAvatar_2", TransformComponent = { WorldPosition = { x = awayAtX, y = 4.2, z = 0 } } } },
        }
        local shown = instance(_BattleView, match.map)
        shown._T.avatars = avatars
        match.map.components["script.BattleView"] = shown
        local viewer = viewerProfile == "home" and home or (viewerProfile == "away" and away or match.users[3])
        _UserService.LocalPlayer = viewer
        return match, avatars
    end
    local function lastEffect() return played[#played] end
    local function castEffect(match, profile, ruid, x, y)
        match.map:GetComponent("script.BattleView"):PlayCastEffect(profile, ruid, x, y, match.session.SessionGeneration)
    end

    -- The home player's view: its own avatar on the left, the opponent's mirrored to the right.
    local match, avatars = view("home", -6.5, 7.5)
    check(match.session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == true, "home casts")
    check(#played == 1 and lastEffect().ruid == castRuid and lastEffect().entity == avatars[1].entity, "its effect is on the home avatar")
    check(lastEffect().x == -6.5 and lastEffect().y == 4.2, "exactly where the avatar stands, with no offset registered")
    check(lastEffect().scale.x == 1 and lastEffect().scale.y == 1 and lastEffect().loop == false, "upright, full size, once: an avatar drawn mirrored cannot flip it")
    check(match.session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == false and #played == 1, "a refused press plays no effect")
    check(match.session._T.skillCaster:TryCastSkillForUser("u-away", 1).accepted == true and lastEffect().entity == avatars[2].entity and lastEffect().x == 7.5, "the opponent's cast shows on the opponent's avatar")
    castEffect(match, "home", castRuid, 0.4, 0.3)
    check(math.abs(lastEffect().x - (-6.1)) < 0.0001 and math.abs(lastEffect().y - 4.5) < 0.0001, "a registered offset moves it to the right and up for the unmirrored viewer")
    castEffect(match, "away", castRuid, 0.4, 0.3)
    check(math.abs(lastEffect().x - 7.9) < 0.0001, "and for the opponent's avatar too")

    -- The away player's view of the same match: the field is mirrored, so the avatars swap sides and an offset runs the other way.
    local mirrored, mirroredAvatars = view("away", 7.5, -6.5)
    played = {}
    castEffect(mirrored, "home", castRuid, 0.4, 0.3)
    check(lastEffect().entity == mirroredAvatars[1].entity and math.abs(lastEffect().x - 7.1) < 0.0001, "the mirrored viewer sees the home avatar on the right and the offset mirrored")
    castEffect(mirrored, "away", castRuid, 0.4, 0.3)
    check(lastEffect().entity == mirroredAvatars[2].entity and math.abs(lastEffect().x - (-6.9)) < 0.0001, "and its own avatar on the left with the offset mirrored")

    -- A spectator, a blank RUID and a stranger's profile play nothing.
    local watching = view("spectator", -6.5, 7.5)
    played = {}
    castEffect(watching, "home", castRuid, 0, 0)
    check(#played == 0, "a spectator is on neither side and sees no cast effect")
    local own = view("home", -6.5, 7.5)
    castEffect(own, "home", "", 0, 0)
    castEffect(own, "someone-else", castRuid, 0, 0)
    check(#played == 0, "a blank RUID and a profile that is not a side play nothing")
    _DataService = skillDatasets
end

-- CAST SOUND: heard at the caster's avatar in each viewer's own view, by the sides of the match only; blank plays nothing.
do
    local soundRuid = string.rep("b", 32)
    local heard = {}
    _SoundService = { PlaySoundAtPos = function(_, ruid, position, listener) table.insert(heard, { ruid = ruid, x = position.x, listener = listener }) end }
    local function sounds(viewerProfile, homeAtX, awayAtX)
        local match = newMatch()
        local home = match:user("u-home", "home")
        local away = match:user("u-away", "away")
        local spectator = match:user("u-spectator", "spectator")
        local shown = instance(_BattleView, match.map)
        shown._T.avatars = { { entity = { TransformComponent = { WorldPosition = { x = homeAtX, y = 4.2, z = 0 } } } },
            { entity = { TransformComponent = { WorldPosition = { x = awayAtX, y = 4.2, z = 0 } } } } }
        match.map.components["script.BattleView"] = shown
        _UserService.LocalPlayer = viewerProfile == "home" and home or (viewerProfile == "away" and away or spectator)
        return match
    end
    local function castSound(match, profile, ruid)
        match.map:GetComponent("script.BattleView"):PlayCastSound(profile, ruid, match.session.SessionGeneration)
    end
    local match = sounds("home", -6.5, 7.5)
    castSound(match, "home", soundRuid)
    check(#heard == 1 and heard[1].ruid == soundRuid and heard[1].x == -6.5 and heard[1].listener ~= nil, "the home viewer hears the home cast at the home avatar")
    castSound(match, "away", soundRuid)
    check(#heard == 2 and heard[2].x == 7.5, "and the opponent's at the opponent's avatar")
    heard = {}
    castSound(sounds("away", 7.5, -6.5), "home", soundRuid)
    check(#heard == 1 and heard[1].x == 7.5, "the mirrored viewer hears it where it sees the avatar")
    heard = {}
    castSound(sounds("spectator", -6.5, 7.5), "home", soundRuid)
    castSound(sounds("home", -6.5, 7.5), "home", "")
    castSound(sounds("home", -6.5, 7.5), "someone-else", soundRuid)
    check(#heard == 0, "a spectator, a blank RUID and a profile that is not a side hear nothing")
end

-- WHO: the sender decides who casts, and only a side of this match, standing in this room, during the battle.
do
    local match = newMatch()
    local session = match.session
    match:user("u-home", "home")
    match:user("u-spectator", "spectator")
    match:user("u-elsewhere", "away", false)
    local mine = match:unit("home_1", "PLAYER", "monster_home", 400)
    local theirs = match:unit("away_1", "ENEMY", "monster_away", 400)
    match:begin()
    local function refused(userId, reason, label)
        local result = session._T.skillCaster:TryCastSkillForUser(userId, 1)
        check(result.accepted == false and result.reason == reason, label .. ": " .. tostring(result.reason))
    end
    refused("u-spectator", "NOT_PARTICIPANT", "a spectator standing in the room")
    refused("u-elsewhere", "NOT_PARTICIPANT", "a side of the match standing in another map")
    refused("nobody", "NOT_PARTICIPANT", "a user that does not exist")
    refused(nil, "NOT_PARTICIPANT", "no user at all")
    check(session._T.skillCaster:GetStatus("home", 1).usesLeft == 2 and session._T.skillCaster:GetStatus("away", 1).usesLeft == 2, "none of those cost a use")
    for _, phase in ipairs({ "DEPLOYMENT", "WAITING", "RESULT", "ABORTED", "CONFIG_ERROR" }) do
        session.Phase = phase
        refused("u-home", "NOT_BATTLE", "the " .. phase .. " phase")
    end
    session.Phase = "BATTLE"
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == true, "the home participant casts in the battle")
    -- ADR 0014: a disconnected user can still have an entity in the room. The matchmaking presence boundary marks it offline.
    offlineUserId = "u-home"
    refused("u-home", "NOT_PARTICIPANT", "a disconnected player whose entity is retained")
    match:steps(15)
    check(theirs.unit.Hp == 380, "the already accepted cast still hits once while its caster is offline")
    offlineUserId = nil
    -- ADR 0017: a side that arrives after the battle began is a side like any other, and a reconnect keeps what the profile spent.
    match:user("u-away-late", "away")
    check(session._T.skillCaster:TryCastSkillForUser("u-away-late", 1).accepted == true, "a late arrival casts at once, on its own clocks")
    match:user("u-home-again", "home")
    refused("u-home-again", "SHARED_COOLDOWN", "the same profile on a new entity (a reconnect) finds its cooldown still running")
    check(session._T.skillCaster:GetStatus("home", 1).usesLeft == 1, "and its use still spent")
    match:steps(15)
    check(mine.unit.Hp == 380 and theirs.unit.Hp == 380, "each side's skill hit the other side's unit once")
end

-- Both RPCs authorize their sender, but keep their distinct reply and cooldown behavior.
do
    local match = newMatch()
    local session = match.session
    local home = match:user("u-home", "home")
    match:user("u-away", "away")
    match:unit("home_1", "PLAYER", "monster_home", 400)
    match:unit("away_1", "ENEMY", "monster_away", 400)
    match:begin()
    local reply, replies = nil, 0
    function session._T.skillCaster:ReceiveCastReply(matchKey, serial, accepted, reason, to)
        reply = { matchKey = matchKey, serial = serial, accepted = accepted, reason = reason, to = to }
        replies = replies + 1
    end
    local function refusedPair(userId, fieldSlot, pointSlot, reason)
        senderUserId = userId
        local before = replies
        session._T.skillCaster:RequestCastPlayerSkill(fieldSlot)
        check(replies == before + 1 and reply.matchKey == "match-1" and reply.serial == 0 and not reply.accepted
            and reply.reason == reason and reply.to == userId, "field refusal is sent only to the sender: " .. reason)
        session._T.skillCaster:RequestCastPlayerSkillAt(pointSlot, 3, 1, 71)
        check(replies == before + 2 and reply.matchKey == "match-1" and reply.serial == 71 and not reply.accepted
            and reply.reason == reason and reply.to == userId, "point refusal echoes the sender's serial: " .. reason)
    end

    senderUserId = "u-home"
    session._T.skillCaster:RequestCastPlayerSkill(1)
    check(replies == 0 and session._T.skillCaster.HomeSkillState ~= "", "accepted field press sends no explicit reply and publishes the spent use")
    match:steps(120)
    session._T.skillCaster:RequestCastPlayerSkillAt(4, 3, 1, 70)
    check(replies == 1 and reply.accepted and reply.serial == 70 and reply.to == "u-home", "accepted point press replies to its sender")
    local homeState = session._T.skillCaster.HomeSkillState

    offlineUserId = "u-home"
    check(home.CurrentMap == match.map and session:ParticipantSide("home") == "PLAYER", "the disconnected entity and sealed side both remain")
    refusedPair("u-home", 1, 4, "NOT_PARTICIPANT")
    session.Phase = "RESULT"
    refusedPair("u-home", 5, 5, "NOT_PARTICIPANT")
    refusedPair("u-away", 5, 5, "NOT_BATTLE")
    local caster = session._T.skillCaster
    caster._T.session = nil
    check(caster:TryCastSkillForUser("u-home", 5, nil).reason == "NO_SKILLS" and caster:TryCastSkillForUser("u-home", 5, {x=3,y=1}).reason == "NO_SKILLS", "detached caster refuses field and point")
    caster._T.session = session
    session.Phase = "BATTLE"
    check(session._T.skillCaster.HomeSkillState == homeState and session._T.skillCaster.AwaySkillState == "", "no refusal changes the replicated uses or deadlines for either side")

    match:user("u-home-again", "home")
    refusedPair("u-home-again", 1, 4, "SHARED_COOLDOWN")
    match:steps(120)
    refusedPair("u-home-again", 1, 4, "SKILL_COOLDOWN")
    local slots = projectSkillBar(session._T.skillCaster.HomeSkillBarDefinition, session._T.skillCaster.HomeSkillBarDetails, session._T.skillCaster.HomeSkillState, _UtilLogic.ServerElapsedSeconds)
    check(slots[1].count == "1" and slots[4].count == "2", "reconnected profile still has exactly one spent use on each slot")
    offlineUserId, senderUserId = nil, nil
end

-- #148: enter via the test room's authorized ownership and deployment boundary, then use the same two RPCs as a matched player.
do
    local match = newMatch({ matched = false })
    local battle, map = match.session, match.map
    local owner = match:user('gm-user', 'gm-profile')
    match:user('other-user', 'other-gm')
    match:user('ordinary-user', 'ordinary')
    for _, user in ipairs(match.users) do
        user.GetComponent = function() return nil end
        user.GetChildComponentsByTypeName = function() return {} end
    end
    local room = instance(_TestBattleRoom, map)
    map.components['script.TestBattleRoom'] = room
    function room:IsServer() return true end
    local oldRoom, oldGM, oldEntities = _RoomService, _GMCommandService, _EntityService
    _EntityService = { GetEntityByPath = function(_, path)
        if path == '/maps/testbattle' then
            return { GetChildByName = function() return { RectTileMapComponent = map.tiles } end }
        end
    end }
    _RoomService = { RoomKey = 'test-one', IsInstanceRoom = function() return true end }
    _GMCommandService = { IsGM = function(_, profile) return profile == 'gm-profile' or profile == 'other-gm' end }
    -- Model the trusted room assignment, not a match ticket. Substitute only the trusted metadata source and native spawning.
    function room:LoadSession(key)
        return { roomKey = key, sessionId = 'one', ownerUserId = 'gm-user', ownerProfile = 'gm-profile', originMap = 'formationlobby' }
    end
    battle.SessionGeneration = 0
    function battle:GetDeploymentOptions() return { { monsterId = 'tank', monsterName = 'Tank' } } end
    function battle:GetMonsterProfile() return { ModelId = 'battleunit' } end
    local roster = {}
    function battle:SpawnConfiguredUnit(_, name, side, _, position)
        local fighter = match:unit(name, side, 'tank', 400)
        fighter.entity.TransformComponent.WorldPosition = Vector3(position.x, position.y, position.z)
        fighter.entity.KinematicbodyComponent = { SetWorldPosition = function(_, point)
            fighter.entity.TransformComponent.WorldPosition = Vector3(point.x, point.y, 0)
        end }
        table.insert(roster, fighter)
        return fighter.entity
    end
    local reply
    local rpcCaster = map.components["script.PlayerSkillCaster"]
    function rpcCaster:ReceiveCastReply(_, _, accepted, reason, userId)
        reply = { accepted = accepted, reason = reason, userId = userId }
    end
    room:OnBeginPlay()
    _UserService.LocalPlayer = owner
    check(_PlayerSkillInput:GetCastableSession() == nil, 'the GM sees no skill controls while configuring teams')
    local function field(userId, generation)
        senderUserId, reply = userId, nil
        battle._T.skillCaster:RequestCastPlayerSkill(1, generation or battle.SessionGeneration)
    end
    local function point(userId, x, y)
        senderUserId, reply = userId, nil
        battle._T.skillCaster:RequestCastPlayerSkillAt(4, x, y, 17, battle.SessionGeneration)
    end
    field('gm-user')
    check(reply ~= nil and reply.reason == 'NOT_BATTLE', 'GM casts are refused during deployment')
    senderUserId = 'gm-user'
    room:RequestDeployment('ADD', 'PLAYER', 'tank', 0, -6, 0)
    room:RequestDeployment('ADD', 'ENEMY', 'tank', 0, 6, 0)
    room:RequestDeployment('ADD', 'ENEMY', 'tank', 0, 6, 2)
    room:RequestDeployment('START', '', '', 0, 0, 0)
    check(battle:IsBattleActive() and #roster == 3, 'the authorized GM started a valid test battle')
    check(battle.MatchKey == '' and not battle.RequireMatchedFormations and battle:ParticipantSide('gm-profile') == '', 'the GM is not a sealed match participant')
    check(_PlayerSkillInput:GetCastableSession() == battle, 'the owning GM sees the formal controls in battle')
    _UserService.LocalPlayer = _UserService:GetUserEntityByUserId('other-user')
    check(_PlayerSkillInput:GetCastableSession() == nil, 'another GM in the room sees no skill controls')
    _UserService.LocalPlayer = owner
    for _, userId in ipairs({ 'other-user', 'ordinary-user' }) do
        point(userId, 6, 0)
        check(reply ~= nil and not reply.accepted and reply.userId == userId, 'only this room owner may confirm a point')
        field(userId)
        check(reply ~= nil and not reply.accepted, 'only this room owner may cast a field skill')
    end
    owner.CurrentMap = { Name = 'testbattle' }
    field('gm-user')
    check(reply ~= nil and not reply.accepted, 'requests to the previous room fail even on another instance of the same map')
    owner.CurrentMap = map
    check(battle._T.skillCaster.HomeSkillState == '' and battle._T.skillCaster.AwaySkillState == '', 'refused inputs spend no uses')
    field('gm-user')
    check(reply == nil and battle._T.skillCaster.HomeSkillState:match('^1\t1\t') ~= nil, 'the formal field cast spends one of two uses for the left only')
    point('gm-user', 6, 0)
    check(reply.reason == 'SHARED_COOLDOWN', 'the field cast also cools the point slot')
    match:steps(14)
    check(roster[2].unit.Hp == 400 and roster[3].unit.Hp == 400, 'field damage waits for the shipped hit time')
    match:steps(1)
    check(roster[1].unit.Hp == 400 and roster[2].unit.Hp == 380 and roster[3].unit.Hp == 380, 'field damage hits both right-side units only')
    match:stepsTo(61)
    field('gm-user')
    check(reply.reason == 'SKILL_COOLDOWN', 'the field slot still observes its individual cooldown')
    point('gm-user', 6, 0)
    check(reply.accepted, 'the same owner confirms a legal point after shared cooldown')
    match:steps(80)
    check(roster[1].unit.Hp == 400 and roster[2].unit.Hp == 370 and roster[3].unit.Hp == 380, 'the point hits only the right-side unit inside its circle')
    match:stepsTo(841)
    field('gm-user')
    check(reply == nil and battle._T.skillCaster.HomeSkillState:match('^1\t0\t') ~= nil, 'the last field use is spent after its cooldown')
    match:stepsTo(1682)
    field('gm-user')
    check(reply.reason == 'NO_USES', 'waiting does not replenish the formal use limit')
    check(battle._T.skillCaster.AwaySkillState == '', 'the right side has no skill caster')
    battle:QueueDamage(roster[1].entity, 400, roster[2].entity)
    match:steps(1)
    field('gm-user')
    check(battle.Phase == 'RESULT' and reply.reason == 'NOT_BATTLE' and battle._T.skillCaster.HomeSkillState == '' and #settled == 0, 'the test result closes skills and never settles player experience')
    check(_PlayerSkillInput:GetCastableSession() == nil, 'the GM sees no skill controls after the result')

    -- #149: commands go through the owner RPC; the same session and production caster run every round.
    local function command(action, generation, user)
        senderUserId = user or 'gm-user'
        room:RequestRoundAction(action, generation or battle.SessionGeneration)
    end
    local function checkFresh(leftX)
        local left, right = battle:GetLivingUnits('PLAYER'), battle:GetLivingUnits('ENEMY')
        check(#left == 1 and #right == 2, 'the original teams are restored, including duplicate monsters')
        check(left[1].TransformComponent.WorldPosition.x == leftX
            and right[1].TransformComponent.WorldPosition.x == 6
            and right[1].TransformComponent.WorldPosition.y == 0
            and right[2].TransformComponent.WorldPosition.y == 2, 'the starting positions are restored')
        for _, entity in ipairs({left[1], right[1], right[2]}) do
            local unit = entity:GetComponent('script.BattleUnit')
            check(unit.MonsterId == 'tank' and unit.Level == 1 and unit.Hp == 400, 'the roster starts at full Lv1 health')
        end
        check(battle.Result == '' and battle:ResultReport() == nil and battle._T.skillCaster.HomeSkillState == '', 'no old verdict or skill spend survives')
        return left[1], right[1]:GetComponent('script.BattleUnit')
    end
    local resultGeneration = battle.SessionGeneration
    command('REPLAY', resultGeneration, 'other-user')
    check(battle.Phase == 'RESULT', 'another GM cannot replay the result')
    command('REPLAY')
    check(battle:IsBattleActive() and battle.SessionGeneration > resultGeneration, 'replay starts a new round directly')
    local shown = instance(_BattleView, map)
    map.components['script.BattleView'] = shown
    local oldEffectService, played = _EffectService, {}
    _EffectService = {
        PlayEffect = function(_, ruid) table.insert(played, ruid) return #played end,
        RemoveEffect = function() end,
    }
    shown:PlayPointEffect(6, 0, 'old-round', 0, 0, resultGeneration)
    shown:PlayPointEffect(6, 0, 'new-round', 0, 0, battle.SessionGeneration)
    check(#played == 1 and played[1] == 'new-round', 'an old multicast point effect cannot appear in the replay')
    _EffectService = oldEffectService
    map.components['script.BattleView'] = nil
    local left, right = checkFresh(-6)
    field('gm-user', resultGeneration)
    check(battle._T.skillCaster.HomeSkillState == '', 'an old cast request cannot spend a new round use')
    field('gm-user')
    check(reply == nil and battle._T.skillCaster.HomeSkillState:match('^1\t1\t') ~= nil, 'the fresh round can cast immediately with restored uses')
    left.TransformComponent.WorldPosition.x = -2 -- native movement after the snapshot
    command('STOP', resultGeneration)
    check(battle:IsBattleActive(), 'an old stop command cannot stop the new round')
    command('STOP')
    check(battle:IsDeploymentOpen() and _PlayerSkillInput:GetCastableSession() == nil, 'stop restores editable deployment rather than a result')
    local restoredLeft = checkFresh(-6)
    senderUserId = 'gm-user'
    room:RequestDeployment('MOVE', 'PLAYER', '', restoredLeft:GetComponent('script.BattleUnit').DeploymentOrder, -5, 0)
    room:RequestDeployment('START', '', '', 0, 0, 0)
    check(battle:IsBattleActive(), 'the restored deployment can be edited and started')
    left, right = checkFresh(-5)
    match:steps(16)
    check(right.Hp == 400, 'the stopped round never lands its pending skill')

    field('gm-user')
    check(reply == nil, 'a second pending skill is accepted in the fresh round')
    battle:QueueDamage(left, 400, battle:GetLivingUnits('ENEMY')[1])
    match:steps(1)
    check(battle.Phase == 'RESULT' and battle.Result == 'LOSE', 'the natural verdict beats the pending strike')
    command('REPLAY')
    left, right = checkFresh(-5)
    match:steps(16)
    check(right.Hp == 400, 'the finished round never lands its pending skill after replay')
    field('gm-user')
    match:steps(16)
    check(reply == nil and right.Hp == 380, 'a new cast still lands after a replay')
    battle:QueueDamage(left, 400, battle:GetLivingUnits('ENEMY')[1])
    match:steps(1)
    command('EDIT')
    check(battle:IsDeploymentOpen() and #settled == 0 and next(documents) == nil, 'return to configuration without formal settlement')
    checkFresh(-5)
    senderUserId = nil
    _RoomService, _GMCommandService, _EntityService = oldRoom, oldGM, oldEntities
end

-- NOT MATCHED, NO TABLE: an ordinary non-matched map has no skills; a broken or missing table stops a matched one like MonsterData does.
do
    local plain = newMatch({ matched = false, legacy = true })
    check(plain.session._T.skillCaster == nil and plain.map:GetComponent("script.PlayerSkillCaster") == nil, "legacy has no caster or callable skill RPC")

    local broken = newMatch()
    local columns = SHIPPED.columns
    local bad = {}
    for key, value in pairs(SHIPPED.rows[1]) do bad[key] = value end
    bad.Damage = "-5"
    _DataService = { GetTable = function() return dataset(columns, { bad }) end }
    check(broken.session:LoadPlayerSkills() == false, "a table with a negative damage is refused")
    check(broken.session.Phase == "CONFIG_ERROR" and broken.session.ConfigurationError ~= "", "and the match stops")
    check(string.find(broken.session._T.configurationErrorDetail, "Damage", 1, true) ~= nil, "naming the field: " .. tostring(broken.session._T.configurationErrorDetail))
    local missing = newMatch()
    _DataService = { GetTable = function() return nil end }
    check(missing.session:LoadPlayerSkills() == false and missing.session.Phase == "CONFIG_ERROR", "a missing table stops the match too")
    _DataService = skillDatasets
end

-- ENDS: whatever ends a match leaves no skill waiting, and the next match starts with every use.
do
    -- A result that arrives before the hit: the skill never lands, nobody can cast, and the survivors keep their HP.
    local match = newMatch()
    local session = match.session
    match:user("u-home", "home")
    match:user("u-away", "away")
    local homeLast = match:unit("home_last", "PLAYER", "monster_home", 15)
    local awayA = match:unit("away_a", "ENEMY", "monster_away", 400)
    awayA.attack.fire = { step = 5, target = homeLast, amount = 30 }
    match:begin()
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == true, "home casts")
    match:steps(5)
    check(session.Phase == "RESULT" and session.Result == "LOSE", "the result came first, after the home side's last unit fell: " .. session.Phase .. " " .. session.Result)
    check(session._T.skillCaster:GetPendingCount() == 0, "the cast that was waiting is gone")
    match:steps(60)
    check(awayA.unit.Hp == 400 and #awayA.unit.applied == 0, "it never hit")
    local late = session._T.skillCaster:TryCastSkillForUser("u-away", 1)
    check(late.accepted == false and late.reason == "NOT_BATTLE", "and nobody casts after the result: " .. tostring(late.reason))

    -- A room that is reclaimed mid-battle: the match is aborted and what was waiting is dropped.
    local aborted = newMatch()
    aborted:user("u-home", "home")
    aborted:unit("home_1", "PLAYER", "monster_home", 400)
    local target = aborted:unit("away_1", "ENEMY", "monster_away", 400)
    aborted:begin()
    local caster = aborted.session._T.skillCaster
    check(aborted.session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == true and caster:GetPendingCount() == 1, "a cast is waiting")
    aborted.coordinator:OnEndPlay()
    aborted.session:OnEndPlay()
    check(aborted.session.Phase == "ABORTED" and caster:GetPendingCount() == 0, "an aborted room drops it")
    aborted:steps(30)
    check(target.unit.Hp == 400, "and nothing lands afterwards")

    -- A new roster is a new match: the uses and cooldowns start over and nothing is left waiting.
    local again = newMatch()
    again:user("u-home", "home")
    again:unit("home_1", "PLAYER", "monster_home", 400)
    local enemy = again:unit("away_1", "ENEMY", "monster_away", 400)
    again:begin()
    local againCaster = again.session._T.skillCaster
    check(again.session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == true, "a cast, and a use spent")
    again.session:ResetRosterState()
    check(againCaster:GetPendingCount() == 0 and againCaster:GetStatus("home", 1).usesLeft == 2 and againCaster:GetStatus("home", 1).cooldownRemaining == 0, "the new roster starts with the full uses and no cooldown")
    check(enemy.unit.Hp == 400, "and the old cast never lands")
end

-- POINT (#137): the session judges the centre with the field's own placement rule over the native ground, takes a point skill from either side at the same field
-- coordinates, strikes only the other side's units that stand in the circle when the hit comes, and tells the sender what became of the request.
do
    local match = newMatch()
    local session = match.session
    match:user("u-home", "home")
    match:user("u-away", "away")
    match:user("u-spectator", "spectator")
    local mine = match:unit("home_1", "PLAYER", "monster_home", 400)
    local near = match:unit("away_near", "ENEMY", "monster_away", 400)
    local far = match:unit("away_far", "ENEMY", "monster_away", 400)
    mine.entity.TransformComponent.WorldPosition = { x = 3.2, y = 1 }
    near.entity.TransformComponent.WorldPosition = { x = 3, y = 1 }
    far.entity.TransformComponent.WorldPosition = { x = -6, y = 0 }
    match.map.blocked["2,2"] = true
    match.map.missing["5,5"] = true
    match:begin()

    check(session._T.skillCaster:CheckSkillPoint(0, 0) == "", "ordinary ground is a legal centre")
    check(session._T.skillCaster:CheckSkillPoint(-15, -8) == "" and session._T.skillCaster:CheckSkillPoint(14.99, 7.99) == "", "the smallest edge of the field is inside, up to just short of the largest")
    check(session._T.skillCaster:CheckSkillPoint(15, 0) == "OUT_OF_BOUNDS" and session._T.skillCaster:CheckSkillPoint(0, 8) == "OUT_OF_BOUNDS", "the largest edge is outside")
    check(session._T.skillCaster:CheckSkillPoint(-15.01, 0) == "OUT_OF_BOUNDS" and session._T.skillCaster:CheckSkillPoint(0, -8.01) == "OUT_OF_BOUNDS", "so is anything past the smallest edge")
    check(session._T.skillCaster:CheckSkillPoint(0 / 0, 0) == "OUT_OF_BOUNDS", "a number that is not a number is outside")
    check(session._T.skillCaster:CheckSkillPoint(2.5, 2.5) == "BLOCKED", "an obstacle cell is not a centre")
    check(session._T.skillCaster:CheckSkillPoint(5.5, 5.5) == "BLOCKED", "a cell with no ground is not a centre")
    check(session._T.skillCaster:CheckSkillPoint(7, 0) == "" and session._T.skillCaster:CheckSkillPoint(-7, 0) == "", "either half of the field is open: the point is not bound to the caster's side")
    check(session._T.skillCaster:CheckSkillPoint(3, 1) == "" and session._T.skillCaster:CheckSkillPoint(3.2, 1) == "", "standing on or near a unit does not make it illegal")

    local home = session._T.skillCaster:TryCastSkillForUser("u-home", 4, { x = 3, y = 1 })
    check(home.accepted == true and home.skillId == "skill_point_damage", "the home player sends the point skill: " .. tostring(home.reason))
    match:steps(1)
    check(near.unit.Hp == 390 and far.unit.Hp == 400 and mine.unit.Hp == 400, "it hits the enemy in the circle for the table's damage and nobody else")
    check(near.unit.applied[1].amount == 10 and near.unit.applied[1].attacker == nil and near.unit.applied[1].allowHitStop == true, "with no attacker, and the usual hit stop")
    -- The away side's centre is the same field coordinate; its enemy is the home side.
    local away = session._T.skillCaster:TryCastSkillForUser("u-away", 4, { x = 3, y = 1 })
    check(away.accepted == true, "the away player sends at the same field coordinates: " .. tostring(away.reason))
    match:steps(1)
    check(mine.unit.Hp == 390 and near.unit.Hp == 390, "it hits the home unit in the circle and spares its own side")
    for _, who in ipairs({ "u-home", "u-away" }) do
        local refused = session._T.skillCaster:TryCastSkillForUser(who, 4, { x = 2.5, y = 2.5 })
        check(refused.accepted == false and refused.reason == "BAD_POINT", who .. " is refused the obstacle cell by the same rule: " .. tostring(refused.reason))
    end
    local stranger = session._T.skillCaster:TryCastSkillForUser("u-spectator", 4, { x = 3, y = 1 })
    check(stranger.accepted == false and stranger.reason == "NOT_PARTICIPANT", "a spectator casts nothing")

    -- An obstacle between the centre and an enemy inside the circle blocks nothing: the damage has no line of sight.
    local walled = newMatch()
    walled:user("u-home", "home")
    walled:user("u-away", "away")
    walled:unit("home_1", "PLAYER", "monster_home", 400)
    local behind = walled:unit("away_behind", "ENEMY", "monster_away", 400)
    behind.entity.TransformComponent.WorldPosition = { x = 4.4, y = 1.5 }
    walled.map.blocked["3,1"] = true
    walled:begin()
    check(walled.session._T.skillCaster:CheckSkillPoint(2.9, 1.5) == "" and walled.session._T.skillCaster:CheckSkillPoint(3.5, 1.5) == "BLOCKED", "the centre is on open ground, the cell between it and the enemy is an obstacle")
    check(walled.session._T.skillCaster:TryCastSkillForUser("u-home", 4, { x = 2.9, y = 1.5 }).accepted == true, "the cast is accepted")
    walled:steps(1)
    check(behind.unit.Hp == 390, "an enemy inside the circle behind an obstacle is struck all the same")

    -- The sender is told what became of every confirmation, once, with the match and the serial it sent.
    local replies = {}
    local function record(_, matchKey, serial, accepted, reason, targetUserId)
        table.insert(replies, { matchKey = matchKey, serial = serial, accepted = accepted, reason = reason, to = targetUserId })
    end
    local fresh = newMatch()
    fresh:user("u-home", "home")
    fresh:user("u-away", "away")
    fresh:user("u-spectator", "spectator")
    fresh:unit("home_1", "PLAYER", "monster_home", 400)
    fresh:unit("away_1", "ENEMY", "monster_away", 400)
    fresh.map.blocked["2,2"] = true
    fresh:begin()
    fresh.session._T.skillCaster.ReceiveCastReply = record
    senderUserId = "u-home"
    fresh.session._T.skillCaster:RequestCastPlayerSkillAt(4, 3, 1, 7)
    check(#replies == 1 and replies[1].serial == 7 and replies[1].accepted == true and replies[1].reason == "" and replies[1].matchKey == "match-1" and replies[1].to == "u-home", "an accepted confirmation is answered to its sender with its serial")
    senderUserId = "u-away"
    fresh.session._T.skillCaster:RequestCastPlayerSkillAt(4, 2.5, 2.5, 3)
    check(#replies == 2 and replies[2].serial == 3 and replies[2].accepted == false and replies[2].reason == "BAD_POINT" and replies[2].to == "u-away", "a refused one is answered with the reason, to its sender only")
    check(fresh.session._T.skillCaster:GetStatus("away", 4).usesLeft == 3, "and it cost nothing")
    senderUserId = "u-spectator"
    fresh.session._T.skillCaster:RequestCastPlayerSkillAt(4, 3, 1, 1)
    check(#replies == 3 and replies[3].accepted == false and replies[3].reason == "NOT_PARTICIPANT" and replies[3].to == "u-spectator", "a spectator is answered too")
    fresh.session.Phase = "RESULT"
    senderUserId = "u-away"
    fresh.session._T.skillCaster:RequestCastPlayerSkillAt(4, 3, 1, 9)
    check(#replies == 4 and replies[4].accepted == false and replies[4].reason == "NOT_BATTLE" and replies[4].serial == 9, "a confirmation that arrives after the battle is over is refused, and answered")
end

-- SLOW (#138): send twice through the point-confirmation entry and observe equal movement windows and actual damage, not status timers.
do
    local match = newMatch()
    local session = match.session
    session.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = "PlayerSkillSlowTestData"
    match:user("u-home", "home")
    match:unit("anchor", "PLAYER", "monster_home", 400).entity.TransformComponent.WorldPosition.x = -8
    local fragile = match:unit("fragile_enemy", "ENEMY", "monster_away", 10, 1)
    fragile.entity.TransformComponent.WorldPosition.x = 6.2
    local mover = match:unit("moving_enemy", "ENEMY", "monster_away", 100, 1)
    local pos = mover.entity.TransformComponent.WorldPosition
    pos.x = 6
    match:begin()
    local function displacement(frames, expected, label)
        local start = pos.x
        match:steps(frames)
        check(math.abs(start - pos.x - expected) < 0.0001, label .. ": distance=" .. tostring(start - pos.x))
    end
    displacement(30, 0.5, "baseline")
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 4, { x = pos.x, y = 0 }).accepted, "first live target cast")
    match:steps(23)
    check(mover.unit.Hp == 100, "no damage before the hit")
    match:steps(1)
    check(mover.unit.Hp == 90, "first hit deals ten fixed damage")
    check(fragile.unit.IsDead and fragile.unit.Hp == 0, "the same hit kills the fragile enemy")
    local fallenX = fragile.entity.TransformComponent.WorldPosition.x
    displacement(30, 0.35, "first slow")
    check(fragile.entity.TransformComponent.WorldPosition.x == fallenX and session.EnemyAlive == 1, "the dead unit stops and is removed from the living count")
    match:steps(6)
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 4, { x = pos.x, y = 0 }).accepted, "second cast once the shared and individual seconds pass")
    match:steps(24)
    check(mover.unit.Hp == 80, "second hit deals ten fixed damage")
    displacement(30, 0.35, "overlap is still 70%, not 49%")
    match:steps(91) -- Just past 3 s since the first hit, but less than 3 s since the second.
    displacement(30, 0.35, "still slow after the first expiry")
    match:steps(5)
    displacement(20, 0.233333, "still slow 2.6–2.93 s after the second hit")
    match:steps(5) -- Past the second expiry.
    displacement(30, 0.5, "restored after the second expiry")
end

-- STUN (#139): sent through the point-confirmation entry with the fixture rows (stun 3 s and slow 3 s, own cooldown 1 s, 2 uses each). Judged by what can be
-- seen: HP, how far a pursuing enemy walks, the strikes and balls of an attacking one; no status timer is read.
local function stunMatch(datasetName)
    local match = newMatch()
    match.session.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = datasetName or "PlayerSkillStunTestData"
    match:user("u-home", "home")
    match:unit("anchor", "PLAYER", "monster_home", 400).entity.TransformComponent.WorldPosition.x = -8
    local runner = match:fighter("runner", "ENEMY", "monster_away", { x = 6, hp = 100, speed = 1 })
    match:begin()
    local function walked(frames, expected, label)
        local start = runner.position.x
        match:steps(frames)
        check(math.abs(start - runner.position.x - expected) < 0.0001, label .. ": distance=" .. tostring(start - runner.position.x))
    end
    local function send(slot)
        local hp = runner.unit.Hp
        check(match.session._T.skillCaster:TryCastSkillForUser("u-home", slot, { x = runner.position.x, y = 0 }).accepted, "slot " .. tostring(slot) .. " is sent at the runner")
        for _ = 1, 30 do
            match:steps(1)
            if runner.unit.Hp ~= hp then return match.clock end
        end
        error("slot " .. tostring(slot) .. " never landed")
    end
    return match, runner, walked, send
end

-- STUN REFRESH: the second stun lands before the first ends; the stun lasts 3 s from the second hit, not from the first and not 6 s in all.
do
    local match, runner, walked, send = stunMatch()
    walked(30, 0.5, "baseline pursuit")
    local first = send(2)
    check(runner.unit.Hp == 88, "the fixed damage lands first")
    walked(30, 0, "stunned: not a step")
    match:stepsTo(first + 90)
    local second = send(2)
    check(runner.unit.Hp == 76 and second < first + 180, "the second stun lands before the first ends")
    match:stepsTo(first + 180)
    walked(15, 0, "past the first stun's 3 s the runner still stands")
    match:stepsTo(second + 164)
    walked(15, 0, "to the last step of 3 s from the second hit")
    walked(30, 0.5, "then it pursues again at full pace, with no whole stun added")
    check(runner.unit.AttackSerial == 0, "and it never struck, having nobody in range")
end

-- STUN KEEPS THE LATER END: a shorter stun (1 s, on slot 3 here) landing during a longer one neither cuts it short nor adds to it.
extraDatasets.StunPairData = { STUN_TEST.rows[1], copyRow(STUN_TEST.rows[1], { SkillId = "skill_point_stun_short", Slot = "3", StunSeconds = "1" }) }
do
    local match, runner, walked, send = stunMatch("StunPairData")
    local long = send(2)
    match:stepsTo(long + 90)
    local short = send(3)
    match:stepsTo(short + 60)
    walked(long + 179 - match.clock, 0, "from the short stun's end to the last step of the long one, the runner stands")
    walked(30, 0.5, "and moves on when the long one ends")
end

-- STUN AND SLOW: each counts down on its own; when the stun ends, the slow that is still running sets the pace, then it ends too.
do
    local match, runner, walked, send = stunMatch()
    local stunned = send(2)
    match:stepsTo(stunned + 90)
    local slowed = send(4)
    check(runner.unit.Hp == 78, "both hits dealt their own damage")
    match:stepsTo(stunned + 164)
    walked(15, 0, "slowed or not, a stunned runner does not step")
    walked(30, 0.35, "after the stun the remaining slow walks it at 70%")
    match:stepsTo(slowed + 179)
    walked(30, 0.5, "after the slow, full pace")
end

-- STRIKE BOUNDARY: a striker with a 0.3 s wind-up and a 1 s interval at a guard in range. The boundary rows land in the step after the send, so the
-- stun can be put one step before the strike, or on the very step of it.
extraDatasets.StunBoundaryData = { copyRow(STUN_TEST.rows[1], { HitDelayFrames = "0" }) }
local function duel(options)
    local match = newMatch()
    match.session.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = "StunBoundaryData"
    match:user("u-home", "home")
    local guard = match:unit("guard", "PLAYER", "monster_home", 400)
    local striker = match:fighter("striker", "ENEMY", "monster_away", { x = options.x, hp = options.hp or 100, projectile = options.projectile, range = options.range })
    match:begin()
    local function stunAt(clock)
        match:stepsTo(clock - 1)
        check(match.session._T.skillCaster:TryCastSkillForUser("u-home", 2, { x = striker.position.x, y = 0 }).accepted, "the stun is sent to land on step " .. tostring(clock))
        match:steps(1)
    end
    return match, guard, striker, stunAt
end
local function strikes(guard) return #guard.unit.applied end
do
    -- Unstunned, for when the first strike lands and how often the striker strikes in the next 3 s.
    local match, guard, striker = duel({ x = 0.5 })
    repeat match:steps(1) until strikes(guard) > 0 or match.clock > 120
    local impact = match.clock
    check(strikes(guard) == 1 and guard.unit.applied[1].amount == 7 and striker.unit.AttackSerial == 1, "unstunned, the first strike lands on step " .. tostring(impact))
    match:steps(179)
    check(strikes(guard) >= 3, "and it keeps striking: " .. tostring(strikes(guard)))

    -- One step before the strike: the wind-up was on screen, the blow never comes, no new one starts while stunned, and afterwards the fight resumes.
    match, guard, striker, stunAt = duel({ x = 0.5 })
    stunAt(impact - 1)
    check(striker.unit.Hp == 88 and striker.unit.AttackSerial == 1 and strikes(guard) == 0, "stunned mid wind-up, after the fixed damage")
    match:steps(179)
    check(strikes(guard) == 0 and striker.unit.AttackSerial == 1, "the strike is gone and no other starts during the 3 s")
    match:steps(120)
    check(strikes(guard) >= 1 and striker.unit.AttackSerial >= 2, "then it attacks again on its own")

    -- On the step of the strike: that blow was already accepted and stands; only the strikes after it are stopped.
    match, guard, striker, stunAt = duel({ x = 0.5 })
    stunAt(impact)
    check(strikes(guard) == 1 and guard.unit.applied[1].amount == 7 and striker.unit.Hp == 88, "the strike of the same step lands and the stun lands after it")
    match:steps(179)
    check(strikes(guard) == 1 and striker.unit.AttackSerial == 1, "no later strike during the 3 s")
    match:steps(120)
    check(strikes(guard) >= 2, "then it attacks again on its own")

    -- Refreshed while it would strike: no strike starts until 3 s after the second hit, and one starts on that very step.
    match, guard, striker, stunAt = duel({ x = 0.5 })
    stunAt(impact - 1)
    local first = match.clock
    stunAt(first + 91)
    local second = match.clock
    check(striker.unit.Hp == 76, "both stuns dealt their damage")
    match:stepsTo(second + 179)
    check(strikes(guard) == 0 and striker.unit.AttackSerial == 1, "past the first stun's end and to the last step of the second, it never strikes")
    match:steps(1)
    check(striker.unit.AttackSerial == 2, "the step the second stun ends, the next strike starts")
end
do
    -- Unstunned, a ball: when it leaves and when it arrives (2 units at 2 units a second).
    local match, guard, striker = duel({ x = 2, range = 3, projectile = true })
    repeat match:steps(1) until striker.attack:GetProjectileCount() > 0 or match.clock > 120
    local launch = match.clock
    local launchSerial = striker.unit.AttackSerial
    repeat match:steps(1) until strikes(guard) > 0 or match.clock > launch + 120
    local arrival = match.clock
    check(launchSerial == 1 and arrival > launch + 30 and guard.unit.applied[1].attacker == striker.entity, "unstunned, the first ball leaves on step " .. tostring(launch) .. " and strikes on " .. tostring(arrival))

    -- One step before the launch: the ball never leaves.
    match, guard, striker, stunAt = duel({ x = 2, range = 3, projectile = true })
    stunAt(launch - 1)
    match:steps(179)
    check(striker.attack:GetProjectileCount() == 0 and strikes(guard) == 0 and striker.unit.AttackSerial == 1, "no ball leaves during the stun and nothing is struck")

    -- On the step of the launch: the ball is already in the air, keeps flying while its shooter is stunned, and strikes on time; no other ball follows.
    match, guard, striker, stunAt = duel({ x = 2, range = 3, projectile = true })
    stunAt(launch)
    check(striker.unit.Hp == 88 and striker.attack:GetProjectileCount() == 1, "the stun leaves the ball in the air")
    match:stepsTo(arrival - 1)
    check(strikes(guard) == 0 and striker.attack:GetProjectileCount() == 1, "it is still on its way")
    match:steps(1)
    check(strikes(guard) == 1 and guard.unit.applied[1].amount == 7, "and arrives on the step it would have")
    match:stepsTo(launch + 179)
    check(strikes(guard) == 1 and striker.unit.AttackSerial == 1 and striker.attack:GetProjectileCount() == 0, "no later ball during the 3 s")

    -- A stun that kills is the shooter's death, not a stun: its ball goes with it (ADR 0007) and strikes nobody.
    match, guard, striker, stunAt = duel({ x = 2, range = 3, projectile = true, hp = 12 })
    stunAt(launch)
    check(striker.unit.IsDead and striker.attack:GetProjectileCount() == 0, "the killed shooter's ball is gone")
    match:stepsTo(arrival + 10)
    check(strikes(guard) == 0, "and strikes nobody")
end

-- KNOCKBACK (#140): the shipped slot 3 (15 damage, radius 1.4, pushed 0.8 out), sent through the point-confirmation entry. Judged by what can be seen:
-- HP, and where each unit stands once the push has played out; no motion state is read. The units stand still (no pace, nobody within reach).
local function knockMatch()
    local match = newMatch()
    match:user("u-home", "home")
    match:user("u-away", "away")
    match:unit("home_anchor", "PLAYER", "monster_home", 400).entity.TransformComponent.WorldPosition = { x = -12, y = -6 }
    match:unit("away_anchor", "ENEMY", "monster_away", 400).entity.TransformComponent.WorldPosition = { x = 12, y = -6 }
    local function still(name, faction, x, y, hp)
        return match:fighter(name, faction, faction == "PLAYER" and "monster_home" or "monster_away", { x = x, y = y, hp = hp or 100, speed = 0 })
    end
    -- Send as one side's player, wait for the hit on the watched unit, then let the push play out.
    local function land(userId, x, y, watched)
        local hp = watched.unit.Hp
        local sent = match.session._T.skillCaster:TryCastSkillForUser(userId, 3, { x = x, y = y })
        check(sent.accepted == true, "the knockback is sent at (" .. tostring(x) .. ", " .. tostring(y) .. "): " .. tostring(sent.reason))
        for _ = 1, 30 do
            match:steps(1)
            if watched.unit.Hp ~= hp then
                match:steps(10)
                return
            end
        end
        error("the knockback never landed")
    end
    return match, still, land
end
local function at(fighter, x, y, label)
    local p = fighter.position
    check(math.abs(p.x - x) < 0.0001 and math.abs(p.y - y) < 0.0001, label .. string.format(": at (%.4f, %.4f)", p.x, p.y))
end

-- OUT FROM THE CENTRE: after the damage every struck survivor is pushed 0.8 straight out from the centre, on whichever side of it it stands, a slant
-- included; the one the damage kills stays where it fell, and one outside the circle is not touched.
do
    local match, still, land = knockMatch()
    local east = still("east", "ENEMY", 6, 0)
    local west = still("west", "ENEMY", 4.9, 0)
    local slant = still("slant", "ENEMY", 6.1, 0.8) -- 0.6 across and 0.8 up from the centre: one unit out on the 3-4-5 slant
    local fragile = still("fragile", "ENEMY", 5.5, -0.6, 15)
    local outside = still("outside", "ENEMY", 7.5, 0)
    match:begin()
    land("u-home", 5.5, 0, east)
    check(east.unit.Hp == 85 and west.unit.Hp == 85 and slant.unit.Hp == 85 and outside.unit.Hp == 100, "the fixed 15 lands on every enemy in the circle and nobody else")
    at(east, 6.8, 0, "the one right of the centre is pushed right")
    at(west, 4.1, 0, "the one left of it is pushed left, toward its own enemy's side: the centre decides, not the team")
    at(slant, 6.58, 1.44, "the slanted one is pushed along its slant")
    check(fragile.unit.IsDead, "the fixed damage kills the fragile one")
    at(fragile, 5.5, -0.6, "and a unit the damage killed is not pushed")
    at(outside, 7.5, 0, "an enemy outside the circle stays where it is")
end

-- ON THE CENTRE: a unit standing exactly on the centre goes toward the side its own team opened on (home on the left of the field's middle, away on the
-- right), whoever casts and wherever the caster's avatar stands: the home player's enemy goes right, the away player's enemy goes left.
do
    local match, still, land = knockMatch()
    local awayUnit = still("away_on_centre", "ENEMY", 5, 1)
    local homeUnit = still("home_on_centre", "PLAYER", -5, 1)
    match:begin()
    land("u-home", 5, 1, awayUnit)
    at(awayUnit, 5.8, 1, "the home player's enemy is pushed right, to the away team's side")
    land("u-away", -5, 1, homeUnit)
    check(homeUnit.unit.Hp == 85, "the away player's skill strikes the home unit")
    at(homeUnit, -5.8, 1, "which is pushed left, to the home team's side")
end

-- OBSTACLES (cell 3,0 is the square x 3 to 4, y 0 to 1): the push stops at the last free point before an obstacle on its way, and an obstacle between
-- the centre and an enemy in the circle shields it from nothing. Damage is never blocked by an obstacle.
do
    local match, still, land = knockMatch()
    match.map.blocked["3,0"] = true
    local short = still("short_of_it", "ENEMY", 2.4, 0.5)
    match:begin()
    land("u-home", 1.5, 0.5, short)
    check(short.unit.Hp == 85, "the enemy in front of the obstacle takes the fixed damage")
    check(short.position.x > 2.9 and short.position.x < 3 and math.abs(short.position.y - 0.5) < 0.0001, "and is pushed up to the obstacle, never into it: x=" .. tostring(short.position.x))
end
do
    local match, still, land = knockMatch()
    match.map.blocked["3,0"] = true
    local beyond = still("beyond_it", "ENEMY", 4.05, 0.5)
    match:begin()
    check(match.session._T.skillCaster:CheckSkillPoint(2.9, 0.5) == "" and match.session._T.skillCaster:CheckSkillPoint(3.5, 0.5) == "BLOCKED", "the centre is open ground, the cell between it and the enemy an obstacle")
    land("u-home", 2.9, 0.5, beyond)
    check(beyond.unit.Hp == 85, "an enemy in the circle behind the obstacle takes the fixed damage")
    at(beyond, 4.85, 0.5, "and with its own way out free it is pushed the whole 0.8")
end

-- THE EDGE: by the walls of the ground (as on template: the column x 9, the row y 5) a legal centre may reach past them with its circle, but nobody is
-- pushed into a wall: not the one beside it, not the one above it, not the one in the corner pushed at both.
do
    local match, still, land = knockMatch()
    for y = -6, 6 do match.map.blocked["9," .. tostring(y)] = true end
    for x = -9, 9 do match.map.blocked[tostring(x) .. ",5"] = true end
    local side = still("by_the_side", "ENEMY", 8.8, 4.3)
    local top = still("by_the_top", "ENEMY", 8.3, 4.8)
    local corner = still("in_the_corner", "ENEMY", 8.7, 4.7)
    match:begin()
    check(match.session._T.skillCaster:CheckSkillPoint(8.3, 4.3) == "", "a centre by the corner of the ground is legal, its circle reaching over both walls")
    land("u-home", 8.3, 4.3, side)
    check(side.unit.Hp == 85 and top.unit.Hp == 85 and corner.unit.Hp == 85, "all three take the fixed damage")
    check(side.position.x > 8.9 and side.position.x < 9 and math.abs(side.position.y - 4.3) < 0.0001, "the one by the side wall stops before it: x=" .. tostring(side.position.x))
    check(top.position.y > 4.9 and top.position.y < 5 and math.abs(top.position.x - 8.3) < 0.0001, "the one below the top wall stops before it: y=" .. tostring(top.position.y))
    check(corner.position.x > 8.9 and corner.position.x < 9 and corner.position.y > 4.9 and corner.position.y < 5, "the one in the corner stops before both")
end
-- THE FRAME: with no wall in the way the push still ends inside the battlefield rectangle.
do
    local match, still, land = knockMatch()
    local high = still("by_the_frame", "ENEMY", 0, 7.6)
    match:begin()
    land("u-home", 0, 7.3, high)
    check(high.position.y > 7.6 and high.position.y <= match.session.ArenaMaxY, "pushed to the frame of the field, not past it: y=" .. tostring(high.position.y))
end

-- ATTACK POISE: an enemy in the middle of its strike takes the damage but is not moved, neither then nor when the strike ends; an enemy beside it that is
-- not striking is pushed by the same cast.
do
    local match = newMatch()
    match:user("u-home", "home")
    match:unit("guard", "PLAYER", "monster_home", 400)
    local striker = match:fighter("striker", "ENEMY", "monster_away", { x = 0.5, hp = 100, speed = 0 })
    local idle = match:fighter("idle", "ENEMY", "monster_away", { x = 1.3, y = 1.1, hp = 100, speed = 0 }) -- out of reach of the guard
    match:begin()
    repeat match:steps(1) until striker.unit.AttackPoiseActive or match.clock > 60
    check(striker.unit.AttackPoiseActive and not idle.unit.AttackPoiseActive, "the striker is in its strike, the other one is not")
    check(match.session._T.skillCaster:TryCastSkillForUser("u-home", 3, { x = 0.7, y = 0.3 }).accepted, "the knockback is sent between them")
    repeat match:steps(1) until striker.unit.Hp ~= 100 or match.clock > 90
    check(striker.unit.Hp == 85 and idle.unit.Hp == 85 and striker.unit.AttackPoiseActive, "both take the fixed damage, the striker still in its strike")
    match:steps(40)
    check(not striker.unit.AttackPoiseActive, "the strike is over")
    at(striker, 0.5, 0, "the striker was never moved")
    at(idle, 1.78, 1.74, "the one beside it was pushed out along its slant")
end

-- THE MONSTERS' OWN KNOCKBACK (the skill reuses it, and it is not changed for the skill): a tank's blow pushes its target straight away from the tank
-- by the tank's own distance, the whole of it.
do
    local match = newMatch()
    match:user("u-home", "home")
    match:fighter("tank", "PLAYER", "monster_home", { x = -2, y = 0.5, hp = 400, speed = 0, knockback = 0.8 })
    local target = match:fighter("target", "ENEMY", "monster_away", { x = -1.4, y = 0.95, hp = 400, speed = 0, range = 0.1 })
    match:begin()
    repeat match:steps(1) until target.unit.Hp ~= 400 or match.clock > 120
    check(target.unit.Hp == 393, "the tank's blow lands")
    match:steps(10)
    at(target, -0.76, 1.43, "and pushes the target 0.8 straight away from the tank")
end
-- ...and the push ends where it ends: a pushed unit that then has no way to walk (its target in its column, on its own row) stays where it was left.
do
    local match = newMatch()
    match:user("u-home", "home")
    match:fighter("tank", "PLAYER", "monster_home", { x = -2, y = 0.5, hp = 400, speed = 0, knockback = 0.8 })
    local target = match:fighter("target", "ENEMY", "monster_away", { x = -1.4, y = 0.5, hp = 400, speed = 0, range = 0.1, column = true })
    match:begin()
    repeat match:steps(1) until target.unit.Hp ~= 400 or match.clock > 120
    match:steps(10)
    at(target, -0.6, 0.5, "pushed 0.8 straight away from the tank")
    match:steps(60)
    at(target, -0.6, 0.5, "and a second later it is still there")

    -- The same when a wall stands in the way only once the push is under way (cell -1,0 is the square x -1 to 0, raised right after the blow): stopped
    -- before the wall, and still there a second later, not drifting into it.
    match = newMatch()
    match:user("u-home", "home")
    match:fighter("tank", "PLAYER", "monster_home", { x = -2, y = 0.5, hp = 400, speed = 0, knockback = 0.8 })
    target = match:fighter("target", "ENEMY", "monster_away", { x = -1.4, y = 0.5, hp = 400, speed = 0, range = 0.1, column = true })
    match:begin()
    repeat match:steps(1) until target.unit.Hp ~= 400 or match.clock > 120
    match.map.blocked["-1,0"] = true
    match:steps(10)
    local stopped = target.position.x
    check(stopped > -1.1 and stopped < -1, "pushed up to the wall, not into it: x=" .. tostring(stopped))
    match:steps(60)
    at(target, stopped, 0.5, "and a second later it is still there")
end

-- POINT EFFECT (#137): an effect at a field point plays in each viewer's own view, mirrored for the viewer on the other side, and only for the sides of the match.
do
    local ruid = string.rep("c", 32)
    local played = {}
    _EffectService = { PlayEffect = function(_, effectRuid, instigator, position, rotation, scale, loop)
        table.insert(played, { ruid = effectRuid, x = position.x, y = position.y, scale = scale, loop = loop })
        return #played
    end }
    local function viewer(profile)
        local match = newMatch()
        local home = match:user("u-home", "home")
        local away = match:user("u-away", "away")
        local spectator = match:user("u-spectator", "spectator")
        match.map.components["script.BattleView"] = instance(_BattleView, match.map)
        _UserService.LocalPlayer = profile == "home" and home or (profile == "away" and away or spectator)
        return match
    end
    local function last() return played[#played] end
    local function pointEffect(match, x, y, ruid, offsetX, offsetY)
        match.map:GetComponent("script.BattleView"):PlayPointEffect(x, y, ruid, offsetX, offsetY, match.session.SessionGeneration)
    end
    pointEffect(viewer("home"), 3, 1, ruid, 0.4, 0.3)
    check(#played == 1 and last().ruid == ruid and math.abs(last().x - 3.4) < 0.0001 and math.abs(last().y - 1.3) < 0.0001, "the home viewer sees it at the point, the offset to the right and up")
    check(last().scale.x == 1 and last().scale.y == 1 and last().loop == false, "upright, full size, once")
    pointEffect(viewer("away"), 3, 1, ruid, 0.4, 0.3)
    check(math.abs(last().x - (-2.4)) < 0.0001 and math.abs(last().y - 1.3) < 0.0001, "the away viewer sees the field mirrored: the point at 1 - x and the offset turned with it")
    played = {}
    pointEffect(viewer("spectator"), 3, 1, ruid, 0, 0)
    pointEffect(viewer("home"), 3, 1, "", 0, 0)
    check(#played == 0, "a spectator and a blank RUID play nothing")
end

-- BAR: the session publishes the slots once and each side's state after its own accepted cast; a reset empties it.
do
    local match = newMatch()
    match:user("u-home", "home")
    match:user("u-away", "away")
    match:unit("home_1", "PLAYER", "monster_home", 400)
    match:unit("away_1", "ENEMY", "monster_away", 400)
    match:begin()
    local session = match.session
    check(session._T.skillCaster.HomeSkillBarDefinition ~= "" and session._T.skillCaster.HomeSkillBarDetails ~= "", "the slot facts are published when the match loads its skills")
    check(session._T.skillCaster.HomeSkillState == "" and session._T.skillCaster.AwaySkillState == "", "no state before a cast")
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == true, "home casts")
    check(string.sub(session._T.skillCaster.HomeSkillState, 1, 3) == "1\t1" and session._T.skillCaster.AwaySkillState == "", "only the caster's side shows the spent use")
    local published = session._T.skillCaster.HomeSkillState
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted == false and session._T.skillCaster.HomeSkillState == published, "a refusal leaves the published state as it was")
    check(session._T.skillCaster:TryCastSkillForUser("u-away", 1).accepted == true and string.sub(session._T.skillCaster.AwaySkillState, 1, 3) == "1\t1", "the opponent's state is its own")
    check(session._T.skillCaster:Snapshot("PLAYER").state == session._T.skillCaster.HomeSkillState and session._T.skillCaster:Snapshot("ENEMY").state == session._T.skillCaster.AwaySkillState, "each profile reads its own side's state")
    check(session._T.skillCaster:Snapshot(session:ParticipantSide("stranger")) == nil and session._T.skillCaster:Snapshot("") == nil, "a stranger reads nothing, never the away side's")
    session:ResetRosterState()
    check(session._T.skillCaster.HomeSkillState == "" and session._T.skillCaster.AwaySkillState == "", "a new roster empties both")
end

-- The HUD reads the real replicated fields of BattleSession; only the engine UI entities and clock are stand-ins.
local function skillBarClient()
    Color = setmetatable({ Lerp = function(from) return from end }, {
        __call = function(_, r, g, b, a) return { r = r, g = g, b = b, a = a } end,
    })
    DataRef = function(ruid) return ruid end
    _InputService = { ConnectEvent = function() return {} end }
    local children = {}
    local function entity()
        return {
            SpriteGUIRendererComponent = { OutlineColor = Color(1, 1, 1, 1) }, TextGUIRendererComponent = {},
            ButtonComponent = {}, UITransformComponent = {}, ConnectEvent = function() return {} end,
            SetEnable = function(self, enabled) self.Enable = enabled end,
        }
    end
    local bar = entity()
    function bar:GetChildByName(name) return children[name] end
    for slot = 1, 4 do
        for _, part in ipairs({ "SlotGroup", "Aim", "Slot", "Icon", "Name", "Count", "Mask", "Cd" }) do
            children[part .. slot] = entity()
        end
    end
    local input = instance(_PlayerSkillInput)
    input.skillBar = bar
    input:OnBeginPlay()
    return input, children
end

-- A fresh HUD partway through a shared cooldown uses the server's cause even when the skill's own cooldown is short.
do
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    extraDatasets.ShortCooldown = { copyRow(SHIPPED.rows[1], { CooldownSeconds = "0.5" }) }
    local match = newMatch()
    local home = match:user("u-home", "home")
    local away = match:user("u-away", "away")
    match:unit("home_1", "PLAYER", "monster_home", 400)
    match:unit("away_1", "ENEMY", "monster_away", 400)
    local session = match.session
    session.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = "ShortCooldown"
    match:begin()
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted, "the short-cooldown skill is cast")
    match:steps(37)
    _UtilLogic.ServerElapsedSeconds = 1000.625
    local input, parts = skillBarClient()
    _UserService.LocalPlayer = home
    input:OnUpdate(0)
    local mask = parts.Mask1.SpriteGUIRendererComponent
    check(parts.Count1.TextGUIRendererComponent.Text == "x1" and parts.Cd1.TextGUIRendererComponent.Text == "0.4", "rebuilt HUD shows the spent use and time to the later deadline")
    check(parts.Mask1.Enable and math.abs(mask.FillAmount - 0.375) < 0.001 and mask.Color.a == 0.48, "the sweep uses the full shared duration and the shared cooldown color")
    check(parts.Mask2.Enable == false and parts.Cd2.Enable == false, "an empty slot has no mask or countdown even during shared cooldown")
    _UserService.LocalPlayer = away
    local awayInput, awayParts = skillBarClient()
    awayInput:OnUpdate(0)
    check(awayParts.Count1.TextGUIRendererComponent.Text == "x2" and awayParts.Mask1.Enable == false, "the other side reads its own untouched state")

    -- The same client immediately enters another active match, with no intervening hidden frame.
    local nextMatch = newMatch()
    _UserService.LocalPlayer = nextMatch:user("u-home", "home")
    nextMatch.session.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = "ShortCooldown"
    nextMatch.session.MatchKey = "match-2"
    nextMatch:begin()
    input:OnUpdate(0)
    check(parts.Count1.TextGUIRendererComponent.Text == "x2" and parts.Mask1.Enable == false and parts.Cd1.Enable == false,
        "the next match restores both uses and clears the previous match's countdown")
end

-- Advancing the server clock without advancing the simulation can expire a client countdown. A resync restores it from authority.
do
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    local match = newMatch()
    _UserService.LocalPlayer = match:user("u-home", "home")
    match:unit("home_1", "PLAYER", "monster_home", 400)
    match:unit("away_1", "ENEMY", "monster_away", 400)
    local session = match.session
    match:begin()
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).accepted, "a cast starts the individual 14 second cooldown")
    local input, parts = skillBarClient()
    input.ClickSoundRUID = ""
    local mask = parts.Mask1.SpriteGUIRendererComponent
    _UtilLogic.ServerElapsedSeconds = 1015
    input:OnUpdate(0)
    check(parts.Mask1.Enable == false, "the original deadline elapsed on the displayed clock")
    input:Cast(4)
    input:Cast(1)
    check(parts.Cd1.Enable and parts.Cd1.TextGUIRendererComponent.Text == "同步中",
        "a field press immediately after selecting an aim acknowledges the server sync before the next redraw")
    input:CancelAiming()
    input:Refresh(session)
    check(parts.Cd1.Enable == false, "the sync hint does not replace normal field display when not aiming")
    check(parts.SlotGroup1.UITransformComponent.UIScale == nil, "cancelling aim before server clear does not start a ready flash")
    match:steps(120)
    input:OnUpdate(0)
    check(parts.Mask1.Enable and mask.Color.a == 0.76 and math.abs(mask.FillAmount - 12 / 14) < 0.001,
        "after resync the individual sweep shows the corrected 12 seconds out of 14")
    check(parts.Cd1.TextGUIRendererComponent.Text == "12" and parts.Count1.TextGUIRendererComponent.Text == "x1",
        "resync corrects the countdown without spending another use")
    match:steps(13 * 60)
    input:OnUpdate(0)
    check(parts.Mask1.Enable == false and parts.Count1.TextGUIRendererComponent.Text == "x1",
        "the real caster publishes a cleared cooldown after advancing the battle clock")
    input:Cast(4)
    input:Refresh(session)
    check(parts.Cd1.Enable == false, "aiming after the authoritative clear does not restore the sync hint")
end

-- #155: GM test battle uses SetPlayerLoadout + SkillBarDefinitionForProfile, isolating empty slots, non-owners, and legacy matches.
do
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    local fifth = copyRow(SHIPPED.rows[1], { SkillId = "fixture_fifth", Slot = "", DisplayName = "第五秘技", Damage = "35", CooldownSeconds = "5", UsesPerMatch = "3",
        CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" })
    local shippedWithFifth = {}
    for _, row in ipairs(SHIPPED.rows) do
        table.insert(shippedWithFifth, row)
    end
    table.insert(shippedWithFifth, fifth)
    extraDatasets.PersonalFifth = shippedWithFifth

    local match = newMatch({ matched = false })
    local battle, map = match.session, match.map
    battle.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = "PersonalFifth"
    local owner = match:user("gm-user", "gm-profile")
    local outsider = match:user("other-user", "other-gm")
    for _, user in ipairs(match.users) do
        user.GetComponent = function() return nil end
        user.GetChildComponentsByTypeName = function() return {} end
    end
    local room = instance(_TestBattleRoom, map)
    map.components["script.TestBattleRoom"] = room
    function room:IsServer() return true end
    local oldRoom, oldGM, oldEntities = _RoomService, _GMCommandService, _EntityService
    _EntityService = { GetEntityByPath = function(_, path)
        if path == "/maps/testbattle" then
            return { GetChildByName = function() return { RectTileMapComponent = map.tiles } end }
        end
    end }
    _RoomService = { RoomKey = "test-personal-1", IsInstanceRoom = function() return true end }
    _GMCommandService = { IsGM = function(_, profile) return profile == "gm-profile" or profile == "other-gm" end }
    function room:LoadSession(key)
        return { roomKey = key, sessionId = "personal-1", skillLoadout = { "skill_point_knockback", "", "fixture_fifth", "skill_field_damage" }, ownerUserId = "gm-user", ownerProfile = "gm-profile", originMap = "formationlobby" }
    end
    battle.SessionGeneration = 0
    function battle:GetDeploymentOptions() return { { monsterId = "tank", monsterName = "Tank" } } end
    function battle:GetMonsterProfile() return { ModelId = "battleunit" } end
    local roster = {}
    function battle:SpawnConfiguredUnit(_, name, side, _, position)
        local fighter = match:unit(name, side, "tank", 400)
        fighter.entity.TransformComponent.WorldPosition = Vector3(position.x, position.y, position.z)
        fighter.entity.KinematicbodyComponent = { SetWorldPosition = function(_, point)
            fighter.entity.TransformComponent.WorldPosition = Vector3(point.x, point.y, 0)
        end }
        table.insert(roster, fighter)
        return fighter.entity
    end
    local oldKey = KeyboardKey
    KeyboardKey = { Alpha1 = 49, Alpha2 = 50, Alpha3 = 51, Alpha4 = 52, Keypad1 = 257, Keypad2 = 258, Keypad3 = 259, Keypad4 = 260, Escape = 27, Mouse1 = 324 }
    local input, parts
    local replies = {}
    local rpcCaster = map.components["script.PlayerSkillCaster"]
    function rpcCaster:ReceiveCastReply(matchKey, serial, accepted, reason, userId)
        table.insert(replies, { matchKey = matchKey, serial = serial, accepted = accepted, reason = reason, userId = userId })
        if input ~= nil and userId == "gm-user" then input:OnCastReply(self, matchKey, serial, accepted, reason) end
    end
    room:OnBeginPlay()
    check(rpcCaster:ResolveSkill("gm-profile", 3).SkillId == "fixture_fifth",
        "session binds owner's personal loadout")

    senderUserId = "gm-user"
    room:RequestDeployment("ADD", "PLAYER", "tank", 0, -6, 0)
    room:RequestDeployment("ADD", "ENEMY", "tank", 0, 6, 0)
    room:RequestDeployment("START", "", "", 0, 0, 0)

    input, parts = skillBarClient()
    input.ClickSoundRUID = ""
    _UserService.LocalPlayer = owner
    input:OnUpdate(0)
    check(parts.Slot1.ButtonComponent.Enable == true and parts.Name1.TextGUIRendererComponent.Text == "破陣強風" and parts.Count1.TextGUIRendererComponent.Text == "x10",
        "slot 1 displays reordered point knockback")
    check(parts.Slot2.ButtonComponent.Enable == false and parts.Name2.TextGUIRendererComponent.Text == "" and parts.Icon2.Enable == false and parts.Count2.Enable == false,
        "slot 2 renders as an empty disabled slot")
    check(parts.Slot3.ButtonComponent.Enable == true and parts.Name3.TextGUIRendererComponent.Text == "第五秘技" and parts.Count3.TextGUIRendererComponent.Text == "x3",
        "slot 3 displays the fifth field skill")
    check(parts.Slot4.ButtonComponent.Enable == true and parts.Name4.TextGUIRendererComponent.Text == "天怒" and parts.Count4.TextGUIRendererComponent.Text == "x2",
        "slot 4 displays swapped field damage skill")

    check(rpcCaster:Snapshot(battle:SkillSideForProfile("other-gm")) == nil,
        "non-owner GM receives no skill bar definition")
    _UserService.LocalPlayer = outsider
    check(_PlayerSkillInput:GetCastableSession() == nil, "non-owner cannot view or cast")
    _UserService.LocalPlayer = owner

    senderUserId = "gm-user"
    input:HandleKey({ key = KeyboardKey.Alpha2 })
    check(battle._T.skillCaster.HomeSkillState == "", "pressing an empty hotkey sends no cast")
    check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 2).reason == "NO_SKILL", "server rejects empty slot with NO_SKILL")

    senderUserId = "gm-user"
    input:HandleKey({ key = KeyboardKey.Alpha3 })
    match:steps(15)
    check(battle:GetLivingUnits("ENEMY")[1]:GetComponent("script.BattleUnit").Hp == 365, "hotkey 3 hits enemy with the fifth skill's damage")
    check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 1, { x = 6, y = 0 }).reason == "SHARED_COOLDOWN", "shared cooldown still blocks slot 1 inside 1s")

    match:steps(46)
    input:OnUpdate(0)
    senderUserId = "gm-user"
    input:Cast(1)
    input:ConfirmWorldPoint(Vector2(6, 0), false)
    match:steps(13)
    local enemyUnit = battle:GetLivingUnits("ENEMY")[1]:GetComponent("script.BattleUnit")
    check(enemyUnit.Hp == 350, "reordered point knockback in slot 1 hits the aimed target")
    input:OnUpdate(0)
    check(parts.Count1.TextGUIRendererComponent.Text == "x9" and parts.Count3.TextGUIRendererComponent.Text == "x2",
        "HUD shows remaining uses per equipped slot")

    -- REPLAY resets per-round uses/cooldowns/pending while retaining the entry personal loadout.
    battle:QueueDamage(roster[1].entity, 400, battle:GetLivingUnits("ENEMY")[1])
    match:steps(1)
    check(battle.Phase == "RESULT", "round finishes before replay")
    senderUserId = "gm-user"
    room:RequestRoundAction("REPLAY", battle.SessionGeneration)
    check(battle:IsBattleActive(), "replay starts active round")
    input:OnUpdate(0)
    check(parts.Name3.TextGUIRendererComponent.Text == "第五秘技" and parts.Count3.TextGUIRendererComponent.Text == "x3" and parts.Count1.TextGUIRendererComponent.Text == "x10",
        "replay retains personal loadout and restores all uses")
    senderUserId = "gm-user"
    input:HandleKey({ key = KeyboardKey.Alpha3 })
    match:steps(15)
    check(battle:GetLivingUnits("ENEMY")[1]:GetComponent("script.BattleUnit").Hp == 365, "fifth skill deals full damage after replay")

    -- All-empty loadout renders 4 disabled empty slots and never falls back to Defaults.
    senderUserId = "gm-user"
    room:RequestRoundAction("STOP", battle.SessionGeneration)
    check(battle:LoadPlayerSkills() and rpcCaster:BindSide("PLAYER", "gm-profile", { "", "", "", "" }), "session accepts all-empty loadout")
    senderUserId = "gm-user"
    room:RequestDeployment("START", "", "", 0, 0, 0)
    input:OnUpdate(0)
    check(rpcCaster.HomeSkillBarDefinition == "" and rpcCaster.HomeSkillBarDetails == "",
        "all-empty loadout syncs an empty definition without fallback")
    senderUserId = "gm-user"
    for s = 1, 4 do
        check(parts["Slot" .. s].ButtonComponent.Enable == false and parts["Name" .. s].TextGUIRendererComponent.Text == ""
            and parts["Icon" .. s].Enable == false and parts["Count" .. s].Enable == false,
            "all-empty bar disables and blanks slot " .. tostring(s))
        input:HandleKey({ key = KeyboardKey["Alpha" .. s] })
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", s).reason == "NO_SKILL", "all-empty slot " .. tostring(s) .. " cannot cast")
    end
    check(battle._T.skillCaster.HomeSkillState == "", "all-empty presses produce no skill spend")
    KeyboardKey = oldKey
    _RoomService, _GMCommandService, _EntityService = oldRoom, oldGM, oldEntities
end

-- Legacy MATCHED battle without SetPlayerLoadout preserves shipped catalog slot order.
do
    local match = newMatch()
    match:user("u-home", "home")
    match:user("u-away", "away")
    match:unit("home_1", "PLAYER", "monster_home", 400)
    match:unit("away_1", "ENEMY", "monster_away", 400)
    match:begin()
    local caster = match.session._T.skillCaster
    check(caster.HomeSkillBarDefinition ~= "" and caster.HomeSkillBarDefinition == caster.AwaySkillBarDefinition,
        "legacy MATCHED mode preserves catalog SkillBarDefinition for both participants")
end

-- Real TestBattleRoom:LoadSession decodes skillLoadout from SharedMemory, keeps it across STOP/EDIT/REPLAY, and reads a new loadout after RequestLeave + re-entry.
do
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    local fifth = copyRow(SHIPPED.rows[1], { SkillId = "fixture_fifth", Slot = "", DisplayName = "第五秘技", Damage = "35", CooldownSeconds = "5", UsesPerMatch = "3",
        CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" })
    local shippedWithFifth = {}
    for _, row in ipairs(SHIPPED.rows) do table.insert(shippedWithFifth, row) end
    table.insert(shippedWithFifth, fifth)
    extraDatasets.RoomLoadoutTest = shippedWithFifth

    local sharedVars = {}
    local oldRoom, oldGM, oldHttp, oldEntities, oldTransfer = _RoomService, _GMCommandService, _HttpService, _EntityService, _MatchTransfer
    _GMCommandService = { IsGM = function(_, profile) return profile == "gm-profile" end }
    SharedMemoryResultCode = { OK = 0, NotFound = 1 }
    SendEventRequestResultCode = { OK = 0 }
    local oldReturnEvt = TestBattleReturnEvent
    TestBattleReturnEvent = function() return {} end
    _TestBattleService = {
        LobbyMapName = "formationlobby",
        SessionKey = function(_, rk) return "session_" .. rk end,
        LobbyReturnKey = function(_, uid) return "lobbyReturn_" .. uid end,
        LobbyReturnToken = function(_, sid) return sid .. "|9999999" end,
        WriteSharedVariable = function(_, k, v) sharedVars[k] = v return true end,
        DeleteSharedVariable = function(_, k) sharedVars[k] = nil return true end,
    }
    _MatchTransfer = { MoveToLobby = function() return true end, MoveToTown = function() return true end }
    _HttpService = {
        JSONEncode = function(_, tbl) return jsonEncode(tbl) end,
        JSONDecode = function(_, str)
            local out = {}
            for k, v in string.gmatch(str, '"([^"]+)":"([^"]*)"') do
                out[k] = v:gsub("\\t", "\t"):gsub("\\n", "\n"):gsub("\\r", "\r"):gsub('\\\\', "\\")
            end
            return out
        end,
    }

    local function runRoom(roomKey, loadoutStr, action)
        local match = newMatch({ matched = false })
        local battle, map = match.session, match.map
        battle.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = "RoomLoadoutTest"
        battle.SessionGeneration = 0
        local owner = match:user("gm-user", "gm-profile")
        owner.GetComponent = function() return nil end
        owner.GetChildComponentsByTypeName = function() return {} end
        local room = instance(_TestBattleRoom, map)
        map.components["script.TestBattleRoom"] = room
        function room:IsServer() return true end
        _EntityService = { GetEntityByPath = function(_, path)
            if path == "/maps/testbattle" then return { GetChildByName = function() return { RectTileMapComponent = map.tiles } end } end
        end }
        sharedVars["session_" .. roomKey] = jsonEncode({
            sessionId = "s-" .. roomKey, roomKey = roomKey,
            ownerUserId = "gm-user", ownerProfile = "gm-profile",
            originMap = "formationlobby", originRoomKey = "static-1",
            skillLoadout = loadoutStr,
        })
        local mem = {
            GetVariableAndWait = function(_, k)
                if sharedVars[k] == nil then return { Code = 1 } end
                return { Code = 0, Info = { Value = sharedVars[k] } }
            end,
            SetVariableAndWait = function(_, k, v) sharedVars[k] = v return { Code = 0 } end,
            DeleteVariableAndWait = function(_, k) sharedVars[k] = nil return 0 end,
        }
        _RoomService = {
            RoomKey = roomKey, StaticRoomKey = "static-1",
            IsInstanceRoom = function() return true end,
            GetSharedMemory = function() return 0, mem end,
            RequestSendEventToRoomAndWait = function() return 0 end,
        }
        function battle:GetDeploymentOptions() return { { monsterId = "tank", monsterName = "Tank" } } end
        function battle:GetMonsterProfile() return { ModelId = "battleunit" } end
        local roster = {}
        function battle:SpawnConfiguredUnit(_, name, side, _, position)
            local fighter = match:unit(name, side, "tank", 400)
            fighter.entity.TransformComponent.WorldPosition = Vector3(position.x, position.y, position.z)
            fighter.entity.KinematicbodyComponent = { SetWorldPosition = function(_, pt)
                fighter.entity.TransformComponent.WorldPosition = Vector3(pt.x, pt.y, 0)
            end }
            table.insert(roster, fighter)
            return fighter.entity
        end
        room:OnBeginPlay()
        action(room, battle, match, owner, roster)
    end

    runRoom("room-a", _PlayerSkillLoadout:EncodeLoadout({ "fixture_fifth", "", "skill_field_damage", "skill_point_stun" }), function(room, battle, match, owner, roster)
        senderUserId = "gm-user"
        room:RequestDeployment("ADD", "PLAYER", "tank", 0, -6, 0)
        room:RequestDeployment("ADD", "ENEMY", "tank", 0, 6, 0)
        room:RequestDeployment("START", "", "", 0, 0, 0)
        local castPending = battle._T.skillCaster:TryCastSkillForUser("gm-user", 1)
        check(castPending.accepted and castPending.skillId == "fixture_fifth", "room-a entry loadout queues slot 1 fifth skill from SharedMemory")
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 2).reason == "NO_SKILL", "room-a slot 2 is empty")
        -- Changing sharedVars after entry cannot alter the current room across STOP/EDIT/REPLAY; pending cast is canceled on STOP.
        sharedVars["session_room-a"] = jsonEncode({
            sessionId = "s-room-a", roomKey = "room-a", ownerUserId = "gm-user", ownerProfile = "gm-profile",
            originMap = "formationlobby", skillLoadout = _PlayerSkillLoadout:EncodeLoadout({ "skill_field_damage", "", "", "" }),
        })
        senderUserId = "gm-user"
        room:RequestRoundAction("STOP", battle.SessionGeneration)
        senderUserId = "gm-user"
        room:RequestDeployment("START", "", "", 0, 0, 0)
        match:steps(30)
        check(battle:GetLivingUnits("ENEMY")[1]:GetComponent("script.BattleUnit").Hp == 400, "pending personal-loadout cast from before STOP never lands in new round")
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 1).skillId == "fixture_fifth", "same-room STOP+START retains entry loadout")
        senderUserId = "gm-user"
        room:RequestLeave()
        check(room.SessionState == "RECLAIMED" and sharedVars["session_room-a"] == nil, "RequestLeave reclaims room-a")
    end)

    runRoom("room-b", _PlayerSkillLoadout:EncodeLoadout({ "skill_point_damage", "skill_field_damage", "", "" }), function(room, battle)
        senderUserId = "gm-user"
        room:RequestDeployment("ADD", "PLAYER", "tank", 0, -6, 0)
        room:RequestDeployment("ADD", "ENEMY", "tank", 0, 6, 0)
        room:RequestDeployment("START", "", "", 0, 0, 0)
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 1).reason == "NEEDS_POINT", "re-entry room-b loads updated point skill in slot 1")
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 2).skillId == "skill_field_damage", "re-entry room-b loads updated field skill in slot 2")
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 3).reason == "NO_SKILL" and battle._T.skillCaster:TryCastSkillForUser("gm-user", 4).reason == "NO_SKILL",
            "re-entry room-b clears unequipped slots 3 and 4")
    end)

    TestBattleReturnEvent = oldReturnEvt
    _RoomService, _GMCommandService, _HttpService, _EntityService, _MatchTransfer = oldRoom, oldGM, oldHttp, oldEntities, oldTransfer
end

-- #156: MatchedBattle:StartMatch applies each side's ticket skill loadout so both players see and cast different skills on the same keys, plus legacy nil fallback.
do
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    local fifth = copyRow(SHIPPED.rows[1], { SkillId = "fixture_fifth", Slot = "", DisplayName = "第五秘技", Damage = "35", CooldownSeconds = "5", UsesPerMatch = "3",
        CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" })
    local shippedWithFifth = {}
    for _, row in ipairs(SHIPPED.rows) do table.insert(shippedWithFifth, row) end
    table.insert(shippedWithFifth, fifth)
    extraDatasets.MatchedLoadoutTest = shippedWithFifth

    local oldRoom, oldGM, oldEntities, oldKey, oldUiLogic, oldInput, oldSpawn = _RoomService, _GMCommandService, _EntityService, KeyboardKey, _UILogic, _InputService, _SpawnService
    KeyboardKey = { Alpha1 = 49, Alpha2 = 50, Alpha3 = 51, Alpha4 = 52, Keypad1 = 257, Keypad2 = 258, Keypad3 = 259, Keypad4 = 260, Escape = 27, Mouse1 = 324 }
    _GMCommandService = { IsGM = function() return false end }
    _UILogic = { ScreenToWorldPosition = function(_, p) return Vector2(p.x, p.y) end }
    _InputService = {
        ConnectEvent = function() return {} end,
        DisconnectEvent = function() end,
        GetCursorPosition = function() return Vector2(0, 0) end,
        IsPointerOverUI = function() return false end,
    }
    _SpawnService = { SpawnByModelId = function() return nil end }

    local function setupMatchedRoom(homeSlots, awaySlots, run)
        local match = newMatch({ matched = true })
        local session, map, coordinator = match.session, match.map, match.coordinator
        local inputsByUser = {}
        local rpcCaster = map.components["script.PlayerSkillCaster"]
        function rpcCaster:ReceiveCastReply(matchKey, serial, accepted, reason, userId)
            if inputsByUser[userId] ~= nil then inputsByUser[userId]:OnCastReply(self, matchKey, serial, accepted, reason) end
        end
        _EntityService = { GetEntityByPath = function(_, path)
            return { GetChildByName = function() return { RectTileMapComponent = map.tiles } end }
        end }
        session.Entity.components["script.PlayerSkillCaster"].PlayerSkillDataSetName = "MatchedLoadoutTest"
        session.Phase = "WAITING"
        session.MatchKey = ""
        session.HomeProfile = ""
        session.AwayProfile = ""
        check(session:LoadPlayerSkills(), "matched room loads SkillData with fifth skill")
        session._T.initialized, session._T.dataReady = true, true
        session._T.monsterCatalog = {
            GetEffectOffset = function() return { x = 0, y = 0 } end,
            GetProfile = function(_, id) return { ModelId = "battleunit", MonsterId = id, MonsterName = id, Hp = 400 } end,
        }
        function session:GetMonsterProfile(id) return { ModelId = "battleunit", MonsterId = id, MonsterName = id, Hp = 400 } end
        local roster = {}
        function session:SpawnConfiguredUnit(_, name, side, profile, position)
            local fighter = match:unit(name, side, profile.MonsterId, 400)
            fighter.entity.TransformComponent.WorldPosition = Vector3(position.x, position.y, 0)
            table.insert(roster, fighter)
            return fighter.entity
        end

        local home = match:user("u-home", "home")
        local away = match:user("u-away", "away")
        _RoomService = { RoomKey = "match-loadout-1", IsInstanceRoom = function() return true end }

        local prevRoster = _FormationHandoff.Roster
        local prevSkillLoadout = _FormationHandoff.SkillLoadout
        local rosters = {
            ["ticket-home"] = { { monsterId = "monster_home", x = -3, y = 0, level = 1 } },
            ["ticket-away"] = { { monsterId = "monster_away", x = -3, y = 0, level = 1 } },
        }
        local loadouts = {
            ["ticket-home"] = homeSlots,
            ["ticket-away"] = awaySlots,
        }
        function _FormationHandoff:Roster(tid) return rosters[tid] end
        function _FormationHandoff:SkillLoadout(tid) return loadouts[tid] end

        local admission = {
            key = "match-loadout-1", home = "home", away = "away",
            homeTicket = "ticket-home", awayTicket = "ticket-away",
            homeTown = "", awayTown = "", guard = false,
            absent = nil, absentProfile = nil,
        }
        coordinator:StartMatch(session, admission, nil)
        _FormationHandoff.Roster = prevRoster
        _FormationHandoff.SkillLoadout = prevSkillLoadout

        check(coordinator._T.started and session.Phase == "BATTLE", "StartMatch enters active BATTLE")
        local homeEntity = session:GetLivingUnits("PLAYER")[1]
        local awayEntity = session:GetLivingUnits("ENEMY")[1]
        local homeUnit = homeEntity:GetComponent("script.BattleUnit")
        local awayUnit = awayEntity:GetComponent("script.BattleUnit")
        run(match, session, home, away, homeUnit, awayUnit, homeEntity, awayEntity, inputsByUser)
    end

    -- Asymmetric loadouts on identical keys: Home key 1=POINT slow, key 3=FIELD 35; Away key 1=FIELD 35, key 2=FIELD 20, key 4=POINT knockback.
    setupMatchedRoom(
        { "skill_point_damage", "", "fixture_fifth", "" },
        { "fixture_fifth", "skill_field_damage", "", "skill_point_knockback" },
        function(match, session, home, away, homeUnit, awayUnit, homeEntity, awayEntity, inputsByUser)
            local homeInput, homeParts = skillBarClient()
            local awayInput, awayParts = skillBarClient()
            _InputService.GetCursorPosition = function() return Vector2(0, 0) end
            _InputService.IsPointerOverUI = function() return false end
            homeInput.ClickSoundRUID = ""
            awayInput.ClickSoundRUID = ""
            inputsByUser["u-home"] = homeInput
            inputsByUser["u-away"] = awayInput

            _UserService.LocalPlayer = home
            homeInput:OnUpdate(0)
            check(homeParts.Name1.TextGUIRendererComponent.Text == "高空箭"
                and homeParts.Icon1.SpriteGUIRendererComponent.ImageRUID == "fd767f7da6c147a09c1a41aa28bf3b45"
                and homeParts.Count1.TextGUIRendererComponent.Text == "x3"
                and homeParts.Slot1.ButtonComponent.Enable
                and homeParts.Icon1.Enable, "home sees its own slot 1 name/icon/uses")
            check(homeParts.Name2.TextGUIRendererComponent.Text == ""
                and not homeParts.Slot2.ButtonComponent.Enable
                and not homeParts.Icon2.Enable, "home slot 2 is empty and disabled")
            check(homeParts.Name3.TextGUIRendererComponent.Text == "第五秘技"
                and homeParts.Icon3.SpriteGUIRendererComponent.ImageRUID == "054c16d663704a87baa9520bf88a0e24"
                and homeParts.Count3.TextGUIRendererComponent.Text == "x3", "home slot 3 sees fifth skill")

            _UserService.LocalPlayer = away
            awayInput:OnUpdate(0)
            check(awayParts.Name1.TextGUIRendererComponent.Text == "第五秘技"
                and awayParts.Icon1.SpriteGUIRendererComponent.ImageRUID == "054c16d663704a87baa9520bf88a0e24"
                and awayParts.Count1.TextGUIRendererComponent.Text == "x3"
                and awayParts.Slot1.ButtonComponent.Enable
                and awayParts.Icon1.Enable, "away sees a different skill and icon on the same key 1")
            check(awayParts.Name2.TextGUIRendererComponent.Text == "天怒"
                and awayParts.Name3.TextGUIRendererComponent.Text == ""
                and not awayParts.Slot3.ButtonComponent.Enable
                and awayParts.Name4.TextGUIRendererComponent.Text == "破陣強風"
                and awayParts.Icon4.SpriteGUIRendererComponent.ImageRUID == "fd767f7da6c147a09c1a41aa28bf3b45",
                "away sees its own slots 2, 3 (empty), 4")

            -- Home presses empty key 2 and unequipped skill: nothing casts.
            _UserService.LocalPlayer = home
            senderUserId = "u-home"
            homeInput:HandleKey({ key = KeyboardKey.Alpha2 })
            check(session._T.skillCaster:TryCastSkillForUser("u-home", 2).reason == "NO_SKILL", "home empty slot 2 cannot cast")
            check(session._T.skillCaster.HomeSkillState == "", "empty hotkey sends zero casts")

            -- Home casts POINT skill on key 1 via hotkey + world point click -> hits awayUnit (slow + 10 dmg).
            homeInput:HandleKey({ key = KeyboardKey.Alpha1 })
            homeInput:OnUpdate(0)
            check(homeParts.Aim1.Enable, "home key 1 enters point aim mode")
            local pAway = awayEntity.TransformComponent.WorldPosition
            homeInput:ConfirmWorldPoint(Vector2(pAway.x, pAway.y), false)
            match:steps(30)
            check(awayUnit.Hp == 390, "home point cast on key 1 deals 10 damage to enemy")
            homeInput:OnUpdate(0)
            check(homeParts.Count1.TextGUIRendererComponent.Text == "x2" and homeParts.Mask1.Enable,
                "home HUD updates uses and cooldown after key 1 point cast")
            _UserService.LocalPlayer = away
            awayInput:OnUpdate(0)
            check(awayParts.Count1.TextGUIRendererComponent.Text == "x3" and not awayParts.Mask1.Enable,
                "away key 1 cooldown and uses stay isolated from home cast")

            -- Away casts FIELD skill on key 1 via button click -> hits homeUnit (35 dmg) without aiming.
            senderUserId = "u-away"
            awayInput:Cast(1)
            match:steps(20)
            check(homeUnit.Hp == 365, "away field click on key 1 deals 35 damage to home")
            awayInput:OnUpdate(0)
            check(awayParts.Count1.TextGUIRendererComponent.Text == "x2" and awayParts.Mask1.Enable
                and awayParts.Cd1.TextGUIRendererComponent.Text ~= "",
                "away HUD updates uses and cooldown after key 1 field cast")

            -- Empty slot 3 on away still refuses to cast.
            check(session._T.skillCaster:TryCastSkillForUser("u-away", 3).reason == "NO_SKILL", "away empty slot 3 refuses cast")
        end
    )

    -- All-empty loadout on home stays empty while away still has its custom bar.
    setupMatchedRoom(
        { "", "", "", "" },
        { "skill_field_damage", "", "", "" },
        function(_, session)
            check(session._T.skillCaster._T.sides.home == "PLAYER" and session._T.skillCaster:Snapshot(session:ParticipantSide("home")).definition == "",
                "matched all-empty loadout renders empty without defaults fallback")
            check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).reason == "NO_SKILL", "all-empty home cannot cast")
            check(session._T.skillCaster._T.sides.away == "ENEMY" and session._T.skillCaster:Snapshot(session:ParticipantSide("away")).definition ~= "",
                "away retains its custom bar alongside home's all-empty loadout")
        end
    )

    -- Legacy pre-upgrade tickets (nil SkillLoadout) fall back cleanly to shipped fixed 4 catalog slots.
    setupMatchedRoom(
        nil,
        nil,
        function(_, session)
            local caster = session._T.skillCaster
            for slot = 1, 4 do
                for _, profile in ipairs({"home","away"}) do
                    check(caster:ResolveSkill(profile, slot).SkillId == caster._T.catalog:GetSkillBySlot(slot).SkillId,
                        "legacy tickets expand defaults in catalog order for both profiles")
                end
            end
            check(caster.HomeSkillBarDefinition ~= "" and caster.HomeSkillBarDefinition == caster.AwaySkillBarDefinition,
                "legacy matched tickets preserve shipped fixed 4 catalog slots")
        end
    )

    -- #158: Late arrival (explicit empty + absent), same-room retained reconnect, relogin, single-clock continuation, and MATCHED-only lock.
    local savedClock = _UtilLogic
    local function stepBoth(match, sec)
        local n = math.floor(sec * 60 + 0.5)
        for _ = 1, n do
            _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
            _UtilLogic.ElapsedSeconds = _UtilLogic.ElapsedSeconds + 1 / 60
            match:steps(1)
        end
    end

    -- Explicit-empty absent side stays disabled on late entry after offline gate clears.
    setupMatchedRoom({ "", "", "", "" }, { "fixture_fifth", "", "", "" }, function(match, session, home, _, _, _, _, _, inputsByUser)
        offlineUserId = "u-home"
        check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).reason == "NOT_PARTICIPANT", "#158 absent side cannot cast offline")
        offlineUserId = nil
        local homeInput, homeParts = skillBarClient()
        homeInput.ClickSoundRUID = ""
        inputsByUser["u-home"] = homeInput
        _UserService.LocalPlayer = home
        homeInput:OnUpdate(0)
        check(session._T.skillCaster._T.sides.home == "PLAYER" and session._T.skillCaster:Snapshot(session:ParticipantSide("home")).definition == "", "#158 late explicit-empty preserves empty bar")
        check(not homeParts.Slot1.ButtonComponent.Enable and session._T.skillCaster:TryCastSkillForUser("u-home", 1).reason == "NO_SKILL",
            "#158 late explicit-empty disables HUD and rejects NO_SKILL")
    end)

    -- Same-room retained reconnect + relogin preserves uses, shared/skill cooldowns on one clock, and locks live loadouts.
    setupMatchedRoom(
        { "skill_field_damage", "skill_point_stun", "fixture_fifth", "skill_point_knockback" },
        { "fixture_fifth", "", "skill_point_damage", "" },
        function(match, session, home, _, _, awayUnit, _, _, inputsByUser)
            local captured = {}
            local prevLog = log
            log = function(m) table.insert(captured, tostring(m)) end
            local homeInput, homeParts = skillBarClient()
            homeInput.ClickSoundRUID = ""
            inputsByUser["u-home"] = homeInput
            _UserService.LocalPlayer = home
            homeInput:OnUpdate(0)
            senderUserId = "u-home"
            homeInput:HandleKey({ key = KeyboardKey.Alpha1 })
            stepBoth(match, 0.15) -- hit still pending (0.25s); 0.85s GCD + 13.85s own CD left.

            offlineUserId = "u-home"
            check(session._T.skillCaster:TryCastSkillForUser("u-home", 3).reason == "NOT_PARTICIPANT", "#158 offline retained player rejects cast")
            stepBoth(match, 0.20) -- total 0.35s: pre-disconnect hit lands, 0.65s GCD + 13.65s own CD left.
            check(awayUnit.Hp == 380, "#158 pre-disconnect skill hit resolves on battle clock")
            check(session._T.skillCaster:BindSide("PLAYER","home", { "skill_point_damage", "", "", "" }) == false, "#158 live MATCHED battle locks SetPlayerLoadout")

            offlineUserId = nil
            match.coordinator:HandleResultReconnect({ UserId = "u-home" })
            homeInput:OnUpdate(0)
            local reInput, reParts = skillBarClient()
            reInput:OnUpdate(0)
            for _, parts in ipairs({ homeParts, reParts }) do
                check(parts.Name1.TextGUIRendererComponent.Text == "天怒" and parts.Count1.TextGUIRendererComponent.Text == "x1"
                    and parts.Mask1.Enable and parts.Mask3.Enable and parts.Count3.TextGUIRendererComponent.Text == "x3",
                    "#158 same-room and rebuilt HUD preserve uses and shared/skill masks on reconnect")
            end
            reInput:OnCastReply(session, "wrong-match", 999, false, "NO_USES")
            check(session._T.skillCaster:TryCastSkillForUser("u-home", 3).reason == "SHARED_COOLDOWN", "#158 shared GCD still active after reconnect")

            stepBoth(match, 0.70) -- total 1.05s: shared GCD expired, slot 1 own CD ~12.95s left.
            check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).reason == "SKILL_COOLDOWN", "#158 slot 1 still enforces own CD")
            check(session._T.skillCaster:TryCastSkillForUser("u-home", 3).accepted, "#158 slot 3 casts right after shared GCD")

            -- Relogin as new UserId with same ProfileCode ("home").
            for i = #match.users, 1, -1 do
                if match.users[i].PlayerComponent.UserId == "u-home" then table.remove(match.users, i) end
            end
            local home2 = match:user("u-home-2", "home")
            local rejoinInput, rejoinParts = skillBarClient()
            _UserService.LocalPlayer = home2
            rejoinInput:OnUpdate(0)
            check(session._T.skillCaster:TryCastSkillForUser("u-home", 1).reason == "NOT_PARTICIPANT", "#158 kicked userId cannot cast after relogin")
            check(rejoinParts.Count1.TextGUIRendererComponent.Text == "x1" and rejoinParts.Count3.TextGUIRendererComponent.Text == "x2"
                and rejoinParts.Mask1.Enable and rejoinParts.Mask3.Enable, "#158 relogin HUD shows remaining uses and both cooldowns")
            stepBoth(match, 12.90) -- total 13.95s
            check(session._T.skillCaster:TryCastSkillForUser("u-home-2", 1).reason == "SKILL_COOLDOWN", "#158 relogin blocks recast before single-clock expiry")
            stepBoth(match, 0.15) -- total 14.10s
            check(session._T.skillCaster:TryCastSkillForUser("u-home-2", 1).accepted, "#158 relogin casts slot 1 after original cooldown expires")

            local sawResume, sawLocked = false, false
            for _, line in ipairs(captured) do
                if string.find(line, "[VRF][PlayerSkill] RESUME profile=home", 1, true) then sawResume = true end
                if string.find(line, "[VRF][PlayerSkill] LOADOUT_LOCKED profile=home", 1, true) then sawLocked = true end
            end
            check(sawResume and sawLocked, "#158 logs [VRF][PlayerSkill] RESUME and LOADOUT_LOCKED cleanly")
            for _, phase in ipairs({ "RESULT", "ABORTED" }) do
                session.Phase = phase
                check(not session._T.skillCaster:BindSide("PLAYER","home", { "", "", "", "" }), "#158 matched loadout stays locked at " .. phase)
            end
            log = prevLog
        end
    )

    -- Non-MATCHED (TEST / GM) rooms still allow SetPlayerLoadout outside active combat.
    local testMatch = newMatch({ matched = false })
    local gm = testMatch:user("gm", "home")
    gm.GetComponent = function() return nil end
    gm.GetChildComponentsByTypeName = function() return {} end
    testMatch.map.components["script.TestBattleRoom"] = { OwnerProfile = "home" }
    testMatch.session:InitializeTestBattle()
    testMatch.session.Phase = "RESULT"
    check(not testMatch.session._T.skillCaster:BindSide("PLAYER", "home", {}), "a terminal generation remains sealed")
    check(testMatch.session:InitializeTestBattle(), "new GM deployment reopens binding")
    check(testMatch.session._T.skillCaster:BindSide("PLAYER","home", { "fixture_fifth", "", "", "" }) == true,
        "#158 a fresh GM deployment accepts a new loadout outside combat")
    _UtilLogic = savedClock

    KeyboardKey = oldKey
    _RoomService, _GMCommandService, _EntityService, _UILogic, _InputService, _SpawnService = oldRoom, oldGM, oldEntities, oldUiLogic, oldInput, oldSpawn
end

print("[VRF][PlayerSkillSession] rules PASS checks=" .. tostring(checkCount()))
