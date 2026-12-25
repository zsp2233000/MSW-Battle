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

-- POINT HIT PIPELINE: a point skill through BattleSession.QueueSkillHit delivers attacker = nil and allowHitStop = true.
do
    local match = newMatch()
    local session = match.session
    match:user("u-home", "home")
    match:unit("home_1", "PLAYER", "monster_home", 400).entity.TransformComponent.WorldPosition = { x = -6, y = 0 }
    local near = match:unit("away_near", "ENEMY", "monster_away", 400)
    near.entity.TransformComponent.WorldPosition = { x = 3, y = 1 }
    match:begin()
    check(session._T.skillCaster:TryCastSkillForUser("u-home", 4, { x = 3, y = 1 }).accepted == true, "point skill accepted")
    match:steps(1)
    check(near.unit.Hp == 390 and near.unit.applied[1].amount == 10 and near.unit.applied[1].attacker == nil and near.unit.applied[1].allowHitStop == true, "point skill hits with no attacker and usual hit stop")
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
    check(replies == 0 and session._T.skillCaster:Snapshot("PLAYER").state ~= "", "accepted field press sends no explicit reply and publishes the spent use")
    match:steps(120)
    session._T.skillCaster:RequestCastPlayerSkillAt(4, 3, 1, 70)
    check(replies == 1 and reply.accepted and reply.serial == 70 and reply.to == "u-home", "accepted point press replies to its sender")
    local homeState = session._T.skillCaster:Snapshot("PLAYER").state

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
    check(session._T.skillCaster:Snapshot("PLAYER").state == homeState and session._T.skillCaster:Snapshot("ENEMY").state == "", "no refusal changes the replicated uses or deadlines for either side")

    match:user("u-home-again", "home")
    refusedPair("u-home-again", 1, 4, "SHARED_COOLDOWN")
    match:steps(120)
    refusedPair("u-home-again", 1, 4, "SKILL_COOLDOWN")
    local slots = projectSkillBar(session._T.skillCaster:Snapshot("PLAYER").definition, session._T.skillCaster:Snapshot("PLAYER").details, session._T.skillCaster:Snapshot("PLAYER").state, _UtilLogic.ServerElapsedSeconds)
    check(slots[1].count == "1" and slots[4].count == "2", "reconnected profile still has exactly one spent use on each slot")
    offlineUserId, senderUserId = nil, nil
end

