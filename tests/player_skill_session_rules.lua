-- Player skills inside the production BattleSession (#135): run through player_skill_session_local.cjs. Fakes only: users, battle units that take the damage they
-- are handed, the storage that would settle monster experience. StepSimulation, the damage batch, the death count, the result and the cast entry are the shipped ones.
Environment = { IsMakerPlay = function() return true end }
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
    if type(value) == "string" then return '"' .. value .. '"' end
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
_DataService = { GetTable = function(_, name) if name == "PlayerSkillData" then return dataset(SHIPPED.columns, SHIPPED.rows) end return nil end }
_HttpService = { JSONEncode = function(_, value) return jsonEncode(value) end }
_FactionWarGuard = { IsGuardProfile = function(_, profile) return string.sub(profile, 1, 6) == "guard:" end }
_TimerService = { SetTimerOnce = function() return 1 end, ClearTimer = function() end }
_FormationStorage = {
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
    check(lastAway.unit.applied[1].amount == 20 and lastAway.unit.applied[1].allowHitStop == true and lastAway.unit.applied[1].attacker == nil, "the skill's hit is the fixed 20, with no attacker, and it asks for the hit stop")
    check(lastHome.unit.applied[1].amount == 30 and lastHome.unit.applied[1].attacker == lastAway.entity, "the monster's hit keeps its attacker")
    check(session.ResultDeaths == '{"PLAYER":{"monster_home":1},"ENEMY":{"monster_away":1}}', "the result deaths of both sides: " .. session.ResultDeaths)
    check(#settled == 2, "each human side is settled once")
    local byProfile = {}
    for _, record in ipairs(settled) do byProfile[record.profile] = record end
    check(byProfile.home.deaths.monster_home == 1 and byProfile.home.deaths.monster_away == nil, "home earns experience for its own fallen monster only")
    check(byProfile.away.deaths.monster_away == 1 and byProfile.away.deaths.monster_home == nil, "away earns experience for its own fallen monster only, not for the kill it made")
    check(byProfile.home.matchKey == "match-1" and byProfile.away.matchKey == "match-1", "under the match key")
    -- The formal receipts, as the session publishes them: each human side's own fallen monster earns one experience point once (Lv1 needs one point for Lv2),
    -- and neither side is credited with the monster it killed (ADR 0005).
    local receipts = session:GetExperienceResults()
    check(receipts.home.status == "SAVED" and receipts.away.status == "SAVED", "both receipts are saved")
    local homeGain, awayGain = receipts.home.monsters.monster_home, receipts.away.monsters.monster_away
    check(homeGain ~= nil and homeGain.gained == 1 and homeGain.before.level == 1 and homeGain.after.level == 2 and homeGain.after.experience == 0, "home: its fallen monster counted once")
    check(awayGain ~= nil and awayGain.gained == 1 and awayGain.before.level == 1 and awayGain.after.level == 2 and awayGain.after.experience == 0, "away: its fallen monster counted once")
    check(receipts.home.monsters.monster_away == nil and receipts.away.monsters.monster_home == nil, "neither receipt carries the monster its side killed")
    check(receipts.home.matchId == "match-1" and receipts.away.matchId == "match-1", "both under the match key")
    match:steps(20)
    check(#settled == 2 and session.Result == "DRAW", "later steps change nothing: one result, no second settlement")
    local again = session:GetExperienceResults()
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
    check(session:TryCastPlayerSkillForUser("u-home", 1).accepted == true, "the skill is cast")
    match:steps(15)
    check(awayLast.unit.IsDead and session.Phase == "RESULT" and session.Result == "WIN", "the skill's hit takes the last enemy and the home side wins: " .. session.Result)
    local receipts = session:GetExperienceResults()
    check(receipts.away.monsters.monster_away ~= nil and receipts.away.monsters.monster_away.gained == 1, "the fallen monster's own side earns its experience, once")
    check(next(receipts.home.monsters) == nil, "the side that cast the killing skill earns nothing for it")
    check(#settled == 2, "both human sides were settled once")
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

    -- The home player's view: its own avatar on the left, the opponent's mirrored to the right.
    local match, avatars = view("home", -6.5, 7.5)
    check(match.session:TryCastPlayerSkillForUser("u-home", 1).accepted == true, "home casts")
    check(#played == 1 and lastEffect().ruid == castRuid and lastEffect().entity == avatars[1].entity, "its effect is on the home avatar")
    check(lastEffect().x == -6.5 and lastEffect().y == 4.2, "exactly where the avatar stands, with no offset registered")
    check(lastEffect().scale.x == 1 and lastEffect().scale.y == 1 and lastEffect().loop == false, "upright, full size, once: an avatar drawn mirrored cannot flip it")
    check(match.session:TryCastPlayerSkillForUser("u-home", 1).accepted == false and #played == 1, "a refused press plays no effect")
    check(match.session:TryCastPlayerSkillForUser("u-away", 1).accepted == true and lastEffect().entity == avatars[2].entity and lastEffect().x == 7.5, "the opponent's cast shows on the opponent's avatar")
    match.session:PlaySkillCastEffect("home", castRuid, 0.4, 0.3)
    check(math.abs(lastEffect().x - (-6.1)) < 0.0001 and math.abs(lastEffect().y - 4.5) < 0.0001, "a registered offset moves it to the right and up for the unmirrored viewer")
    match.session:PlaySkillCastEffect("away", castRuid, 0.4, 0.3)
    check(math.abs(lastEffect().x - 7.9) < 0.0001, "and for the opponent's avatar too")

    -- The away player's view of the same match: the field is mirrored, so the avatars swap sides and an offset runs the other way.
    local mirrored, mirroredAvatars = view("away", 7.5, -6.5)
    played = {}
    mirrored.session:PlaySkillCastEffect("home", castRuid, 0.4, 0.3)
    check(lastEffect().entity == mirroredAvatars[1].entity and math.abs(lastEffect().x - 7.1) < 0.0001, "the mirrored viewer sees the home avatar on the right and the offset mirrored")
    mirrored.session:PlaySkillCastEffect("away", castRuid, 0.4, 0.3)
    check(lastEffect().entity == mirroredAvatars[2].entity and math.abs(lastEffect().x - (-6.9)) < 0.0001, "and its own avatar on the left with the offset mirrored")

    -- A spectator, a blank RUID and a stranger's profile play nothing.
    local watching = view("spectator", -6.5, 7.5)
    played = {}
    watching.session:PlaySkillCastEffect("home", castRuid, 0, 0)
    check(#played == 0, "a spectator is on neither side and sees no cast effect")
    local own = view("home", -6.5, 7.5)
    own.session:PlaySkillCastEffect("home", "", 0, 0)
    own.session:PlaySkillCastEffect("someone-else", castRuid, 0, 0)
    check(#played == 0, "a blank RUID and a profile that is not a side play nothing")
    _DataService = { GetTable = function(_, name) if name == "PlayerSkillData" then return dataset(SHIPPED.columns, SHIPPED.rows) end return nil end }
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
    local match = sounds("home", -6.5, 7.5)
    match.session:PlaySkillCastSound("home", soundRuid)
    check(#heard == 1 and heard[1].ruid == soundRuid and heard[1].x == -6.5 and heard[1].listener ~= nil, "the home viewer hears the home cast at the home avatar")
    match.session:PlaySkillCastSound("away", soundRuid)
    check(#heard == 2 and heard[2].x == 7.5, "and the opponent's at the opponent's avatar")
    heard = {}
    sounds("away", 7.5, -6.5).session:PlaySkillCastSound("home", soundRuid)
    check(#heard == 1 and heard[1].x == 7.5, "the mirrored viewer hears it where it sees the avatar")
    heard = {}
    sounds("spectator", -6.5, 7.5).session:PlaySkillCastSound("home", soundRuid)
    sounds("home", -6.5, 7.5).session:PlaySkillCastSound("home", "")
    sounds("home", -6.5, 7.5).session:PlaySkillCastSound("someone-else", soundRuid)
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

-- BAR: the session publishes the slots once and each side's state after its own accepted cast; a reset empties it.
do
    local match = newMatch()
    match:user("u-home", "home")
    match:user("u-away", "away")
    match:unit("home_1", "PLAYER", "monster_home", 400)
    match:unit("away_1", "ENEMY", "monster_away", 400)
    match:begin()
    local session = match.session
    check(session.SkillBarDefinition == match.session._T.skillCaster:BuildBarDefinition() and session.SkillBarDefinition ~= "", "the slots are published when the match loads its skills")
    check(session.HomeSkillState == "" and session.AwaySkillState == "", "no state before a cast")
    check(session:TryCastPlayerSkillForUser("u-home", 1).accepted == true, "home casts")
    check(string.sub(session.HomeSkillState, 1, 3) == "1\t1" and session.AwaySkillState == "", "only the caster's side shows the spent use")
    local published = session.HomeSkillState
    check(session:TryCastPlayerSkillForUser("u-home", 1).accepted == false and session.HomeSkillState == published, "a refusal leaves the published state as it was")
    check(session:TryCastPlayerSkillForUser("u-away", 1).accepted == true and string.sub(session.AwaySkillState, 1, 3) == "1\t1", "the opponent's state is its own")
    check(session:SkillStateForProfile("home") == session.HomeSkillState and session:SkillStateForProfile("away") == session.AwaySkillState, "each profile reads its own side's state")
    check(session:SkillStateForProfile("stranger") == "" and session:SkillStateForProfile("") == "", "a stranger reads nothing, never the away side's")
    session:ResetRosterState()
    check(session.HomeSkillState == "" and session.AwaySkillState == "", "a new roster empties both")
end

print("[VRF][PlayerSkillSession] rules PASS checks=" .. tostring(checkCount()))
