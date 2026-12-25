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

    -- Native box-overlap simulator matching unit hit boxes (1.0 x 1.2) so forward sweep & attack range behave realistically.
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
            if self.execution:UsesProjectile() then
                self.execution:LaunchProjectile(target)
                return
            end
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
            elseif isvalid(target) then
                local tUnit = target:GetComponent("script.BattleUnit")
                if isvalid(tUnit) and tUnit:IsAlive() and self.execution:IsTargetInRange(target, self.execution:GetStrikeDirection()) then
                    battle:QueueDamage(target, self.execution:RollDamage(), entity)
                end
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
        unit:Configure(faction, configured.MonsterName, configured, faction == "ENEMY" and battle.EnemyOpeningDelay or 0)
        unit.DeploymentOrder = (battle._T.nextDeploymentOrder or 0) + 1
        battle._T.nextDeploymentOrder = unit.DeploymentOrder

        local record = {
            entity = entity, unit = unit, attack = attack, faction = faction,
            monsterId = configured.MonsterId, monsterName = configured.MonsterName,
            unitKind = configured.MonsterType, dead = false,
        }
        table.insert(battle._T.units, record)
        if faction == "PLAYER" then battle.PlayerAlive = battle.PlayerAlive + 1 else battle.EnemyAlive = battle.EnemyAlive + 1 end
        table.insert(fighters, { entity = entity, unit = unit, motion = motion, attack = attack, body = body, transform = transform, faction = faction })
        return entity
    end

    -- Intercept telemetry via public logs + wrapper observations without reaching into private rules.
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
        match = match, battle = battle, room = room, owner = owner,
        caster = map.components["script.PlayerSkillCaster"],
        fighters = fighters, telemetry = telemetry, logs = capturedLogs, moves = moves,
        sharedVars = sharedVars,
    }

    function h:elapsed() return elapsed end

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
                if battle.PlayerCastleHP <= 0 and battle.EnemyCastleHP <= 0 then
                    telemetry.drawReason = "同批雙破"
                else
                    telemetry.drawReason = "180秒時限到期"
                end
            else
                telemetry.drawReason = "無"
            end
        end
    end

    function h:startDeck(deckCsv)
        elapsed = 0
        fighters = {}
        h.fighters = fighters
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
        return room.DeploymentFeedback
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
-- AC2 + AC5: Comparative Playtests — Reserved-Leaves Reinforcement vs Insufficient Leaves
-- ============================================================================
local function runComparativeScenario(mode, seed)
    local report = nil
    withSeed(seed, function()
        local h = createRealtimeHarness({ roomKey = "t9-compare-" .. mode })
        h:startDeck(BALANCED_DECK)
        check(h.battle:IsBattleActive() and h.battle.Realtime, "compare(" .. mode .. ") started realtime")

        local reinforced = false
        local reinforcementEntity = nil
        local attackerEntity = nil
        local attackerPulledToReinforcement = false
        local reinforcementSurvivedClear = false
        local survivingPlayerResumedMarch = false
        local survivorMaxXAfterClear = {}
        local starvedRejectStatus = ""
        local skillSerial = 1

        -- Advance up to 180s at 30 Hz (0.05s steps are exact and fast under Fengari).
        local dt = 0.05
        local maxSteps = math.ceil(180 / dt) + 5
        for _ = 1, maxSteps do
            if not h.battle:IsBattleActive() then break end

            -- Find closest enemy unit advancing into player half (x < 0.5).
            local closestEnemy, closestX = nil, math.huge
            for _, entity in ipairs(h.battle:GetLivingUnits("ENEMY")) do
                local px = entity.TransformComponent.WorldPosition.x
                if px < closestX then closestEnemy, closestX = entity, px end
            end

            if mode == "RESERVE" or mode == "RESERVE_WITH_SKILLS" or mode == "COUNTER_PUSH" then
                -- Strategy A / A+ / A++: reserve leaves until an enemy reaches near Player Castle (x <= -1.5),
                -- then deploy a melee reinforcement directly in front of the threat, plus follow-up support.
                if not reinforced and closestEnemy ~= nil and closestX <= -1.5 then
                    local hand = h.battle:RealtimeSide("PLAYER").hand
                    local chosen = nil
                    for _, id in ipairs(hand) do
                        local p = SHIPPED_MONSTERS[id]
                        if p.MonsterType ~= "SHOOTER" and h.battle:RealtimeCost(id) <= h.battle.PlayerLeaves then
                            chosen = id
                            break
                        end
                    end
                    if chosen == nil then
                        for _, id in ipairs(hand) do
                            if h.battle:RealtimeCost(id) <= h.battle.PlayerLeaves then chosen = id; break end
                        end
                    end
                    if chosen ~= nil then
                        local ey = closestEnemy.TransformComponent.WorldPosition.y
                        local deployX = math.max(-5.8, math.min(-0.2, closestX - 0.9))
                        local status = h:summonPlayer(chosen, deployX, ey)
                        if status == "ADDED" then
                            reinforced = true
                            attackerEntity = closestEnemy
                            local pUnits = h.battle:GetLivingUnits("PLAYER")
                            reinforcementEntity = pUnits[#pUnits]
                        end
                    end
                elseif reinforced then
                    local enemies = h.battle:GetLivingUnits("ENEMY")
                    local castDone = false
                    if mode == "RESERVE_WITH_SKILLS" and #enemies >= 2 then
                        local st4 = h.caster:GetStatus("gm-profile", 4)
                        local st2 = h.caster:GetStatus("gm-profile", 2)
                        local st1 = h.caster:GetStatus("gm-profile", 1)
                        local targetPos = closestEnemy.TransformComponent.WorldPosition
                        if st4 ~= nil and st4.usesLeft > 0 and st4.cooldownRemaining == 0 and st4.sharedRemaining == 0 and h.battle.PlayerLeaves >= 1 then
                            h:castSkill(4, targetPos.x, targetPos.y, skillSerial)
                            skillSerial = skillSerial + 1
                            castDone = true
                        elseif st2 ~= nil and st2.usesLeft > 0 and st2.cooldownRemaining == 0 and st2.sharedRemaining == 0 and h.battle.PlayerLeaves >= 2 then
                            h:castSkill(2, targetPos.x, targetPos.y, skillSerial)
                            skillSerial = skillSerial + 1
                            castDone = true
                        elseif #enemies >= 3 and st1 ~= nil and st1.usesLeft > 0 and st1.cooldownRemaining == 0 and st1.sharedRemaining == 0 and h.battle.PlayerLeaves >= 3 then
                            h:castSkill(1, nil, nil, skillSerial)
                            skillSerial = skillSerial + 1
                            castDone = true
                        end
                    elseif mode == "COUNTER_PUSH" then
                        -- Disciplined counterattack: place backline shooters behind frontline tanks, spend 1-cost slow selectively on enemy frontline.
                        local st4 = h.caster:GetStatus("gm-profile", 4)
                        if #enemies >= 2 and closestX < 0 and st4 ~= nil and st4.usesLeft > 0 and st4.cooldownRemaining == 0 and st4.sharedRemaining == 0 and h.battle.PlayerLeaves >= 6 then
                            local targetPos = closestEnemy.TransformComponent.WorldPosition
                            h:castSkill(4, targetPos.x, targetPos.y, skillSerial)
                            skillSerial = skillSerial + 1
                            castDone = true
                        end
                        if not castDone then
                            local pUnits = h.battle:GetLivingUnits("PLAYER")
                            local frontCount, shooterCount = 0, 0
                            for _, pe in ipairs(pUnits) do
                                local pu = pe:GetComponent("script.BattleUnit")
                                if pu.UnitKind == "SHOOTER" then shooterCount = shooterCount + 1 else frontCount = frontCount + 1 end
                            end
                            local wantShooter = frontCount > shooterCount
                            local hand = h.battle:RealtimeSide("PLAYER").hand
                            local pick = nil
                            for _, id in ipairs(hand) do
                                local isShooter = SHIPPED_MONSTERS[id].MonsterType == "SHOOTER"
                                if isShooter == wantShooter and h.battle:RealtimeCost(id) <= h.battle.PlayerLeaves then
                                    pick = id; break
                                end
                            end
                            if pick == nil and h.battle.PlayerLeaves >= 4 then
                                for _, id in ipairs(hand) do
                                    if h.battle:RealtimeCost(id) <= h.battle.PlayerLeaves then pick = id; break end
                                end
                            end
                            if pick ~= nil then
                                local isShooter = SHIPPED_MONSTERS[pick].MonsterType == "SHOOTER"
                                local sx = isShooter and -4.5 or math.max(-5.0, math.min(0.2, (closestEnemy and closestX or 0.5) - 0.8))
                                h:summonPlayer(pick, sx, 0.5)
                            end
                        end
                        castDone = true
                    end
                    if not castDone and h.battle.PlayerLeaves >= 5 then
                        local hand = h.battle:RealtimeSide("PLAYER").hand
                        for _, id in ipairs(hand) do
                            if h.battle:RealtimeCost(id) <= h.battle.PlayerLeaves then
                                local sx = closestEnemy ~= nil and math.max(-5.5, math.min(-0.5, closestX - 1.2)) or -2.5
                                h:summonPlayer(id, sx, 0.5)
                                break
                            end
                        end
                    end
                end
            else
                -- Strategy B: spend leaves early in an off-lane (y = -5.5) so when the enemy wave hits
                -- Player Castle lane (y ~ 0.5), player lacks leaves and reinforcement attempt is rejected NO_LEAVES.
                if closestEnemy == nil or closestX > -1.5 then
                    local hand = h.battle:RealtimeSide("PLAYER").hand
                    -- Spend down leaves via expensive card or field skill so reserve stays low.
                    local spent = false
                    for _, id in ipairs(hand) do
                        local cost = h.battle:RealtimeCost(id)
                        if cost >= 3 and cost <= h.battle.PlayerLeaves then
                            h:summonPlayer(id, -0.5, -5.5)
                            spent = true
                            break
                        end
                    end
                    if not spent and h.battle.PlayerLeaves >= 3 and h.caster:GetStatus("gm-profile", 1).usesLeft > 0
                        and h.caster:GetStatus("gm-profile", 1).cooldownRemaining == 0 then
                        h:castSkill(1, nil, nil, skillSerial)
                        skillSerial = skillSerial + 1
                    end
                elseif starvedRejectStatus == "" then
                    -- Attempt to summon the most expensive card in hand while leaves are short.
                    local hand = h.battle:RealtimeSide("PLAYER").hand
                    local expensive = hand[1]
                    for _, id in ipairs(hand) do
                        if h.battle:RealtimeCost(id) > h.battle:RealtimeCost(expensive) then expensive = id end
                    end
                    if h.battle.PlayerLeaves < h.battle:RealtimeCost(expensive) then
                        local handBefore = h.battle.PlayerHand
                        local leavesBefore = h.battle.PlayerLeaves
                        starvedRejectStatus = h:summonPlayer(expensive, -4.5, 0.5)
                        check(starvedRejectStatus == "NO_LEAVES", "starved scenario rejects unaffordable reinforcement with NO_LEAVES")
                        check(h.battle.PlayerHand == handBefore and h.battle.PlayerLeaves == leavesBefore,
                            "starved NO_LEAVES preserves hand and leaves")
                    end
                end
            end

            h:step(dt)

            -- Track whether the castle attacker was pulled onto the reinforcement and whether surviving defenders march forward.
            if reinforced and isvalid(attackerEntity) then
                local aUnit = attackerEntity:GetComponent("script.BattleUnit")
                if aUnit:IsAlive() and isvalid(reinforcementEntity) and aUnit.CurrentTargetName == reinforcementEntity.Name then
                    attackerPulledToReinforcement = true
                end
                if not aUnit:IsAlive() then
                    if isvalid(reinforcementEntity) and reinforcementEntity:GetComponent("script.BattleUnit"):IsAlive() then
                        reinforcementSurvivedClear = true
                    end
                    for _, pEntity in ipairs(h.battle:GetLivingUnits("PLAYER")) do
                        local px = pEntity.TransformComponent.WorldPosition.x
                        if survivorMaxXAfterClear[pEntity.Name] == nil then
                            survivorMaxXAfterClear[pEntity.Name] = px
                        elseif px > survivorMaxXAfterClear[pEntity.Name] + 0.5 then
                            survivingPlayerResumedMarch = true
                        end
                    end
                end
            end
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
            reinforced = reinforced,
            attackerPulled = attackerPulledToReinforcement,
            reinforcementSurvivedClear = reinforcementSurvivedClear,
            resumedMarch = survivingPlayerResumedMarch,
            starvedReject = starvedRejectStatus,
            playerSummonLeaves = h.telemetry.playerSummonLeaves,
            playerSkillLeaves = h.telemetry.playerSkillLeaves,
            enemySummonLeaves = h.telemetry.enemySummonLeaves,
            finishTime = h.telemetry.finishTime,
            result = h.telemetry.result,
            drawReason = h.telemetry.drawReason,
            interceptLogCount = #h.telemetry.interceptionSwitches,
        }
        h:cleanup()
    end)
    return report
