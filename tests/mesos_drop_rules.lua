-- Offline behavior checks for battlefield mesos drop animation rules (#162).
local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

isvalid = function(v) return v ~= nil end
log = function() end
log_warning = function() end
log_error = function() end

-- Slice 1: tier RUID lookup covers all 5 tiers and rejects non-positive / nil / NaN values.
check(_PlayerEconomyRules:DropAnimationRUID(nil) == "", "nil amount has no drop clip")
check(_PlayerEconomyRules:DropAnimationRUID(0) == "", "0 amount has no drop clip")
check(_PlayerEconomyRules:DropAnimationRUID(-5) == "", "negative amount has no drop clip")
check(_PlayerEconomyRules:DropAnimationRUID(0 / 0) == "", "NaN amount has no drop clip")
check(_PlayerEconomyRules:DropAnimationRUID(5) == "a724200c454c4fcf878b0a3cdbb706d6", "guard kill (+5) uses copper tier")
check(_PlayerEconomyRules:DropAnimationRUID(10) == "a724200c454c4fcf878b0a3cdbb706d6", "human kill (+10) uses copper tier")
check(_PlayerEconomyRules:DropAnimationRUID(49) == "a724200c454c4fcf878b0a3cdbb706d6", "49 uses copper tier")
check(_PlayerEconomyRules:DropAnimationRUID(50) == "7b417b1a1b0b40469077a4a261b00cbf", "50 uses silver tier")
check(_PlayerEconomyRules:DropAnimationRUID(99) == "7b417b1a1b0b40469077a4a261b00cbf", "99 uses silver tier")
check(_PlayerEconomyRules:DropAnimationRUID(100) == "5c78b56b91964dcaa83c1d30b8cd3cce", "100 uses gold tier")
check(_PlayerEconomyRules:DropAnimationRUID(499) == "5c78b56b91964dcaa83c1d30b8cd3cce", "499 uses gold tier")
check(_PlayerEconomyRules:DropAnimationRUID(500) == "c3fe3ffa606f41069ce8b36278e9e7e8", "500 uses bill tier")
check(_PlayerEconomyRules:DropAnimationRUID(999) == "c3fe3ffa606f41069ce8b36278e9e7e8", "999 uses bill tier")
check(_PlayerEconomyRules:DropAnimationRUID(1000) == "f0aa7764ff5344848d59accafa2dbf6e", "1000 uses bag tier")
check(_PlayerEconomyRules:DropAnimationRUID(5000) == "f0aa7764ff5344848d59accafa2dbf6e", "5000 uses bag tier")

-- Slice 3 & 4: BattleView drop boundaries, mirroring, reward/text, tween parabola/fade/destroy, optional sound, and BattleSession trigger.
local spawned = {}
local destroyed = {}
local tweeners = {}
local sounds = {}
local serverCalls = {}

local function makeEntity(name, pos)
    local children = {}
    local entity = {
        Name = name,
        Id = name,
        CurrentMap = nil,
        TransformComponent = { WorldPosition = pos or Vector3(0, 0, 0), Position = Vector3(0, 0, 0) },
        SpriteRendererComponent = { SpriteRUID = "", Color = Color(1, 1, 1, 1) },
        GetChildByName = function(_, childName) return children[childName] end,
        Destroy = function(self) self._destroyed = true; table.insert(destroyed, self.Name) end,
    }
    local textEntity = {
        Name = "AmountText",
        TransformComponent = { Position = Vector3(0, 0.42, 0) },
        TextRendererComponent = { Text = "", FontColor = Color(1, 1, 1, 1), OutlineColor = Color(0, 0, 0, 1) },
    }
    children.AmountText = textEntity
    entity._textEntity = textEntity
    return entity
end

_SpawnService = {
    SpawnByModelId = function(_, modelId, name, pos, parent)
        local entity = makeEntity(name, pos)
        entity.CurrentMap = parent
        entity.ModelId = modelId
        table.insert(spawned, entity)
        return entity
    end,
}

_TweenLogic = {
    Ease = function(_, startValue, endValue, duration, _, t)
        return startValue + (endValue - startValue) * (t / duration) * (t / duration)
    end,
    MakeTween = function(_, fromVal, toVal, duration, easeType, callback)
        local tw = {
            fromVal = fromVal, toVal = toVal, duration = duration, easeType = easeType,
            callback = callback, AutoDestroy = true, playing = false, stopped = false,
            SetOnEndCallback = function(self, cb) self.onEnd = cb end,
            Play = function(self) self.playing = true; self.callback(self.fromVal) end,
            Stop = function(self) self.stopped = true; self.playing = false end,
            Finish = function(self)
                self.callback(self.toVal)
                self.playing = false
                if self.onEnd ~= nil then self.onEnd() end
            end,
            Step = function(self, progress) self.callback(progress) end,
        }
        table.insert(tweeners, tw)
        return tw
    end,
}

_SoundService = {
    PlaySoundAtPos = function(_, ruid, pos, listener, volume)
        table.insert(sounds, { ruid = ruid, pos = pos, listener = listener, volume = volume })
    end,
    PlaySound = function(_, ruid, volume)
        table.insert(sounds, { ruid = ruid, volume = volume })
    end,
}

_FactionWarGuard = {
    IsGuardProfile = function(_, profile) return string.sub(profile or "", 1, 6) == "guard:" end,
}

local function makeViewHarness(opts)
    spawned, destroyed, tweeners, sounds = {}, {}, {}, {}
    local session = {
        HomeProfile = opts.home or "p-home",
        AwayProfile = opts.away or "p-away",
        SessionGeneration = opts.generation or 1,
        BattleMode = function() return opts.mode or "MATCHED" end,
        UsesProjectedView = function() return opts.projected ~= false end,
        ViewerSide = function(self, player)
            if player == nil then return "" end
            if player.PlayerComponent.ProfileCode == self.HomeProfile then return "PLAYER" end
            if player.PlayerComponent.ProfileCode == self.AwayProfile then return "ENEMY" end
            return ""
        end,
    }
    local map = {
        Name = opts.mapName or "matchprobe",
        GetComponent = function(_, name)
            if name == "script.BattleSession" then return session end
            return nil
        end,
    }
    _UserService = {
        LocalPlayer = opts.localProfile ~= "" and { PlayerComponent = { ProfileCode = opts.localProfile or "p-home" } } or nil,
    }
    local view = setmetatable({ _T = {}, Entity = map }, { __index = _BattleView })
    view:OnBeginPlay()
    if opts.soundRUID ~= nil then view.MesosDropSoundRUID = opts.soundRUID end
    return view, session, map
end

-- Human match, HOME viewer: enemy death spawns copper coin +10 at unmirrored position, bounces +1.0, fades, and auto-destroys.
local homeView = makeViewHarness({ mode = "MATCHED", home = "p-home", away = "p-away", localProfile = "p-home" })
check(homeView.MesosDropDuration >= 0.8 and homeView.MesosDropDuration <= 1.0, "drop duration stays inside 0.8-1.0s")
homeView:PresentMesosDrop("Match_ENEMY_1", "ENEMY", 3.2, -1.5, 0, 1)
check(#spawned == 1, "enemy death in matched human battle spawns one drop visual")
local d1 = spawned[1]
check(d1.ModelId == "mesodropvisual", "spawns dedicated mesodropvisual model")
check(d1.SpriteRendererComponent.SpriteRUID == "a724200c454c4fcf878b0a3cdbb706d6", "human kill drop uses copper tier clip")
check(d1._textEntity.TextRendererComponent.Text == "+10", "human kill shows +10")
check(math.abs(d1.TransformComponent.WorldPosition.x - 3.2) < 0.0001 and math.abs(d1.TransformComponent.WorldPosition.y - (-1.5)) < 0.0001, "HOME viewer uses unmirrored death position")
check(#sounds == 0, "blank optional sound RUID skips audio playback safely")
check(#tweeners == 1 and tweeners[1].duration == homeView.MesosDropDuration, "drop uses one _TweenLogic tweener over full duration")

-- Peak of bounce arc at half of arcFraction should rise by +1.0 world unit (100 px).
tweeners[1]:Step(homeView.MesosDropArcFraction * 0.5)
check(math.abs(d1.TransformComponent.WorldPosition.y - (-0.5)) < 0.001, "parabola peaks at +1.0 world unit")
check(d1.SpriteRendererComponent.Color.a == 1, "opaque while bouncing")
-- Halfway through fade tail: alpha reduced, landed on ground Y, text drifted up.
tweeners[1]:Step(homeView.MesosDropArcFraction + (1 - homeView.MesosDropArcFraction) * 0.5)
check(math.abs(d1.TransformComponent.WorldPosition.y - (-1.5)) < 0.001, "lands cleanly at death Y before fading out")
check(d1.SpriteRendererComponent.Color.a < 1 and d1.SpriteRendererComponent.Color.a > 0, "coin fades smoothly during tail")
check(d1._textEntity.TextRendererComponent.FontColor.a < 1, "label fades with coin")
check(d1._textEntity.TransformComponent.Position.y > homeView.MesosDropTextBaseY, "label drifts upward during fade")
-- Finish tween: alpha hits 0, entity is destroyed automatically without calling Stop() on a completed AutoDestroy tween.
tweeners[1]:Finish()
check(tweeners[1].stopped == false, "completed AutoDestroy tween is not redundantly stopped")
check(#destroyed == 1 and destroyed[1] == d1.Name, "drop visual auto-destroys on tween completion")
check(next(homeView._T.mesosDrops) == nil, "completed drop leaves no retained reference")

-- Duplicate unitName in same generation is ignored; isolated kill after completion stays centered at scatterX = 0.
homeView:PresentMesosDrop("Match_ENEMY_1", "ENEMY", 3.2, -1.5, 0, 1)
check(#spawned == 1, "duplicate death notification for same unit in same generation is ignored")
local expectedOffsets = { 0, 0.25, -0.25, 0.5, -0.5, 0.75 }
for i = 1, 6 do
    homeView:PresentMesosDrop("Match_Batch_" .. tostring(i), "ENEMY", 3.2, -1.5, 0, 1)
    local idx = #spawned
    tweeners[idx]:Step(homeView.MesosDropArcFraction)
    check(math.abs(spawned[idx].TransformComponent.WorldPosition.x - (3.2 + expectedOffsets[i])) < 0.001,
        "concurrent drop #" .. tostring(i) .. " fans out without overlap")
end
for i = 2, #tweeners do tweeners[i]:Finish() end

-- Own monster death never spawns drop on HOME viewer.
homeView:PresentMesosDrop("Match_PLAYER_1", "PLAYER", -2.0, 0.0, 0, 1)
check(#spawned == 7, "own monster death does not play meso drop")

-- Stale generation is ignored.
homeView:PresentMesosDrop("Match_ENEMY_4", "ENEMY", 1.0, 0.0, 0, 99)
check(#spawned == 7, "stale generation death does not play meso drop")

-- Human match, AWAY viewer: HOME unit death is enemy, mirrors across x=0.5 (1 - x), and mirrors concurrent scatter.
local awayView = makeViewHarness({ mode = "MATCHED", home = "p-home", away = "p-away", localProfile = "p-away" })
awayView:PresentMesosDrop("Match_PLAYER_1", "PLAYER", -2.5, 0.75, 0, 1)
awayView:PresentMesosDrop("Match_PLAYER_2", "PLAYER", -2.5, 0.75, 0, 1)
check(#spawned == 2, "AWAY viewer plays drops when HOME monsters die")
check(spawned[1]._textEntity.TextRendererComponent.Text == "+10", "AWAY viewer sees +10 against human opponent")
check(math.abs(spawned[1].TransformComponent.WorldPosition.x - 3.5) < 0.0001 and math.abs(spawned[1].TransformComponent.WorldPosition.y - 0.75) < 0.0001, "AWAY viewer mirrors X across x=0.5")
tweeners[2]:Step(awayView.MesosDropArcFraction)
check(math.abs(spawned[2].TransformComponent.WorldPosition.x - 3.25) < 0.001, "AWAY viewer mirrors concurrent scatter direction")
awayView:PresentMesosDrop("Match_ENEMY_1", "ENEMY", 2.5, 0.75, 0, 1)
check(#spawned == 2, "AWAY viewer does not play drop when own monster dies")

-- War guard match: enemy guard death shows +5 copper; own unit death shows nothing; optional sound fires when configured.
local guardView = makeViewHarness({ mode = "MATCHED", home = "p-home", away = "guard:gushan", localProfile = "p-home", soundRUID = "optional-coin-sfx" })
guardView:PresentMesosDrop("Match_ENEMY_1", "ENEMY", 2.0, -0.5, 0, 1)
check(#spawned == 1, "guard death plays drop in matched war guard battle")
check(spawned[1]._textEntity.TextRendererComponent.Text == "+5", "guard kill shows +5")
check(spawned[1].SpriteRendererComponent.SpriteRUID == "a724200c454c4fcf878b0a3cdbb706d6", "guard kill drop uses copper tier clip")
check(#sounds == 1 and sounds[1].ruid == "optional-coin-sfx", "configured optional sound RUID plays at drop position")
guardView:PresentMesosDrop("Match_PLAYER_1", "PLAYER", -2.0, -0.5, 0, 1)
check(#spawned == 1, "own death in guard battle does not play drop")

-- Teardown stops active tweeners and destroys active drops cleanly.
guardView:OnEndPlay()
check(tweeners[1].stopped == true, "OnEndPlay stops active drop tween")
check(#destroyed == 1 and destroyed[1] == spawned[1].Name, "OnEndPlay destroys active drop visual")
check(next(guardView._T.mesosDrops) == nil, "OnEndPlay clears tracked drops")

-- ClearVisuals also stops and destroys active drops even if no visuals/avatars exist yet.
local clearView = makeViewHarness({ mode = "MATCHED", home = "p-home", away = "p-away", localProfile = "p-home" })
clearView:PresentMesosDrop("Match_ENEMY_1", "ENEMY", 2.0, 0.0, 0, 1)
check(#spawned == 1 and #tweeners == 1, "active drop spawned before ClearVisuals")
clearView:ClearVisuals()
check(tweeners[1].stopped == true and #destroyed == 1 and next(clearView._T.mesosDrops) == nil, "ClearVisuals stops and destroys active drops")

-- Test battle, legacy mode, and unauthorized viewer never play drops.
local testView = makeViewHarness({ mode = "TEST", projected = true, home = "p-home", away = "p-away", localProfile = "p-home" })
testView:PresentMesosDrop("Test_ENEMY_1", "ENEMY", 2.0, 0.0, 0, 1)
check(#spawned == 0, "TEST battle never plays meso drop even when UsesProjectedView is true")

local legacyView = makeViewHarness({ mode = "LEGACY", projected = false, home = "p-home", away = "p-away", localProfile = "p-home" })
legacyView:PresentMesosDrop("Legacy_ENEMY_1", "ENEMY", 2.0, 0.0, 0, 1)
check(#spawned == 0, "LEGACY battle never plays meso drop")

local spectatorView = makeViewHarness({ mode = "MATCHED", home = "p-home", away = "p-away", localProfile = "p-outsider" })
spectatorView:PresentMesosDrop("Match_ENEMY_1", "ENEMY", 2.0, 0.0, 0, 1)
check(#spawned == 0, "unauthorized viewer never plays meso drop")

-- Slice 4: BattleSession:NotifyDeath forwards to BattleView only in MATCHED mode without modifying economy storage.
local function runNotifyDeath(mode)
    serverCalls = {}
    local viewStub = {
        PresentMesosDrop = function(_, unitName, faction, x, y, z, gen)
            table.insert(serverCalls, { unitName = unitName, faction = faction, x = x, y = y, z = z, gen = gen })
        end,
    }
    local map = {
        GetComponent = function(_, name)
            if name == "script.BattleView" then return viewStub end
            return nil
        end,
    }
    local deadUnit = {
        Name = "Unit_ENEMY_1",
        TransformComponent = { WorldPosition = Vector3(2.25, -0.75, 0) },
    }
    local session = setmetatable({
        _T = {
            policy = { name = mode, matched = mode == "MATCHED" },
            units = { { entity = deadUnit, unit = { IsDead = true }, faction = "ENEMY", monsterId = "m1", dead = false } },
            deaths = { PLAYER = {}, ENEMY = {} },
            eventHistory = {},
        },
        Entity = map,
        PlayerAlive = 1,
        EnemyAlive = 1,
        EventSerial = 0,
        SessionGeneration = 3,
    }, { __index = _BattleSession })
    session:NotifyDeath(deadUnit)
    return serverCalls
end

local matchedCalls = runNotifyDeath("MATCHED")
check(#matchedCalls == 1 and matchedCalls[1].unitName == "Unit_ENEMY_1" and matchedCalls[1].faction == "ENEMY"
    and matchedCalls[1].x == 2.25 and matchedCalls[1].y == -0.75 and matchedCalls[1].gen == 3,
    "MATCHED NotifyDeath forwards exact death coordinates and generation to BattleView")
check(#runNotifyDeath("TEST") == 0, "TEST NotifyDeath never triggers BattleView drop")
check(#runNotifyDeath("LEGACY") == 0, "LEGACY NotifyDeath never triggers BattleView drop")

print("[VRF][MesosDrop] PASS checks=" .. tostring(checks))
