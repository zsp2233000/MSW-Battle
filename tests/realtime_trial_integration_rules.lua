-- #176 (T9): Integration & balance comparison tests for GM Realtime Trial (#167).
-- Exercises shipped MonsterData.csv + SkillData.csv through public TestBattleRoom, BattleSession,
-- PlayerSkillCaster, BattleUnit, BattleUnitMotion, and BattleAttackComposition seams.

local passed = 0
local function check(ok, label)
    assert(ok, label)
    passed = passed + 1
end

local function makeSeededRandom(seed)
    local state = seed
    return function(low, high)
        state = (1103515245 * state + 12345) % 2147483648
        if low == nil then return state / 2147483648 end
        if high == nil then return 1 + (state % low) end
        return low + (state % (high - low + 1))
    end
end

local function withSeed(seed, fn)
    local saved = math.random
    math.random = makeSeededRandom(seed)
    local ok, err = pcall(fn)
    math.random = saved
    if not ok then error(err, 0) end
end

local function formatSeconds(sec)
    if sec == nil then return "無" end
    return string.format("%.2fs", sec)
end

-- Build a realistic GM testbattle instance using shipped MonsterData profiles and full fighter physics/attack seams.
local function createRealtimeHarness(options)
    options = options or {}
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    local persistentWrites = 0
    local settledBefore = #settled
    local docsBefore = 0
    for _ in pairs(documents) do docsBefore = docsBefore + 1 end

    local sharedVars = {}
    local moves = {}
    local telemetry = {
        openingPlayerHand = "",
        openingEnemyHand = "",
        firstPlayerCastleHitAt = nil,
        firstEnemyCastleHitAt = nil,
        playerCastleHits = 0,
        enemyCastleHits = 0,
        interceptionSwitches = {},
        playerSummonLeaves = 0,
        playerSkillLeaves = 0,
        enemySummonLeaves = 0,
        enemySkillCasts = 0,
        playerSummons = 0,
        enemySummons = 0,
        enemySpawnPoints = {},
        finishTime = nil,
        result = "",
        drawReason = "無",
    }

    local saved = {
        storage = _DataStorageService,
        room = _RoomService,
        gm = _GMCommandService,
        entities = _EntityService,
        transfer = _MatchTransfer,
        returnEvt = TestBattleReturnEvent,
        service = _TestBattleService,
        http = _HttpService,
        war = _FactionWar,
        landing = _FactionWarLanding,
        collision = _CollisionService,
        boxShape = BoxShape,
        sound = _SoundService,
        logFn = log,
    }

    _SoundService = { PlaySound = function() end, PlaySoundAtPos = function() end }
    BoxShape = function(position, size, angle)
        return { Position = position, Size = size, Angle = angle or 0 }
    end
    _DataStorageService = setmetatable({}, {
        __index = function(_, key)
            return function()
                persistentWrites = persistentWrites + 1
                error("unexpected DataStorage call during realtime trial: " .. tostring(key))
            end
        end,
    })
    _FactionWar = { IsTown = function(_, mapName) return mapName == "zuoying" end }
    _FactionWarLanding = { ResolveTownReturn = function(_, _, _, origin) return { reliable = true, destination = origin } end }
    SharedMemoryResultCode = { OK = 0, NotFound = 1 }
    SendEventRequestResultCode = { OK = 0 }
    TestBattleReturnEvent = function() return {} end
    _GMCommandService = { IsGM = function(_, profile) return profile == "gm-profile" end }
    _MatchTransfer = {
        MoveToLobby = function(_, userId) table.insert(moves, { userId = userId, dest = "formationlobby" }); return true end,
        MoveToTown = function(_, userId, dest) table.insert(moves, { userId = userId, dest = dest }); return true end,
    }
    _TestBattleService = {
        LobbyMapName = "formationlobby",
        SessionKey = function(_, rk) return "session_" .. rk end,
        LobbyReturnKey = function(_, uid) return "lobbyReturn_" .. uid end,
        LobbyReturnToken = function(_, sid) return sid .. "|9999999" end,
        WriteSharedVariable = function(_, k, v) sharedVars[k] = v; return true end,
        DeleteSharedVariable = function(_, k) sharedVars[k] = nil; return true end,
    }
    _HttpService = {
        JSONEncode = function(_, tbl) return jsonEncode(tbl) end,
        JSONDecode = function(_, str)
            local out = {}
            for k, v in string.gmatch(str, '"([^"]+)":"([^"]*)"') do
                out[k] = v:gsub("\\t", "\t"):gsub("\\n", "\n"):gsub("\\r", "\r"):gsub("\\\\", "\\")
            end
            return out
        end,
    }

    local match = newMatch({ matched = false })
    local battle, map = match.session, match.map
    battle.SessionGeneration = 0
    if options.computerDecisionSeconds ~= nil then
        battle.ComputerDecisionSeconds = options.computerDecisionSeconds
    end
    local owner = match:user("gm-user", "gm-profile")
    owner.GetComponent = function() return nil end
    owner.GetChildComponentsByTypeName = function() return {} end

    local room = instance(_TestBattleRoom, map)
    map.components["script.TestBattleRoom"] = room
    function room:IsServer() return true end

    local roomKey = options.roomKey or "t9-room-1"
    sharedVars["session_" .. roomKey] = jsonEncode({
        sessionId = "s-" .. roomKey,
        roomKey = roomKey,
        ownerUserId = "gm-user",
        ownerProfile = "gm-profile",
        originMap = options.originMap or "formationlobby",
        originRoomKey = "static-1",
        skillLoadout = _PlayerSkillLoadout:EncodeLoadout(options.skillLoadout or {
            "skill_field_damage", "skill_point_stun", "skill_point_knockback", "skill_point_damage",
        }),
    })
    local mem = {
        GetVariableAndWait = function(_, k)
            if sharedVars[k] == nil then return { Code = 1 } end
            return { Code = 0, Info = { Value = sharedVars[k] } }
        end,
        SetVariableAndWait = function(_, k, v) sharedVars[k] = v; return { Code = 0 } end,
        DeleteVariableAndWait = function(_, k) sharedVars[k] = nil; return 0 end,
    }
    _RoomService = {
        RoomKey = roomKey, StaticRoomKey = "static-1",
        IsInstanceRoom = function() return true end,
        GetSharedMemory = function() return 0, mem end,
        RequestSendEventToRoomAndWait = function() return 0 end,
    }
    _EntityService = {
        GetEntityByPath = function(_, path)
            if path == "/maps/testbattle" then
                return { GetChildByName = function() return { RectTileMapComponent = map.tiles } end }
            end
        end,
    }

    -- Native box-overlap simulator matching unit hit boxes so forward sweep & attack range behave realistically.
    local function overlapsBox(boxCenter, boxSize, unitPos, unitHit)
        local cx = unitPos.x + (unitHit.ColliderOffset.x or 0)
        local cy = unitPos.y + (unitHit.ColliderOffset.y or 0)
        local hw = (boxSize.x + unitHit.BoxSize.x) * 0.5
        local hh = (boxSize.y + unitHit.BoxSize.y) * 0.5
        return math.abs(boxCenter.x - cx) <= hw + 0.000001 and math.abs(boxCenter.y - cy) <= hh + 0.000001
    end
    _CollisionService = {
        GetSimulator = function()
            return {
                OverlapAll = function(_, group, shape)
                    local hits = {}
                    for _, record in ipairs(battle._T.units or {}) do
                        if isvalid(record.entity) and isvalid(record.unit) and record.unit:IsAlive() then
                            local hit = record.entity.HitComponent
                            if hit ~= nil and hit.EnableInHierarchy and (group == nil or hit.CollisionGroup == group) then
                                if overlapsBox(shape.Position, shape.Size, record.entity.TransformComponent.WorldPosition, hit) then
                                    table.insert(hits, hit)
                                end
                            end
                        end
                    end
                    return hits
                end,
            }
        end,
    }

    function battle:GetDeploymentOptions()
        local list = {}
        local ids = {
            "monster_tank", "monster_warrior", "monster_shooter", "monster_moon_pixie", "monster_sun_pixie",
            "monster_star_pixie", "monster_monkey", "monster_metal_beetle", "monster_oak_beetle", "monster_dark_centaur",
        }
        for _, id in ipairs(ids) do
            local p = SHIPPED_MONSTERS[id]
            table.insert(list, { monsterId = id, monsterName = p.MonsterName, standRuid = p.StandAnimationRUID,
                attackRange = p.AttackRange, attackRangeY = p.AttackRangeY, bodyOffsetX = 0, bodyOffsetY = 0 })
        end
        return list
    end

    function battle:GetMonsterProfile(id)
        local base = SHIPPED_MONSTERS[id]
        if base == nil then return nil end
        local copy = {}
        for k, v in pairs(base) do copy[k] = v end
        return copy
    end

    local fighters = {}
    function battle:SpawnConfiguredUnit(_, name, faction, profile, position)
        local stats = _MonsterProgression:CalculateStats(profile, _MonsterProgression.DefaultLevel)
        local configured = {}
        for k, v in pairs(profile) do configured[k] = v end
        for k, v in pairs(stats) do configured[k] = v end
        configured.Level = _MonsterProgression.DefaultLevel

        local entity = { Name = name, Id = name, CurrentMap = map }
        local transform = { WorldPosition = { x = position.x, y = position.y, z = 0 }, Scale = { x = 1, y = 1, z = 1 } }
        local body = { MoveVelocity = Vector2(0, 0), SpeedFactor = Vector2(1, 1), Enable = true }
        function body:SetWorldPosition(pt) transform.WorldPosition.x, transform.WorldPosition.y = pt.x, pt.y end
        local movement = { InputSpeed = 1 }
        function movement:Stop() body.MoveVelocity = Vector2(0, 0) end
        function movement:MoveToDirection(dir)
            body.MoveVelocity = Vector2(dir.x * self.InputSpeed / 1.2, dir.y * self.InputSpeed / 1.2)
        end
        local hitComp = { ColliderOffset = { x = 0, y = 0.45 }, BoxSize = { x = 0.8, y = 1.0 }, Enable = true, EnableInHierarchy = true, CollisionGroup = "Monster" }
        entity.TransformComponent = transform
        entity.MovementComponent = movement
        entity.KinematicbodyComponent = body
        entity.HitComponent = hitComp
        local components = {
            TransformComponent = transform,
            MovementComponent = movement,
            KinematicbodyComponent = body,
            HitComponent = hitComp,
        }
        function entity:GetComponent(typeName) return components[typeName] end
        function entity:Destroy()
            hitComp.Enable = false
            hitComp.EnableInHierarchy = false
            self._destroyed = true
        end

        local unit = instance(_BattleUnit, entity)
        local motion = instance(_BattleUnitMotion, entity)
        local attack = instance(_BattleAttackComposition, entity)
        local adapter = {}
        function adapter:Configure(exec) self.execution = exec end
        function adapter:ResetTarget() end
        function adapter:ResolveImpact(target)
            if configured.MonsterType == "TANK" then
                local shape = self.execution:GetAttackShape(self.execution:GetStrikeDirection())
                local simulator = _CollisionService:GetSimulator(entity)
                for _, collider in ipairs(simulator:OverlapAll("Monster", shape)) do
                    for _, rec in ipairs(battle._T.units or {}) do
                        if rec.entity.HitComponent == collider and rec.faction ~= faction and rec.unit:IsAlive() then
                            self.execution:OnNativeHit(self, rec.entity)
                            battle:QueueDamage(rec.entity, self.execution:RollDamage(), entity)
                        end
                    end
                end
                return
            end
            -- Match SingleTargetAttack.mlua: verify target is alive and inside strike geometry before launching or hitting.
            if not isvalid(target) then return end
            local tUnit = target:GetComponent("script.BattleUnit")
            if not isvalid(tUnit) or not tUnit:IsAlive() then return end
            if not self.execution:IsTargetInRange(target, self.execution:GetStrikeDirection()) then return end
            if self.execution:UsesProjectile() then
                self.execution:LaunchProjectile(target)
            else
                battle:QueueDamage(target, self.execution:RollDamage(), entity)
            end
        end
        function adapter:ResolveProjectileArrival(target)
            if isvalid(target) then
                local tUnit = target:GetComponent("script.BattleUnit")
                if isvalid(tUnit) and tUnit:IsAlive() then
                    battle:QueueDamage(target, self.execution:RollDamage(), entity)
                end
            end
        end

        components["script.BattleUnit"] = unit
        components["script.BattleUnitMotion"] = motion
        components["script.BattleAttackComposition"] = attack
        components[configured.MonsterType == "TANK" and "script.AreaAttack" or "script.SingleTargetAttack"] = adapter

        unit:SetMonsterIdentity(configured.MonsterId, configured.MonsterName, configured.HitEffectRUID)
        unit:Configure(faction, configured.MonsterName, configured, (faction == "ENEMY" and not battle.Realtime) and battle.EnemyOpeningDelay or 0)
        -- Mirror production BattleSession.SpawnConfiguredUnit so AttackAnimationDuration & AttackPoiseActive match live rules.
        unit:ConfigurePresentation(configured)
        unit.DeploymentOrder = (battle._T.nextDeploymentOrder or 0) + 1
        battle._T.nextDeploymentOrder = unit.DeploymentOrder

        local record = {
            entity = entity, unit = unit, attack = attack, faction = faction,
            monsterId = configured.MonsterId, monsterName = configured.MonsterName,
            unitKind = configured.MonsterType, dead = false,
        }
        table.insert(battle._T.units, record)
        if faction == "PLAYER" then
            battle.PlayerAlive = battle.PlayerAlive + 1
        else
            battle.EnemyAlive = battle.EnemyAlive + 1
            table.insert(telemetry.enemySpawnPoints, { x = position.x, y = position.y, monsterId = configured.MonsterId })
        end
        table.insert(fighters, { entity = entity, unit = unit, motion = motion, attack = attack, body = body, transform = transform, faction = faction })
        return entity
    end

    local elapsed = 0
    local capturedLogs = {}
    log = function(msg)
        local line = tostring(msg)
        table.insert(capturedLogs, line)
        if string.find(line, "[VRF][Castle] PLAYER hit=", 1, true) then
            telemetry.playerCastleHits = telemetry.playerCastleHits + 1
            if telemetry.firstPlayerCastleHitAt == nil then telemetry.firstPlayerCastleHitAt = elapsed end
        elseif string.find(line, "[VRF][Castle] ENEMY hit=", 1, true) then
            telemetry.enemyCastleHits = telemetry.enemyCastleHits + 1
            if telemetry.firstEnemyCastleHitAt == nil then telemetry.firstEnemyCastleHitAt = elapsed end
        elseif string.find(line, "[VRF][Intercept] ", 1, true) then
            table.insert(telemetry.interceptionSwitches, { time = elapsed, line = line })
        elseif string.find(line, "[VRF][Summon] PLAYER ", 1, true) then
            local monsterId = string.match(line, "%[VRF%]%[Summon%] PLAYER (%S+)")
            if monsterId ~= nil then
                telemetry.playerSummonLeaves = telemetry.playerSummonLeaves + battle:RealtimeCost(monsterId)
                telemetry.playerSummons = telemetry.playerSummons + 1
            end
        elseif string.find(line, "[VRF][Summon] ENEMY ", 1, true) then
            local monsterId = string.match(line, "%[VRF%]%[Summon%] ENEMY (%S+)")
            if monsterId ~= nil then
                telemetry.enemySummonLeaves = telemetry.enemySummonLeaves + battle:RealtimeCost(monsterId)
                telemetry.enemySummons = telemetry.enemySummons + 1
            end
        elseif string.find(line, "[VRF][PlayerSkill] CAST ", 1, true) then
            local side, skillId = string.match(line, "side=(%S+).-skill=(%S+)")
            if side == "PLAYER" and skillId ~= nil then
                telemetry.playerSkillLeaves = telemetry.playerSkillLeaves + battle:RealtimeSkillCost(skillId)
            elseif side == "ENEMY" then
                telemetry.enemySkillCasts = telemetry.enemySkillCasts + 1
            end
        end
    end

    room:OnBeginPlay()

    local h = {
        match = match, battle = battle, room = room, map = map, owner = owner,
        caster = map.components["script.PlayerSkillCaster"],
        fighters = fighters, telemetry = telemetry, logs = capturedLogs, moves = moves,
        sharedVars = sharedVars,
    }

    function h:elapsed() return elapsed end

    function h:setPlayerHand(hand, leaves)
        local side = battle:RealtimeSide("PLAYER")
        side.hand = hand
        battle.PlayerHand = table.concat(hand, ",")
        if leaves ~= nil then
            side.leaves = leaves
            side.recharge = 0
            battle.PlayerLeaves = leaves
        end
    end

    function h:pickAffordableCard(predicate)
        local hand = battle:RealtimeSide("PLAYER").hand
        for _, id in ipairs(hand) do
            if battle:RealtimeCost(id) <= battle.PlayerLeaves and (predicate == nil or predicate(id)) then
                return id
            end
        end
        return nil
    end

    function h:step(dt)
        dt = dt or (1 / 60)
        elapsed = elapsed + dt
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + dt
        _UtilLogic.ElapsedSeconds = _UtilLogic.ElapsedSeconds + dt
        battle:StepSimulation(dt)
        for _, f in ipairs(fighters) do
            if not f.entity._destroyed and f.unit:IsAlive() then
                f.transform.WorldPosition.x = f.transform.WorldPosition.x + f.body.MoveVelocity.x * f.body.SpeedFactor.x * dt
                f.transform.WorldPosition.y = f.transform.WorldPosition.y + f.body.MoveVelocity.y * f.body.SpeedFactor.y * dt
            end
        end
        if battle.Phase == "RESULT" and telemetry.finishTime == nil then
            telemetry.finishTime = elapsed
            telemetry.result = battle.Result
            if battle.Result == "DRAW" then
                telemetry.drawReason = (battle.PlayerCastleHP <= 0 and battle.EnemyCastleHP <= 0) and "同批雙破" or "180秒時限到期"
            else
                telemetry.drawReason = "無"
            end
        end
    end

    function h:startDeck(deckCsv)
        elapsed = 0
        fighters = {}
        h.fighters = fighters
        telemetry.enemySpawnPoints = {}
        senderUserId = "gm-user"
        room:RequestRealtime(deckCsv, battle.SessionGeneration)
        if battle.Realtime then
            telemetry.openingPlayerHand = battle.PlayerHand
            telemetry.openingEnemyHand = table.concat(battle:RealtimeSide("ENEMY").hand, ",")
        end
    end

    function h:summonPlayer(monsterId, x, y)
        senderUserId = "gm-user"
        room:RequestSummon(monsterId, x, y, battle.SessionGeneration, battle.SummonSequence)
        return room.SummonFeedback
    end

    function h:castSkill(slot, x, y, serial)
        senderUserId = "gm-user"
        if x ~= nil then
            h.caster:RequestCastPlayerSkillAt(slot, x, y, serial, battle.SessionGeneration)
        else
            h.caster:RequestCastRealtimeFieldSkill(slot, serial, battle.SessionGeneration)
        end
    end

    function h:assertZeroPersistentMutation(label)
        local docsNow = 0
        for _ in pairs(documents) do docsNow = docsNow + 1 end
        check(persistentWrites == 0 and #settled == settledBefore and docsNow == docsBefore,
            label .. ": zero persistent storage / settlement writes")
    end

    function h:cleanup()
        log = saved.logFn
        _DataStorageService = saved.storage
        _RoomService = saved.room
        _GMCommandService = saved.gm
        _EntityService = saved.entities
        _MatchTransfer = saved.transfer
        TestBattleReturnEvent = saved.returnEvt
        _TestBattleService = saved.service
        _HttpService = saved.http
        _FactionWar = saved.war
        _FactionWarLanding = saved.landing
        _CollisionService = saved.collision
        BoxShape = saved.boxShape
        _SoundService = saved.sound
    end

    return h