end

local reserveReport = runComparativeScenario("RESERVE", 20261225)
local reserveSkillReport = runComparativeScenario("RESERVE_WITH_SKILLS", 20261225)
local counterPushReport = runComparativeScenario("COUNTER_PUSH", 20261225)
local starvedReport = runComparativeScenario("STARVED", 20261225)

-- Emit structured AC5 telemetry summary for reproducible record (before assertions so observations are always visible).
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
check(reserveReport.reinforced and reserveReport.attackerPulled and reserveReport.resumedMarch,
    "#176 reserved-leaves scenario deploys reinforcement, pulls enemy, and surviving defenders resume march")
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
-- AC2 focused castle-siege interception proof: attacker ALREADY hitting castle
-- gets pulled by reinforcement after committed strike, then surviving reinforcement resumes march.
-- ============================================================================
withSeed(4242, function()
    local h = createRealtimeHarness({ roomKey = "t9-siege-intercept", computerDecisionSeconds = 181 })
    h:startDeck(BALANCED_DECK)
    -- Place an enemy warrior already attacking Player Castle (-6.5, 0.5).
    local attacker = h.battle:SpawnConfiguredUnit("battleunit", "SiegeAttacker", "ENEMY",
        h.battle:GetMonsterProfile("monster_warrior"), Vector3(-5.7, 0.5, 0))
    local attackerUnit = attacker:GetComponent("script.BattleUnit")
    -- Advance until the attacker has struck Player Castle at least once.
    local struckCastle = false
    for _ = 1, 200 do
        h:step(0.05)
        if h.battle.PlayerCastleHP < 800 then struckCastle = true; break end
    end
    check(struckCastle, "#176 siege attacker lands initial hit on Player Castle")
    local castleHpAtReinforce = h.battle.PlayerCastleHP

    -- Reserve leaves check: deploy a tank reinforcement (or oak beetle) next to the attacker to intercept.
    local side = h.battle:RealtimeSide("PLAYER")
    side.hand = { "monster_tank", "monster_shooter", "monster_warrior" }
    side.leaves = 8
    h.battle.PlayerHand = table.concat(side.hand, ",")
    h.battle.PlayerLeaves = 8
    check(h:summonPlayer("monster_tank", -5.2, 0.5) == "ADDED", "#176 player deploys tank reinforcement to intercept castle attacker")
    check(h:summonPlayer("monster_shooter", -3.2, 0.5) == "ADDED", "#176 player follows up with shooter behind reinforcement")

    local switchedToReinforcement = false
    local castleHitsAfterSwitch = 0
    local shooterPosAtClear = nil
    local resumedCounterattack = false
    for _ = 1, 500 do
        local hpBefore = h.battle.PlayerCastleHP
        h:step(0.05)
        if attackerUnit:IsAlive() then
            if attackerUnit.CurrentTargetName ~= "" and attackerUnit.CurrentTargetName ~= "CASTLE" then
                switchedToReinforcement = true
            end
            if switchedToReinforcement and h.battle.PlayerCastleHP < hpBefore then
                castleHitsAfterSwitch = castleHitsAfterSwitch + 1
            end
        else
            -- Attacker defeated: check that surviving player units resume advancing toward Enemy Castle (+7.5).
            local pUnits = h.battle:GetLivingUnits("PLAYER")
            check(#pUnits >= 1, "#176 at least one defender survives interception")
            local x = pUnits[1].TransformComponent.WorldPosition.x
            if shooterPosAtClear == nil then
                shooterPosAtClear = x
            elseif x > shooterPosAtClear + 1.0 then
                resumedCounterattack = true
                break
            end
        end
    end
    check(switchedToReinforcement, "#176 castle attacker switches target to player reinforcement")
    check(castleHitsAfterSwitch <= 1, "#176 castle stops taking repeated hits once reinforcement intercepts (at most 1 committed strike)")
    check(resumedCounterattack, "#176 surviving defenders resume advancing toward opposing castle after clearing siege")
    check(h.battle.PlayerCastleHP >= castleHpAtReinforce - 30, "#176 Player Castle preserved by interception")
    h:assertZeroPersistentMutation("siege-intercept")
    h:cleanup()
end)

-- ============================================================================
-- AC3 Integrated Invariants: empty field no-loss, summon/skill leaf contention,
-- hidden-hand computer independence, single/double castle break, 180s edge cases,
-- and zero-residue teardown across REPLAY, EDIT, and Leave.
-- ============================================================================
withSeed(7777, function()
    local h = createRealtimeHarness({ roomKey = "t9-ac3-invariants", computerDecisionSeconds = 181 })
    h:startDeck(BALANCED_DECK)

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
    local pSide = h.battle:RealtimeSide("PLAYER")
    pSide.hand = { "monster_warrior", "monster_shooter", "monster_tank" }
    pSide.leaves = 2
    pSide.recharge = 0
    h.battle.PlayerHand = table.concat(pSide.hand, ",")
    h.battle.PlayerLeaves = 2
    -- Order A: summon first, skill second.
    check(h:summonPlayer("monster_warrior", -2.5, 0.5) == "ADDED", "#176 contention A summon wins 2 leaves")
    check(h.battle.PlayerLeaves == 0, "#176 contention A leaves at 0")
    check(h.caster:TryCastSkillWithSerial("gm-user", 2, { x = 2, y = 0.5 }, 1).reason == "NO_LEAVES",
        "#176 contention A skill loses with NO_LEAVES")
    -- Order B: skill first, summon second.
    pSide.hand = { "monster_warrior", "monster_shooter", "monster_tank" }
    pSide.leaves = 2
    pSide.recharge = 0
    h.battle.PlayerHand = table.concat(pSide.hand, ",")
    h.battle.PlayerLeaves = 2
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
    -- Post-result damage or timeout cannot alter outcome.
    h.battle:StepSimulation(10)
    check(h.battle.Result == "DRAW", "#176 result remains unique and immutable")

    -- 4. Replay with active in-flight projectile, pending delayed skill, and computer decision timer:
    -- Verify zero residue on new generation and stale-generation rejection.
    local prevGen = h.battle.SessionGeneration
    senderUserId = "gm-user"
    h.room:RequestRoundAction("REPLAY", prevGen)
    check(h.battle:IsBattleActive() and h.battle.SessionGeneration == prevGen + 1
        and h.battle.PlayerCastleHP == 800 and h.battle.EnemyCastleHP == 800
        and h.battle.PlayerLeaves == 5 and h.battle.SecondsLeft == 180
        and h.battle.PlayerAlive == 0 and h.battle.EnemyAlive == 0,
        "#176 replay starts clean round")

    -- Spawn a projectile shooter in range of Enemy Castle and step naturally until projectile launches, plus queue a delayed skill hit.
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

    -- Replay again: stale generation requests must be ignored, and stepping 5s causes zero phantom hits.
    local endedGen = h.battle.SessionGeneration
    h.battle.ComputerDecisionSeconds = 1
    senderUserId = "gm-user"
    h.room:RequestRoundAction("REPLAY", endedGen)
    local freshGen = h.battle.SessionGeneration
    check(freshGen == endedGen + 1 and h.battle:RealtimeSide("ENEMY").elapsed == nil,
        "#176 replay resets computer decision timer")
    -- Stale generation summon, skill, and round actions must be ignored.
    h.room:RequestSummon("monster_warrior", -2, 0.5, endedGen, 0)
    h.caster:RequestCastRealtimeFieldSkill(1, 99, endedGen)
    h.caster:RequestCastPlayerSkillAt(2, 2, 0.5, 98, endedGen)
    h.room:RequestRoundAction("EDIT", endedGen)
    check(h.battle.SessionGeneration == freshGen and h.battle.PlayerLeaves == 5 and h.battle.PlayerAlive == 0,
        "#176 stale-generation summon/skill/round-action requests have zero effect")
    -- Advance 0.5s (below 1s computer cadence): computer must NOT burst early, and no phantom skill/projectile lands.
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
        local pSide = h.battle:RealtimeSide("PLAYER")
        pSide.hand = playerHandOverride
        h.battle.PlayerHand = table.concat(pSide.hand, ",")
        -- Advance 1.05s to trigger exactly one computer decision.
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
