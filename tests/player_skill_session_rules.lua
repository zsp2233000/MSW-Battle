-- Player skills inside the production BattleSession (#135): run through player_skill_session_local.cjs. Fakes only: users, battle units that take the damage they
-- are handed, the storage that would settle monster experience. StepSimulation, the damage batch, the death count, the result and the cast entry are the shipped ones.
local checks = 0
local function check(condition, message)
    checks = checks + 1
    assert(condition, message)
end

log = function() end
log_error = function() end
log_warning = function() end
isvalid = function(value) return value ~= nil end
ResourceType = { AnimationClip = "AnimationClip", Sprite = "Sprite", AudioClip = "AudioClip" }
Environment = { IsMakerPlay = function() return true end }
-- Whatever effect RUIDs the designer has filled into the shipped table are taken as animation clips here.
_ResourceService = { GetTypeAndWait = function() return ResourceType.AnimationClip end }

local prototypes = { ["script.PlayerSkillCatalog"] = _PlayerSkillCatalog, ["script.PlayerSkillCaster"] = _PlayerSkillCaster }
local function instance(proto, entity)
    local object = setmetatable({ _T = {}, Entity = entity }, { __index = proto })
    if object.OnInitialize ~= nil then object:OnInitialize() end
    return object
end
local function dataset(columns, rows)
    local known = {}
    for _, name in ipairs(columns) do known[name] = true end
    return {
        GetRowCount = function() return #rows end,
        GetColumn = function(_, name) if known[name] then return {} end return nil end,
        GetRow = function(_, index)
            local row = rows[index]
            if row == nil then return nil end
            return { GetItem = function(_, name) return row[name] end }
        end,
    }
end
local function sortedJson(counts)
    local keys = {}
    for key in pairs(counts) do table.insert(keys, key) end
    table.sort(keys)
    local parts = {}
    for _, key in ipairs(keys) do table.insert(parts, '"' .. key .. '":' .. tostring(counts[key])) end
    return "{" .. table.concat(parts, ",") .. "}"
end

local settled = {}
_DataService = { GetTable = function(_, name) if name == "PlayerSkillData" then return dataset(SHIPPED.columns, SHIPPED.rows) end return nil end }
_HttpService = { JSONEncode = function(_, counts) return sortedJson(counts) end }
_FactionWarGuard = { IsGuardProfile = function(_, profile) return string.sub(profile, 1, 6) == "guard:" end }
_MonsterLevelStorage = {
    Settle = function(_, profile, matchKey, deaths)
        local copy = {}
        for id, count in pairs(deaths) do copy[id] = count end
        table.insert(settled, { profile = profile, matchKey = matchKey, deaths = copy })
        return { status = "PENDING", monsters = {}, deaths = copy }
    end,
    Finish = function() end,
}

-- A match room: the map entity that owns the components, the users that stand in it, and the session built the way production builds it.
local function newMatch(options)
    options = options or {}
    local map = { components = {}, Name = "matchprobe" }
    map.CurrentMap = map
    function map:GetComponent(typeName) return self.components[typeName] end
    function map:AddComponent(typeName) self.components[typeName] = instance(prototypes[typeName], self) end
    local users = {}
    _UserService = {
        UserEntities = { Values = users },
        GetUserEntityByUserId = function(_, id) for _, user in ipairs(users) do if user.PlayerComponent.UserId == id then return user end end return nil end,
    }
    local session = instance(_BattleSession, map)
    map.components["script.BattleSession"] = session
    session.RequireMatchedFormations = options.matched ~= false
    session.MatchKey, session.HomeProfile, session.AwayProfile = "match-1", "home", options.away or "away"
    session._T.units, session._T.deaths = {}, { PLAYER = {}, ENEMY = {} }
    session._T.settlements, session._T.pendingDamage, session._T.pendingKnockbacks, session._T.eventHistory = {}, {}, {}, {}
    session._T.initialized, session._T.dataReady, session._T.resultEntered = true, true, false
    session._T.monsterCatalog = { GetEffectOffset = function() return { x = 0, y = 0 } end }
    local match = { map = map, session = session, users = users }
    function match:user(id, profile, here)
        local user = { CurrentMap = here == false and {} or map, PlayerComponent = { ProfileCode = profile, UserId = id } }
        table.insert(users, user)
        return user
    end
    -- A fake battle unit. Its attack is scripted: at step N it queues a hit through the same QueueDamage the native HitEvent handler uses.
    function match:unit(name, faction, monsterId, hp)
        local entity = { Name = name, Id = name }
        local unit = { Hp = hp, MaxHp = hp, IsDead = false, Faction = faction, CombatState = "MOVE", CurrentTargetName = "", applied = {} }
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
        local transform = { WorldPosition = { x = 0, y = 0 } }
        function entity:Destroy() end
        function entity:GetComponent(typeName)
            if typeName == "script.BattleUnit" then return unit end
            if typeName == "script.BattleAttackComposition" then return attack end
            if typeName == "TransformComponent" then return transform end
            return nil
        end
        local record = { entity = entity, unit = unit, attack = attack, faction = faction, monsterId = monsterId, monsterName = monsterId, unitKind = "TANK", dead = false }
        table.insert(session._T.units, record)
        if faction == "PLAYER" then session.PlayerAlive = session.PlayerAlive + 1 else session.EnemyAlive = session.EnemyAlive + 1 end
        return { entity = entity, unit = unit, attack = attack, record = record }
    end
    function match:begin()
        assert(session:LoadPlayerSkills(), "the match loads its skills: " .. tostring(session.ConfigurationError))
        session.Phase = "BATTLE"
    end
    function match:steps(count) for _ = 1, count do session:StepSimulation(1 / 60) end end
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
    local cast = session:TryCastPlayerSkillForUser("u-home", 1)
    check(cast.accepted == true, "the home player's skill is accepted: " .. tostring(cast.reason))
    match:steps(14)
    check(session.Phase == "BATTLE" and lastHome.unit.Hp == 15 and lastAway.unit.Hp == 15, "nothing has landed yet")
    match:steps(1)
    check(lastHome.unit.IsDead and lastAway.unit.IsDead, "both last units fell in the same step")
    check(session.Phase == "RESULT" and session.Result == "DRAW", "the verdict is a draw, decided after the whole batch: " .. session.Result)
    check(session.PlayerAlive == 0 and session.EnemyAlive == 0, "no unit is left on either side")
    check(session._T.deaths.PLAYER.monster_home == 1 and session._T.deaths.ENEMY.monster_away == 1, "each death is counted once, under the side of the monster that died")
    check(lastAway.unit.applied[1].amount == 20 and lastAway.unit.applied[1].allowHitStop == false and lastAway.unit.applied[1].attacker == nil, "the skill's hit is the fixed 20, with no attacker and no hit stop")
    check(lastHome.unit.applied[1].amount == 30 and lastHome.unit.applied[1].attacker == lastAway.entity, "the monster's hit keeps its attacker")
    check(session.ResultDeaths == '{"PLAYER":{"monster_home":1},"ENEMY":{"monster_away":1}}', "the result deaths of both sides: " .. session.ResultDeaths)
    check(#settled == 2, "each human side is settled once")
    local byProfile = {}
    for _, record in ipairs(settled) do byProfile[record.profile] = record end
    check(byProfile.home.deaths.monster_home == 1 and byProfile.home.deaths.monster_away == nil, "home earns experience for its own fallen monster only")
    check(byProfile.away.deaths.monster_away == 1 and byProfile.away.deaths.monster_home == nil, "away earns experience for its own fallen monster only, not for the kill it made")
    check(byProfile.home.matchKey == "match-1" and byProfile.away.matchKey == "match-1", "under the match key")
    match:steps(20)
    check(#settled == 2 and session.Result == "DRAW", "later steps change nothing: one result, no second settlement")
    check(session._T.skillCaster:GetPendingCount() == 0, "nothing is left waiting")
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
        local result = session:TryCastPlayerSkillForUser(userId, 1)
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
    check(session:TryCastPlayerSkillForUser("u-home", 1).accepted == true, "the home participant casts in the battle")
    -- ADR 0017: a side that arrives after the battle began is a side like any other, and a reconnect keeps what the profile spent.
    match:user("u-away-late", "away")
    check(session:TryCastPlayerSkillForUser("u-away-late", 1).accepted == true, "a late arrival casts at once, on its own clocks")
    match:user("u-home-again", "home")
    refused("u-home-again", "SHARED_COOLDOWN", "the same profile on a new entity (a reconnect) finds its cooldown still running")
    check(session._T.skillCaster:GetStatus("home", 1).usesLeft == 1, "and its use still spent")
    match:steps(15)
    check(mine.unit.Hp == 380 and theirs.unit.Hp == 380, "each side's skill hit the other side's unit once")
end

-- NOT MATCHED, NO TABLE: a room that is not a matched battle has no skills; a broken or missing table stops a matched one like MonsterData does.
do
    local plain = newMatch({ matched = false })
    local result = plain.session:TryCastPlayerSkillForUser("u-home", 1)
    check(result.accepted == false and result.reason == "NO_SKILLS", "a battle that is not a match carries no skills: " .. tostring(result.reason))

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
    _DataService = { GetTable = function(_, name) if name == "PlayerSkillData" then return dataset(SHIPPED.columns, SHIPPED.rows) end return nil end }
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
    check(session:TryCastPlayerSkillForUser("u-home", 1).accepted == true, "home casts")
    match:steps(5)
    check(session.Phase == "RESULT" and session.Result == "LOSE", "the result came first, after the home side's last unit fell: " .. session.Phase .. " " .. session.Result)
    check(session._T.skillCaster:GetPendingCount() == 0, "the cast that was waiting is gone")
    match:steps(60)
    check(awayA.unit.Hp == 400 and #awayA.unit.applied == 0, "it never hit")
    local late = session:TryCastPlayerSkillForUser("u-away", 1)
    check(late.accepted == false and late.reason == "NOT_BATTLE", "and nobody casts after the result: " .. tostring(late.reason))

    -- A room that is reclaimed mid-battle: the match is aborted and what was waiting is dropped.
    local aborted = newMatch()
    aborted:user("u-home", "home")
    aborted:unit("home_1", "PLAYER", "monster_home", 400)
    local target = aborted:unit("away_1", "ENEMY", "monster_away", 400)
    aborted:begin()
    local caster = aborted.session._T.skillCaster
    check(aborted.session:TryCastPlayerSkillForUser("u-home", 1).accepted == true and caster:GetPendingCount() == 1, "a cast is waiting")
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
    check(again.session:TryCastPlayerSkillForUser("u-home", 1).accepted == true, "a cast, and a use spent")
    again.session:ResetRosterState()
    check(againCaster:GetPendingCount() == 0 and againCaster:GetStatus("home", 1).usesLeft == 2 and againCaster:GetStatus("home", 1).cooldownRemaining == 0, "the new roster starts with the full uses and no cooldown")
    check(enemy.unit.Hp == 400, "and the old cast never lands")
end

print("[VRF][PlayerSkillSession] rules PASS checks=" .. tostring(checks))
