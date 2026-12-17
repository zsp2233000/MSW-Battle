-- Maker-only #140 acceptance: the point knockback, shipped slot 3 (15 damage, radius 1.4, pushed 0.8 out). Fresh Play, one local player in template
-- (see tests/README.md). Run SERVER_VIEWS once (the mirrored unit visuals) and CLIENT_SETUP in client first, CLIENT_CLEANUP last.
-- Each SERVER_* scene builds quiet units (no pace, no blow), waits for the player's own cast (the 3 key and a left click on the battlefield; for a unit
-- exactly on the centre, the 3 key and CLIENT_CONFIRM, the click's own confirmation at an exact shown point, since a click cannot land exactly on a
-- unit), judges HP and where every unit ended, then holds the result: SETTLED for the viewer's own side, FLIPPED after swapping the two sides' profiles
-- so the same field is seen from the other side (run CLIENT_VIEW in each window), and removes the scene. Only public observations are read: HP,
-- positions, AttackSerial, AttackPoiseActive and, on the client, the visuals; the probe moves, strikes and queues nothing.
local STEP = "SERVER_GEOMETRY"
local CONFIRM_X, CONFIRM_Y = 2, 0.5 -- CLIENT_CONFIRM: the point as this viewer sees it
local tag = "[VRF][Knock140] "
local map = _EntityService:GetEntityByPath("/maps/template")
if STEP:sub(1, 6) == "SERVER" and isvalid(map) and not isvalid(map:GetComponent("script.PlayerSkillCaster")) then
    map:AddComponent("script.PlayerSkillCaster")
end
local session = isvalid(map) and map:GetComponent("script.BattleSession") or nil

if STEP == "CLIENT_SETUP" or STEP == "CLIENT_CLEANUP" then
    assert(Environment:IsMakerPlay() and isvalid(session) and isvalid(_UserService.LocalPlayer)
        and _UserService.LocalPlayer.CurrentMap == map, "run in the template client")
    -- This authored mode flag does not sync; only the probe uses template as a matched battlefield.
    session.RequireMatchedFormations = STEP == "CLIENT_SETUP"
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    log(tag .. STEP .. " PASS")
    return
end
if STEP == "CLIENT_CONFIRM" then
    -- The left click's own path after its screen-to-world step: confirm the aimed slot at an exact shown point and send it as the click does.
    -- Press 3 first; the adapter logs CONFIRM for slot 3 only if aim accepts this point.
    _PlayerSkillInput:ConfirmWorldPoint(Vector2(CONFIRM_X, CONFIRM_Y), false)
    log(tag .. string.format("CLIENT_CONFIRM shown=%.3f,%.3f (see PlayerSkillInput CONFIRM for the sent field point)", CONFIRM_X, CONFIRM_Y))
    return
end
if STEP == "CLIENT_VIEW" then
    -- Every living unit's visual stands where this viewer should see its synced field position: as is from the home side, mirrored about x = 0.5 from the away side.
    local view = map:GetComponent("script.BattleView")
    assert(isvalid(view), "run SERVER_VIEWS first")
    local faction = view:GetLocalFaction()
    local failures, count = 0, 0
    for _, unit in ipairs(map:GetChildComponentsByTypeName("script.BattleUnit", true)) do
        local source = unit.Entity
        if not unit.IsDead and string.sub(source.Name, 1, 1) == "K" then
            local visual = view:GetVisual(source)
            local field = source.TransformComponent.WorldPosition
            local shownX = faction == "ENEMY" and _FormationMapLayout:MirrorX(field.x) or field.x
            local ok = isvalid(visual) and math.abs(visual.TransformComponent.WorldPosition.x - shownX) < 0.02
                and math.abs(visual.TransformComponent.WorldPosition.y - field.y) < 0.02
            count = count + 1
            if not ok then failures = failures + 1 end
            log(tag .. string.format("VIEW %s faction=%s field=%.3f,%.3f shown=%s %s", source.Name, faction, field.x, field.y,
                isvalid(visual) and string.format("%.3f,%.3f", visual.TransformComponent.WorldPosition.x, visual.TransformComponent.WorldPosition.y) or "none",
                ok and "ok" or "WRONG"))
        end
    end
    if failures == 0 and count > 0 and faction ~= "" then log(tag .. "CLIENT_VIEW PASS faction=" .. faction .. " units=" .. tostring(count))
    else log_error(tag .. "CLIENT_VIEW FAIL faction=" .. faction .. " units=" .. tostring(count) .. " wrong=" .. tostring(failures)) end
    return
end
if STEP == "SERVER_VIEWS" then
    -- The mirrored unit visuals and effects of a real battlefield; the component is copied to the client.
    if not isvalid(map:GetComponent("script.BattleView")) then map:AddComponent("script.BattleView") end
    log(tag .. "SERVER_VIEWS PASS")
    return