-- #172: ordinary sessions keep map-wide pursuit and their original retarget interval.
do
    local match = newMatch()
    local hunter = match:fighter('hunter', 'PLAYER', 'hunter', { x = -5 })
    local old = match:unit('old', 'ENEMY', 'guard', 100)
    old.entity.TransformComponent.WorldPosition.x = 4
    match:begin()
    match:steps(1)
    check(hunter.unit.CurrentTargetName == 'old' and hunter.position.x > -5, 'ordinary pursuit still spans the map')
    local near = match:unit('near', 'ENEMY', 'guard', 100)
    near.entity.TransformComponent.WorldPosition.x = -3
    match:steps(1)
    check(hunter.unit.CurrentTargetName == 'old', 'ordinary pursuit does not reselect early')
    match:steps(31)
    check(hunter.unit.CurrentTargetName == 'near', 'ordinary pursuit still reselects on its timer')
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
    function battle:GetMonsterProfile(id)
        local ranged = id == 'monster_monkey' or id == 'monster_shooter'
        return { ModelId = 'battleunit', MonsterId = id, MonsterType = ranged and 'SHOOTER' or 'ASSAULT' }
    end
    local roster = {}
    function battle:SpawnConfiguredUnit(_, name, side, profile, position)
        local fighter = match:unit(name, side, profile.MonsterId, 400)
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
    for id, cost in pairs({
        monster_warrior = 2, monster_monkey = 2, monster_tank = 3, monster_sun_pixie = 3, monster_moon_pixie = 3,
        monster_oak_beetle = 4, monster_shooter = 4, monster_star_pixie = 4, monster_metal_beetle = 5, monster_dark_centaur = 5
    }) do
        check(battle:RealtimeCost(id) == cost, 'leaf cost for ' .. id)
    end
    local deck = 'monster_tank,monster_monkey,monster_shooter,monster_sun_pixie,monster_warrior,monster_star_pixie'
    local function command(action, generation, user)
        senderUserId = user or 'gm-user'
        if action == 'REALTIME' then
            room:RequestRealtime(deck, generation or battle.SessionGeneration)
            return
        end
        room:RequestRoundAction(action, generation or battle.SessionGeneration)
    end
    room:RequestDeployment('START', '', '', 0, 0, 0, battle.SessionGeneration)
    check(battle:IsDeploymentOpen() and room.DeploymentFeedback == 'EMPTY_TEAM', 'ordinary start still requires two armies')
    local deployment = battle.SessionGeneration
    room:RequestRoundAction('REALTIME', deployment)
    check(battle:IsDeploymentOpen(), 'legacy start cannot bypass deck selection')
    for _, invalid in ipairs({'', 'monster_tank', deck .. ',monster_moon_pixie', deck .. ',',
        (deck:gsub('monster_tank', 'unknown')), (deck:gsub('monster_tank', 'monster_monkey'))}) do
        room:RequestRealtime(invalid, deployment)
        check(battle:IsDeploymentOpen() and battle.SessionGeneration == deployment, 'reject invalid deck: ' .. invalid)
        check(room.DeploymentFeedback == 'INVALID_DECK', 'explain rejected deck to the picker')
    end
    command('REALTIME', deployment, 'other-user')
    command('REALTIME', deployment - 1)
    _RoomService.RoomKey = 'test-two'
    command('REALTIME')
    _RoomService.RoomKey = 'test-one'
    check(battle:IsDeploymentOpen(), 'only the current owner, room and generation can select realtime')
    local function fixedDeal(action)
        local random, draws = math.random, 0
        math.random = function(low, high)
            draws = draws + 1
            return draws <= 5 and low or high
        end
        command(action)
        math.random = random
        return draws
    end
    local function cards(side)
        local state = battle:RealtimeSide(side)
        return table.concat(state.hand, ',') .. '/' .. table.concat(state.queue, ',')
    end
    -- Exercise the real decision clock before isolating the economy and siege scenarios below.
    do
        local function openingMove(hidden)
            check(fixedDeal('REALTIME') == 10, 'one shuffle each for the computer trial')
            local player = battle:RealtimeSide('PLAYER')
            if hidden then
                player.hand, player.queue = player.queue, player.hand
                battle.PlayerHand = table.concat(player.hand, ',')
            end
            battle:StepSimulation(0.99)
            check(battle.EnemyAlive == 0, 'empty opening lasts until the first decision')
            battle:StepSimulation(0.01)
            local group = battle:GetLivingUnits('ENEMY')
            check(#group == 1, 'computer deploys one affordable frontline after one second')
            local p = group[1].TransformComponent.WorldPosition
            local enemy = battle:RealtimeSide('ENEMY')
            local id = group[1]:GetComponent('script.BattleUnit').MonsterId
            check(p.x > 0.5 and room:CheckSummonPoint(battle,'ENEMY',p.x,p.y) == '', 'legal computer half')
            check(enemy.leaves == 5 - battle:RealtimeCost(id) and battle.PlayerLeaves == 5
                and enemy.queue[3] == id and table.concat(enemy.hand, ','):find('monster_dark_centaur'),
                'only the computer pays and rotates its played slot')
            return id .. ':' .. p.x .. ':' .. p.y
        end
        local move = openingMove(false)
        command('STOP')
        check(openingMove(true) == move, 'hidden player hand and queue cannot influence the opening')
        command('STOP')
        local function pairRound()
            fixedDeal('REALTIME')
            local side = battle:RealtimeSide('ENEMY')
            side.hand = {'monster_tank','monster_monkey','monster_metal_beetle'}
            side.queue = {'monster_warrior','monster_dark_centaur','monster_shooter'}
            return side
        end
        local caster = battle._T.skillCaster
        local cast = caster.CastForParticipant
        caster.CastForParticipant = function() error('computer must not cast') end
        local side = pairRound()
        battle:StepSimulation(1)
        battle:StepSimulation(1)
        local pair = battle:GetLivingUnits('ENEMY')
        check(#pair == 2 and pair[1]:GetComponent('script.BattleUnit').MonsterId == 'monster_tank'
            and pair[2]:GetComponent('script.BattleUnit').MonsterId == 'monster_monkey'
            and pair[2].TransformComponent.WorldPosition.x > pair[1].TransformComponent.WorldPosition.x
            and side.leaves == 1, 'pair a frontliner with a shooter behind it on the next decision')
        local held = table.concat(side.hand)
        battle:StepSimulation(1)
        check(side.leaves == 1 and table.concat(side.hand) == held and battle.EnemyAlive == 2, 'wait with insufficient leaves')
        command('STOP')
        side = pairRound()
        battle:StepSimulation(1)
        room:SpawnMonster(battle,'PLAYER','monster_warrior',Vector3(5,2,0))
        battle:StepSimulation(1)
        local rescue = battle:GetLivingUnits('ENEMY')[2]
        local point = rescue.TransformComponent.WorldPosition
        check(rescue:GetComponent('script.BattleUnit').MonsterId == 'monster_warrior'
            and point.x > 5 and point.x < battle.EnemyCastleX and point.y < 2 and point.y > battle.CastleY
            and side.leaves == 1, 'intercept between intruder and castle instead of supporting with a shooter')
        command('STOP')
        side = pairRound()
        local original = cards('ENEMY')
        local getTile = map.tiles.GetTile
        map.tiles.GetTile = function() return nil end
        battle:StepSimulation(1)
        check(battle.EnemyAlive == 0 and side.leaves == 5 and cards('ENEMY') == original,
            'no walkable ground means no purchase or free redraw')
        map.tiles.GetTile = getTile
        room._T.leaving = true
        battle:StepSimulation(1)
        room._T.leaving = false
        check(battle.EnemyAlive == 0 and side.leaves == 6, 'leaving invalidates computer decisions')
        battle:StepSimulation(4)
        check(battle.EnemyAlive == 1 and side.leaves == 5, 'no catch-up burst after a long simulation step')
        battle:StepSimulation(0.9)
        battle:StepSimulation(180)
        battle:StepSimulation(5)
        check(battle.Phase == 'RESULT' and battle.EnemyAlive == 1, 'no deployment on the deadline or after result')
        fixedDeal('REPLAY')
        battle:StepSimulation(0.2)
        check(battle.EnemyAlive == 0 and battle:RealtimeSide('ENEMY').leaves == 5, 'replay discards prior decision time')
        for second = 1, 180 do battle:StepSimulation(1) end
        check(battle.Phase == 'RESULT' and battle.EnemyAlive > 6, 'computer repeatedly deploys without casting for the whole round')
        caster.CastForParticipant = cast
        command('EDIT')
    end
    battle.ComputerDecisionSeconds = 181
    local opening = 'monster_shooter,monster_star_pixie,monster_sun_pixie'
    check(fixedDeal('REALTIME') == 10 and battle.PlayerHand == opening, 'each side shuffles once before dealing')
    check(cards('PLAYER') == opening .. '/monster_tank,monster_warrior,monster_monkey', 'remaining cards wait in order')
    check(cards('ENEMY') == 'monster_tank,monster_metal_beetle,monster_warrior/monster_dark_centaur,monster_monkey,monster_shooter',
        'computer has the six default cards and its own shuffle')
    check(battle:IsBattleActive() and battle.Realtime and battle.PlayerAlive == 0 and battle.EnemyAlive == 0,
        'the GM can start an empty realtime round')
    check(battle.PlayerCastleHP == 800 and battle.EnemyCastleHP == 800 and battle.SecondsLeft == 180,
        'two independent full castles and a three-minute clock')
    local firstRound = battle.SessionGeneration
    command('STOP', deployment)
    command('REALTIME')
    check(battle:IsBattleActive() and battle.SessionGeneration == firstRound, 'stale stop and duplicate start are ignored')
    check(battle:BeginManualSimulation(), 'the server clock is controllable')
    local function balances(player, enemy)
        return battle.PlayerLeaves == player and battle:RealtimeSide('PLAYER').leaves == player
            and battle:RealtimeSide('ENEMY').leaves == enemy
    end
    check(balances(5, 5), 'both sides start with five leaves')
    battle:AdvanceForTest(1.99)
    check(balances(5, 5), 'no early regeneration')
    battle:AdvanceForTest(0.01)
    check(balances(6, 6), 'one leaf at exactly two seconds')
    check(battle:SpendLeaves('ENEMY', 5) and balances(6, 1), 'spending affects only the acting side')
    check(not battle:SpendLeaves('ENEMY', 2) and balances(6, 1), 'no overdraft')
    battle:StepSimulation(11)
    check(balances(10, 6), 'multiple ticks cap independently')
    check(battle:SpendLeaves('PLAYER', 3) and balances(7, 6), 'only the player balance is projected')
    battle:StepSimulation(1)
    check(balances(7, 7), 'no banked time at the cap; opponent keeps partial time')
    battle:StepSimulation(1)
    check(balances(8, 7), 'restores after two fresh seconds')
    battle:StepSimulation(105)
    check(balances(10, 10), 'both balances saturate')
    check(battle:SpendLeaves('PLAYER', 5), 'make room for final-minute regen')
    battle:StepSimulation(2)
    check(balances(6, 10), 'no double income in the last minute')
    battle:AdvanceForTest(57.5)
    check(battle:SpendLeaves('PLAYER', 2), 'leave room before timeout')
    check(battle:IsBattleActive() and battle.SecondsLeft == 1, 'no army wipe on an empty battlefield')
    battle:AdvanceForTest(0.5)
    check(battle.Phase == 'RESULT' and battle.Result == 'DRAW' and battle.SecondsLeft == 0,
        'the round ends at exactly 180 seconds')
    local serial = battle.EventSerial
    field('gm-user')
    battle:AdvanceForTest(3)
    check(reply.reason == 'NOT_BATTLE' and battle.EventSerial == serial and battle.LastEvent == 'RESULT'
        and battle.SecondsLeft == 0 and battle.Result == 'DRAW', 'one final result, no casts or overtime')
    check(balances(8, 10) and not battle:SpendLeaves('PLAYER', 1), 'result freezes both balances')
    check(battle.PlayerHand == opening, 'waiting does not change the hand')
    check(fixedDeal('REPLAY') == 10 and battle.PlayerHand == opening, 'replay shuffles the chosen deck even if it repeats')
    check(balances(5, 5), 'replay resets both balances')
    check(battle:IsBattleActive() and battle.Realtime and battle.SecondsLeft == 180 and battle.SessionGeneration > firstRound,
        'replay starts a fresh realtime clock')
    local round = battle.SessionGeneration
    local function summon(id, x, y, attempt, generation)
        room:RequestSummon(id, x, y, generation or round, attempt or battle.SummonSequence)
    end
    local star = 'monster_star_pixie'
    senderUserId = 'other-user'
    summon(star, -2, 0)
    senderUserId = 'gm-user'
    _RoomService.RoomKey = 'test-two'
    summon(star, -2, 0)
    check(room:Summon(room.OwnerUserId, 'ENEMY', 'monster_tank', 3, 0, round, 0) == 'STALE', 'computer cannot act in the wrong room')
    _RoomService.RoomKey = 'test-one'
    summon(star, -2, 0, 0, firstRound)
    check(battle.SummonSequence == 0, 'other owner, room and old round cannot consume an intent')
    map.blocked['-2,0'], map.missing['-3,0'] = true, true
    for _, x in ipairs({0.5, 0.51, -16, -2, -3}) do summon(star, x, 0) end
    map.blocked['-2,0'], map.missing['-3,0'] = nil, nil
    summon('monster_tank', -2, 0)
    summon('unknown', -2, 0)
    check(battle.PlayerAlive == 0 and battle.PlayerHand == opening and balances(5,5), 'only held cards on legal ground')
    local spawn = battle.SpawnConfiguredUnit
    battle.SpawnConfiguredUnit = function() return nil end
    local failed = battle.SummonSequence
    summon(star, -2, 0)
    battle.SpawnConfiguredUnit = spawn
    summon(star, -2, 0, failed)
    check(battle.PlayerAlive == 0 and battle.PlayerHand == opening and balances(5,5), 'failed spawn and its retry change nothing')
    local accepted = battle.SummonSequence
    battle:StepSimulation(1.75)
    summon(star, 0.49, -1.25)
    local afterStar = 'monster_shooter,monster_tank,monster_sun_pixie'
    check(battle.PlayerAlive == 1 and balances(1, 5) and battle.PlayerHand == afterStar
        and cards('PLAYER') == afterStar .. '/monster_warrior,monster_monkey,monster_star_pixie',
        'playing B pays four, replaces B in place and puts it behind E,F')
    local first = battle:GetLivingUnits('PLAYER')[1]
    check(first:GetComponent('script.BattleUnit').MonsterId == star, 'summon exactly the selected monster')
    check(first.TransformComponent.WorldPosition.x == 0.49 and first.TransformComponent.WorldPosition.y == -1.25,
        'summon at the continuous position, not the tile center')
    battle:StepSimulation(0.25)
    check(balances(2, 6), 'summoning preserves the recharge clock')
    local refused = battle.SummonSequence
    summon('monster_tank', -1, 0)
    check(battle.PlayerAlive == 1 and balances(2,6) and battle.PlayerHand == afterStar, 'no overdraft or free draw')
    battle:StepSimulation(16)
    summon('monster_tank', -1, 0, refused)
    check(battle.PlayerAlive == 1 and balances(10,10), 'delayed duplicate cannot spend new income')
    for _, card in ipairs({'monster_tank','monster_warrior','monster_monkey'}) do summon(card,-1.5,0.7) end
    check(battle.PlayerHand == opening and balances(3,10) and battle.PlayerAlive == 4, 'three further plays bring B back')
    battle:StepSimulation(16)
    summon(star, 0.49, -1.25, accepted)
    check(battle.PlayerAlive == 4 and balances(10,10), 'original request cannot play B a second time')
    for _, card in ipairs({star,'monster_tank','monster_warrior'}) do summon(card,-1,0) end
    check(#battle:GetLivingUnits('PLAYER') == 7 and balances(1,10), 'same monster can coexist, even beyond six living')
    local function computer(x, sequence)
        return room:Summon(room.OwnerUserId, 'ENEMY', 'monster_tank', x, 0, round, sequence)
    end
    computer(0.5,0)
    computer(0.49,1)
    check(battle.EnemyAlive == 0 and balances(1,10), 'right side also rejects midline and opposing ground')
    computer(0.51,2)
    computer(0.51,2)
    check(battle.EnemyAlive == 1 and balances(1,7) and cards('ENEMY') ==
        'monster_dark_centaur,monster_metal_beetle,monster_warrior/monster_monkey,monster_shooter,monster_tank',
        'computer pays and draws by the same rules')
    battle:StepSimulation(180)
    local endSequence = battle.SummonSequence
    summon('monster_shooter', -2, 0)
    check(battle.Phase == 'RESULT' and battle.PlayerAlive == 7 and battle.SummonSequence == endSequence,
        'an ended round accepts no summons')
    fixedDeal('REPLAY')
    summon(star, -2, 0)
    check(battle.PlayerAlive == 0 and balances(5,5), 'old intent cannot play a repeated hand after replay')
    -- #171: insert real fighters only in this fixture; no gameplay shortcut to free summons.
    local function siege(side, x, ranged, y)
        local fighter = match:fighter(side .. 'Raider', side, 'raider', {
            x = x, y = y or 0.5, projectile = ranged, range = ranged and 3 or 1 })
        -- The default fighter stub only measures X. Include facing and height for off-axis encounters.
        function fighter.attack:IsTargetInRange(target, direction)
            local p = target.TransformComponent.WorldPosition
            local forward = (p.x - fighter.position.x) * direction
            return forward >= 0 and forward <= fighter.unit.AttackRange + (target.halfWidth or 0)
                and math.abs(p.y - fighter.position.y) <= fighter.unit.AttackRangeY
        end
        return fighter
    end
    local raider = siege('PLAYER', 4)
    match:steps(60)
    check(raider.position.x > 4 and raider.unit.AttackSerial == 0 and battle.EnemyCastleHP == 800,
        'unopposed melee advances but cannot hit outside its reach')
    match:steps(90)
    check(raider.unit.AttackSerial == 1 and battle.EnemyCastleHP == 793 and battle.PlayerCastleHP == 800,
        'melee reaches the near edge of the castle box, then lands one strike')
    check(#battle:GetTargetCandidates() == 1 and #battle:GetLivingUnits('ENEMY') == 0 and raider.unit.Hp == 100,
        'buildings do not retaliate or enter the skill and monster lists')
    local function resetSiege()
        if battle.Phase == 'RESULT' then fixedDeal('REPLAY')
        else command('STOP'); fixedDeal('REALTIME') end
        match.clock = 0
    end
    resetSiege()
    -- The shared template's interior (including the centre stripe) is walkable.
    local flanker = siege('ENEMY', 2, true, 3.5)
    match:steps(600)
    check(flanker.position.x < 0 and flanker.position.y < 2.1 and battle.PlayerCastleHP < 800,
        'an off-axis shooter advances across the open field and aligns vertically before firing')
    resetSiege()
    local hitView, previousView = {}, map.components['script.BattleView']
    map.components['script.BattleView'] = hitView
    function hitView:PlayPointEffect(x, y, ruid, ox, oy, generation)
        self.effect = { x=x, y=y, ruid=ruid, generation=generation }
    end
    function hitView:PresentCastleDamage(source, x, y, amount, generation)
        self.number = { source=source, x=x, y=y, amount=amount, generation=generation }
    end
    local archer = siege('ENEMY', -4.5, true)
    archer.unit:SetMonsterIdentity('raider','Raider','test-impact')
    match:steps(21)
    check(archer.attack:GetProjectileCount() == 1 and battle.PlayerCastleHP == 800,
        'a projectile leaves the right army without damaging the castle at launch')
    check(not hitView.effect and not hitView.number, 'no premature hit presentation')
    match:steps(60)
    check(battle.PlayerCastleHP == 793, 'the projectile damages only the opposing building on arrival')
    check(hitView.effect and hitView.effect.ruid == 'test-impact' and hitView.effect.x == -6.5 and hitView.effect.y == 0.5
        and hitView.effect.generation == battle.SessionGeneration, 'play the monster hit clip at the damaged building')
    check(hitView.number and hitView.number.amount == 7 and hitView.number.source == archer.entity
        and hitView.number.x == -6.5, 'present the same rolled damage on the castle')
    map.components['script.BattleView'] = previousView
    resetSiege()
    archer = siege('PLAYER', 5.5, true)
    match:steps(22)
    archer.unit:ApplyResolvedDamage(100, nil, false, '')
    match:steps(90)
    check(archer.attack:GetProjectileCount() == 0 and battle.EnemyCastleHP == 800 and battle:IsBattleActive(),
        'killing the shooter cancels the in-flight hit and does not end an empty round')
    resetSiege()
    for _, outcome in ipairs({'WIN', 'LOSE', 'DRAW'}) do
        battle.PlayerCastleHP, battle.EnemyCastleHP = 1, 1
        if outcome ~= 'LOSE' then siege('PLAYER', 6.5) end
        if outcome ~= 'WIN' then siege('ENEMY', -5.5) end
        match:steps(21)
        check(battle.Result == outcome and battle.Phase == 'RESULT' and battle.SecondsLeft > 0,
            'resolve both sides of the same damage batch before declaring ' .. outcome)
        check(battle.PlayerCastleHP == (outcome == 'WIN' and 1 or 0)
            and battle.EnemyCastleHP == (outcome == 'LOSE' and 1 or 0)
            and battle.ResultDeaths == '{"PLAYER":{},"ENEMY":{}}', 'no castle overkill or monster deaths')
        local serial = battle.EventSerial
        match:steps(90)
        check(battle.EventSerial == serial and battle.LastEvent == 'RESULT', 'no second result or attacks after ' .. outcome)
        resetSiege()
    end
    local displaced = siege('PLAYER', 6.5)
    match:steps(5)
    displaced.position.x = 3
    match:steps(18)
    check(displaced.unit.AttackSerial == 1 and battle.EnemyCastleHP == 800, 'recheck range at impact after displacement')
    resetSiege()
    local oldCastle = battle:OpposingCastle('ENEMY')
    archer = siege('ENEMY', -4.5, true)
    match:steps(21)
    battle.PlayerCastleHP = 0
    battle:StepSimulation(0.05)
    check(archer.attack:GetProjectileCount() == 0 and battle.Result == 'LOSE', 'invalid building discards incoming shots')
    resetSiege()
    local runner = siege('ENEMY', 4)
    battle:QueueCastleHit(runner.entity, oldCastle)
    battle:QueueCastleHit(runner.entity, battle:OpposingCastle('PLAYER'))
    battle:QueueCastleHit(owner, battle:OpposingCastle('PLAYER'))
    match:steps(1)
    check(battle.PlayerCastleHP == 800 and battle.EnemyCastleHP == 800, 'reject old buildings, friendly fire and player damage')
    battle.EnemyCastleHP = 1
    battle:StepSimulation(180)
    local stoppedX = runner.position.x
    match:steps(20)
    check(battle.Result == 'DRAW' and runner.position.x == stoppedX, '1 vs 800 is a draw and movement stops')
    resetSiege()
    battle:StepSimulation(179.7)
    battle.EnemyCastleHP = 1
    siege('PLAYER', 6.5)
    for i = 1, 18 do battle:StepSimulation(1 / 60) end
    check(battle.Result == 'WIN' and battle.SecondsLeft == 0, 'frame-stepped melee impact exactly at the deadline')
    resetSiege()
    for _, late in ipairs({false, true}) do
        battle:StepSimulation(178.7)
        battle.EnemyCastleHP = 1
        local shot = siege('PLAYER', late and 5.48 or 5.5, true)
        battle:StepSimulation(0.5)
        check(battle.EnemyCastleHP == 1 and shot.attack:GetProjectileCount() == 1, 'deadline shot in flight')
        battle:StepSimulation(2)
        check(battle.Result == (late and 'DRAW' or 'WIN') and battle.SecondsLeft == 0
            and battle.EnemyCastleHP == (late and 1 or 0), 'include only flight through second 180')
        check(shot.attack:GetProjectileCount() == 0 and shot.unit.CombatState == 'RESULT_STOP', 'stop outstanding work')
        resetSiege()
    end
    -- #172: stationary defenders isolate the attacker's choice from their own pursuit.
    local savedCollision, savedBox = _CollisionService, BoxShape
    local scans = 0
    BoxShape = function(center, size) return { center = center, size = size } end
    _CollisionService = { GetSimulator = function() return {
        OverlapAll = function(_, group, shape)
            scans = scans + 1
            local hits = {}
            for _, entity in ipairs(battle:GetTargetCandidates()) do
                local hit, p = entity.HitComponent, entity.TransformComponent.WorldPosition
                if hit.CollisionGroup == group and math.abs(p.x - shape.center.x) <= shape.size.x/2 + (entity.halfWidth or 0)
                    and math.abs(p.y - shape.center.y) <= shape.size.y/2 then table.insert(hits, hit) end
            end
            return hits
        end
    } end }
    local function guard(name, x, y)
        local defender = match:unit(name, 'ENEMY', 'guard', 100)
        defender.entity.TransformComponent.WorldPosition = Vector3(x, y or 0.5, 0)
        defender.entity.HitComponent.CollisionGroup = 'monster'
        defender.entity.HitComponent.EnableInHierarchy = true
        return defender
    end
    do
        local attacker = siege('PLAYER', 6.5)
        local first = guard('first', 6.5, 3.01)
        local second = guard('second', 4)
        match:steps(1)
        check(attacker.unit.CurrentTargetName == 'second' and attacker.unit.AttackSerial == 0,
            'exact alert boundary attracts pursuit but does not widen melee reach')
        first.entity.TransformComponent.WorldPosition = Vector3(attacker.position.x + 1.75, 0.5, 0)
        match:steps(1)
        check(attacker.unit.CurrentTargetName == 'first', 'closer reinforcement wins before the normal retarget timer')
        first.entity.TransformComponent.WorldPosition = Vector3(attacker.position.x, 3.5, 0)
        second.entity.TransformComponent.WorldPosition.x = attacker.position.x - 3
        match:steps(1)
        check(attacker.unit.CurrentTargetName == '' and attacker.unit.AttackSerial == 1,
            'immediately resume attacking the castle when both defenders leave')
    end
    resetSiege()
    do
        -- Diagonal alert boundary with Float32 rounding error (dx=0.7, dy=2.4 -> exact 2.5, float32 adds +7.45e-9).
        local attacker = siege('PLAYER', 0.1, false, 0.1)
        local diag = guard('diag-f32', 0.8 + 1e-9, 2.5 + 1e-9)
        match:steps(1)
        check(attacker.unit.CurrentTargetName == 'diag-f32',
            'diagonal alert boundary tolerates Float32 rounding error')
    end
    resetSiege()
    do
        local shooter = siege('PLAYER', 4.5, true)
        local fallen = guard('fallen', 2)
        shooter.unit:FaceDirection(-1)
        fallen.unit:ApplyResolvedDamage(100, nil, false, '')
        local edge = guard('turn-edge', 7.7)
        edge.entity.halfWidth = 0.25
        match:steps(1)
        check(shooter.unit.CurrentTargetName == 'turn-edge' and shooter.unit.AttackSerial == 1,
            'check the new forward box before committing to the castle on a turn')
    end
    resetSiege()
    do
        local shooter = siege('PLAYER', 4.5, true)
        local front = guard('edge', 7.7)
        local behind = guard('rear', 1.4)
        -- Even an oversized rear box overlapping the sweep cannot pull the shooter backwards.
        front.entity.halfWidth, behind.entity.halfWidth = 0.25, 3.2
        match:steps(1)
        check(shooter.unit.CurrentTargetName == 'edge' and shooter.unit.AttackSerial == 1,
            'a hittable forward collider intercepts outside the radius; a nearer rear one does not')
        match:steps(120)
        check(front.unit.Hp < 100 and behind.unit.Hp == 100 and battle.EnemyCastleHP == 800,
            'the intercepted projectile lands on the forward defender, not the building')
    end
    resetSiege()
    do
        local attacker = siege('PLAYER', 6.5)
        attacker.unit.AttackAnimationDuration = 0.1 -- shorter than the 0.3s impact delay
        match:steps(2)
        local rescue = guard('rescue', 5.75)
        match:steps(10)
        check(attacker.unit:GetFacing() == 1 and attacker.unit.CurrentTargetName == '' and rescue.unit.Hp == 100,
            'a late reinforcement cannot turn a committed castle swing before its impact')
        match:steps(7)
        check(battle.EnemyCastleHP == 793 and rescue.unit.Hp == 100, 'finish the locked castle hit once')
        match:steps(66)
        check(attacker.unit:GetFacing() == -1 and rescue.unit.Hp == 93 and battle.EnemyCastleHP == 793,
            'turn and hit the reinforcement on the next attack')
    end
    resetSiege()
    do
        local shooter = siege('PLAYER', 4.5, true)
        match:steps(35)
        check(shooter.attack:GetProjectileCount() == 1 and battle.EnemyCastleHP == 800, 'castle shot is travelling')
        local rescue = guard('interceptor', 3.5)
        match:steps(2)
        check(shooter.unit:GetFacing() == -1 and shooter.unit.CurrentTargetName == 'interceptor',
            'a flying ball does not delay interception')
        match:steps(48)
        check(shooter.attack:GetProjectileCount() == 2 and battle.EnemyCastleHP == 800,
            'shooter can fire at a reinforcement before the first ball lands')
        match:steps(30)
        check(rescue.unit.Hp == 93 and battle.EnemyCastleHP == 793,
            'each of the two balls reaches its original target')
        rescue.unit:ApplyResolvedDamage(100, nil, false, '')
        match:steps(10)
        check(shooter.unit.CurrentTargetName == '' and shooter.unit:GetFacing() == 1, 'resume after the interceptor dies')
        match:steps(110)
        check(battle.EnemyCastleHP == 786, 'the next shot after the rescue dies reaches the castle')
    end
    resetSiege()
    do
        local shooter = siege('PLAYER', 4.5, true)
        local late = guard('late', 1.49)
        local original = guard('original', 1.5)
        match:steps(1)
        check(shooter.unit.CurrentTargetName == 'original', 'longer horizontal range determines the inclusive alert boundary')
        late.entity.TransformComponent.WorldPosition.x = 1.5
        match:steps(35)
        check(shooter.unit.CurrentTargetName == 'original', 'keep the valid original target on equal distances')
        original.entity.TransformComponent.WorldPosition.x = 0.6
        match:steps(1)
        check(shooter.unit.CurrentTargetName == 'late', 'replace a departed original immediately')
    end
    resetSiege()
    do
        local melee = siege('PLAYER', 6.5)
        match:steps(4)
        local temporary = guard('temporary', 5.75)
        temporary.unit:ApplyResolvedDamage(100, nil, false, '')
        match:steps(80)
        check(battle.EnemyCastleHP == 786 and melee.unit.AttackSerial == 2, 'dead relief never draws an empty swing')
    end
    resetSiege()
    do
        local attacker = siege('PLAYER', 6.5)
        match:steps(5)
        local rescue = guard('rescue', 5.75)
        attacker.unit:ApplyStun(0.55)
        match:steps(21)
        check(attacker.unit.StunActive and battle.EnemyCastleHP == 800 and rescue.unit.Hp == 100,
            'stun cancels an undelivered castle strike even if relief has arrived')
        match:steps(60)
        check(rescue.unit.Hp == 93 and battle.EnemyCastleHP == 800, 'after stun the next attack intercepts normally')
    end
    resetSiege()
    do
        local attacker = siege('PLAYER', 6.5)
        local far = guard('distant', 1)
        match:steps(2)
        check(attacker.unit.CurrentTargetName == '' and attacker.unit:GetFacing() == 1,
            'distant bait does not divert a realtime attacker')
        far.entity.TransformComponent.WorldPosition.x = 6
        attacker.unit:ApplyResolvedDamage(100, nil, false, '')
        match:steps(30)
        check(battle.EnemyCastleHP == 800 and far.unit.Hp == 100, 'death cancels the attack instead of retargeting it')
    end
    resetSiege()
    do
        local shooter = siege('PLAYER', 1, true)
        guard('far-1', 7)
        guard('far-2', 8)
        scans = 0
        match:steps(1)
        check(scans == 1 and shooter.unit.CurrentTargetName == '', 'reuse one forward overlap query for distant enemies in the same group')
    end
    _CollisionService, BoxShape = savedCollision, savedBox
    resetSiege()
    roster = {}
    battle:EndManualSimulation()
    command('STOP')
    check(battle:IsDeploymentOpen() and not battle.Realtime, 'stop returns to ordinary deployment')
    battle:StepSimulation(4)
    check(battle.PlayerLeaves == 0 and battle.PlayerHand == '' and battle:RealtimeSide('ENEMY') == nil,
        'selection has no income or old cards')
    room:RequestDeployment('ADD', 'PLAYER', 'tank', 0, -6, 0, deployment)
    check(battle.PlayerAlive == 0, 'a delayed edit from before realtime cannot change the restored trial')
    room:RequestDeployment('ADD', 'PLAYER', 'tank', 0, -6, 0, battle.SessionGeneration)
    room:RequestDeployment('ADD', 'ENEMY', 'tank', 0, 6, 0, battle.SessionGeneration)
    room:RequestDeployment('ADD', 'ENEMY', 'tank', 0, 6, 2, battle.SessionGeneration)
    room:RequestDeployment('START', '', '', 0, 0, 0, battle.SessionGeneration)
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
    check(battle._T.skillCaster:Snapshot("PLAYER").state == '' and battle._T.skillCaster:Snapshot("ENEMY").state == '', 'refused inputs spend no uses')
    field('gm-user')
    check(reply == nil and battle._T.skillCaster:Snapshot("PLAYER").state:match('^1\t1\t') ~= nil, 'the formal field cast spends one of two uses for the left only')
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
    check(reply == nil and battle._T.skillCaster:Snapshot("PLAYER").state:match('^1\t0\t') ~= nil, 'the last field use is spent after its cooldown')
    match:stepsTo(1682)
    field('gm-user')
    check(reply.reason == 'NO_USES', 'waiting does not replenish the formal use limit')
    check(battle._T.skillCaster:Snapshot("ENEMY").state == '', 'the right side has no skill caster')
    battle:QueueDamage(roster[1].entity, 400, roster[2].entity)
    match:steps(1)
    field('gm-user')
    check(battle.Phase == 'RESULT' and reply.reason == 'NOT_BATTLE' and battle._T.skillCaster:Snapshot("PLAYER").state == '' and #settled == 0, 'the test result closes skills and never settles player experience')
    check(_PlayerSkillInput:GetCastableSession() == nil, 'the GM sees no skill controls after the result')

    -- #149: commands go through the owner RPC; the same session and production caster run every round.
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
        check(battle.Result == '' and battle:ResultReport() == nil and battle._T.skillCaster:Snapshot("PLAYER").state == '', 'no old verdict or skill spend survives')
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
    check(battle._T.skillCaster:Snapshot("PLAYER").state == '', 'an old cast request cannot spend a new round use')
    field('gm-user')
    check(reply == nil and battle._T.skillCaster:Snapshot("PLAYER").state:match('^1\t1\t') ~= nil, 'the fresh round can cast immediately with restored uses')
    left.TransformComponent.WorldPosition.x = -2 -- native movement after the snapshot
    command('STOP', resultGeneration)
    check(battle:IsBattleActive(), 'an old stop command cannot stop the new round')
    command('STOP')
    check(battle:IsDeploymentOpen() and _PlayerSkillInput:GetCastableSession() == nil, 'stop restores editable deployment rather than a result')
    local restoredLeft = checkFresh(-6)
    senderUserId = 'gm-user'
    room:RequestDeployment('MOVE', 'PLAYER', '', restoredLeft:GetComponent('script.BattleUnit').DeploymentOrder, -5, 0, battle.SessionGeneration)
    room:RequestDeployment('START', '', '', 0, 0, 0, battle.SessionGeneration)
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
    command('REALTIME')
    check(battle.PlayerAlive == 0 and battle.EnemyAlive == 0, 'a configured trial also starts realtime empty')
    battle:SpawnConfiguredUnit('battleunit', 'reinforcement', 'PLAYER', {}, Vector3(-5, 0, 0))
    battle:StepSimulation(1)
    check(battle:IsBattleActive() and battle.SecondsLeft == 179, 'one empty side is not a win')
    battle:StepSimulation(181)
    check(battle.Result == 'DRAW' and battle.SecondsLeft == 0, 'a long frame cannot extend the clock')
    command('EDIT')
    check(battle:IsDeploymentOpen() and not battle.Realtime and battle.PlayerAlive == 0 and battle.EnemyAlive == 0,
        'realtime EDIT returns to clean empty deployment without restoring stale formation units')
    check(#settled == 0 and next(documents) == nil, 'realtime preserves clean state without rewards or saves')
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
            ButtonComponent = {}, UITransformComponent = { anchoredPosition = Vector2(0, 0) }, ConnectEvent = function() return {} end,
            SetEnable = function(self, enabled) self.Enable = enabled end,
        }
    end
    local bar = entity()
    children.Tooltip = entity()
    local tooltip = { Title = entity(), Desc = entity(), Meta = entity() }
    function children.Tooltip:GetChildByName(name) return tooltip[name] end
    function bar:GetChildByName(name) return children[name] end
    for slot = 1, 4 do
        for _, part in ipairs({ "SlotGroup", "Aim", "Slot", "Icon", "Name", "Count", "Mask", "Cd", "Cost" }) do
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
    match:begin({ skill_field_damage = 3 }, { skill_field_damage = 6 })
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
    local caster = session._T.skillCaster
    local requestBar, requests = caster.RequestSkillBar, 0
    function caster:RequestSkillBar(key)
        requests = requests + 1
        requestBar(self, key)
    end
    _UtilLogic.ElapsedSeconds = 1005
    input:OnUpdate(0)
    check(requests == 0 and parts.Count1.TextGUIRendererComponent.Text == "x1", "a current private bar is not polled again")
    _UserService.LocalPlayer = away
    local awayInput, awayParts = skillBarClient()
    awayInput:OnUpdate(0)
    check(awayParts.Count1.TextGUIRendererComponent.Text == "x2" and awayParts.Mask1.Enable == false, "the other side reads its own untouched state")
    awayInput.HoverSoundRUID = ""
    awayInput:OnSlotHoverEnter(1)
    awayInput:OnUpdate(0)
    local tip = awayParts.Tooltip
    check(tip.Enable and tip:GetChildByName("Title").TextGUIRendererComponent.Text == "天怒　Lv.6"
        and tip:GetChildByName("Desc").TextGUIRendererComponent.Text:find("30 點傷害", 1, true),
        "hover renders the receiving player's frozen level and effective damage")
    awayInput:OnSlotHoverExit(1)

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

local function startTankTrial(room, battle)
    senderUserId = "gm-user"
    room:RequestDeployment("ADD", "PLAYER", "tank", 0, -6, 0, battle.SessionGeneration)
    room:RequestDeployment("ADD", "ENEMY", "tank", 0, 6, 0, battle.SessionGeneration)
    room:RequestDeployment("START", "", "", 0, 0, 0, battle.SessionGeneration)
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

    startTankTrial(room, battle)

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
    input.HoverSoundRUID = ""
    input:OnSlotHoverEnter(4)
    input:OnUpdate(0)
    local tip = parts.Tooltip
    check(tip:GetChildByName("Title").TextGUIRendererComponent.Text == "天怒　Lv.1"
        and tip:GetChildByName("Desc").TextGUIRendererComponent.Text:find("20 點傷害", 1, true), "test room shows the Lv1 damage baseline")
    input:OnSlotHoverExit(4)

    check(rpcCaster:Snapshot(battle:SkillSideForProfile("other-gm")) == nil,
        "non-owner GM receives no skill bar definition")
    _UserService.LocalPlayer = outsider
    check(_PlayerSkillInput:GetCastableSession() == nil, "non-owner cannot view or cast")
    _UserService.LocalPlayer = owner

    senderUserId = "gm-user"
    input:HandleKey({ key = KeyboardKey.Alpha2 })
    check(battle._T.skillCaster:Snapshot("PLAYER").state == "", "pressing an empty hotkey sends no cast")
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
    room:RequestDeployment("START", "", "", 0, 0, 0, battle.SessionGeneration)
    input:OnUpdate(0)
    check(rpcCaster:Snapshot("PLAYER").definition == "" and rpcCaster:Snapshot("PLAYER").details == "",
        "all-empty loadout syncs an empty definition without fallback")
    senderUserId = "gm-user"
    for s = 1, 4 do
        check(parts["Slot" .. s].ButtonComponent.Enable == false and parts["Name" .. s].TextGUIRendererComponent.Text == ""
            and parts["Icon" .. s].Enable == false and parts["Count" .. s].Enable == false,
            "all-empty bar disables and blanks slot " .. tostring(s))
        input:HandleKey({ key = KeyboardKey["Alpha" .. s] })
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", s).reason == "NO_SKILL", "all-empty slot " .. tostring(s) .. " cannot cast")
    end
    check(battle._T.skillCaster:Snapshot("PLAYER").state == "", "all-empty presses produce no skill spend")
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
    check(caster:Snapshot("PLAYER").definition ~= "" and caster:Snapshot("PLAYER").definition == caster:Snapshot("ENEMY").definition,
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
        startTankTrial(room, battle)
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
        room:RequestDeployment("START", "", "", 0, 0, 0, battle.SessionGeneration)
        match:steps(30)
        check(battle:GetLivingUnits("ENEMY")[1]:GetComponent("script.BattleUnit").Hp == 400, "pending personal-loadout cast from before STOP never lands in new round")
        check(battle._T.skillCaster:TryCastSkillForUser("gm-user", 1).skillId == "fixture_fifth", "same-room STOP+START retains entry loadout")
        senderUserId = "gm-user"
        room:RequestLeave()
        check(room.SessionState == "RECLAIMED" and sharedVars["session_room-a"] == nil, "RequestLeave reclaims room-a")
    end)

    runRoom("room-b", _PlayerSkillLoadout:EncodeLoadout({ "skill_point_damage", "skill_field_damage", "", "" }), function(room, battle)
        startTankTrial(room, battle)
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
        local prevSkillLoadout = _FormationHandoff.SkillSnapshot
        local rosters = {
            ["ticket-home"] = { { monsterId = "monster_home", x = -3, y = 0, level = 1 } },
            ["ticket-away"] = { { monsterId = "monster_away", x = -3, y = 0, level = 1 } },
        }
        local loadouts = {
            ["ticket-home"] = homeSlots,
            ["ticket-away"] = awaySlots,
        }
        function _FormationHandoff:Roster(tid) return rosters[tid] end
        function _FormationHandoff:SkillSnapshot(tid) return { loadout = loadouts[tid] } end

        local admission = {
            key = "match-loadout-1", home = "home", away = "away",
            homeTicket = "ticket-home", awayTicket = "ticket-away",
            homeTown = "", awayTown = "", guard = false,
            absent = nil, absentProfile = nil,
        }
        coordinator:StartMatch(session, admission, nil)
        _FormationHandoff.Roster = prevRoster
        _FormationHandoff.SkillSnapshot = prevSkillLoadout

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
            check(session._T.skillCaster:Snapshot("PLAYER").state == "", "empty hotkey sends zero casts")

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
            check(caster:Snapshot("PLAYER").definition ~= "" and caster:Snapshot("PLAYER").definition == caster:Snapshot("ENEMY").definition,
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

-- #174: realtime player skills share leaves with summons, preserve Lv1/loadout/CD/uses, never rotate hand or hit castles, and isolate formal matches.
do
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    local match = newMatch({ matched = false })
    local battle, map = match.session, match.map
    local owner = match:user('gm-user', 'gm-profile')
    match:user('other-user', 'other-gm')
    for _, user in ipairs(match.users) do
        user.GetComponent = function() return nil end
        user.GetChildComponentsByTypeName = function() return {} end
    end
    local room = instance(_TestBattleRoom, map)
    map.components['script.TestBattleRoom'] = room
    function room:IsServer() return true end
    local oldRoom, oldGM, oldEntities, oldKey = _RoomService, _GMCommandService, _EntityService, KeyboardKey
    KeyboardKey = { Alpha1 = 49, Alpha2 = 50, Alpha3 = 51, Alpha4 = 52, Keypad1 = 257, Keypad2 = 258, Keypad3 = 259, Keypad4 = 260, Escape = 27, Mouse1 = 324 }
    _EntityService = { GetEntityByPath = function(_, path)
        if path == '/maps/testbattle' then return { GetChildByName = function() return { RectTileMapComponent = map.tiles } end } end
    end }
    _RoomService = { RoomKey = 'test-174', IsInstanceRoom = function() return true end }
    _GMCommandService = { IsGM = function(_, profile) return profile == 'gm-profile' or profile == 'other-gm' end }
    local entryLoadout = { 'skill_point_knockback', '', 'skill_field_damage', 'skill_point_stun' }
    function room:LoadSession(key)
        return { roomKey = key, sessionId = 's-174', ownerUserId = 'gm-user', ownerProfile = 'gm-profile',
            originMap = 'formationlobby', skillLoadout = entryLoadout }
    end
    battle.SessionGeneration = 0
    battle.ComputerDecisionSeconds = 181
    function battle:GetDeploymentOptions() return { { monsterId = 'monster_warrior', monsterName = 'Warrior' } } end
    function battle:GetMonsterProfile(id)
        local ranged = id == 'monster_monkey' or id == 'monster_shooter'
        return { ModelId = 'battleunit', MonsterId = id, MonsterName = id, MonsterType = ranged and 'SHOOTER' or 'ASSAULT',
            MaxHp = 100, MoveSpeed = 1, AttackDamageMin = 7, AttackDamageMax = 7, AttackIntervalSeconds = 1,
            AttackRange = ranged and 3 or 1, AttackRangeY = 0.5, RetargetIntervalSeconds = 0.5,
            ImpactDelaySeconds = 0.3, AttackEffectDelaySeconds = 0.3, HitStopDurationSeconds = 0.2,
            DieAnimationRUID = '', ProjectileRUID = '', ProjectileSpeed = 2, AttackSoundRUID = '',
            AttackEffectRUID = '', HitEffectRUID = '', AttackAnimationDurationSeconds = 0.5, HitAnimationDurationSeconds = 0.3 }
    end
    function battle:SpawnConfiguredUnit(_, name, side, profile, position)
        local fighter = match:unit(name, side, profile.MonsterId, 100)
        fighter.entity.TransformComponent.WorldPosition = Vector3(position.x, position.y, position.z)
        return fighter.entity
    end
    local replies = {}
    local rpcCaster = map.components['script.PlayerSkillCaster']
    function rpcCaster:ReceiveCastReply(matchKey, serial, accepted, reason, userId)
        table.insert(replies, { matchKey = matchKey, serial = serial, accepted = accepted, reason = reason, userId = userId })
    end
    local function addEnemyTarget(name, x, y, hp)
        local target = match:fighter(name, 'ENEMY', 'monster_tank', { x = x, y = y, hp = hp or 100, speed = 0 })
        return target
    end
    local function startRealtime()
        local random, draws = math.random, 0
        math.random = function(low, high)
            draws = draws + 1
            return draws <= 5 and low or high
        end
        senderUserId = 'gm-user'
        -- Shuffled opening hand with low=1..5: shooter, star_pixie, sun_pixie; wait=tank, warrior, monkey.
        local deck = 'monster_tank,monster_monkey,monster_shooter,monster_sun_pixie,monster_warrior,monster_star_pixie'
        room:RequestRealtime(deck, battle.SessionGeneration)
        math.random = random
        check(battle:IsBattleActive() and battle.Realtime, '#174 realtime round started')
    end
    local function putCardInHand(monsterId)
        local side = battle:RealtimeSide('PLAYER')
        side.hand = { monsterId, 'monster_shooter', 'monster_sun_pixie' }
        side.queue = { 'monster_tank', 'monster_star_pixie', 'monster_monkey' }
        battle.PlayerHand = table.concat(side.hand, ',')
        return battle.PlayerHand
    end

    room:OnBeginPlay()
    -- Stable ID leaf costs: field=3, stun=2, knockback=2, slow=1; unknown=0.
    check(battle:RealtimeSkillCost('skill_field_damage') == 3, '#174 field damage costs 3')
    check(battle:RealtimeSkillCost('skill_point_stun') == 2, '#174 point stun costs 2')
    check(battle:RealtimeSkillCost('skill_point_knockback') == 2, '#174 point knockback costs 2')
    check(battle:RealtimeSkillCost('skill_point_damage') == 1, '#174 point slow costs 1')
    check(battle:RealtimeSkillCost('fixture_unknown') == 0, '#174 unknown skill has 0 cost')

    startRealtime()
    -- Entry loadout preserved in reordered slots (slot 1=knockback(2), slot 2=empty, slot 3=field(3), slot 4=stun(2)), all Lv1.
    check(rpcCaster:ResolveSkill('gm-profile', 1).SkillId == 'skill_point_knockback' and rpcCaster:ResolveSkill('gm-profile', 1).Level == 1, '#174 slot 1 knockback Lv1')
    check(rpcCaster:ResolveSkill('gm-profile', 2) == nil, '#174 empty slot 2 stays empty')
    check(rpcCaster:ResolveSkill('gm-profile', 3).SkillId == 'skill_field_damage' and rpcCaster:ResolveSkill('gm-profile', 3).Damage == 20, '#174 slot 3 field Lv1')
    check(rpcCaster:ResolveSkill('gm-profile', 4).SkillId == 'skill_point_stun' and rpcCaster:ResolveSkill('gm-profile', 4).Level == 1, '#174 slot 4 stun Lv1')

    -- Empty slot & bad point spend nothing.
    local handBefore = battle.PlayerHand
    check(rpcCaster:TryCastSkillForUser('gm-user', 2, nil).reason == 'NO_SKILL', '#174 empty slot rejected')
    check(rpcCaster:TryCastSkillForUser('gm-user', 1, { x = 20, y = 0 }).reason == 'BAD_POINT', '#174 bad point rejected')
    check(battle.PlayerLeaves == 5 and battle.PlayerHand == handBefore, '#174 refusals spend no leaves and keep hand')

    -- Miss (empty battlefield, aimed directly on both castles): spends leaves/uses/cooldowns, never hurts/moves/controls castles, no refund, no hand rotation.
    local miss = rpcCaster:TryCastSkillForUser('gm-user', 3, nil)
    check(miss.accepted and battle.PlayerLeaves == 2 and rpcCaster:GetStatus('gm-profile', 3).usesLeft == 1, '#174 field cast spends 3 leaves and 1 use')
    check(battle.PlayerHand == handBefore, '#174 field cast does not rotate hand')
    check(rpcCaster:TryCastSkillForUser('gm-user', 1, { x = battle.EnemyCastleX, y = battle.CastleY }).reason == 'SHARED_COOLDOWN', '#174 shared 1s cooldown blocks other slot')
    check(battle.PlayerLeaves == 2 and rpcCaster:GetStatus('gm-profile', 1).usesLeft == 10, '#174 shared cooldown rejection spends nothing')
    match:steps(60)
    check(battle.PlayerCastleHP == 800 and battle.EnemyCastleHP == 800, '#174 field miss leaves both castles untouched')
    check(battle.PlayerLeaves == 2 and rpcCaster:GetStatus('gm-profile', 3).usesLeft == 1, '#174 field miss does not refund leaves or uses')
    check(rpcCaster:TryCastSkillForUser('gm-user', 3, nil).reason == 'SKILL_COOLDOWN', '#174 individual 14s cooldown still applies')

    -- Stun aimed at enemy castle spends 2 leaves -> 0, leaves castles untouched and does not refund; after 2s total recharge (1 leaf) knockback (2) is still short.
    local castStun = rpcCaster:TryCastSkillForUser('gm-user', 4, { x = battle.EnemyCastleX, y = battle.CastleY })
    check(castStun.accepted and battle.PlayerLeaves == 0 and rpcCaster:GetStatus('gm-profile', 4).usesLeft == 1, '#174 stun spends 2 leaves and 1 use')
    match:steps(60)
    check(battle.EnemyCastleHP == 800 and battle.PlayerCastleHP == 800 and battle.PlayerLeaves == 1, '#174 stun on castle deals 0 damage and only normal 2s recharge yields 1 leaf')
    check(rpcCaster:TryCastSkillForUser('gm-user', 1, { x = battle.PlayerCastleX, y = battle.CastleY }).reason == 'NO_LEAVES', '#174 insufficient leaves rejected')
    check(rpcCaster:GetStatus('gm-profile', 1).usesLeft == 10 and rpcCaster:GetStatus('gm-profile', 1).cooldownRemaining == 0 and rpcCaster:GetStatus('gm-profile', 1).sharedRemaining == 0,
        '#174 NO_LEAVES spends no use and starts neither cooldown')

    -- Knockback aimed at enemy castle (wait 2s more -> 2 leaves) with nearby enemy: damages enemy only, castle unaffected.
    match:steps(120)
    check(battle.PlayerLeaves == 2, '#174 regenerated to 2 leaves')
    local guardEnemy = addEnemyTarget('castleGuard', battle.EnemyCastleX - 0.5, battle.CastleY, 100)
    local castKnock = rpcCaster:TryCastSkillForUser('gm-user', 1, { x = battle.EnemyCastleX, y = battle.CastleY })
    check(castKnock.accepted and battle.PlayerLeaves == 0 and rpcCaster:GetStatus('gm-profile', 1).usesLeft == 9, '#174 knockback spends 2 leaves and 1 use')
    match:steps(60)
    check(guardEnemy.unit.Hp == 85 and guardEnemy.position.x < battle.EnemyCastleX - 0.5, '#174 knockback hits and pushes enemy monster outward')
    check(battle.EnemyCastleHP == 800 and battle.PlayerCastleHP == 800, '#174 castles remain completely immune to knockback')

    -- Concurrency race A: 2 leaves left, card (2-cost) accepted FIRST -> skill RPC (2-cost) fails NO_LEAVES.
    match:steps(180)
    check(battle.PlayerLeaves == 2, '#174 race A starts at 2 leaves')
    local handA = putCardInHand('monster_warrior')
    senderUserId = 'gm-user'
    room:RequestSummon('monster_warrior', -2, 0, battle.SessionGeneration, battle.SummonSequence)
    local repliesBeforeA = #replies
    rpcCaster:RequestCastPlayerSkillAt(1, 3, 0, 10, battle.SessionGeneration)
    check(battle.PlayerAlive == 1 and battle.PlayerHand ~= handA and battle.PlayerLeaves == 0, '#174 race A card succeeds and rotates hand')
    check(#replies == repliesBeforeA + 1 and not replies[#replies].accepted and replies[#replies].reason == 'NO_LEAVES' and rpcCaster:GetStatus('gm-profile', 1).usesLeft == 9, '#174 race A skill fails NO_LEAVES without spending use')

    -- Concurrency race B: 2 leaves left, skill RPC (2-cost) accepted FIRST -> card (2-cost) fails NO_LEAVES.
    match:steps(240)
    check(battle.PlayerLeaves == 2, '#174 race B starts at 2 leaves')
    local handB = putCardInHand('monster_warrior')
    local repliesBeforeB = #replies
    rpcCaster:RequestCastPlayerSkillAt(1, 3, 0, 11, battle.SessionGeneration)
    senderUserId = 'gm-user'
    local seqBeforeB = battle.SummonSequence
    local deployFeedbackBeforeB = room.DeploymentFeedback
    room:RequestSummon('monster_warrior', -2, 0, battle.SessionGeneration, battle.SummonSequence)
    check(#replies == repliesBeforeB + 1 and replies[#replies].accepted and battle.PlayerLeaves == 0 and battle.PlayerHand == handB, '#174 race B skill succeeds without rotating hand')
    check(battle.PlayerAlive == 1 and battle.SummonSequence == seqBeforeB + 1 and room.SummonFeedback == 'NO_LEAVES' and room.DeploymentFeedback == deployFeedbackBeforeB,
        '#174 race B card fails NO_LEAVES in SummonFeedback without overwriting DeploymentFeedback or rotating')

    -- Field skill RPC resend dedup: unserialized RequestCastPlayerSkill is rejected in realtime; serialized field cast rejects duplicate serial even after 14s CD and leaf regen.
    match:steps(180)
    local repliesBeforeUnserial = #replies
    senderUserId = 'gm-user'
    rpcCaster:RequestCastPlayerSkill(3, battle.SessionGeneration)
    check(#replies == repliesBeforeUnserial + 1 and not replies[#replies].accepted and replies[#replies].reason == 'STALE' and battle.PlayerLeaves == 1,
        '#174 unserialized field RPC rejected in realtime without spend')
    match:steps(1020) -- wait past slot 3's 14s CD; leaves capped at 10
    local usesFieldBefore = rpcCaster:GetStatus('gm-profile', 3).usesLeft
    local repliesBeforeField = #replies
    rpcCaster:RequestCastRealtimeFieldSkill(3, 50, battle.SessionGeneration)
    check(#replies == repliesBeforeField and battle.PlayerLeaves == 7 and rpcCaster:GetStatus('gm-profile', 3).usesLeft == usesFieldBefore - 1,
        '#174 first serialized field cast=50 accepted')
    match:steps(900) -- past 14s CD, leaves back at 10
    rpcCaster:RequestCastRealtimeFieldSkill(3, 50, battle.SessionGeneration)
    check(#replies == repliesBeforeField + 1 and not replies[#replies].accepted and replies[#replies].reason == 'STALE'
        and battle.PlayerLeaves == 10 and rpcCaster:GetStatus('gm-profile', 3).usesLeft == usesFieldBefore - 1,
        '#174 resent field serial=50 rejected STALE with zero spend')
    battle:RealtimeSide('PLAYER').leaves = 2
    battle.PlayerLeaves = 2
    rpcCaster:EnsureSkillState(rpcCaster:EnsurePlayerState('gm-profile'), rpcCaster:ResolveSkill('gm-profile', 3)).usesLeft = 1
    local repliesBeforeFieldShort = #replies
    rpcCaster:RequestCastRealtimeFieldSkill(3, 51, battle.SessionGeneration)
    check(#replies == repliesBeforeFieldShort + 1 and not replies[#replies].accepted and replies[#replies].serial == 0 and replies[#replies].reason == 'NO_LEAVES',
        '#174 short-leaf serialized field RPC replies NO_LEAVES on serial 0')
    -- Reset field uses back to 2 for replay assertions below.
    battle:RealtimeSide('PLAYER').leaves = 2
    battle.PlayerLeaves = 2

    -- Duplicate serial resend in realtime round cannot double-spend or fire again even after leaves regen and CD expires.
    battle:RealtimeSide('PLAYER').leaves = 0
    battle.PlayerLeaves = 0
    match:steps(240)
    check(battle.PlayerLeaves == 2, '#174 ready for serial resend check')
    local prevReplies = #replies
    local usesBeforeSerial = rpcCaster:GetStatus('gm-profile', 1).usesLeft
    senderUserId = 'gm-user'
    rpcCaster:RequestCastPlayerSkillAt(1, 3, 0, 99, battle.SessionGeneration)
    check(#replies == prevReplies + 1 and replies[#replies].accepted and battle.PlayerLeaves == 0 and rpcCaster:GetStatus('gm-profile', 1).usesLeft == usesBeforeSerial - 1, '#174 first serial=99 accepted')
    match:steps(240)
    check(battle.PlayerLeaves == 2, '#174 regenerated for resend')
    rpcCaster:RequestCastPlayerSkillAt(1, 3, 0, 99, battle.SessionGeneration)
    check(#replies == prevReplies + 2 and not replies[#replies].accepted and replies[#replies].reason == 'STALE'
        and battle.PlayerLeaves == 2 and rpcCaster:GetStatus('gm-profile', 1).usesLeft == usesBeforeSerial - 1, '#174 resent serial=99 rejected STALE with zero spend')

    -- Exhaustion check: even with full 10 leaves, 0 uses left cannot cast.
    local playerState = rpcCaster:EnsurePlayerState('gm-profile')
    local stunState = rpcCaster:EnsureSkillState(playerState, rpcCaster:ResolveSkill('gm-profile', 4))
    stunState.usesLeft = 0
    stunState.readyAt = 0
    battle:RealtimeSide('PLAYER').leaves = 10
    battle.PlayerLeaves = 10
    local exhausted = rpcCaster:TryCastSkillForUser('gm-user', 4, { x = 3, y = 0 })
    check(not exhausted.accepted and exhausted.reason == 'NO_USES' and battle.PlayerLeaves == 10, '#174 exhausted skill rejected even at 10 leaves')

    -- Stale generation & post-result requests rejected without spend.
    local prevGen = battle.SessionGeneration
    battle.EnemyCastleHP = 0
    battle:StepSimulation(1 / 60)
    check(battle.Phase == 'RESULT' and battle.Result == 'WIN', '#174 round ended')
    local endedCast = rpcCaster:TryCastSkillForUser('gm-user', 1, { x = 3, y = 0 })
    check(not endedCast.accepted and endedCast.reason == 'NOT_BATTLE' and battle.PlayerLeaves == 10, '#174 ended round rejects skill cast')

    -- Replay resets leaves, uses, cooldowns, pending hits, and seenPointSerials while keeping entry loadout.
    senderUserId = 'gm-user'
    room:RequestRoundAction('REPLAY', prevGen)
    check(battle:IsBattleActive() and battle.SessionGeneration > prevGen, '#174 replay starts new round')
    check(battle.PlayerLeaves == 5 and rpcCaster:GetStatus('gm-profile', 1).usesLeft == 10
        and rpcCaster:GetStatus('gm-profile', 3).usesLeft == 2 and rpcCaster:GetStatus('gm-profile', 4).usesLeft == 2, '#174 replay resets leaves and all skill uses')
    check(rpcCaster:GetStatus('gm-profile', 3).cooldownRemaining == 0 and rpcCaster:GetPendingCount() == 0, '#174 replay clears cooldowns and pending hits')
    -- Old generation cast ignored completely.
    local repliesBeforeOldGen = #replies
    rpcCaster:RequestCastPlayerSkillAt(1, 3, 0, 1, prevGen)
    check(#replies == repliesBeforeOldGen and battle.PlayerLeaves == 5, '#174 old generation point cast ignored')
    -- Serial 99 and field serial 50 work again in the fresh round because replay cleared seenCastSerials.
    rpcCaster:RequestCastPlayerSkillAt(1, 3, 0, 99, battle.SessionGeneration)
    check(#replies == repliesBeforeOldGen + 1 and replies[#replies].accepted and battle.PlayerLeaves == 3, '#174 replay resets seen point serials')
    match:steps(60)
    rpcCaster:RequestCastRealtimeFieldSkill(3, 50, battle.SessionGeneration)
    check(battle.PlayerLeaves == 0 and rpcCaster:GetStatus('gm-profile', 3).usesLeft == 1, '#174 replay resets seen field serials')

    -- Verify skill_point_damage (slow, cost 1) in realtime: spends 1 leaf, leaves castle untouched, no refund on miss.
    match:steps(120)
    battle:RealtimeSide('PLAYER').leaves = 1
    battle:RealtimeSide('PLAYER').recharge = 0
    battle.PlayerLeaves = 1
    local slot4Skill = rpcCaster:ResolveSkill('gm-profile', 4)
    local savedSlow = slot4Skill.SkillId
    local slowProfile = rpcCaster._T.catalog:GetSkill('skill_point_damage')
    rpcCaster._T.loadouts['gm-profile'][4] = { SkillId = slowProfile.SkillId, TargetType = slowProfile.TargetType,
        Damage = slowProfile.Damage, Level = 1, CooldownSeconds = slowProfile.CooldownSeconds, UsesPerMatch = slowProfile.UsesPerMatch,
        HitDelaySeconds = slowProfile.HitDelaySeconds, PreHitStartDelaySeconds = 0, PreHitEffectRUID = '', HitEffectRUID = '', CastEffectRUID = '', CastSoundRUID = '',
        Radius = slowProfile.Radius, ControlType = slowProfile.ControlType, SlowRatio = slowProfile.SlowRatio, SlowSeconds = slowProfile.SlowSeconds }
    local slowCast = rpcCaster:TryCastSkillForUser('gm-user', 4, { x = battle.EnemyCastleX, y = battle.CastleY })
    check(slowCast.accepted and battle.PlayerLeaves == 0, '#174 slow point skill spends 1 leaf')
    match:steps(60)
    check(battle.EnemyCastleHP == 800 and battle.PlayerCastleHP == 800 and battle.PlayerLeaves == 0, '#174 slow skill leaves castles immune with no refund')
    rpcCaster._T.loadouts['gm-profile'][4] = slot4Skill
    slot4Skill.SkillId = savedSlow

    -- Unpriced skill in realtime rejected without spending leaves or uses.
    battle:RealtimeSide('PLAYER').leaves = 3
    battle:RealtimeSide('PLAYER').recharge = 0
    battle.PlayerLeaves = 3
    local customSkill = rpcCaster:ResolveSkill('gm-profile', 1)
    local savedId = customSkill.SkillId
    customSkill.SkillId = 'unpriced_skill'
    match:steps(60)
    local unpriced = rpcCaster:TryCastSkillForUser('gm-user', 1, { x = 3, y = 0 })
    check(not unpriced.accepted and unpriced.reason == 'UNSUPPORTED' and battle.PlayerLeaves == 3, '#174 unpriced realtime skill rejected')
    customSkill.SkillId = savedId

    -- Client HUD cost badges, affordability tint, tooltip cost, NO_LEAVES banner, and mutual exclusion with hand card selection.
    local oldUiLogic = _UILogic
    local summonCancels = 0
    _UILogic = { ScreenToWorldPosition = function() return Vector2(0, 0) end }
    local rtInput, rtParts = skillBarClient()
    rtInput:SetSummonCanceller(function() summonCancels = summonCancels + 1 end)
    rtParts.AimBanner = { TextGUIRendererComponent = {}, SpriteGUIRendererComponent = {}, SetEnable = function(self, e) self.Enable = e end }
    local aimTextNode = { TextGUIRendererComponent = {}, UITransformComponent = { anchoredPosition = Vector2(0, 0) } }
    function rtParts.AimBanner:GetChildByName(name) return name == 'AimText' and aimTextNode or nil end
    rtInput._T.ui.aimBanner = rtParts.AimBanner
    rtInput._T.ui.aimText = aimTextNode
    rtInput.ClickSoundRUID = ''
    rtInput.HoverSoundRUID = ''
    _UserService.LocalPlayer = owner
    _InputService.GetCursorPosition = function() return Vector2(0, 0) end
    _InputService.IsPointerOverUI = function() return true end
    battle:RealtimeSide('PLAYER').leaves = 2
    battle.PlayerLeaves = 2
    rtInput:OnUpdate(0)
    check(rtParts.Cost1.Enable and rtParts.Cost1.TextGUIRendererComponent.Text == '楓葉 2', '#174 slot 1 displays knockback cost 2')
    check(rtParts.Cost2.Enable == false, '#174 empty slot 2 hides cost badge')
    check(rtParts.Cost3.Enable and rtParts.Cost3.TextGUIRendererComponent.Text == '楓葉 3', '#174 slot 3 displays field cost 3')
    check(rtParts.Cost4.Enable and rtParts.Cost4.TextGUIRendererComponent.Text == '楓葉 2', '#174 slot 4 displays stun cost 2')
    check(rtParts.Cost1.SpriteGUIRendererComponent.Color.g > rtParts.Cost1.SpriteGUIRendererComponent.Color.r, '#174 affordable badge is green')
    check(rtParts.Cost3.SpriteGUIRendererComponent.Color.r > rtParts.Cost3.SpriteGUIRendererComponent.Color.g, '#174 unaffordable badge is red')
    rtInput:OnSlotHoverEnter(3)
    rtInput:OnUpdate(0)
    check(rtParts.Tooltip:GetChildByName('Title').TextGUIRendererComponent.Text == '天怒　Lv.1　·　楓葉 3', '#174 realtime tooltip shows leaf cost')
    rtInput:OnSlotHoverExit(3)
    rtInput:Cast(2)
    check(summonCancels == 0, '#174 empty skill slot press does not cancel selected summon card')
    -- Unaffordable field skill (slot 3, cost 3 at 2 leaves) keeps armed summon card.
    rtInput:Cast(3)
    check(summonCancels == 0, '#174 unaffordable field skill does not cancel selected summon card')
    -- Point skill aim cancels armed summon card, shows unaffordable aim banner when short, and Escape/Mouse1 cancel aim.
    battle:RealtimeSide('PLAYER').leaves = 1
    battle.PlayerLeaves = 1
    rtInput:Cast(4)
    rtInput:OnUpdate(0)
    check(summonCancels == 1 and rtParts.Aim4.Enable, '#174 valid point skill aim cancels selected summon card')
    check(aimTextNode.TextGUIRendererComponent.Text:find('楓葉不足（需 2 片）', 1, true) ~= nil, '#174 unaffordable aim banner hints waiting')
    rtInput:HandleKey({ key = KeyboardKey.Escape })
    rtInput:OnUpdate(0)
    check(not rtParts.Aim4.Enable, '#174 Escape closes aim frame')
    rtInput:Cast(4)
    rtInput:OnUpdate(0)
    check(rtParts.Aim4.Enable, '#174 re-aim slot 4 for Mouse1 cancel')
    rtInput:HandleKey({ key = KeyboardKey.Mouse1 })
    rtInput:OnUpdate(0)
    check(not rtParts.Aim4.Enable, '#174 Mouse1 closes aim frame')
    -- Affordable field skill cancels armed summon card.
    match:steps(900)
    battle:RealtimeSide('PLAYER').leaves = 5
    battle.PlayerLeaves = 5
    rtInput:OnUpdate(0)
    check(rtParts.Cost3.SpriteGUIRendererComponent.Color.g > rtParts.Cost3.SpriteGUIRendererComponent.Color.r, '#174 badge turns green once leaves suffice')
    local beforeFieldCancel = summonCancels
    rtInput:Cast(3)
    check(summonCancels == beforeFieldCancel + 1, '#174 affordable field skill cancels selected summon card')
    rtInput:TriggerRejectFeedback(3, 'NO_LEAVES')
    check(rtInput._T.feedbackText == '楓葉不足', '#174 NO_LEAVES feedback message shown')
    rtInput._T.feedbackText = ''
    rtInput:TriggerRejectFeedback(3, 'STALE')
    check(rtInput._T.feedbackText == '', '#174 STALE reply suppresses bogus reject banner')
    -- Exhausted slot displays gray cost badge; unpriced slot hides cost badge.
    local ps = rpcCaster:EnsurePlayerState('gm-profile')
    rpcCaster:EnsureSkillState(ps, rpcCaster:ResolveSkill('gm-profile', 3)).usesLeft = 0
    rpcCaster:PublishState('gm-profile')
    rtInput:OnUpdate(0)
    check(rtParts.Cost3.SpriteGUIRendererComponent.Color.r < 0.2 and rtParts.Cost3.SpriteGUIRendererComponent.Color.g < 0.2, '#174 exhausted cost badge turns gray')
    -- Traditional non-realtime TestBattle round (ModePolicy().test == true, Realtime == false) omits cost display and leaf checks.
    local tradStopGen = battle.SessionGeneration
    senderUserId = 'gm-user'
    room:RequestRoundAction('STOP', tradStopGen)
    room:RequestDeployment('ADD', 'PLAYER', 'monster_warrior', 0, -4, 0, battle.SessionGeneration)
    room:RequestDeployment('ADD', 'ENEMY', 'monster_warrior', 0, 4, 0, battle.SessionGeneration)
    room:RequestDeployment('START', '', '', 0, 0, 0, battle.SessionGeneration)
    check(battle:IsBattleActive() and not battle.Realtime, '#174 traditional test battle started')
    rtInput:OnUpdate(0)
    check(rtParts.Cost1.Enable == false and rtParts.Cost3.Enable == false, '#174 traditional test battle hides cost badges')
    rtInput:OnSlotHoverEnter(3)
    rtInput:OnUpdate(0)
    check(rtParts.Tooltip:GetChildByName('Title').TextGUIRendererComponent.Text == '天怒　Lv.1', '#174 traditional test battle tooltip omits leaf cost')
    rtInput:OnSlotHoverExit(3)
    check(rpcCaster:TryCastSkillForUser('gm-user', 3, nil).accepted, '#174 traditional test battle casts with 0 leaves')
    _UILogic = oldUiLogic

    -- Formal match has NO leaf cost restriction and hides cost badges.
    local formal = newMatch()
    formal:user('u-home', 'home')
    formal:unit('home_1', 'PLAYER', 'monster_home', 400)
    formal:unit('away_1', 'ENEMY', 'monster_away', 400)
    formal:begin()
    check(not formal.session.Realtime and formal.session.PlayerLeaves == 0, '#174 formal match is not realtime')
    check(formal.session._T.skillCaster:TryCastSkillForUser('u-home', 1).accepted, '#174 formal match casts with 0 leaves')
    local formalInput, formalParts = skillBarClient()
    _UserService.LocalPlayer = formal.users[1]
    formalInput:OnUpdate(0)
    check(formalParts.Cost1.Enable == false, '#174 formal match hides skill leaf cost badge')

    KeyboardKey = oldKey
    _RoomService, _GMCommandService, _EntityService = oldRoom, oldGM, oldEntities
end

-- #175 (T8): realtime replay, re-select deck, duplicate-click suppression, stale-round invalidation, and leave + re-enter without persistent writes.
do
    _UtilLogic = { ServerElapsedSeconds = 1000, ElapsedSeconds = 1000 }
    local sharedVars = {}
    local persistentWrites = 0
    local settledBefore = #settled
    local docsBefore = 0
    for _ in pairs(documents) do docsBefore = docsBefore + 1 end
    local oldStorage, oldRoom, oldGM, oldEntities, oldTransfer, oldReturnEvt, oldService, oldHttp, oldWar, oldLanding =
        _DataStorageService, _RoomService, _GMCommandService, _EntityService, _MatchTransfer, TestBattleReturnEvent, _TestBattleService, _HttpService, _FactionWar, _FactionWarLanding
    _DataStorageService = setmetatable({}, {
        __index = function(_, key)
            return function()
                persistentWrites = persistentWrites + 1
                error('unexpected DataStorage call during test battle: ' .. tostring(key))
            end
        end,
    })
    _FactionWar = { IsTown = function(_, mapName) return mapName == 'zuoying' end }
    _FactionWarLanding = { ResolveTownReturn = function(_, _, _, origin) return { reliable = true, destination = origin } end }
    SharedMemoryResultCode = { OK = 0, NotFound = 1 }
    SendEventRequestResultCode = { OK = 0 }
    TestBattleReturnEvent = function() return {} end
    _GMCommandService = { IsGM = function(_, profile) return profile == 'gm-profile' end }
    _MatchTransfer = {
        moves = {},
        MoveToLobby = function(self, userId)
            table.insert(self.moves, { userId = userId, dest = 'formationlobby' })
            return true
        end,
        MoveToTown = function(self, userId, dest)
            table.insert(self.moves, { userId = userId, dest = dest })
            return true
        end,
    }
    _TestBattleService = {
        LobbyMapName = 'formationlobby',
        SessionKey = function(_, rk) return 'session_' .. rk end,
        LobbyReturnKey = function(_, uid) return 'lobbyReturn_' .. uid end,
        LobbyReturnToken = function(_, sid) return sid .. '|9999999' end,
        WriteSharedVariable = function(_, k, v) sharedVars[k] = v return true end,
        DeleteSharedVariable = function(_, k) sharedVars[k] = nil return true end,
    }
    _HttpService = {
        JSONEncode = function(_, tbl) return jsonEncode(tbl) end,
        JSONDecode = function(_, str)
            local out = {}
            for k, v in string.gmatch(str, '"([^"]+)":"([^"]*)"') do
                out[k] = v:gsub('\\t', '\t'):gsub('\\n', '\n'):gsub('\\r', '\r'):gsub('\\\\', '\\')
            end
            return out
        end,
    }

    local function openTrialRoom(roomKey, originMap)
        local match = newMatch({ matched = false })
        local battle, map = match.session, match.map
        battle.SessionGeneration = 0
        battle.ComputerDecisionSeconds = 181 -- isolate empty-field timeout flow first
        local owner = match:user('gm-user', 'gm-profile')
        owner.GetComponent = function() return nil end
        owner.GetChildComponentsByTypeName = function() return {} end
        local room = instance(_TestBattleRoom, map)
        map.components['script.TestBattleRoom'] = room
        function room:IsServer() return true end
        _EntityService = { GetEntityByPath = function(_, path)
            if path == '/maps/testbattle' then return { GetChildByName = function() return { RectTileMapComponent = map.tiles } end } end
        end }
        sharedVars['session_' .. roomKey] = jsonEncode({
            sessionId = 's-' .. roomKey, roomKey = roomKey,
            ownerUserId = 'gm-user', ownerProfile = 'gm-profile',
            originMap = originMap or 'formationlobby', originRoomKey = 'static-1',
            skillLoadout = _PlayerSkillLoadout:EncodeLoadout({ 'skill_field_damage', 'skill_point_stun', 'skill_point_knockback', 'skill_point_damage' }),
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
            RoomKey = roomKey, StaticRoomKey = 'static-1',
            IsInstanceRoom = function() return true end,
            GetSharedMemory = function() return 0, mem end,
            RequestSendEventToRoomAndWait = function() return 0 end,
        }
        function battle:GetDeploymentOptions()
            return {
                { monsterId = 'monster_warrior', monsterName = 'Warrior', standRuid = 'r1' },
                { monsterId = 'monster_monkey', monsterName = 'Monkey', standRuid = 'r2' },
                { monsterId = 'monster_tank', monsterName = 'Tank', standRuid = 'r3' },
                { monsterId = 'monster_sun_pixie', monsterName = 'Sun', standRuid = 'r4' },
                { monsterId = 'monster_moon_pixie', monsterName = 'Moon', standRuid = 'r5' },
                { monsterId = 'monster_oak_beetle', monsterName = 'Oak', standRuid = 'r6' },
                { monsterId = 'monster_shooter', monsterName = 'Shooter', standRuid = 'r7' },
                { monsterId = 'monster_star_pixie', monsterName = 'Star', standRuid = 'r8' },
                { monsterId = 'monster_metal_beetle', monsterName = 'Metal', standRuid = 'r9' },
                { monsterId = 'monster_dark_centaur', monsterName = 'Centaur', standRuid = 'r10' },
            }
        end
        function battle:GetMonsterProfile(id)
            if battle:RealtimeCost(id) == 0 then return nil end
            local ranged = id == 'monster_monkey' or id == 'monster_shooter'
            return { ModelId = 'battleunit', MonsterId = id, MonsterName = id, MonsterType = ranged and 'SHOOTER' or 'ASSAULT',
                MaxHp = 100, MoveSpeed = 1, AttackDamageMin = 7, AttackDamageMax = 7, AttackIntervalSeconds = 1,
                AttackRange = ranged and 3 or 1, AttackRangeY = 0.5, RetargetIntervalSeconds = 0.5,
                ImpactDelaySeconds = 0.3, AttackEffectDelaySeconds = 0.3, HitStopDurationSeconds = 0.2,
                DieAnimationRUID = '', ProjectileRUID = '', ProjectileSpeed = 2, AttackSoundRUID = '',
                AttackEffectRUID = '', HitEffectRUID = '', AttackAnimationDurationSeconds = 0.5, HitAnimationDurationSeconds = 0.3 }
        end
        function battle:SpawnConfiguredUnit(_, name, side, profile, position)
            local fighter = match:unit(name, side, profile.MonsterId, 100)
            fighter.entity.TransformComponent.WorldPosition = Vector3(position.x, position.y, position.z)
            return fighter.entity
        end
        room:OnBeginPlay()
        return match, battle, room, owner
    end

    local function withDeterministicShuffle(pattern, fn)
        local saved, draws = math.random, 0
        math.random = function(low, high)
            draws = draws + 1
            return pattern(draws, low, high)
        end
        fn()
        math.random = saved
        return draws
    end

    local function sideOrder(battle, faction)
        local side = battle:RealtimeSide(faction)
        return table.concat(side.hand, ',') .. '/' .. table.concat(side.queue, ',')
    end

    local match1, battle1, room1 = openTrialRoom('t8-room-1')
    check(battle1:IsDeploymentOpen() and not battle1.Realtime and battle1.SessionGeneration == 1, '#175 room 1 opens in deployment gen 1')
    local deckA = 'monster_warrior,monster_monkey,monster_tank,monster_sun_pixie,monster_moon_pixie,monster_oak_beetle'
    local deckB = 'monster_shooter,monster_star_pixie,monster_metal_beetle,monster_dark_centaur,monster_warrior,monster_tank'
    local deployGen = battle1.SessionGeneration

    -- Start round 1 + duplicate RequestRealtime at same generation does not create two rounds.
    senderUserId = 'gm-user'
    local draws1 = withDeterministicShuffle(function(d, low, high) return d <= 5 and low or high end, function()
        room1:RequestRealtime(deckA, deployGen)
    end)
    local round1Gen = battle1.SessionGeneration
    local round1PlayerOrder = sideOrder(battle1, 'PLAYER')
    local round1EnemyOrder = sideOrder(battle1, 'ENEMY')
    check(draws1 == 10 and round1Gen == deployGen + 1 and battle1:IsBattleActive() and battle1.Realtime, '#175 round 1 shuffles each side once and starts gen 2')
    check(battle1.PlayerAlive == 0 and battle1.EnemyAlive == 0 and battle1.SecondsLeft == 180
        and battle1.PlayerCastleHP == 800 and battle1.EnemyCastleHP == 800 and battle1.PlayerLeaves == 5, '#175 round 1 starts empty with full castles, 5 leaves, 180s')
    room1:RequestRealtime(deckB, deployGen)
    check(battle1.SessionGeneration == round1Gen and sideOrder(battle1, 'PLAYER') == round1PlayerOrder, '#175 duplicate RequestRealtime at same generation does not start a second round')

    -- Rotate BOTH sides' hands & alter resources/castles/time during round 1, then finish by timeout via controllable clock.
    check(battle1:BeginManualSimulation(), '#175 acquire manual clock for round 1')
    local firstPlayerCard = battle1:RealtimeSide('PLAYER').hand[1]
    local firstEnemyCard = battle1:RealtimeSide('ENEMY').hand[1]
    room1:RequestSummon(firstPlayerCard, -2, 0, round1Gen, battle1.SummonSequence)
    check(room1:Summon('gm-user', 'ENEMY', firstEnemyCard, 2, 0, round1Gen, 0) == 'ADDED', '#175 enemy plays a card in round 1')
    check(battle1.PlayerAlive == 1 and battle1.EnemyAlive == 1
        and sideOrder(battle1, 'PLAYER') ~= round1PlayerOrder and sideOrder(battle1, 'ENEMY') ~= round1EnemyOrder,
        '#175 both sides rotate hand and queue in round 1')
    battle1:AdvanceForTest(1.5)
    battle1.PlayerCastleHP = 520
    battle1.EnemyCastleHP = 410
    battle1:AdvanceForTest(178.5)
    check(battle1.Phase == 'RESULT' and battle1.Result == 'DRAW' and battle1.SecondsLeft == 0, '#175 round 1 settles DRAW at 180s timeout')

    -- Replay keeps the original 6 chosen IDs (NOT round 1 rotated queue), reshuffles both sides once, resets all round resources, and ignores duplicate click.
    local draws2 = withDeterministicShuffle(function(d, low, high) return d <= 5 and low or high end, function()
        room1:RequestRoundAction('REPLAY', round1Gen)
    end)
    local round2Gen = battle1.SessionGeneration
    check(draws2 == 10 and round2Gen == round1Gen + 1 and battle1:IsBattleActive() and battle1.Realtime, '#175 replay shuffles both sides once into gen 3')
    check(sideOrder(battle1, 'PLAYER') == round1PlayerOrder and sideOrder(battle1, 'ENEMY') == round1EnemyOrder,
        '#175 replay deals from the chosen 6-card set rather than round 1 rotated queue')
    check(battle1.Result == '' and battle1.SecondsLeft == 180 and battle1.PlayerCastleHP == 800 and battle1.EnemyCastleHP == 800
        and battle1.PlayerLeaves == 5 and battle1:RealtimeSide('PLAYER').recharge == 0 and battle1:RealtimeSide('ENEMY').leaves == 5
        and battle1:RealtimeSide('ENEMY').recharge == 0 and battle1.PlayerAlive == 0 and battle1.EnemyAlive == 0
        and battle1.SummonSequence == 0, '#175 replay clears old result, empties field, and resets clock, castles, leaves, and sequence')
    -- Duplicate replay and conflicting edit click at round1Gen do nothing.
    room1:RequestRoundAction('REPLAY', round1Gen)
    room1:RequestRoundAction('EDIT', round1Gen)
    check(battle1.SessionGeneration == round2Gen and battle1:IsBattleActive(), '#175 duplicate replay/edit at prior generation creates no second round')

    -- Stale requests from round 1 cannot affect round 2.
    local r2Caster = match1.map.components['script.PlayerSkillCaster']
    local r2Card = battle1:RealtimeSide('PLAYER').hand[1]
    room1:RequestSummon(r2Card, -2, 0, round1Gen, 0)
    room1:RequestRoundAction('STOP', round1Gen)
    room1:RequestDeployment('ADD', 'PLAYER', 'monster_warrior', 0, -4, 0, round1Gen)
    r2Caster:RequestCastRealtimeFieldSkill(1, 1, round1Gen)
    r2Caster:RequestCastPlayerSkillAt(2, 3, 0, 2, round1Gen)
    check(battle1.PlayerAlive == 0 and battle1.PlayerLeaves == 5 and battle1.SummonSequence == 0
        and battle1:IsBattleActive() and r2Caster:GetPendingCount() == 0, '#175 stale round 1 summon/stop/deploy/skill requests have zero effect on round 2')

    -- Complete round 2 cleanly on empty battlefield via controllable clock -> DRAW.
    battle1:AdvanceForTest(180)
    check(battle1.Phase == 'RESULT' and battle1.Result == 'DRAW' and battle1.SecondsLeft == 0
        and battle1.PlayerAlive == 0 and battle1.EnemyAlive == 0, '#175 round 2 completes empty-field timeout cleanly')

    -- Re-select deck (EDIT) from realtime result clears round state, ignores duplicate click, and requires 6 distinct monsters before starting.
    room1:RequestRoundAction('EDIT', round2Gen)
    local reselectGen = battle1.SessionGeneration
    check(reselectGen == round2Gen + 1 and battle1:IsDeploymentOpen() and not battle1.Realtime, '#175 EDIT moves to new deployment generation')
    check(battle1.Result == '' and battle1.SecondsLeft == 0 and battle1.PlayerCastleHP == 0 and battle1.EnemyCastleHP == 0
        and battle1.PlayerLeaves == 0 and battle1.PlayerHand == '' and battle1:RealtimeSide('PLAYER') == nil
        and battle1._T.realtimeDeck == nil, '#175 EDIT clears old result, clock, castles, leaves, hand, and trial deck')
    room1:RequestRoundAction('EDIT', round2Gen)
    room1:RequestRoundAction('REPLAY', round2Gen)
    room1:RequestRoundAction('REPLAY', reselectGen)
    check(battle1.SessionGeneration == reselectGen and battle1:IsDeploymentOpen(), '#175 duplicate EDIT and stale/early REPLAY are rejected')

    -- Must select exactly 6 distinct valid monsters to start after re-selecting.
    room1:RequestRealtime('monster_warrior,monster_monkey,monster_tank,monster_sun_pixie,monster_moon_pixie', reselectGen)
    check(room1.DeploymentFeedback == 'INVALID_DECK' and battle1:IsDeploymentOpen(), '#175 5 cards rejected after re-select')
    room1:RequestRealtime('monster_warrior,monster_warrior,monster_tank,monster_sun_pixie,monster_moon_pixie,monster_oak_beetle', reselectGen)
    check(room1.DeploymentFeedback == 'INVALID_DECK' and battle1:IsDeploymentOpen(), '#175 duplicate cards rejected after re-select')
    room1:RequestRealtime(deckB .. ',monster_monkey', reselectGen)
    check(room1.DeploymentFeedback == 'INVALID_DECK' and battle1:IsDeploymentOpen(), '#175 7 cards rejected after re-select')

    -- Starting with a new 6-card deckB enters round 3 with deckB cards only.
    withDeterministicShuffle(function(_, _, high) return high end, function()
        room1:RequestRealtime(deckB, reselectGen)
    end)
    local round3Gen = battle1.SessionGeneration
    check(round3Gen == reselectGen + 1 and battle1:IsBattleActive() and battle1.Realtime, '#175 valid new 6-card deck starts round 3')
    check(battle1.PlayerHand:find('monster_dark_centaur', 1, true) ~= nil or sideOrder(battle1, 'PLAYER'):find('monster_dark_centaur', 1, true) ~= nil,
        '#175 round 3 uses the newly selected deckB')

    -- Finish round 3 at RESULT, then leave directly from the RESULT screen (town return flow) without persistent writes.
    battle1:AdvanceForTest(180)
    battle1:EndManualSimulation()
    check(battle1.Phase == 'RESULT' and battle1.Result == 'DRAW', '#175 round 3 settles before result-screen leave')
    local movesBefore = #_MatchTransfer.moves
    room1:RequestLeave()
    check(#_MatchTransfer.moves == movesBefore + 1 and _MatchTransfer.moves[#_MatchTransfer.moves].dest == 'formationlobby',
        '#175 leave from RESULT uses original lobby return flow')
    check(room1.SessionState == 'RECLAIMED' and sharedVars['session_t8-room-1'] == nil, '#175 leave reclaims room metadata')
    check(not battle1.Realtime and battle1._T.realtimeDeck == nil and battle1.Result == ''
        and battle1.PlayerHand == '' and battle1.PlayerLeaves == 0 and battle1.SecondsLeft == 0, '#175 leave from RESULT discards trial deck and round state')
    room1:RequestSummon('monster_tank', -2, 0, round3Gen, 0)
    room1:RequestRoundAction('REPLAY', round3Gen)
    room1:RequestRoundAction('EDIT', round3Gen)
    room1:RequestRealtime(deckA, round3Gen)
    local docsAfter = 0
    for _ in pairs(documents) do docsAfter = docsAfter + 1 end
    check(battle1.PlayerAlive == 0 and battle1.Result == '' and persistentWrites == 0
        and docsAfter == docsBefore and #settled == settledBefore,
        '#175 post-leave requests are rejected with zero persistent writes or formal settlement')

    -- Re-entering from a Faction War town opens a clean room; verify formation replay/edit unchanged and town return on leave.
    local _, battle2, room2 = openTrialRoom('t8-room-2', 'zuoying')
    check(battle2:IsDeploymentOpen() and not battle2.Realtime and battle2.SessionGeneration == 1
        and battle2._T.realtimeDeck == nil and battle2.PlayerHand == '' and battle2.PlayerLeaves == 0
        and battle2.PlayerAlive == 0 and battle2.EnemyAlive == 0 and room2.SessionState == 'READY',
        '#175 re-entry opens a fresh room with no leftover trial deck or round data')
    -- Original formation trial replay and edit behavior remains unchanged.
    room2:RequestDeployment('ADD', 'PLAYER', 'monster_warrior', 0, -4, 0, battle2.SessionGeneration)
    room2:RequestDeployment('ADD', 'ENEMY', 'monster_warrior', 0, 4, 0, battle2.SessionGeneration)
    room2:RequestDeployment('START', '', '', 0, 0, 0, battle2.SessionGeneration)
    check(battle2:IsBattleActive() and not battle2.Realtime and battle2.PlayerAlive == 1 and battle2.EnemyAlive == 1, '#175 formation trial starts normally')
    battle2:QueueDamage(battle2:GetLivingUnits('ENEMY')[1], 100, battle2:GetLivingUnits('PLAYER')[1])
    battle2:StepSimulation(1 / 60)
    check(battle2.Phase == 'RESULT' and battle2.Result == 'WIN', '#175 formation trial settles normally')
    local formGen = battle2.SessionGeneration
    room2:RequestRoundAction('REPLAY', formGen)
    check(battle2:IsBattleActive() and not battle2.Realtime and battle2.SessionGeneration == formGen + 1
        and battle2.PlayerAlive == 1 and battle2.EnemyAlive == 1, '#175 formation replay restarts with original roster')
    battle2:QueueDamage(battle2:GetLivingUnits('ENEMY')[1], 100, battle2:GetLivingUnits('PLAYER')[1])
    battle2:StepSimulation(1 / 60)
    room2:RequestRoundAction('EDIT', battle2.SessionGeneration)
    check(battle2:IsDeploymentOpen() and not battle2.Realtime and battle2.PlayerAlive == 1 and battle2.EnemyAlive == 1,
        '#175 formation edit restores editable roster')
    local townMovesBefore = #_MatchTransfer.moves
    room2:RequestLeave()
    check(#_MatchTransfer.moves == townMovesBefore + 1 and _MatchTransfer.moves[#_MatchTransfer.moves].dest == 'zuoying'
        and room2.SessionState == 'RECLAIMED' and persistentWrites == 0, '#175 leave from town-origin room returns to town without persistent writes')

    senderUserId = nil
    _DataStorageService = oldStorage
    _FactionWar, _FactionWarLanding = oldWar, oldLanding
    TestBattleReturnEvent = oldReturnEvt
    _TestBattleService = oldService
    _HttpService = oldHttp
    _MatchTransfer = oldTransfer
    _RoomService, _GMCommandService, _EntityService = oldRoom, oldGM, oldEntities
end

print("[VRF][PlayerSkillSession] rules PASS checks=" .. tostring(checkCount()))
