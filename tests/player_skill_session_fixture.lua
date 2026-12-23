-- Player skills inside the production BattleSession (#135): run through player_skill_session_local.cjs. Fakes only: users, battle units that take the damage they
-- are handed, the storage that would settle monster experience. StepSimulation, the damage batch, the death count, the result and the cast entry are the shipped ones.
Environment = { IsMakerPlay = function() return true end }
local offlineUserId = nil
_MatchFlow = { IsOffline = function(_, userId) return userId == offlineUserId end, PublishState = function() end }
_RoomService = { RoomKey = "match-1", StaticRoomKey = "__main__", IsInstanceRoom = function() return true end,
    RequestSendEventToRoomAsync = function(_, _, _, cb) if cb ~= nil then cb(0) end end }
_WorldInstanceService = { RequestSendEventToAllWorldInstancesAsync = function(_, _, cb) if cb ~= nil then cb(0) end end }
SendEventRequestResultCode = { OK = 0 }
PlayerEconomyUpdatedEvent = function() return { ProfileCode = "" } end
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
_FactionWar = { RefreshTownMesosForProfile = function() end }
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
    if not options.legacy then
        map:AddComponent("script.PlayerSkillCaster")
        local caster = map.components["script.PlayerSkillCaster"]
        function caster:ReceiveSkillBar(key, side, definition, details, state, target)
            local localUser = _UserService.LocalPlayer
            if localUser ~= nil and localUser.PlayerComponent.UserId == target then
                _PlayerSkillCaster.ReceiveSkillBar(self, key, side, definition, details, state)
            end
        end
        function caster:RequestSkillBar(key)
            local original = senderUserId
            senderUserId = _UserService.LocalPlayer.PlayerComponent.UserId
            _PlayerSkillCaster.RequestSkillBar(self, key)
            senderUserId = original
        end
        function caster:InputSnapshot(side)
            -- Switching the simulated local connection is equivalent to a fresh client cache.
            if self._T.localUser ~= _UserService.LocalPlayer then
                self._T.localUser = _UserService.LocalPlayer
                self._T.privateBar, self._T.requestedKey = nil, nil
            end
            return _PlayerSkillCaster.InputSnapshot(self, side)
        end
    end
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
    function match:begin(homeLevels, awayLevels)
        assert(session:LoadPlayerSkills(), "the match loads its skills: " .. tostring(session.ConfigurationError))
        assert(session._T.skillCaster:BindSealedSide("PLAYER", session.HomeProfile, nil, homeLevels))
        assert(session._T.skillCaster:BindSealedSide("ENEMY", session.AwayProfile, nil, awayLevels))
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
