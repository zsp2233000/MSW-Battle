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

print("[VRF][PlayerSkillControl] rules PASS checks=" .. tostring(checkCount()))