end

local ownsClock, ownsScene, saved, restoreTile = false, false, nil, nil
local function quiet(hp, extra)
    local overrides = { MoveSpeed = 0, AttackDamageMin = 0, AttackDamageMax = 0, MaxHp = hp or 200 }
    for key, value in pairs(extra or {}) do overrides[key] = value end
    return overrides
end
local function row(name, x, y, overrides)
    return { monsterId = "monster_warrior", name = name, position = Vector3(x, y, 0), overrides = overrides or quiet() }
end
local function entityOf(name)
    local entity = _EntityService:GetEntityByPath("/maps/template/" .. name)
    assert(isvalid(entity), name .. " not spawned")
    return entity, entity:GetComponent("script.BattleUnit")
end
local function position(name) local p = entityOf(name).TransformComponent.WorldPosition return { x = p.x, y = p.y } end
-- The local player is the side given; its enemies are the other side's rows.
local function prepare(players, enemies, side, key)
    assert(Environment:IsMakerPlay() and isvalid(session) and not session.RequireMatchedFormations, "fresh Play on template required")
    local profile = ""
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if isvalid(user) and user.CurrentMap == map then
            assert(profile == "", "use one local player in template")
            profile = user.PlayerComponent.ProfileCode
        end
    end
    assert(profile ~= "", "put the local player in template before running")
    saved = { key = session.MatchKey, home = session.HomeProfile, away = session.AwayProfile }
    assert(session:BeginManualSimulation(), "cannot acquire the clock for setup; wait a second after the teleport and retry")
    ownsClock, ownsScene = true, true
    assert(session:PrepareBattleForTest(players, enemies), "cannot prepare the scene")
    session.RequireMatchedFormations = true
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    session.MatchKey = key
    if side == "HOME" then session.HomeProfile, session.AwayProfile = profile, key .. "-away"
    else session.HomeProfile, session.AwayProfile = key .. "-home", profile end
    assert(session:LoadPlayerSkills()
        and session._T.skillCaster:BindSide("PLAYER", session.HomeProfile, nil)
        and session._T.skillCaster:BindSide("ENEMY", session.AwayProfile, nil) and session:TryStartBattle(), "cannot start the battle")
    session:EndManualSimulation()
    ownsClock = false
end
-- A wall cell raised for the scene, of the ground's own wall tile, and put back afterwards.
local function raiseWall(cellX, cellY)
    local tiles = session:GetRectTileMapComponent()
    local wall, ground = tiles:GetTile(9, 0), tiles:GetTile(cellX, cellY)
    assert(wall ~= nil and wall.IsCollidable and ground ~= nil and not ground.IsCollidable, "the ground's wall column and an open cell")
    local groundName = ground.Name
    tiles:SetTile(wall.Name, cellX, cellY)
    restoreTile = function() tiles:SetTile(groundName, cellX, cellY) end
    assert(session.Entity:GetComponent("script.PlayerSkillCaster"):CheckSkillPoint(cellX + 0.5, cellY + 0.5) == "BLOCKED", "the raised cell is an obstacle to the field's own rule")
end
-- Wait for the cast to land on every watched unit, then for the push to play out; the start and end of every named unit.
local function land(watched, names, hint, onFrame)
    local started = _UtilLogic.ServerElapsedSeconds
    local starts, hp = {}, {}
    for _, name in ipairs(names) do starts[name] = position(name) end
    for _, name in ipairs(watched) do
        local _, unit = entityOf(name)
        hp[name] = unit.Hp
    end
    log(tag .. "READY " .. hint)
    local hitAt = nil
    repeat
        local elapsed = _UtilLogic.ServerElapsedSeconds - started
        if onFrame ~= nil then onFrame(elapsed, hitAt) end
        if hitAt == nil then
            local all = true
            for _, name in ipairs(watched) do
                local _, unit = entityOf(name)
                if unit.Hp == hp[name] and not unit.IsDead then all = false end
            end
            if all then
                hitAt = elapsed
                log(tag .. string.format("HIT t=%.3f", elapsed))
            end
        elseif elapsed > hitAt + 0.6 then
            break
        end
        assert(elapsed < 25, "timed out waiting for the cast")
        wait(0.01)
    until false
    local result = {}
    for _, name in ipairs(names) do
        local entity, unit = entityOf(name)
        local now = position(name)
        result[name] = { start = starts[name], finish = now, dx = now.x - starts[name].x, dy = now.y - starts[name].y, hp = unit.Hp, dead = unit.IsDead }
        log(tag .. string.format("UNIT %s hp=%d dead=%s from=%.3f,%.3f to=%.3f,%.3f push=%.3f,%.3f |%.3f|", name, unit.Hp, tostring(unit.IsDead),
            starts[name].x, starts[name].y, now.x, now.y, now.x - starts[name].x, now.y - starts[name].y,
            math.sqrt((now.x - starts[name].x) ^ 2 + (now.y - starts[name].y) ^ 2)))
    end
    return result
