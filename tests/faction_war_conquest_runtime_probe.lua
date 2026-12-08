-- #107 rules probe. Run in Maker's server_main after refresh and a fresh Play; no virtual player is needed.
-- Uses an isolated global storage name only. Keep every real player in formationlobby: a flip sweeps the town it took.
-- Final line: [VRF][FactionWarConquest] PROBE PASS (or FAIL <reason>).
-- Covers: flip + refill at zero, repeat result, guard flip, capital invariants, who lands where, and the board the
-- NPC / gate / front line read after a flip (AC1, AC3, AC4 rules). The matching two-player scene is
-- faction_war_conquest_e2e_runtime_probe.lua.
-- Review fixes covered here without a player: Vacate keeps a matched ticket (C4) and retries the passing ticket states a bounded number
-- of times (C3), on tickets planted under made-up user ids; the full strength is one constant (S7).
local STORAGE = "CountryWarProbe107V1"
local original = _FactionWarTownDocument.TownStorageName
local vacatePause = _MatchFlow.VacateRetrySeconds
local plantedTickets = { "probe-vacate-SAVING", "probe-vacate-COMMITTING", "probe-vacate-TRANSFER", "probe-vacate-IN_ROOM", "probe-vacate-early", "probe-vacate-stuck", "probe-vacate-cancelling", "probe-vacate-none" }
local function await(predicate, tries)
    for _ = 1, tries or 100 do if predicate() then return true end wait(0.1) end
    return false
end
local function read()
    local result, done = nil, false
    _FactionWarTownDocument:Read(function(towns) result, done = towns, true end)
    assert(await(function() return done end), "town read answered")
    return result
end
local function write(towns)
    local saved = false
    _FactionWarTownDocument:WriteTowns(towns, function(ok) saved = ok end)
    assert(await(function() return saved end), "town write confirmed")
end
local function seed(owners, strengths, settled)
    local towns = _FactionWarTownDocument:InitialTowns()
    for id, owner in pairs(owners or {}) do towns[id].owner = owner end
    for id, strength in pairs(strengths or {}) do towns[id].strength = strength end
    -- The engine's JSONEncode rejects an empty table, so an empty history is stored as no field at all.
    if settled ~= nil and #settled > 0 then towns.settled = settled end
    write(towns)
end
local function settle(matchKey, home, away, homeResult, kind)
    local status, detail, outcome, done = nil, nil, nil, false
    _FactionWarAttack:Settle(matchKey, home, away, homeResult, kind or "HUMAN", function(s, d, o) status, detail, outcome, done = s, d, o, true end)
    assert(await(function() return done end, 80), "settlement completed " .. matchKey)
    return status, detail, outcome
end
local function names(list) local out = {} for _, o in ipairs(list) do table.insert(out, o.town) end return table.concat(out, ",") end