end

local BALANCED_DECK = "monster_warrior,monster_monkey,monster_tank,monster_shooter,monster_oak_beetle,monster_star_pixie"

-- ============================================================================
-- AC2 + AC5: Comparative Playtests — Strategy callbacks sharing identical seed
-- ============================================================================
local function deployInitialReinforcement(h, ctx, closestEnemy, closestX)
    if ctx.reinforced or closestEnemy == nil or closestX > -1.5 then return false end
    local chosen = h:pickAffordableCard(function(id) return SHIPPED_MONSTERS[id].MonsterType ~= "SHOOTER" end)
        or h:pickAffordableCard()
    if chosen == nil then return false end
    local ey = closestEnemy.TransformComponent.WorldPosition.y
    local deployX = math.max(-5.8, math.min(-0.2, closestX - 0.9))
    if h:summonPlayer(chosen, deployX, ey) == "ADDED" then
        ctx.reinforced = true
        ctx.attackerEntity = closestEnemy
        local pUnits = h.battle:GetLivingUnits("PLAYER")
        ctx.reinforcementEntity = pUnits[#pUnits]
        return true
    end
    return false
end

local function makeSkillHelper(h, ctx)
    return function(slot, minLeaves, x, y)
        local st = h.caster:GetStatus("gm-profile", slot)
        if st == nil or st.usesLeft <= 0 or st.cooldownRemaining > 0 or st.sharedRemaining > 0 then return false end
        if h.battle.PlayerLeaves < minLeaves then return false end
        h:castSkill(slot, x, y, ctx.skillSerial)
        ctx.skillSerial = ctx.skillSerial + 1
        return true
    end
end

local STRATEGIES = {
    RESERVE = function(h, ctx, closestEnemy, closestX)
        if deployInitialReinforcement(h, ctx, closestEnemy, closestX) then return end
        if ctx.reinforced and h.battle.PlayerLeaves >= 5 then
            local id = h:pickAffordableCard()
            if id ~= nil then
                local sx = closestEnemy ~= nil and math.max(-5.5, math.min(-0.5, closestX - 1.2)) or -2.5
                h:summonPlayer(id, sx, 0.5)
            end
        end
    end,
    RESERVE_WITH_SKILLS = function(h, ctx, closestEnemy, closestX)
        if deployInitialReinforcement(h, ctx, closestEnemy, closestX) then return end
        if not ctx.reinforced then return end
        local enemies = h.battle:GetLivingUnits("ENEMY")
        local tryCast = makeSkillHelper(h, ctx)
        local castDone = false
        if #enemies >= 2 and closestEnemy ~= nil then
            local tp = closestEnemy.TransformComponent.WorldPosition
            castDone = tryCast(4, 1, tp.x, tp.y)
                or tryCast(2, 2, tp.x, tp.y)
                or (#enemies >= 3 and tryCast(1, 3, nil, nil))
        end
        if not castDone and h.battle.PlayerLeaves >= 5 then
            local id = h:pickAffordableCard()
            if id ~= nil then
                local sx = closestEnemy ~= nil and math.max(-5.5, math.min(-0.5, closestX - 1.2)) or -2.5
                h:summonPlayer(id, sx, 0.5)
            end
        end
    end,
    COUNTER_PUSH = function(h, ctx, closestEnemy, closestX)
        if deployInitialReinforcement(h, ctx, closestEnemy, closestX) then return end
        if not ctx.reinforced then return end
        local enemies = h.battle:GetLivingUnits("ENEMY")
        local tryCast = makeSkillHelper(h, ctx)
        if #enemies >= 2 and closestEnemy ~= nil and closestX < 0 then
            local tp = closestEnemy.TransformComponent.WorldPosition
            if tryCast(4, 6, tp.x, tp.y) then return end
        end
        local frontCount, shooterCount = 0, 0
        for _, pe in ipairs(h.battle:GetLivingUnits("PLAYER")) do
            if pe:GetComponent("script.BattleUnit").UnitKind == "SHOOTER" then
                shooterCount = shooterCount + 1
            else
                frontCount = frontCount + 1
            end
        end
        local wantShooter = frontCount > shooterCount
        local pick = h:pickAffordableCard(function(id) return (SHIPPED_MONSTERS[id].MonsterType == "SHOOTER") == wantShooter end)
            or (h.battle.PlayerLeaves >= 4 and h:pickAffordableCard() or nil)
        if pick ~= nil then
            local isShooter = SHIPPED_MONSTERS[pick].MonsterType == "SHOOTER"
            local sx = isShooter and -4.5 or math.max(-5.0, math.min(0.2, (closestEnemy and closestX or 0.5) - 0.8))
            h:summonPlayer(pick, sx, 0.5)
        end
    end,
    STARVED = function(h, ctx, closestEnemy, closestX)
        if closestEnemy == nil or closestX > -1.5 then
            local id = h:pickAffordableCard(function(cid) return h.battle:RealtimeCost(cid) >= 3 end)
            if id ~= nil then
                h:summonPlayer(id, -0.5, -5.5)
            else
                makeSkillHelper(h, ctx)(1, 3, nil, nil)
            end
        elseif ctx.starvedRejectStatus == "" then
            local hand = h.battle:RealtimeSide("PLAYER").hand
            local expensive = hand[1]
            for _, id in ipairs(hand) do
                if h.battle:RealtimeCost(id) > h.battle:RealtimeCost(expensive) then expensive = id end
            end
            if h.battle.PlayerLeaves < h.battle:RealtimeCost(expensive) then
                local handBefore = h.battle.PlayerHand
                local leavesBefore = h.battle.PlayerLeaves
                ctx.starvedRejectStatus = h:summonPlayer(expensive, -4.5, 0.5)
                check(ctx.starvedRejectStatus == "NO_LEAVES", "starved scenario rejects unaffordable reinforcement with NO_LEAVES")
                check(h.battle.PlayerHand == handBefore and h.battle.PlayerLeaves == leavesBefore,
                    "starved NO_LEAVES preserves hand and leaves")
            end
        end
    end,
}

local function runComparativeScenario(mode, seed)
    local report = nil
    withSeed(seed, function()
        local h = createRealtimeHarness({ roomKey = "t9-compare-" .. mode })
        h:startDeck(BALANCED_DECK)
        check(h.battle:IsBattleActive() and h.battle.Realtime, "compare(" .. mode .. ") started realtime")

        local ctx = {
            reinforced = false,
            reinforcementEntity = nil,
            attackerEntity = nil,
            starvedRejectStatus = "",
            skillSerial = 1,
        }
        local attackerPulled = false
        local reinforcementSurvivedClear = false
        local clearSnapshotCaptured = false
        local survivorsAtClear = {}
        local survivingDefenderResumedMarch = false
        local strategy = STRATEGIES[mode]

        -- Advance up to 180s at 20 Hz (0.05s steps are deterministic and fast under Fengari).
        local dt = 0.05
        local maxSteps = math.ceil(180 / dt) + 5
        for _ = 1, maxSteps do
            if not h.battle:IsBattleActive() then break end
            local closestEnemy, closestX = nil, math.huge
            for _, entity in ipairs(h.battle:GetLivingUnits("ENEMY")) do
                local px = entity.TransformComponent.WorldPosition.x
                if px < closestX then closestEnemy, closestX = entity, px end
            end

            strategy(h, ctx, closestEnemy, closestX)
            h:step(dt)

            -- Track whether the attacker was pulled onto the reinforcement and whether units alive AT threat clear resume march.
            if ctx.reinforced and isvalid(ctx.attackerEntity) then
                local aUnit = ctx.attackerEntity:GetComponent("script.BattleUnit")
                if aUnit:IsAlive() and isvalid(ctx.reinforcementEntity) and aUnit.CurrentTargetName == ctx.reinforcementEntity.Name then
                    attackerPulled = true
                end
                if not aUnit:IsAlive() then
                    if not clearSnapshotCaptured then
                        clearSnapshotCaptured = true
                        if isvalid(ctx.reinforcementEntity) and ctx.reinforcementEntity:GetComponent("script.BattleUnit"):IsAlive() then
                            reinforcementSurvivedClear = true
                        end
                        for _, pEntity in ipairs(h.battle:GetLivingUnits("PLAYER")) do
                            survivorsAtClear[pEntity.Name] = { entity = pEntity, startX = pEntity.TransformComponent.WorldPosition.x }
                        end
                    else
                        for _, info in pairs(survivorsAtClear) do
                            if isvalid(info.entity) and info.entity:GetComponent("script.BattleUnit"):IsAlive() then
                                if info.entity.TransformComponent.WorldPosition.x > info.startX + 0.5 then
                                    survivingDefenderResumedMarch = true
                                end
                            end
                        end
                    end
                end
            end
        end

        -- Verify every computer summon respected legal enemy-half walkable bounds and 0 skill casts.
        for _, pt in ipairs(h.telemetry.enemySpawnPoints) do
            check(pt.x > _FormationMapLayout:MidfieldX() and _FormationMapLayout:IsWalkableOn(h.map.tiles, pt.x, pt.y),
                "compare(" .. mode .. ") computer spawned legally on enemy half: " .. pt.monsterId)
        end
        check(h.telemetry.enemySkillCasts == 0, "compare(" .. mode .. ") computer cast 0 skills")
        h:assertZeroPersistentMutation("compare(" .. mode .. ")")

        report = {
            mode = mode,
            seed = seed,
            openingPlayerHand = h.telemetry.openingPlayerHand,
            openingEnemyHand = h.telemetry.openingEnemyHand,
            firstPlayerCastleHitAt = h.telemetry.firstPlayerCastleHitAt,
            firstEnemyCastleHitAt = h.telemetry.firstEnemyCastleHitAt,
            playerCastleHP = h.battle.PlayerCastleHP,
            enemyCastleHP = h.battle.EnemyCastleHP,
            reinforced = ctx.reinforced,
            attackerPulled = attackerPulled,
            reinforcementSurvivedClear = reinforcementSurvivedClear,
            resumedMarch = survivingDefenderResumedMarch,
            starvedReject = ctx.starvedRejectStatus,
            playerSummonLeaves = h.telemetry.playerSummonLeaves,
            playerSkillLeaves = h.telemetry.playerSkillLeaves,
            enemySummonLeaves = h.telemetry.enemySummonLeaves,
            finishTime = h.telemetry.finishTime,
            result = h.telemetry.result,
            drawReason = h.telemetry.drawReason,
        }
        h:cleanup()
    end)
    return report
end

local reserveReport = runComparativeScenario("RESERVE", 20261225)
local reserveSkillReport = runComparativeScenario("RESERVE_WITH_SKILLS", 20261225)
local counterPushReport = runComparativeScenario("COUNTER_PUSH", 20261225)
local starvedReport = runComparativeScenario("STARVED", 20261225)

for _, r in ipairs({ reserveReport, reserveSkillReport, counterPushReport, starvedReport }) do
    print(string.format(
        "[T9_PLAYTEST] mode=%s seed=%d playerHand=%s enemyHand=%s firstPlayerCastleHit=%s firstEnemyCastleHit=%s pulled=%s survivedClear=%s resumedMarch=%s starvedReject=%s summonLeaves=%d skillLeaves=%d enemySummonLeaves=%d finish=%s result=%s drawReason=%s castles=%d/%d",
        r.mode, r.seed, r.openingPlayerHand, r.openingEnemyHand,
        formatSeconds(r.firstPlayerCastleHitAt), formatSeconds(r.firstEnemyCastleHitAt),
        tostring(r.attackerPulled), tostring(r.reinforcementSurvivedClear), tostring(r.resumedMarch),
        r.starvedReject ~= "" and r.starvedReject or "無",
        r.playerSummonLeaves, r.playerSkillLeaves, r.enemySummonLeaves,
        formatSeconds(r.finishTime), r.result, r.drawReason,
        r.playerCastleHP, r.enemyCastleHP
    ))
end

check(reserveReport.openingPlayerHand == starvedReport.openingPlayerHand
    and reserveReport.openingPlayerHand == reserveSkillReport.openingPlayerHand
    and reserveReport.openingPlayerHand == counterPushReport.openingPlayerHand
    and reserveReport.openingEnemyHand == starvedReport.openingEnemyHand,
    "#176 comparative scenarios share identical reproducible opening shuffles")
check(reserveReport.reinforced and reserveReport.attackerPulled,
    "#176 reserved-leaves scenario deploys reinforcement and pulls enemy")
check(reserveSkillReport.reinforced and reserveSkillReport.playerSkillLeaves > 0 and reserveSkillReport.playerSummonLeaves > 0,
    "#176 reserve+skills scenario records both summon and skill leaf spend")
check(counterPushReport.reinforced and counterPushReport.attackerPulled,
    "#176 counter-push scenario deploys reinforcement and engages threat")
check(starvedReport.starvedReject == "NO_LEAVES",
    "#176 starved-leaves scenario observes NO_LEAVES rejection under pressure")
for _, r in ipairs({ reserveReport, reserveSkillReport, counterPushReport, starvedReport }) do
    check(r.result == "WIN" or r.result == "LOSE" or r.result == "DRAW",
        "#176 comparative match (" .. r.mode .. ") reaches a valid terminal result")
end

-- ============================================================================
-- AC2 focused mid-swing castle-siege interception proof:
-- Deploy reinforcement WHILE attacker has an active committed castle strike,
-- verify committed strike still hits castle, next target switches to reinforcement
-- with ZERO further castle hits, and surviving defenders resume marching forward.
-- ============================================================================
withSeed(4242, function()
    local h = createRealtimeHarness({ roomKey = "t9-siege-intercept", computerDecisionSeconds = 181 })
    h:startDeck(BALANCED_DECK)
    local attacker = h.battle:SpawnConfiguredUnit("battleunit", "SiegeAttacker", "ENEMY",
        h.battle:GetMonsterProfile("monster_oak_beetle"), Vector3(-5.7, 0.5, 0))
    local attackerUnit = attacker:GetComponent("script.BattleUnit")
    local attackerAtk = attacker:GetComponent("script.BattleAttackComposition")
    -- Step at 60 Hz until the oak beetle commits a swing against Player Castle (HasCommittedStrike == true, HP still 800).
    local committedMidSwing = false
    for _ = 1, 200 do
        h:step(1 / 60)
        if attackerAtk:HasCommittedStrike() and h.battle.PlayerCastleHP == 800 then
            committedMidSwing = true
            break
        end
    end
    check(committedMidSwing and attackerUnit.AttackPoiseActive,
        "#176 siege attacker enters committed castle strike with active AttackPoiseActive")

    -- Deploy tank + shooter reinforcements mid-swing!
    h:setPlayerHand({ "monster_tank", "monster_shooter", "monster_warrior" }, 8)
    check(h:summonPlayer("monster_tank", -5.2, 0.5) == "ADDED", "#176 player deploys tank reinforcement mid-swing")
    check(h:summonPlayer("monster_shooter", -3.2, 0.5) == "ADDED", "#176 player follows up with shooter behind reinforcement")
    local defenders = {}
    for _, pe in ipairs(h.battle:GetLivingUnits("PLAYER")) do defenders[pe.Name] = pe end

    local committedCastleHitLanded = false
    local switchedToReinforcement = false
    local castleHitsAfterSwitch = 0
    local clearStartX = {}
    local resumedCounterattack = false
    for _ = 1, 1800 do
        local hpBefore = h.battle.PlayerCastleHP
        h:step(1 / 60)
        if h.battle.PlayerCastleHP < hpBefore then
            if not switchedToReinforcement then
                committedCastleHitLanded = true
            else
                castleHitsAfterSwitch = castleHitsAfterSwitch + 1
            end
        end
        if attackerUnit:IsAlive() then
            if attackerUnit.CurrentTargetName ~= "" and defenders[attackerUnit.CurrentTargetName] ~= nil then
                switchedToReinforcement = true
            end
        else
            for name, pe in pairs(defenders) do
                if isvalid(pe) and pe:GetComponent("script.BattleUnit"):IsAlive() then
                    local x = pe.TransformComponent.WorldPosition.x
                    if clearStartX[name] == nil then
                        clearStartX[name] = x
                    elseif x > clearStartX[name] + 1.0 then
                        resumedCounterattack = true
                        break
                    end
                end
            end
            if resumedCounterattack then break end
        end
    end
    check(committedCastleHitLanded, "#176 committed mid-swing castle strike still resolves on Player Castle")
    check(switchedToReinforcement, "#176 castle attacker switches target to reinforcement after committed strike")
    check(castleHitsAfterSwitch == 0, "#176 ZERO additional castle hits occur after attacker switches to reinforcement")
    check(resumedCounterattack, "#176 surviving interception defenders resume marching toward Enemy Castle")
    h:assertZeroPersistentMutation("siege-intercept")
    h:cleanup()
end)

-- ============================================================================
-- AC3 Integrated Invariants: legal summon bounds, empty field no-loss,
-- summon/skill leaf contention, single/double castle break, 180s edge cases,
-- and zero-residue teardown across REPLAY, EDIT, and Leave.
-- ============================================================================
withSeed(7777, function()
    local h = createRealtimeHarness({ roomKey = "t9-ac3-invariants", computerDecisionSeconds = 181 })
    h:startDeck(BALANCED_DECK)

    -- 0. Legal summon validation: midfield (x=0.5), enemy half (x=2.0), blocked tile, and out-of-bounds rejected with zero spend/rotation.
    h:setPlayerHand({ "monster_warrior", "monster_shooter", "monster_tank" }, 5)
    h.map.blocked["-3,0"] = true
    local handLocked = h.battle.PlayerHand
    check(h:summonPlayer("monster_warrior", 0.5, 0.5) == "WRONG_HALF", "#176 midfield x=0.5 rejected WRONG_HALF")
    check(h:summonPlayer("monster_warrior", 2.0, 0.5) == "WRONG_HALF", "#176 enemy half x=2.0 rejected WRONG_HALF")
    check(h.battle:CheckSummonPoint("SPECTATOR", -2.0, 0.5) == "WRONG_HALF", "#176 unknown faction rejected WRONG_HALF")
    check(h:summonPlayer("monster_warrior", -2.5, 0.2) == "BLOCKED", "#176 blocked tile rejected BLOCKED")
    check(h:summonPlayer("monster_warrior", -20.0, 0.5) == "OUT_OF_BOUNDS", "#176 out-of-bounds rejected OUT_OF_BOUNDS")
    check(h.battle.PlayerLeaves == 5 and h.battle.PlayerHand == handLocked and h.battle.PlayerAlive == 0,
        "#176 illegal summon coordinates spend 0 leaves and keep hand intact")
    h.map.blocked["-3,0"] = nil

    -- 1. Empty field & wiping one side's monsters do NOT end realtime match.
    for _ = 1, 40 do h:step(0.05) end
    check(h.battle:IsBattleActive() and h.battle.PlayerAlive == 0 and h.battle.EnemyAlive == 0,
        "#176 empty field does not end realtime battle")
    local doomed = h.battle:SpawnConfiguredUnit("battleunit", "DoomedEnemy", "ENEMY",
        h.battle:GetMonsterProfile("monster_moon_pixie"), Vector3(2, 0.5, 0))
    h.battle:QueueDamage(doomed, 999, nil)
    h:step(0.05)
    check(h.battle.EnemyAlive == 0 and h.battle:IsBattleActive(),
        "#176 wiping all enemy monsters does not end realtime battle")

    -- 2. Leaf contention at 2 leaves: summon (2-cost) vs skill (2-cost) in both orders.
    h:setPlayerHand({ "monster_warrior", "monster_shooter", "monster_tank" }, 2)
    check(h:summonPlayer("monster_warrior", -2.5, 0.5) == "ADDED", "#176 contention A summon wins 2 leaves")
    check(h.battle.PlayerLeaves == 0, "#176 contention A leaves at 0")
    check(h.caster:TryCastSkillWithSerial("gm-user", 2, { x = 2, y = 0.5 }, 1).reason == "NO_LEAVES",
        "#176 contention A skill loses with NO_LEAVES")

    h:setPlayerHand({ "monster_warrior", "monster_shooter", "monster_tank" }, 2)
    check(h.caster:TryCastSkillWithSerial("gm-user", 3, { x = 2, y = 0.5 }, 2).accepted,
        "#176 contention B skill wins 2 leaves")
    local handBeforeB = h.battle.PlayerHand
    check(h:summonPlayer("monster_warrior", -2.5, 0.5) == "NO_LEAVES" and h.battle.PlayerHand == handBeforeB,
        "#176 contention B summon loses with NO_LEAVES and no hand rotation")

    -- 3. Simultaneous batch double-break -> DRAW, unique outcome, no post-result flip.
    local pAtk = h.battle:SpawnConfiguredUnit("battleunit", "SimP", "PLAYER",
        h.battle:GetMonsterProfile("monster_shooter"), Vector3(4.0, 0.5, 0))
    local eAtk = h.battle:SpawnConfiguredUnit("battleunit", "SimE", "ENEMY",
        h.battle:GetMonsterProfile("monster_shooter"), Vector3(-3.0, 0.5, 0))
    h.battle.PlayerCastleHP = 10
    h.battle.EnemyCastleHP = 10
    h.battle:QueueCastleHit(pAtk, h.battle:OpposingCastle("PLAYER"))
    h.battle:QueueCastleHit(eAtk, h.battle:OpposingCastle("ENEMY"))
    h:step(1 / 60)
    check(h.battle.Phase == "RESULT" and h.battle.Result == "DRAW"
        and h.battle.PlayerCastleHP == 0 and h.battle.EnemyCastleHP == 0,
        "#176 simultaneous batch double-break settles DRAW")
    h.battle:StepSimulation(10)
    check(h.battle.Result == "DRAW", "#176 result remains unique and immutable")

    -- 4. Replay with active in-flight projectile, pending delayed skill, and computer decision timer:
    local prevGen = h.battle.SessionGeneration
    senderUserId = "gm-user"
    h.room:RequestRoundAction("REPLAY", prevGen)
    check(h.battle:IsBattleActive() and h.battle.SessionGeneration == prevGen + 1
        and h.battle.PlayerCastleHP == 800 and h.battle.EnemyCastleHP == 800
        and h.battle.PlayerLeaves == 5 and h.battle.SecondsLeft == 180
        and h.battle.PlayerAlive == 0 and h.battle.EnemyAlive == 0,
        "#176 replay starts clean round")

    local pixie = h.battle:SpawnConfiguredUnit("battleunit", "CarryoverPixie", "PLAYER",
        h.battle:GetMonsterProfile("monster_star_pixie"), Vector3(3.6, 0.5, 0))
    local pixieAtk = pixie:GetComponent("script.BattleAttackComposition")
    for _ = 1, 30 do
        h:step(1 / 60)
        if pixieAtk:GetProjectileCount() == 1 then break end
    end
    check(pixieAtk:GetProjectileCount() == 1, "#176 in-flight castle projectile launched naturally before round end")
    h.caster:TryCastSkillWithSerial("gm-user", 1, nil, 10)
    check(h.caster:GetPendingCount() == 1, "#176 pending delayed field skill active before round end")

    -- Force 180s timeout with lopsided HP (1 vs 800) while projectile is still >0.8s away -> DRAW, overdue projectile cancelled!
    h.battle.PlayerCastleHP = 1
    h.battle.EnemyCastleHP = 800
    h.battle._T.timeLeft = 0.01
    h.battle:StepSimulation(0.05)
    check(h.battle.Phase == "RESULT" and h.battle.Result == "DRAW"
        and h.battle.PlayerCastleHP == 1 and h.battle.EnemyCastleHP == 800,
        "#176 180s timeout with 1 vs 800 HP settles DRAW and cancels overdue projectile")
    check(pixieAtk:GetProjectileCount() == 0 and h.caster:GetPendingCount() == 0,
        "#176 result stops in-flight projectiles and pending skill hits")

    local endedGen = h.battle.SessionGeneration
    h.battle.ComputerDecisionSeconds = 1
    senderUserId = "gm-user"
    h.room:RequestRoundAction("REPLAY", endedGen)
    local freshGen = h.battle.SessionGeneration
    check(freshGen == endedGen + 1 and h.battle:RealtimeSide("ENEMY").elapsed == nil,
        "#176 replay resets computer decision timer")
    h.room:RequestSummon("monster_warrior", -2, 0.5, endedGen, 0)
    h.caster:RequestCastRealtimeFieldSkill(1, 99, endedGen)
    h.caster:RequestCastPlayerSkillAt(2, 2, 0.5, 98, endedGen)
    h.room:RequestRoundAction("EDIT", endedGen)
    check(h.battle.SessionGeneration == freshGen and h.battle.PlayerLeaves == 5 and h.battle.PlayerAlive == 0,
        "#176 stale-generation summon/skill/round-action requests have zero effect")
    h.battle:StepSimulation(0.5)
    check(h.battle.EnemyAlive == 0 and h.battle.PlayerCastleHP == 800 and h.battle.EnemyCastleHP == 800,
        "#176 no residual projectile, skill hit, or premature computer burst after replay")

    -- Exact 180.0s lethal strike wins (does not tie as timeout).
    h.battle.EnemyCastleHP = 10
    h.battle._T.timeLeft = 0.05
    local buzzer = h.battle:SpawnConfiguredUnit("battleunit", "BuzzerShooter", "PLAYER",
        h.battle:GetMonsterProfile("monster_shooter"), Vector3(4.0, 0.5, 0))
    h.battle:QueueCastleHit(buzzer, h.battle:OpposingCastle("PLAYER"))
    h.battle:StepSimulation(0.05)
    check(h.battle.Phase == "RESULT" and h.battle.Result == "WIN" and h.battle.EnemyCastleHP == 0 and h.battle.SecondsLeft == 0,
        "#176 exact 180.0s lethal castle strike resolves WIN before timeout")

    -- EDIT clears realtime mode and returns to clean DEPLOYMENT; Leave reclaims room with zero persistent writes.
    senderUserId = "gm-user"
    h.room:RequestRoundAction("EDIT", h.battle.SessionGeneration)
    check(h.battle.Phase == "DEPLOYMENT" and not h.battle.Realtime and h.battle.PlayerAlive == 0 and h.battle.EnemyAlive == 0,
        "#176 EDIT returns to clean non-realtime DEPLOYMENT")
    h.room:RequestLeave()
    check(h.room.SessionState == "RECLAIMED" and h.sharedVars["session_t9-ac3-invariants"] == nil and #h.moves == 1,
        "#176 Leave reclaims room and removes shared-memory session")
    h:assertZeroPersistentMutation("ac3-invariants")
    h:cleanup()
end)

-- ============================================================================
-- AC3: Computer hidden-hand independence — identical public battlefield & computer
-- state with different player hidden hands yields identical computer decision.
-- ============================================================================
local function observeComputerDecision(playerHandOverride)
    local result = nil
    withSeed(9001, function()
        local h = createRealtimeHarness({ roomKey = "t9-ai-blind", computerDecisionSeconds = 1 })
        h:startDeck(BALANCED_DECK)
        h:setPlayerHand(playerHandOverride, nil)
        h:step(1.05)
        local enemies = h.battle:GetLivingUnits("ENEMY")
        assert(#enemies == 1, "computer deployed one unit")
        local e = enemies[1]
        local u = e:GetComponent("script.BattleUnit")
        local p = e.TransformComponent.WorldPosition
        result = string.format("%s@%.3f,%.3f|leaves=%d", u.MonsterId, p.x, p.y, h.battle:RealtimeSide("ENEMY").leaves)
        h:cleanup()
    end)
    return result
end

local aiA = observeComputerDecision({ "monster_warrior", "monster_monkey", "monster_tank" })
local aiB = observeComputerDecision({ "monster_star_pixie", "monster_oak_beetle", "monster_shooter" })
check(aiA == aiB, "#176 computer decision is completely independent of player hidden hand (" .. aiA .. ")")

print("REALTIME_TRIAL_INTEGRATION_PASS checks=" .. tostring(passed))