end
local function pushed(r, name, dx, dy, tolerance, label)
    local p = r[name]
    assert(p.hp == 185 and not p.dead, name .. " takes the fixed 15 and lives: hp=" .. tostring(p.hp))
    assert(math.abs(p.dx - dx) <= tolerance and math.abs(p.dy - dy) <= tolerance,
        string.format("%s: %s, expected %.3f,%.3f got %.3f,%.3f", name, label, dx, dy, p.dx, p.dy))
end
local function unmoved(r, name, label)
    assert(math.abs(r[name].dx) < 0.02 and math.abs(r[name].dy) < 0.02, name .. ": " .. label)
end
-- Hold the settled field for the client to look at from the player's own side, then from the other side.
local function hold(names)
    local parts = {}
    for _, name in ipairs(names) do
        local p = position(name)
        table.insert(parts, string.format("%s=%.3f,%.3f", name, p.x, p.y))
    end
    log(tag .. "SETTLED " .. table.concat(parts, " "))
    wait(3)
    session.HomeProfile, session.AwayProfile = session.AwayProfile, session.HomeProfile
    log(tag .. "FLIPPED")
    wait(3)
end

local ok, detail = pcall(function()
    if STEP == "SERVER_GEOMETRY" then
        -- Off the centre on either side, on a slant, a unit the damage kills, and one outside the circle.
        local names = { "KEast", "KWest", "KSlant", "KFragile", "KOutside" }
        prepare({ row("KAnchor", -6, -3, quiet(1000)) },
            { row("KEast", 2.6, 0), row("KWest", 1.4, 0), row("KSlant", 2.6, 0.8), row("KFragile", 2, -0.7, quiet(15)), row("KOutside", 2, -2.2) }, "HOME", "knock-140-geometry")
        local r = land({ "KEast", "KWest", "KSlant", "KFragile" }, names, "press 3 and click the field at 2,0")
        pushed(r, "KEast", 0.8, 0, 0.03, "pushed right, straight out")
        pushed(r, "KWest", -0.8, 0, 0.03, "pushed left, straight out: the centre decides, not the team")
        pushed(r, "KSlant", 0.48, 0.64, 0.04, "pushed along its 3-4-5 slant")
        assert(r.KFragile.dead, "the fixed damage kills the fragile one")
        unmoved(r, "KFragile", "a unit the damage killed is not pushed")
        assert(r.KOutside.hp == 200, "the one outside the circle is not struck")
        unmoved(r, "KOutside", "nor moved")
        hold({ "KEast", "KWest", "KSlant", "KOutside" })
    elseif STEP == "SERVER_CENTRE_HOME" or STEP == "SERVER_CENTRE_AWAY" then
        -- A unit exactly on the centre goes toward its own team's opening side: the away team's (right) for the home caster's enemy, the home team's (left) for the away caster's.
        local home = STEP == "SERVER_CENTRE_HOME"
        if home then
            prepare({ row("KAnchor", -6, -3, quiet(1000)) }, { row("KCentre", 2, 0.5) }, "HOME", "knock-140-centre-home")
        else
            prepare({ row("KCentre", -2, 0.5) }, { row("KAnchor", 6, -3, quiet(1000)) }, "AWAY", "knock-140-centre-away")
        end
        local r = land({ "KCentre" }, { "KCentre" }, home and "press 3, then CLIENT_CONFIRM at shown 2,0.5" or "press 3, then CLIENT_CONFIRM at shown 3,0.5")
        pushed(r, "KCentre", home and 0.8 or -0.8, 0, 0.02, home and "on the centre, to the away team's side" or "on the centre, to the home team's side")
        hold({ "KCentre" })
    elseif STEP == "SERVER_OBSTACLE_PATH" then
        -- An obstacle on the way out stops the push before it; the damage is not blocked.
        prepare({ row("KAnchor", -6, -3, quiet(1000)) }, { row("KShort", 2.4, 0.5) }, "HOME", "knock-140-path")
        raiseWall(3, 0)
        local r = land({ "KShort" }, { "KShort" }, "press 3 and click the field at 1.5,0.5 (the cell x 3..4, y 0..1 is a wall now)")
        local p = r.KShort
        assert(p.hp == 185, "the fixed 15 lands in front of the obstacle")
        assert(p.dx > 0.05 and p.finish.x < 3 and math.abs(p.dy) < 0.03, "pushed toward the obstacle, stopping before it: x=" .. tostring(p.finish.x))
        hold({ "KShort" })
    elseif STEP == "SERVER_OBSTACLE_BETWEEN" then
        -- An obstacle between the centre and an enemy in the circle shields it from nothing; its own way out is free.
        prepare({ row("KAnchor", -6, -3, quiet(1000)) }, { row("KBeyond", 4.05, 0.5) }, "HOME", "knock-140-between")
        raiseWall(3, 0)
        assert(session.Entity:GetComponent("script.PlayerSkillCaster"):CheckSkillPoint(2.9, 0.5) == "", "the centre is open ground beside the obstacle")
        local r = land({ "KBeyond" }, { "KBeyond" }, "press 3 and click the field at 2.9,0.5 (the cell x 3..4, y 0..1 is a wall now)")
        pushed(r, "KBeyond", 0.8, 0, 0.05, "struck through the obstacle and pushed the whole way out")
        hold({ "KBeyond" })
    elseif STEP == "SERVER_EDGE" then
        -- By the corner of the ground (the wall column x 9, the wall row y 5): the circle reaches over both walls from a legal centre; nobody goes into a wall.
        assert(session.Entity:GetComponent("script.PlayerSkillCaster"):CheckSkillPoint(8.3, 4.3) == "", "a centre by the corner is legal")
        local names = { "KSide", "KTop", "KCorner" }
        prepare({ row("KAnchor", -6, -3, quiet(1000)) }, { row("KSide", 8.8, 4.3), row("KTop", 8.3, 4.8), row("KCorner", 8.7, 4.7) }, "HOME", "knock-140-edge")
        local r = land(names, names, "press 3 and click the field at 8.3,4.3")
        for _, name in ipairs(names) do assert(r[name].hp == 185, name .. " takes the fixed 15") end
        assert(r.KSide.dx > 0.02 and r.KSide.finish.x < 9 and math.abs(r.KSide.dy) < 0.03, "the one by the side wall is pushed to it, not into it")
        assert(r.KTop.dy > 0.02 and r.KTop.finish.y < 5 and math.abs(r.KTop.dx) < 0.03, "the one below the top wall is pushed to it, not into it")
        assert(r.KCorner.dx > 0.02 and r.KCorner.dy > 0.02 and r.KCorner.finish.x < 9 and r.KCorner.finish.y < 5, "the one in the corner is pushed into neither wall")
        hold(names)
    elseif STEP == "SERVER_POISE" then
        -- A warrior in its strike takes the damage and is not moved; the idle one beside it is pushed by the same cast.
        prepare({ row("KGuard", 3, 0, quiet(1000)) },
            { row("KStriker", 3.6, 0, { MoveSpeed = 0.3, AttackIntervalSeconds = 4, AttackDamageMin = 1, AttackDamageMax = 1, MaxHp = 200 }), row("KBystander", 4.3, 0.8) }, "HOME", "knock-140-poise")
        local striker, strikerUnit = entityOf("KStriker")
        local serial, poisedAtHit, windup, fixedX = strikerUnit.AttackSerial, nil, nil, nil
        local r = land({ "KStriker", "KBystander" }, { "KStriker", "KBystander" }, "press 3 and click the field at 3.9,0.3 right after WINDUP", function(elapsed, hitAt)
            if windup == nil and strikerUnit.AttackSerial ~= serial then
                windup = elapsed
                fixedX = striker.TransformComponent.WorldPosition.x
                log(tag .. string.format("WINDUP t=%.3f poise=%s duration=%.3f", elapsed, tostring(strikerUnit.AttackPoiseActive), strikerUnit.AttackAnimationDuration))
            end
            if poisedAtHit == nil and strikerUnit.Hp ~= 200 then poisedAtHit = strikerUnit.AttackPoiseActive end
        end)
        assert(windup ~= nil and poisedAtHit == true, "retry: land the cast while the striker is still in its strike (WINDUP plus its animation)")
        local p = r.KStriker
        assert(p.hp == 185 and math.abs(striker.TransformComponent.WorldPosition.x - fixedX) < 0.02 and math.abs(p.dy) < 0.02, "the striker takes the fixed 15 and stays where it struck from")
        pushed(r, "KBystander", 0.50, 0.62, 0.05, "the idle one beside it is pushed out along its slant")
        wait(1.2)
        assert(math.abs(striker.TransformComponent.WorldPosition.x - fixedX) < 0.02, "nor is the striker moved once its strike ends")
        hold({ "KStriker", "KBystander" })
    else
        error("unknown probe step " .. STEP)
    end
end)

if restoreTile ~= nil then restoreTile() end
if ownsClock then session:EndManualSimulation() end
if ownsScene then
    session.Phase = "DEPLOYMENT" -- Leave BATTLE before removing both sides, so no draw can settle.
    session.RequireMatchedFormations = false
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    session.MatchKey, session.HomeProfile, session.AwayProfile = saved.key, saved.home, saved.away
    session:ResetRosterState()
end
if ok then log(tag .. STEP .. " PASS") else log_error(tag .. STEP .. " FAIL " .. tostring(detail)) end