local ok, reason = pcall(function()
    local war, attack = _FactionWar, _FactionWarAttack

    -- Pure rules: capital, landing, passage.
    assert(_FactionWarTownDocument:CapitalOf("A") == "nanzih" and _FactionWarTownDocument:CapitalOf("B") == "yancheng" and _FactionWarTownDocument:CapitalOf("") == "", "capital of each faction")
    local board = _FactionWarTownDocument:InitialTowns()
    board.gushan.owner = "A"
    assert(_FactionWarTownDocument:Landing("A", "gushan", board) == "gushan", "a faction lands in a town it owns")
    assert(_FactionWarTownDocument:Landing("B", "gushan", board) == "yancheng", "a faction that lost the town lands in its capital")
    assert(_FactionWarTownDocument:Landing("A", "yancheng", board) == "nanzih", "an enemy capital is never a landing")
    assert(_FactionWarTownDocument:Landing("B", "nowhere", board) == "yancheng" and _FactionWarTownDocument:Landing("B", "gushan", nil) == "yancheng", "unknown town or no table falls back to the capital")
    assert(_FactionWarTownDocument:CanPass("A", "zuoying", "gushan", board) and not _FactionWarTownDocument:CanPass("B", "gushan", "zuoying", board), "a gate needs both towns to be the traveller's")

    -- AC3 board after Gushan turns red: front line for new players, gate and NPC options follow the new owner.
    assert(war:FindFrontline("A", board) == "gushan", "a new red player lands in Gushan")
    assert(war:FindFrontline("B", board) == "yancheng", "a new blue player lands in Yancheng (the capital faces Gushan)")
    assert(names(attack:Targets("gushan", "A", board)) == "yancheng" and attack:Targets("gushan", "A", board)[1].capital == true, "red at Gushan can only pick the blue capital")
    assert(names(attack:Targets("zuoying", "A", board)) == "", "Zuoying no longer borders an enemy")
    assert(names(attack:Targets("yancheng", "B", board)) == "gushan" and attack:Targets("yancheng", "B", board)[1].capital == false, "blue at its capital can pick Gushan")
    assert(names(attack:Targets("gushan", "B", board)) == "", "a town the faction lost offers nothing")
    assert(attack:CanTarget("yancheng", "gushan", "B", board) and attack:CanTarget("gushan", "yancheng", "A", board), "blue with only Yancheng and red at Gushan pick each other")

    assert(_FactionWarTownDocument.FullStrength == 100 and _FactionWarTownDocument:InitialTowns().gushan.strength == _FactionWarTownDocument.FullStrength, "one constant for the full strength, used by the initial board")

    -- C4 + C3: Vacate on planted tickets. The ids are made up, so no player, queue or storage is involved; the retry pause is shortened and restored at the end.
    local flow = _MatchFlow
    flow.VacateRetrySeconds = 0.2
    local function vacate(userId)
        local started = DateTime.UtcNow.Elapsed
        local released = flow:Vacate(userId)
        return released, DateTime.UtcNow.Elapsed - started
    end
    -- C4: a matched ticket (SAVING onward) is held at once: it is neither cancelled nor retried.
    for _, state in ipairs({ "SAVING", "COMMITTING", "TRANSFER", "IN_ROOM" }) do
        local userId = "probe-vacate-" .. state
        flow:PlayerFlow(userId).phase = { handoff = { data = { state = state } } }
        local released, elapsed = vacate(userId)
        assert(released == false and elapsed < 150, state .. " is a match and is held at once, got " .. tostring(released) .. " after " .. tostring(elapsed) .. " ms")
        assert(flow:PlayerFlow(userId).phase ~= nil, "the " .. state .. " ticket was left alone")
        flow:PlayerFlow(userId).phase = nil
    end
    assert(flow:IsWaiting({ data = { state = "QUEUED" } }) and flow:IsWaiting({ data = { state = "RENEWING" } }) and flow:IsWaiting({ data = { state = "QUEUE_ERROR" } }), "a ticket that has not found an opponent is waiting")
    assert(not flow:IsWaiting({ data = { state = "SAVING" } }), "SAVING is the first matched state")
    -- C3: a reservation that has not filled in yet (data is nil) is a passing state: Vacate waits for it and reports the player free once the ticket is gone.
    flow:PlayerFlow("probe-vacate-early").phase = { handoff = {} }
    _TimerService:SetTimerOnce(function() flow:PlayerFlow("probe-vacate-early").phase = nil end, 0.5)
    local released, elapsed = vacate("probe-vacate-early")
    assert(released == true and elapsed >= 300, "an unfilled reservation that goes away is waited for, got " .. tostring(released) .. " after " .. tostring(elapsed) .. " ms")
    -- ... and a ticket that never settles is given up on after a bounded number of tries.
    flow:PlayerFlow("probe-vacate-stuck").phase = { handoff = {} }
    released, elapsed = vacate("probe-vacate-stuck")
    assert(released == false, "a ticket that never settles is given up on")
    assert(elapsed >= (flow.VacateAttempts - 1) * 200 - 50 and elapsed < flow.VacateAttempts * 2000, "after about attempts-1 pauses, got " .. tostring(elapsed) .. " ms")
    flow:PlayerFlow("probe-vacate-stuck").phase = nil
    -- C3: a cancellation another caller is running is not joined; once it has finished the ticket is gone and the player is free.
    flow:PlayerFlow("probe-vacate-cancelling").phase = { handoff = { data = { state = "QUEUED" } }, cancelling = true }
    _TimerService:SetTimerOnce(function() flow:PlayerFlow("probe-vacate-cancelling").phase = nil end, 0.5)
    assert(vacate("probe-vacate-cancelling") == true, "a cancellation in flight is waited out")
    assert(vacate("probe-vacate-none") == true, "no ticket: free to go")
    log("[VRF][FactionWarConquest] vacate ok")

    _FactionWarTownDocument.TownStorageName = STORAGE

    -- AC1: a human win over a 20-strength town flips it at once and refills it to 100.
    seed({}, { gushan = 20 })
    local status, strength, outcome = settle("c107-m1", "zuoying", "gushan", "WIN")
    assert(status == "SAVED" and strength == 100, "flip reports the refilled strength, got " .. tostring(status) .. "/" .. tostring(strength))
    assert(outcome.flipped == true and outcome.owner == "A" and outcome.winner == "zuoying" and outcome.loser == "gushan" and outcome.amount == 20, "outcome names the capture")
    local towns = read()
    assert(towns.gushan.owner == "A" and towns.gushan.strength == 100, "stored Gushan is red with 100")
    assert(towns.zuoying.owner == "A" and towns.zuoying.strength == 100 and towns.nanzih.strength == 100 and towns.yancheng.owner == "B" and towns.yancheng.strength == 100, "nothing else moved")
    assert(towns.settled[1].k == "c107-m1" and towns.settled[1].o == "A" and towns.settled[1].s == 100, "the settled record keeps what the match did")
    -- A repeat of the same result changes nothing and answers the same capture.
    status, strength, outcome = settle("c107-m1", "zuoying", "gushan", "WIN")
    assert(status == "DUPLICATE" and outcome.flipped == true and outcome.owner == "A" and outcome.strength == 100, "a repeat is DUPLICATE and still reports the capture")
    towns = read()
    assert(towns.gushan.strength == 100 and #towns.settled == 1, "the repeat wrote nothing new")
    assert(_FactionWarLanding._T.outcomes["c107-m1"].flipped == true, "the room remembers the outcome for the returning players")

    -- Winning from 40 leaves 20 and does not flip; the next win then does.
    seed({}, { gushan = 40 })
    status, strength, outcome = settle("c107-m2", "zuoying", "gushan", "WIN")
    assert(status == "SAVED" and strength == 20 and outcome.flipped == false and outcome.owner == "", "40 -> 20 is no capture")
    assert(read().gushan.owner == "B", "still blue at 20")
    status, strength, outcome = settle("c107-m3", "gushan", "zuoying", "LOSE")
    assert(status == "SAVED" and strength == 100 and outcome.flipped == true and outcome.owner == "A", "a blue home loss (red won) takes the town at 20")

    -- A guard win from 10 also captures; a guard win at 20 only takes 10.
    seed({}, { gushan = 10 })
    status, strength, outcome = settle("c107-g1", "zuoying", "gushan", "WIN", "GUARD")
    assert(status == "SAVED" and strength == 100 and outcome.flipped and outcome.winner == "zuoying", "guard win from 10 takes the town")
    seed({}, { gushan = 20 })
    status, strength, outcome = settle("c107-g2", "zuoying", "gushan", "WIN", "GUARD")
    assert(status == "SAVED" and strength == 10 and not outcome.flipped, "guard win from 20 leaves 10")
    assert(settle("c107-g3", "zuoying", "gushan", "LOSE", "GUARD") == "NO_CHANGE" and read().gushan.strength == 10, "losing to the guard changes nothing")

    -- AC4 on the flipped board: blue (only Yancheng left) wins -> Gushan -20; red wins at Yancheng -> nothing.
    seed({ gushan = "A" }, {}, {})
    status, strength, outcome = settle("c107-b1", "yancheng", "gushan", "WIN")
    assert(status == "SAVED" and strength == 80 and not outcome.flipped, "blue human win takes 20 from Gushan")
    status, strength, outcome = settle("c107-b2", "gushan", "yancheng", "WIN")
    assert(status == "NO_CHANGE" and outcome.flipped == false, "red winning over the capital changes nothing")
    assert(settle("c107-b3", "gushan", "yancheng", "WIN", "GUARD") == "NO_CHANGE", "beating the capital guard changes nothing either")
    towns = read()
    assert(towns.yancheng.owner == "B" and towns.yancheng.strength == 100 and towns.nanzih.owner == "A" and towns.nanzih.strength == 100, "capitals keep owner and strength")
    assert(towns.gushan.owner == "A" and towns.gushan.strength == 80, "Gushan took exactly one 20")
    -- Capture back from the capital's side: 80 -> 60 -> 40 -> 20 -> flip, one human win each.
    for index = 1, 3 do assert(settle("c107-back" .. index, "yancheng", "gushan", "WIN") == "SAVED", "counter-attack " .. index) end
    assert(read().gushan.strength == 20 and read().gushan.owner == "A", "Gushan is down to 20")
    status, strength, outcome = settle("c107-back4", "yancheng", "gushan", "WIN")
    assert(status == "SAVED" and strength == 100 and outcome.flipped and outcome.owner == "B" and read().gushan.owner == "B", "blue takes Gushan back from its capital")

    -- Legacy documents (bare match keys) are still understood and kept, and the whole list stays small.
    seed({}, { gushan = 20 }, { "legacy-1" })
    status, strength, outcome = settle("legacy-1", "zuoying", "gushan", "WIN")
    assert(status == "DUPLICATE" and outcome.flipped == false, "a legacy key still dedupes")
    assert(settle("c107-new", "zuoying", "gushan", "WIN") == "SAVED", "a new result appends to a legacy list")
    towns = read()
    assert(towns.settled[1] == "legacy-1" and towns.settled[2].k == "c107-new", "legacy entries stay as they were")
    -- 24 stored results: the history stays capped and the document stays under one storage credit (4000 bytes).
    seed({}, {}, {})
    for index = 1, 24 do
        assert(settle("c107-size" .. index .. "-" .. _UtilLogic:NewGuid(), "zuoying", "gushan", "WIN") == "SAVED", "result " .. index .. " stored")
        -- Put the town back to full strength so the loop never captures it; the history list is kept as it is.
        local current = read()
        current.gushan.strength = 100
        write(current)
    end
    towns = read()
    local bytes = #_HttpService:JSONEncode(towns)
    assert(#towns.settled == _FactionWarTownDocument.SettledHistory, "the history is capped at " .. tostring(_FactionWarTownDocument.SettledHistory) .. ", got " .. tostring(#towns.settled))
    assert(bytes < 4000, "the town document stays under one storage credit, bytes=" .. tostring(bytes))
    log("[VRF][FactionWarConquest] document bytes=" .. tostring(bytes) .. " settled=" .. tostring(#towns.settled))
end)

_FactionWarTownDocument.TownStorageName = original
_MatchFlow.VacateRetrySeconds = vacatePause
for _, userId in ipairs(plantedTickets) do _MatchFlow:PlayerFlow(userId).phase = nil end
_DataStorageService:DeleteGlobalDataStorageAndWait(STORAGE)
if ok then log("[VRF][FactionWarConquest] PROBE PASS") else log_error("[VRF][FactionWarConquest] PROBE FAIL " .. tostring(reason)) end
