-- Maker-only #138 acceptance. Fresh Play, local player in template. Run CLIENT_SETUP in client, SERVER in server_main,
-- then CLIENT_CLEANUP in client. Import the separate server-only fixture dataset before Play; see tests/README.md.
local STEP = "SERVER"
local tag = "[VRF][Slow138] "
local map = _EntityService:GetEntityByPath("/maps/template")
if STEP:sub(1, 6) == "SERVER" and isvalid(map) and not isvalid(map:GetComponent("script.PlayerSkillCaster")) then
    map:AddComponent("script.PlayerSkillCaster")
end
local session = isvalid(map) and map:GetComponent("script.BattleSession") or nil
if STEP == "CLIENT_SETUP" or STEP == "CLIENT_CLEANUP" then
    assert(Environment:IsMakerPlay() and isvalid(session) and isvalid(_UserService.LocalPlayer)
        and _UserService.LocalPlayer.CurrentMap == map, "run in the template client")
    -- This authored mode flag does not sync; only the fixture uses template as a matched battlefield.
    session.RequireMatchedFormations = STEP == "CLIENT_SETUP"
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    log(tag .. STEP .. " PASS")
    return
end
assert(STEP == "SERVER", "unknown probe step")
local ownsClock, ownsScene = false, false
local saved = nil

local function row(name, x, speed)
    return { monsterId = "monster_tank", name = name, position = Vector3(x, 0, 0),
        overrides = { MoveSpeed = speed, MaxHp = 100, AttackDamageMin = 0, AttackDamageMax = 0 } }
end

local ok, detail = pcall(function()
    assert(Environment:IsMakerPlay() and isvalid(session) and not session.RequireMatchedFormations, "fresh Play on template required")
    local profile = ""
    for _, user in ipairs(_UserService.UserEntities.Values) do
        if isvalid(user) and user.CurrentMap == map then
            assert(profile == "", "use one local player in template")
            profile = user.PlayerComponent.ProfileCode
        end
    end
    assert(profile ~= "", "put the local player in template before running")
    assert(_DataService:GetTable("PlayerSkillSlowTestData") ~= nil, "import the separate fixture dataset before Play")
    saved = { dataset = session.Entity:GetComponent("script.PlayerSkillCaster").PlayerSkillDataSetName, key = session.MatchKey, home = session.HomeProfile, away = session.AwayProfile }
    assert(session:BeginManualSimulation(), "cannot acquire the clock for setup")
    ownsClock = true
    ownsScene = true
    assert(session:PrepareBattleForTest({ row("SlowAnchor", -7, 0) }, { row("SlowRunner", 7, 0.4) }), "cannot prepare the straight route")
    local runner = _EntityService:GetEntityByPath("/maps/template/SlowRunner")
    assert(isvalid(runner), "runner not spawned")
    local unit = runner:GetComponent("script.BattleUnit")
    assert(isvalid(unit) and unit.Hp == 100, "baseline runner HP")
    session.RequireMatchedFormations = true
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    session.MatchKey, session.HomeProfile, session.AwayProfile = "slow-138", profile, "slow-138-away"
    session.Entity:GetComponent("script.PlayerSkillCaster").PlayerSkillDataSetName = "PlayerSkillSlowTestData"
    assert(session:LoadPlayerSkills()
        and session._T.skillCaster:BindSide("PLAYER", session.HomeProfile, nil)
        and session._T.skillCaster:BindSide("ENEMY", session.AwayProfile, nil) and session:TryStartBattle(), "cannot start the fixture battle")
    session:EndManualSimulation()
    ownsClock = false

    local started = _UtilLogic.ServerElapsedSeconds
    local samples, hitTimes = {}, {}
    local hp, ready = 100, false
    repeat
        assert(isvalid(runner) and isvalid(unit), "runner was removed during measurement")
        local elapsed = _UtilLogic.ServerElapsedSeconds - started
        local position = runner.TransformComponent.WorldPosition
        assert(session:IsBattleActive() and unit:IsAlive() and math.abs(position.y) < 0.05, "runner must stay alive on the same straight lane")
        table.insert(samples, { time = elapsed, x = position.x })
        if unit.Hp ~= hp then
            assert(unit.Hp == hp - 10 and #hitTimes < 2, "each cast must hit the runner once for 10")
            hp = unit.Hp
            table.insert(hitTimes, elapsed)
            log(tag .. string.format("HIT %d t=%.3f hp=%d x=%.3f", #hitTimes, elapsed, hp, position.x))
        end
        if elapsed >= 1.25 and not ready then
            ready = true
            log(tag .. "READY aim at the runner and cast twice about 1.5 seconds apart")
        end
        if #hitTimes == 2 and elapsed >= hitTimes[2] + 3.80 then break end
        assert(elapsed < 26, "timed out waiting for two hits or recovery")
        wait(0.01)
    until false
    local first, second = hitTimes[1], hitTimes[2]
    assert(first > 1.15 and second - first >= 1.10 and second - first <= 2.10, "retry: cast after READY and land the second hit 1.10–2.10 s after the first")

    local function xAt(time)
        for i = 2, #samples do
            local a, b = samples[i - 1], samples[i]
            if a.time <= time and b.time >= time and b.time > a.time then
                assert(b.time - a.time < 0.12, "stalled frames at measurement boundary; retry")
                return a.x + (b.x - a.x) * ((time - a.time) / (b.time - a.time))
            end
        end
        error("no frame samples at " .. tostring(time))
    end
    local function compare(label, t, expected, window)
        local baseline = xAt(0.55) - xAt(0.55 + window)
        assert(baseline / window > 0.24, "runner did not move normally during baseline")
        local distance = xAt(t) - xAt(t + window)
        local ratio = distance / baseline
        log(tag .. string.format("%s t=%.3f dt=%.3f dx=%.3f baseline=%.3f ratio=%.3f", label, t, window, distance, baseline, ratio))
        assert(math.abs(ratio - expected) < 0.10, label .. " displacement ratio should be " .. tostring(expected))
    end
    compare("FIRST", first + 0.45, 0.70, 0.5)
    -- Start each post-hit window after the ordinary 0.2 s hit stop.
    compare("OVERLAP", second + 0.35, 0.70, 0.5)
    compare("PAST_FIRST_EXPIRY", first + 3.12, 0.70, 0.5)
    compare("BEFORE_SECOND_EXPIRY", second + 2.60, 0.70, 0.34)
    compare("PAST_SECOND_EXPIRY", second + 3.12, 1.00, 0.5)
end)

if ownsClock then session:EndManualSimulation() end
if ownsScene then
    session.Phase = "DEPLOYMENT" -- Leave BATTLE before removing both sides, so no draw can settle.
    session.RequireMatchedFormations = false
    session._T.policy = nil -- Template fixture changes the otherwise immutable map mode.
    session.Entity:GetComponent("script.PlayerSkillCaster").PlayerSkillDataSetName = saved.dataset
    session.MatchKey, session.HomeProfile, session.AwayProfile = saved.key, saved.home, saved.away
    session:ResetRosterState()
end
if ok then log(tag .. "PASS") else log_error(tag .. "FAIL " .. tostring(detail)) end
