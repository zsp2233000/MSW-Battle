-- Player skill rules (#135): run through player_skill_local.cjs. Fakes only: the production PlayerSkillCatalog and PlayerSkillCaster bodies run unchanged.
local resourceTypes = {}
local clipDelays = {}
_ResourceService = {
    GetTypeAndWait = function(_, ruid) return resourceTypes[ruid] end,
    LoadAnimationClipAndWait = function(_, ruid)
        local delays = clipDelays[ruid]
        if delays == nil and ruid:match("^f+$") then return nil end
        if delays == nil and ruid:match("^5+$") then return nil end
        if delays == nil then delays = {} for _ = 1, 60 do table.insert(delays, 1 / 60) end end
        local frames = {}
        for _, delay in ipairs(delays) do table.insert(frames, { Delay = delay }) end
        return { Frames = { ToTable = function() return frames end } }
    end,
}

local function instance(proto)
    local object = setmetatable({ _T = {} }, { __index = proto })
    if object.OnInitialize ~= nil then object:OnInitialize() end
    return object
end

-- LOAD: the shipped table is one valid field skill with the #134 test values. Whatever effect RUIDs the designer has filled in are taken as animation clips here.
do
    for _, row in ipairs(SHIPPED.rows) do
        for _, column in ipairs({ "CastEffectRUID", "HitEffectRUID" }) do
            if row[column] ~= "" then resourceTypes[row[column]] = ResourceType.AnimationClip end
        end
        if row.PreHitEffectRUID ~= "" then resourceTypes[row.PreHitEffectRUID] = ResourceType.AnimationClip end
        if row.CastSoundRUID ~= "" then resourceTypes[row.CastSoundRUID] = ResourceType.AudioClip end
    end
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, SHIPPED.rows)) == true, "the shipped table loads: " .. catalog.ErrorMessage)
    local skill = catalog:GetSkillBySlot(1)
    check(skill ~= nil and skill.SkillId == "skill_field_damage", "slot 1 is the field damage skill")
    check(skill.TargetType == "FIELD" and skill.Damage == 20 and skill.HitDelayFrames == 15 and math.abs(skill.HitDelaySeconds - 0.25) < 1e-9, "field, 20 damage, 15 frames (0.25 s at 60 FPS) to hit")
    check(skill.CooldownSeconds == 14 and skill.UsesPerMatch == 2, "14 s own cooldown, 2 uses a match")
    check(catalog:GetSkill("skill_field_damage") == skill, "found by its stable id too")
    check(skill.ControlType == "NONE" and skill.Radius == 0, "a pure damage skill: no control, no radius")
    local stun = catalog:GetSkillBySlot(2)
    check(stun ~= nil and stun.SkillId == "skill_point_stun" and stun.ControlType == "STUN" and stun.StunSeconds == 1, "slot 2 is the point stun (#139)")
    local knock = catalog:GetSkillBySlot(3)
    check(knock ~= nil and knock.SkillId == "skill_point_knockback" and knock.TargetType == "POINT" and knock.ControlType == "KNOCKBACK" and knock.KnockbackDistance == 0.8, "slot 3 is the point knockback (#140)")
    check(knock.Damage == 15 and knock.Radius == 1.4 and knock.HitDelayFrames == 6 and knock.PreHitStartFrames == 6 and knock.CooldownSeconds == 1 and knock.UsesPerMatch == 10, "15 damage in a 1.4-unit circle, 6 pre-hit start and 6 hit frames, 1 s own cooldown, 10 uses")
end

-- FOUR ROWS: the data contract is the whole #134 table, so all four skills load and keep every number as written, even though only slot 1 ships.
do
    local base = SHIPPED.rows[1]
    local function row(changes) return copyRow(base, changes) end
    local rows = {
        row({}),
        row({ SkillId = "skill_point_stun", Slot = "2", TargetType = "POINT", Damage = "12", HitDelayFrames = "27", CooldownSeconds = "12", UsesPerMatch = "2", Radius = "1.4", ControlType = "STUN", StunSeconds = "1" }),
        row({ SkillId = "skill_point_knockback", Slot = "3", TargetType = "POINT", Damage = "15", HitDelayFrames = "21", CooldownSeconds = "9", UsesPerMatch = "2", Radius = "1.4", ControlType = "KNOCKBACK", KnockbackDistance = "0.8" }),
        row({ SkillId = "skill_point_slow", Slot = "4", TargetType = "POINT", Damage = "10", HitDelayFrames = "24", CooldownSeconds = "8", UsesPerMatch = "3", Radius = "1.6", ControlType = "SLOW", SlowRatio = "0.30", SlowSeconds = "2.5" }),
    }
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, rows)) == true, "the four-row table of #134 loads: " .. catalog.ErrorMessage)
    local stun, knock, slow = catalog:GetSkillBySlot(2), catalog:GetSkillBySlot(3), catalog:GetSkillBySlot(4)
    check(stun.TargetType == "POINT" and stun.Damage == 12 and stun.HitDelayFrames == 27 and math.abs(stun.HitDelaySeconds - 0.45) < 1e-9 and stun.CooldownSeconds == 12 and stun.UsesPerMatch == 2, "slot 2 numbers")
    check(stun.Radius == 1.4 and stun.ControlType == "STUN" and stun.StunSeconds == 1, "slot 2: radius 1.4 world units, stun 1 s")
    check(knock.Radius == 1.4 and knock.ControlType == "KNOCKBACK" and knock.KnockbackDistance == 0.8 and knock.UsesPerMatch == 2, "slot 3: knockback 0.8 world units")
    check(slow.Radius == 1.6 and slow.ControlType == "SLOW" and slow.SlowRatio == 0.30 and slow.SlowSeconds == 2.5 and slow.UsesPerMatch == 3, "slot 4: 30% slow as 0.30 for 2.5 s")
    local ordered = catalog:GetSkillBySlot(4)
    check(catalog:GetSkill("skill_point_slow") == ordered, "found by id too")
    -- Zero damage is legal (non-negative), and a blank name and blank art are no error.
    local zero = instance(_PlayerSkillCatalog)
    check(zero:LoadFrom(dataset(SHIPPED.columns, { row({ Damage = "0", DisplayName = "", IconRUID = "" }) })) == true, "zero damage and a blank name load: " .. zero.ErrorMessage)
    check(zero:GetSkillBySlot(1).Damage == 0, "zero damage is kept as written")
end

-- REJECT: one bad cell fails the whole table, and the reason names the skill and the field.
do
    local base = SHIPPED.rows[1]
    local function rejects(label, rows, expected, columns)
        local catalog = instance(_PlayerSkillCatalog)
        check(catalog:LoadFrom(dataset(columns or SHIPPED.columns, rows)) == false, label .. " is rejected")
        check(catalog.IsLoaded == false and catalog:GetSkillBySlot(1) == nil, label .. " leaves no skill behind")
        check(string.find(catalog.ErrorMessage, expected, 1, true) ~= nil, label .. " reports " .. expected .. ", got: " .. catalog.ErrorMessage)
    end
    local withoutGrowth = {}
    for _, column in ipairs(SHIPPED.columns) do
        if column ~= "DamagePerLevel" then table.insert(withoutGrowth, column) end
    end
    rejects("missing growth column", { base }, "DamagePerLevel", withoutGrowth)
    for _, value in ipairs({ "", "-1", "1.5", "bad" }) do
        rejects("invalid growth", { copyRow(base, { DamagePerLevel = value }) }, "DamagePerLevel")
    end
    rejects("negative damage", { copyRow(base, { Damage = "-1" }) }, "Damage")
    rejects("fractional damage", { copyRow(base, { Damage = "12.5" }) }, "Damage")
    rejects("negative hit delay", { copyRow(base, { HitDelayFrames = "-1" }) }, "HitDelayFrames")
    rejects("negative cooldown", { copyRow(base, { CooldownSeconds = "-1" }) }, "CooldownSeconds")
    rejects("no uses", { copyRow(base, { UsesPerMatch = "0" }) }, "UsesPerMatch")
    rejects("slot out of range", { copyRow(base, { Slot = "5" }) }, "Slot")
    rejects("blank id", { copyRow(base, { SkillId = "" }) }, "SkillId")
    rejects("unknown target type", { copyRow(base, { TargetType = "ALL" }) }, "TargetType")
    rejects("slot zero", { copyRow(base, { Slot = "0" }) }, "Slot")
    rejects("slot that is not a whole number", { copyRow(base, { Slot = "1.5" }) }, "Slot")
    rejects("point skill without a radius", { copyRow(base, { TargetType = "POINT" }) }, "Radius")
    rejects("zero radius", { copyRow(base, { TargetType = "POINT", Radius = "0" }) }, "Radius")
    rejects("negative radius", { copyRow(base, { TargetType = "POINT", Radius = "-1" }) }, "Radius")
    rejects("radius that is not a number", { copyRow(base, { TargetType = "POINT", Radius = "wide" }) }, "Radius")
    rejects("unknown control type", { copyRow(base, { ControlType = "FREEZE" }) }, "ControlType")
    rejects("stun without seconds", { copyRow(base, { TargetType = "POINT", Radius = "1.4", ControlType = "STUN" }) }, "StunSeconds")
    rejects("negative stun", { copyRow(base, { TargetType = "POINT", Radius = "1.4", ControlType = "STUN", StunSeconds = "-1" }) }, "StunSeconds")
    rejects("knockback of zero", { copyRow(base, { TargetType = "POINT", Radius = "1.4", ControlType = "KNOCKBACK", KnockbackDistance = "0" }) }, "KnockbackDistance")
    rejects("slow written as 30 instead of 0.30", { copyRow(base, { TargetType = "POINT", Radius = "1.6", ControlType = "SLOW", SlowRatio = "30", SlowSeconds = "2.5" }) }, "SlowRatio")
    rejects("slow of zero", { copyRow(base, { TargetType = "POINT", Radius = "1.6", ControlType = "SLOW", SlowRatio = "0", SlowSeconds = "2.5" }) }, "SlowRatio")
    rejects("negative slow", { copyRow(base, { TargetType = "POINT", Radius = "1.6", ControlType = "SLOW", SlowRatio = "-0.3", SlowSeconds = "2.5" }) }, "SlowRatio")
    rejects("slow without seconds", { copyRow(base, { TargetType = "POINT", Radius = "1.6", ControlType = "SLOW", SlowRatio = "0.3" }) }, "SlowSeconds")
    rejects("a slow number on a skill without control", { copyRow(base, { SlowRatio = "0.3" }) }, "SlowRatio")
    rejects("a stun number on a knockback skill", { copyRow(base, { TargetType = "POINT", Radius = "1.4", ControlType = "KNOCKBACK", KnockbackDistance = "0.8", StunSeconds = "1" }) }, "StunSeconds")
    rejects("slow seconds on a stun skill", { copyRow(base, { TargetType = "POINT", Radius = "1.4", ControlType = "STUN", StunSeconds = "1", SlowSeconds = "2" }) }, "SlowSeconds")
    rejects("a malformed icon RUID", { copyRow(base, { IconRUID = "icon" }) }, "IconRUID")
    rejects("a fractional number of uses", { copyRow(base, { UsesPerMatch = "1.5" }) }, "UsesPerMatch")
    rejects("a hit delay that is not a number", { copyRow(base, { HitDelayFrames = "soon" }) }, "HitDelayFrames")
    rejects("a fractional hit frame", { copyRow(base, { HitDelayFrames = "2.5" }) }, "HitDelayFrames")
    rejects("a cooldown that is not a number", { copyRow(base, { CooldownSeconds = "" }) }, "CooldownSeconds")
    rejects("duplicate slot", { base, copyRow(base, { SkillId = "skill_other" }) }, "Slot")
    rejects("duplicate id", { base, copyRow(base, { Slot = "2" }) }, "SkillId")
    local clip = string.rep("f", 32)
    resourceTypes[clip] = ResourceType.AnimationClip
    rejects("a cast sound that is an animation clip", { copyRow(base, { CastSoundRUID = clip }) }, "CastSoundRUID")
    rejects("a malformed cast sound RUID", { copyRow(base, { CastSoundRUID = "boom" }) }, "CastSoundRUID")
    rejects("RUID that is not 32 hex digits", { copyRow(base, { HitEffectRUID = "not-a-ruid" }) }, "HitEffectRUID")
    local sprite = string.rep("c", 32)
    resourceTypes[sprite] = ResourceType.Sprite
    rejects("effect that is not an animation clip", { copyRow(base, { CastEffectRUID = sprite }) }, "CastEffectRUID")
    rejects("no rows", {}, "no rows")
    local withoutColumn = {}
    for _, name in ipairs(SHIPPED.columns) do if name ~= "UsesPerMatch" then table.insert(withoutColumn, name) end end
    rejects("missing column", { base }, "UsesPerMatch", withoutColumn)
end

-- The match authorizes these profiles; admission is exercised through the real RPCs in player_skill_session_rules.lua.
local homeParticipant = { profile = "home", side = "PLAYER" }
local awayParticipant = { profile = "away", side = "ENEMY" }

-- A small battlefield of the shape the caster needs: its living units and the damage it is handed.
local function battlefield(catalog, homeSlots, awayProfile, awaySlots, homeLevels, awayLevels)
    local world = { active = true, units = {}, casts = {}, sounds = {}, pointEffects = {}, SessionGeneration = 7 }
    local view = {}
    world.entity = { GetComponent = function(_, name) if name == "script.BattleView" then return view end end }
    function view:PlayCastEffect(profile, ruid, offsetX, offsetY, generation)
        assert(generation == world.SessionGeneration, "cast effect carries the round identity")
        table.insert(world.casts, { profile = profile, ruid = ruid })
    end
    function view:PlayPointEffect(x, y, ruid, offsetX, offsetY, generation)
        assert(generation == world.SessionGeneration, "point effect carries the round identity")
        table.insert(world.pointEffects, { x = x, y = y, ruid = ruid, offsetX = offsetX, offsetY = offsetY })
    end
    function view:PlayCastSound(profile, ruid, generation)
        assert(generation == world.SessionGeneration, "cast sound carries the round identity")
        table.insert(world.sounds, { profile = profile, ruid = ruid })
    end
    function world:IsBattleActive() return self.active end
    function world:GetLivingUnits(faction)
        local living = {}
        for _, unit in ipairs(self.units) do if unit.faction == faction and unit.hp > 0 then table.insert(living, unit) end end
        return living
    end
    function world:QueueSkillHit(target, skill, playEffectOnTarget)
        target.hp = math.max(0, target.hp - skill.Damage)
        target.effects = (target.effects or 0) + (playEffectOnTarget and skill.HitEffectRUID ~= "" and 1 or 0)
    end
    -- A point skill's centre is judged by the session's one placement rule; the fake blocks whatever a test says is blocked.
    function world:CheckSkillPoint(x, y)
        if self.blocked ~= nil and self.blocked(x, y) then return "BLOCKED" end
        return ""
    end
    world.published = {}
    function world:add(name, faction, hp, x, y)
        local unit = { name = name, faction = faction, hp = hp or 100, TransformComponent = { WorldPosition = { x = x or 0, y = y or 0 } } }
        local presentation = { PlayHitEffect = function(_, ruid) unit.pre = (unit.pre or 0) + 1; unit.preRuid = ruid end }
        function unit:GetComponent(name) if name == "script.BattleHitEffectPresentation" then return presentation end end
        table.insert(self.units, unit)
        return unit
    end
    local caster = instance(_PlayerSkillCaster)
    caster.Entity = world.entity
    world.Phase = "DEPLOYMENT"
    caster._T.session, caster._T.catalog = world, catalog
    caster._T.loadouts, caster._T.sides = {}, {}
    caster:Reset()
    assert(caster:BindSealedSide("PLAYER", "home", homeSlots, homeLevels))
    assert(caster:BindSealedSide("ENEMY", awayProfile or "away", awaySlots, awayLevels))
    caster.CheckSkillPoint = function(_, x, y) return world:CheckSkillPoint(x, y) end
    local publish = caster.PublishState
    function caster:PublishState(profile)
        publish(self, profile)
        local snapshot = self:Snapshot(self._T.sides[profile])
        table.insert(world.published, { profile = profile, text = snapshot.state })
    end
    return world, caster
end

local function shippedCatalog()
    local catalog = instance(_PlayerSkillCatalog)
    assert(catalog:LoadFrom(dataset(SHIPPED.columns, SHIPPED.rows)), catalog.ErrorMessage)
    return catalog
end

-- Sender identity, generation and invalid entities do not need a BattleSession fixture.
do
    local world, caster = battlefield(shippedCatalog())
    world.MatchKey = ""
    check(caster:SkillRequestKey() == "", "no request key without a live session")
    local component = world.entity.GetComponent
    function world.entity:GetComponent(name)
        if name == "script.BattleSession" then return world end
        return component(self, name)
    end
    check(caster:SkillRequestKey() == "test:7", "test keys identify the current round")
    check(not caster:AcceptsGeneration(6) and caster:AcceptsGeneration(7), "reject previous round")
    function world:SkillSideForUser(id)
        if id == "forged" then return { profile = "home", side = "ENEMY" } end
    end
    for _, id in ipairs({ "unknown", "forged" }) do
        check(caster:TryCastSkillForUser(id, 1, nil).reason == "NOT_PARTICIPANT", "reject " .. id)
    end
    check(#world.published == 0 and caster:GetStatus("home", 1).usesLeft == 2, "refusal spends nothing")
    caster.Entity = nil
    check(caster:SkillRequestKey() == "", "no request key after teardown")
end

-- The targeted RPC delivers a player's private bar, not the other side's progression.
do
    local world, caster = battlefield(shippedCatalog(), nil, nil, nil,
        { skill_field_damage = 3, skill_point_damage = 4 }, { skill_field_damage = 6 })
    world.MatchKey = "match-light"
    local component = world.entity.GetComponent
    function world.entity:GetComponent(name)
        if name == "script.BattleSession" then return world end
        return component(self, name)
    end
    function world:SkillSideForUser(id)
        if id == "home" then return { profile = "home", side = "PLAYER" } end
        if id == "away" then return { profile = "away", side = "ENEMY" } end
    end
    local view = component(world.entity, "script.BattleView")
    function view:GetViewerSign() return -1 end
    function view:ProjectX(x, sign) return x * sign end
    local homeUnit = world:add("home", "PLAYER", 400)
    local awayUnit = world:add("away", "ENEMY", 400)
    local home, away, replies = "PLAYER", "ENEMY", {}
    local deliver = caster.ReceiveSkillBar
    function caster:ReceiveSkillBar(key, side, definition, details, state, userId)
        replies[userId] = { key, side, definition, details, state }
        if userId == "home" then deliver(self, key, side, definition, details, state) end
    end
    _UtilLogic.ElapsedSeconds = 10
    senderUserId = "home"
    local frame = assert(caster:InputSnapshot(home))
    check(frame.matchKey == "match-light" and frame.caster == caster and frame.toFieldX(3) == -3, "one snapshot identifies and projects the local battle")
    local homeBar = _SkillWireCodec:Decode(frame.definition, frame.details, frame.state)
    check(homeBar[1].detail.level == 3 and homeBar[1].detail.damage == 24 and homeBar[1].detail.cooldown == 14,
        "home's field bar has Lv3 damage and the original cooldown")
    check(homeBar[4].detail.level == 4 and homeBar[4].detail.damage == 13 and homeBar[4].radius == 1.6
        and homeBar[4].detail.primary == 0.30 and homeBar[4].detail.secondary == 2.5,
        "home's point bar has Lv4 damage without changing radius")
    check(replies.away == nil and caster:InputSnapshot(away) == nil, "home cannot receive or display the away bar")
    senderUserId = "outsider"
    caster:RequestSkillBar("match-light")
    check(replies.outsider == nil, "unauthenticated viewer receives no packet")
    senderUserId = "away"
    caster:RequestSkillBar("old-match")
    check(replies.away == nil, "stale request does not return this match's bar")
    caster:RequestSkillBar("match-light")
    local awayBar = _SkillWireCodec:Decode(replies.away[3], replies.away[4], replies.away[5])
    check(awayBar[1].detail.level == 6 and awayBar[1].detail.damage == 30 and replies.home[5] == "",
        "different level for the same skill is sent only to away; no pre-cast state")
    check(caster:TryCastSkillForUser("home", 1).accepted, "home casts")
    local published = caster:InputSnapshot(home).state
    check(published:sub(1, 3) == "1\t1" and replies.away[5] == "", "only home receives the spent use")
    check(not caster:TryCastSkillForUser("home", 1).accepted and caster:InputSnapshot(home).state == published, "refusal does not republish or spend")
    check(caster:TryCastSkillForUser("away", 1).accepted and replies.away[5]:sub(1, 3) == "1\t1", "away spends on its own bar")
    caster:Advance(1)
    check(homeUnit.hp == 370 and awayUnit.hp == 376, "both field hits use their respective frozen levels")
    check(caster:TryCastSkillForUser("home", 4, { x = 0, y = 0 }).accepted, "home casts the sealed point skill")
    caster:Advance(1)
    check(awayUnit.hp == 363 and homeUnit.hp == 370, "the point hit uses the same damage as the bar")
    check(frame.state == "", "an earlier snapshot remains a detached value")
    caster:Reset()
    check(caster:InputSnapshot(home).state == "" and replies.away[5] == "", "reset clears both private state snapshots")
end

-- The shipped table's first skill alone, for the bar texts that are checked line by line (the other slots have their own checks).
local function slotOneCatalog()
    local catalog = instance(_PlayerSkillCatalog)
    assert(catalog:LoadFrom(dataset(SHIPPED.columns, { SHIPPED.rows[1] })), catalog.ErrorMessage)
    return catalog
end

-- CAST: a sent skill hits every living enemy for the fixed damage once its delay has passed, and nobody else.
do
    local world, caster = battlefield(shippedCatalog())
    local ownA, ownB = world:add("ownA", "PLAYER"), world:add("ownB", "PLAYER")
    local enemyA, enemyB, enemyC = world:add("enemyA", "ENEMY"), world:add("enemyB", "ENEMY", 15), world:add("enemyC", "ENEMY", 0)
    local result = caster:CastForParticipant(homeParticipant, 1, nil)
    check(result.accepted == true, "the home player's first skill is accepted: " .. tostring(result.reason))
    check(enemyA.hp == 100 and enemyB.hp == 15, "nothing is hit when the skill is sent")
    caster:Advance(0.2)
    check(enemyA.hp == 100 and enemyB.hp == 15, "nothing is hit before the 0.25 s delay")
    caster:Advance(0.05)
    check(enemyA.hp == 80, "a living enemy loses the fixed 20")
    check(enemyB.hp == 0, "a weak enemy is brought to zero, not below")
    check(enemyC.hp == 0, "an enemy that was already down stays down")
    check(ownA.hp == 100 and ownB.hp == 100, "the caster's own side is never hit")
    caster:Advance(1)
    check(enemyA.hp == 80, "the skill hits once")
end

local function approx(value, expected) return math.abs(value - expected) < 0.0001 end
local function elapse(caster, seconds)
    for _ = 1, math.floor(seconds * 60 + 0.5) do caster:Advance(1 / 60) end
end

-- LIMITS: one second shared between a player's skills, the skill's own 14 s, two uses a match; an input that is not accepted costs nothing.
do
    local world, caster = battlefield(shippedCatalog())
    world:add("enemy", "ENEMY", 1000)
    local fresh = caster:GetStatus("home", 1)
    check(fresh.usesLeft == 2 and fresh.cooldownRemaining == 0 and fresh.sharedRemaining == 0, "a fresh player has both uses and no cooldown")

    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "first cast")
    local sent = caster:GetStatus("home", 1)
    check(sent.usesLeft == 1, "sending spends exactly one use")
    check(approx(sent.cooldownRemaining, 14) and approx(sent.sharedRemaining, 1), "both cooldowns start at the send, not at the hit")

    local early = caster:CastForParticipant(homeParticipant, 1, nil)
    check(early.accepted == false and early.reason == "SHARED_COOLDOWN", "a second press inside the shared second is refused")
    local unchanged = caster:GetStatus("home", 1)
    check(unchanged.usesLeft == 1 and approx(unchanged.cooldownRemaining, 14) and approx(unchanged.sharedRemaining, 1), "a refused press changes nothing")

    elapse(caster, 1)
    local own = caster:CastForParticipant(homeParticipant, 1, nil)
    check(own.accepted == false and own.reason == "SKILL_COOLDOWN", "after the shared second the skill's own cooldown still holds")
    check(caster:GetStatus("home", 1).usesLeft == 1, "a refused press keeps the use")
    check(approx(caster:GetStatus("home", 1).cooldownRemaining, 13) and caster:GetStatus("home", 1).sharedRemaining == 0, "the shared second is over, 13 s remain")

    elapse(caster, 13)
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "the skill is ready again after its 14 s")
    check(caster:GetStatus("home", 1).usesLeft == 0, "the second use is spent")

    elapse(caster, 60)
    local spent = caster:CastForParticipant(homeParticipant, 1, nil)
    check(spent.accepted == false and spent.reason == "NO_USES", "a cooldown that ends does not give a use back")
    check(caster:GetStatus("home", 1).usesLeft == 0, "still no uses a minute later")

    caster:Reset()
    check(caster:GetStatus("home", 1).usesLeft == 2, "the next match starts with the full uses")
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "and with no cooldown")
end

-- SLOT AND SIDE: a missing skill costs nothing and the opponent's clock is its own.
do
    local world, caster = battlefield(shippedCatalog())
    local ownUnit = world:add("own", "PLAYER", 100)
    local enemyUnit = world:add("enemy", "ENEMY", 100)
    local missing = caster:CastForParticipant(homeParticipant, 5, nil)
    check(missing.accepted == false and missing.reason == "NO_SKILL", "a slot without a skill casts nothing")
    check(caster:GetStatus("home", 1).usesLeft == 2, "an empty slot costs no use")

    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "the home side casts")
    check(caster:CastForParticipant(awayParticipant, 1, nil).accepted == true, "the away side casts at once: its cooldowns are its own")
    caster:Advance(0.25)
    check(enemyUnit.hp == 80 and ownUnit.hp == 80, "each side's skill hit the other side's unit")
end

-- PENDING: a skill that has not hit yet blocks nothing, hits when its own delay is up, and is gone when the battle is.
do
    local base = SHIPPED.rows[1]
    local slowRuid, flashRuid = string.rep("a", 32), string.rep("b", 32)
    resourceTypes[slowRuid], resourceTypes[flashRuid] = ResourceType.AnimationClip, ResourceType.AnimationClip
    local rows = {
        copyRow(base, { HitDelayFrames = "90", PreHitEffectRUID = "", CastEffectRUID = slowRuid, HitEffectRUID = flashRuid }),
        copyRow(base, { SkillId = "skill_quick", Slot = "2", Damage = "5", HitDelayFrames = "15", CooldownSeconds = "3", UsesPerMatch = "1", CastEffectRUID = "", HitEffectRUID = "" }),
    }
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), "two field skills load: " .. catalog.ErrorMessage)
    local world, caster = battlefield(catalog)
    local enemy = world:add("enemy", "ENEMY", 100)

    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "the slow skill is sent")
    check(#world.casts == 1 and world.casts[1].profile == "home" and world.casts[1].ruid == slowRuid, "its cast effect plays on the caster when it is sent")
    local second = caster:CastForParticipant(homeParticipant, 2, nil)
    check(second.accepted == false and second.reason == "SHARED_COOLDOWN", "another skill waits for the shared second")
    check(#world.casts == 1, "a refused cast plays no effect")
    elapse(caster, 1)
    check(caster:GetPendingCount() == 1, "the slow skill is still on its way")
    check(caster:CastForParticipant(homeParticipant, 2, nil).accepted == true, "a skill that has not hit yet does not lock the next one")
    check(#world.casts == 1, "a skill without a cast effect plays none")
    check(enemy.hp == 100, "nothing has hit at one second")
    elapse(caster, 0.25)
    check(enemy.hp == 95, "the quick skill hits first, for its own 5")
    check(enemy.effects == 0, "and its blank hit effect asks for none")
    elapse(caster, 0.25)
    check(enemy.hp == 75 and enemy.effects == 1, "the slow skill hits at its own 1.5 s with its hit effect")
    check(caster:GetPendingCount() == 0, "nothing is left waiting")

    -- The battle ends before the next skill hits: it never does, not even if the battle seems to resume.
    elapse(caster, 20)
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "a skill is sent again")
    world.active = false
    caster:Advance(2)
    world.active = true
    caster:Advance(2)
    check(enemy.hp == 75, "a skill that was waiting when the battle ended never hits")
    check(caster:GetPendingCount() == 0, "and nothing stays queued")

    -- A new match drops whatever was waiting too.
    elapse(caster, 20)
    check(caster:CastForParticipant(homeParticipant, 2, nil).accepted == false, "its only use is gone")
    caster:Reset()
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "sent in the next match")
    caster:Reset()
    caster:Advance(5)
    check(enemy.hp == 75, "a reset match keeps no skill waiting")
end

-- ONCE: the button and the 1 key press the same available skill at the same moment. One is accepted, once; the refusal reopens no countdown and
-- touches nobody else.
do
    local castRuid, hitRuid = string.rep("d", 32), string.rep("e", 32)
    resourceTypes[castRuid], resourceTypes[hitRuid] = ResourceType.AnimationClip, ResourceType.AnimationClip
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, { copyRow(SHIPPED.rows[1], { CastEffectRUID = castRuid, HitEffectRUID = hitRuid }) })), "table with both effects")
    local world, caster = battlefield(catalog)
    local enemy = world:add("enemy", "ENEMY", 100)
    elapse(caster, 0.5)
    local button = caster:CastForParticipant(homeParticipant, 1, nil)
    local key = caster:CastForParticipant(homeParticipant, 1, nil)
    check(button.accepted == true and key.accepted == false and key.reason == "SHARED_COOLDOWN", "one of the two is accepted")
    check(caster:GetStatus("home", 1).usesLeft == 1, "one use is spent")
    check(#world.casts == 1 and caster:GetPendingCount() == 1, "one cast effect and one waiting hit")
    check(approx(button.hitAt, 0.75), "the hit is due 0.25 s after the accepted send")
    elapse(caster, 0.5)
    local late = caster:CastForParticipant(homeParticipant, 1, nil)
    check(late.accepted == false and late.reason == "SHARED_COOLDOWN", "a press half a second later is refused too")
    local status = caster:GetStatus("home", 1)
    check(approx(status.sharedRemaining, 0.5) and approx(status.cooldownRemaining, 13.5), "a refusal does not restart either countdown: both run from the accepted send")
    local away = caster:GetStatus("away", 1)
    check(away.usesLeft == 2 and away.cooldownRemaining == 0 and away.sharedRemaining == 0, "the other side's uses and cooldowns are untouched")
    elapse(caster, 1)
    check(enemy.hp == 80 and enemy.effects == 1, "one hit and one hit effect, not two")
    check(#world.casts == 1, "still the one cast effect")
end

-- HIT FRAME: with a pre-hit effect the hit lands after that many of the clip's frames (their own delays); without one, frames are 1/60 s.
do
    local clipRuid = string.rep("6", 32)
    resourceTypes[clipRuid] = ResourceType.AnimationClip
    clipDelays[clipRuid] = { 0.1, 0.1, 0.2, 0.05 }
    local function load(frames, ruid)
        local catalog = instance(_PlayerSkillCatalog)
        local ok = catalog:LoadFrom(dataset(SHIPPED.columns, { copyRow(SHIPPED.rows[1], { HitDelayFrames = frames, PreHitEffectRUID = ruid }) }))
        return ok, catalog
    end
    local ok, catalog = load("3", clipRuid)
    check(ok and math.abs(catalog:GetSkillBySlot(1).HitDelaySeconds - 0.4) < 1e-9, "3 frames of the clip: 0.1 + 0.1 + 0.2 s")
    ok, catalog = load("0", clipRuid)
    check(ok and catalog:GetSkillBySlot(1).HitDelaySeconds == 0, "0 frames: at the send")
    ok, catalog = load("4", clipRuid)
    check(ok and math.abs(catalog:GetSkillBySlot(1).HitDelaySeconds - 0.45) < 1e-9, "the whole clip is allowed")
    ok, catalog = load("5", clipRuid)
    check(ok == false and catalog.ErrorMessage:find("HitDelayFrames", 1, true), "past the clip's last frame is refused")
    local missing = string.rep("5", 32)
    resourceTypes[missing] = ResourceType.AnimationClip
    ok, catalog = load("3", missing)
    check(ok == false and catalog.ErrorMessage:find("PreHitEffectRUID", 1, true), "a clip that will not load is refused")
    ok, catalog = load("30", "")
    check(ok and math.abs(catalog:GetSkillBySlot(1).HitDelaySeconds - 0.5) < 1e-9, "no pre-hit effect: 60 FPS")
end

-- PRE-HIT: an effect near every living enemy while the skill is on its way; it follows the send, not the hit.
do
    local preRuid = string.rep("7", 32)
    resourceTypes[preRuid] = ResourceType.AnimationClip
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, { copyRow(SHIPPED.rows[1], { PreHitEffectRUID = preRuid }) })), "table with a pre-hit effect: " .. catalog.ErrorMessage)
    local sprite = string.rep("8", 32)
    resourceTypes[sprite] = ResourceType.Sprite
    check(instance(_PlayerSkillCatalog):LoadFrom(dataset(SHIPPED.columns, { copyRow(SHIPPED.rows[1], { PreHitEffectRUID = sprite }) })) == false, "a pre-hit effect that is not an animation clip is refused")
    local world, caster = battlefield(catalog)
    local a, b, down = world:add("a", "ENEMY", 100), world:add("b", "ENEMY", 100), world:add("down", "ENEMY", 0)
    local own = world:add("own", "PLAYER", 100)
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "cast")
    check(a.pre == 1 and b.pre == 1 and a.preRuid == preRuid, "each living enemy gets the effect at the send")
    check(down.pre == nil and own.pre == nil, "a fallen enemy and the caster's own side get none")
    check(a.hp == 100, "it is only a show: nothing is hit yet")
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == false and a.pre == 1, "a refused press shows nothing")
    caster:Advance(0.3)
    check(a.hp == 80 and a.pre == 1, "the hit follows and the effect is not shown again")
    local quiet = battlefield(shippedCatalog())
    check(quiet.units[1] == nil, "(a blank column shows nothing)")
end

-- SOUND: a cast sound plays once per accepted cast, for the caster's profile, and a blank one plays nothing.
do
    local soundRuid = string.rep("9", 32)
    resourceTypes[soundRuid] = ResourceType.AudioClip
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, { copyRow(SHIPPED.rows[1], { CastSoundRUID = soundRuid }) })), "table with a cast sound: " .. catalog.ErrorMessage)
    check(catalog:GetSkillBySlot(1).CastSoundRUID == soundRuid, "kept as written")
    local world, caster = battlefield(catalog)
    world:add("enemy", "ENEMY", 100)
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true and #world.sounds == 1 and world.sounds[1].profile == "home" and world.sounds[1].ruid == soundRuid, "the accepted cast plays its sound for the caster")
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == false and #world.sounds == 1, "a refused press plays none")
    local quiet = battlefield(shippedCatalog())
    check(#quiet.sounds == 0, "a blank sound plays nothing")
end

-- NOT YET: a row whose behaviour is not built (a point skill, a control effect) is valid data but is never cast with a wrong, damage-only meaning.
do
    local base = SHIPPED.rows[1]
    local rows = {
        copyRow(base, {}),
        copyRow(base, { SkillId = "skill_field_knockback", Slot = "3", ControlType = "KNOCKBACK", KnockbackDistance = "0.8" }),
        copyRow(base, { SkillId = "skill_field_stun", Slot = "2", ControlType = "STUN", StunSeconds = "1" }),
        copyRow(base, { SkillId = "skill_field_slow", Slot = "4", ControlType = "SLOW", SlowRatio = "0.30", SlowSeconds = "2.5" }),
    }
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), "the mixed table loads: " .. catalog.ErrorMessage)
    local world, caster = battlefield(catalog)
    local enemy = world:add("enemy", "ENEMY", 100)
    -- Stun, knockback and slow are built as point skills only (#138, #139, #140); a field one is a row of the right shape that is still refused.
    for _, slot in ipairs({ 2, 3, 4 }) do
        local result = caster:CastForParticipant(homeParticipant, slot, nil)
        check(result.accepted == false and result.reason == "UNSUPPORTED", "slot " .. tostring(slot) .. " is refused as not built yet: " .. tostring(result.reason))
        check(caster:GetStatus("home", slot).usesLeft == 2 and caster:GetStatus("home", slot).cooldownRemaining == 0, "and costs nothing")
    end
    check(caster:GetPendingCount() == 0 and #world.casts == 0, "nothing was queued and no effect played")
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "the built skill still casts")
    caster:Advance(0.3)
    check(enemy.hp == 80, "and does its own plain damage")
end

-- POINT SEND (#137): a point skill with no control is built. It is sent with a centre; a press without one asks for the centre and costs nothing.
local function pointRow(changes)
    return copyRow(SHIPPED.rows[1], copyRow({ SkillId = "skill_point_damage", Slot = "4", TargetType = "POINT", Damage = "15", HitDelayFrames = "24", CooldownSeconds = "8", UsesPerMatch = "3", Radius = "1.6",
        ControlType = "NONE", CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" }, changes))
end
local function pointCatalog(changes, extraRows)
    local rows = { copyRow(SHIPPED.rows[1], { CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" }), pointRow(changes) }
    for _, row in ipairs(extraRows or {}) do table.insert(rows, row) end
    local catalog = instance(_PlayerSkillCatalog)
    assert(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), catalog.ErrorMessage)
    return catalog
end
do
    local catalog = pointCatalog()
    local world, caster = battlefield(catalog)
    world:add("enemy", "ENEMY", 100, 3, 1)
    local lines = {}
    for line in string.gmatch(caster:Snapshot("PLAYER").definition, "[^\n]+") do table.insert(lines, line) end
    check(string.sub(lines[2], -12) == "\t1\tPOINT\t1.6", "the point skill is shown as castable, as one that aims, with its radius in world units: " .. tostring(lines[2]))
    local noCentre = caster:CastForParticipant(homeParticipant, 4, nil)
    check(noCentre.accepted == false and noCentre.reason == "NEEDS_POINT", "a point skill pressed without a centre asks for one: " .. tostring(noCentre.reason))
    check(caster:GetStatus("home", 4).usesLeft == 3 and caster:GetStatus("home", 4).cooldownRemaining == 0, "and costs nothing")
    local sent = caster:CastForParticipant(homeParticipant, 4, { x = 3, y = 1 })
    check(sent.accepted == true and sent.skillId == "skill_point_damage", "a centre on the field is accepted: " .. tostring(sent.reason))
    local status = caster:GetStatus("home", 4)
    check(status.usesLeft == 2 and approx(status.cooldownRemaining, 8) and approx(status.sharedRemaining, 1), "one use, the own 8 s and the shared second start at the send")
    check(caster:GetPendingCount() == 1 and approx(sent.hitAt, 0.4), "the hit waits its 24 frames")
    local field = caster:CastForParticipant(homeParticipant, 1, { x = 3, y = 1 })
    check(field.accepted == false and field.reason == "NOT_POINT_SKILL", "a field skill takes no centre: " .. tostring(field.reason))
end

-- POINT STUN SEND (#139): a point stun is built like the point slow: sent with a centre it spends a use and starts its own wait; without one it asks for the centre.
do
    local stun = pointRow({ SkillId = "skill_point_stun", Slot = "2", Damage = "12", CooldownSeconds = "12", UsesPerMatch = "2", Radius = "1.4", ControlType = "STUN", StunSeconds = "1" })
    local world, caster = battlefield(pointCatalog(nil, { stun }))
    local enemy = world:add("enemy", "ENEMY", 100, 3, 1)
    local noCentre = caster:CastForParticipant(homeParticipant, 2, nil)
    check(noCentre.accepted == false and noCentre.reason == "NEEDS_POINT", "the stun asks for a centre: " .. tostring(noCentre.reason))
    local sent = caster:CastForParticipant(homeParticipant, 2, { x = 3, y = 1 })
    check(sent.accepted == true and sent.skillId == "skill_point_stun", "a centre on the field is accepted: " .. tostring(sent.reason))
    local status = caster:GetStatus("home", 2)
    check(status.usesLeft == 1 and approx(status.cooldownRemaining, 12) and approx(status.sharedRemaining, 1), "one use, the own 12 s and the shared second start at the send")
    caster:Advance(0.41)
    check(enemy.hp == 88, "it hits the enemy in its circle for its own damage")
end

-- POINT KNOCKBACK SEND (#140): a point knockback is sent like the other point skills: with a centre it spends a use and starts its own wait, without one it asks for the centre.
do
    local knock = pointRow({ SkillId = "skill_point_knockback", Slot = "3", Damage = "15", CooldownSeconds = "9", UsesPerMatch = "2", Radius = "1.4", ControlType = "KNOCKBACK", KnockbackDistance = "0.8" })
    local world, caster = battlefield(pointCatalog(nil, { knock }))
    local enemy = world:add("enemy", "ENEMY", 100, 3, 1)
    local noCentre = caster:CastForParticipant(homeParticipant, 3, nil)
    check(noCentre.accepted == false and noCentre.reason == "NEEDS_POINT", "the knockback asks for a centre: " .. tostring(noCentre.reason))
    local sent = caster:CastForParticipant(homeParticipant, 3, { x = 3, y = 1 })
    check(sent.accepted == true and sent.skillId == "skill_point_knockback", "a centre on the field is accepted: " .. tostring(sent.reason))
    local status = caster:GetStatus("home", 3)
    check(status.usesLeft == 1 and approx(status.cooldownRemaining, 9) and approx(status.sharedRemaining, 1), "one use, the own 9 s and the shared second start at the send")
    caster:Advance(0.41)
    check(enemy.hp == 85, "it hits the enemy in its circle for its own damage")
end

-- POINT CENTRE (#137): the centre is judged by the battlefield's one placement rule; a centre that is not legal is refused and costs nothing, a legal one is taken wherever it is.
do
    local world, caster = battlefield(pointCatalog())
    world:add("enemy", "ENEMY", 100, 3, 1)
    world.blocked = function(x, y) return x < 0 or y > 4 end
    for _, centre in ipairs({ { -1, 0 }, { 2, 5 } }) do
        local refused = caster:CastForParticipant(homeParticipant, 4, { x = centre[1], y = centre[2] })
        check(refused.accepted == false and refused.reason == "BAD_POINT", "a centre the field does not allow is refused: " .. tostring(refused.reason))
    end
    local status = caster:GetStatus("home", 4)
    check(status.usesLeft == 3 and status.cooldownRemaining == 0 and status.sharedRemaining == 0, "refused centres cost nothing and start no cooldown")
    check(caster:GetPendingCount() == 0 and #world.published == 0 and #world.pointEffects == 0, "nothing waits, nothing is published, nothing plays")
    check(caster:CastForParticipant(homeParticipant, 4, { x = 0, y = 4 }).accepted == true, "a centre on the very edge of what is allowed is taken")
    local away = caster:CastForParticipant(awayParticipant, 4, { x = -3, y = 0 })
    check(away.accepted == false and away.reason == "BAD_POINT", "the away side's centre is judged by the same rule, in the same field coordinates")
    check(caster:CastForParticipant(awayParticipant, 4, { x = 3, y = 0 }).accepted == true, "and the same coordinates are legal for it")
end

-- POINT HIT (#137): the circle is judged where the enemies stand when the hit comes, not where they stood at the send; the centre is fixed and follows nobody.
do
    local world, caster = battlefield(pointCatalog())
    local own = world:add("own", "PLAYER", 100, 3.2, 1)
    local inside = world:add("inside", "ENEMY", 100, 3.5, 1.5)
    local outside = world:add("outside", "ENEMY", 100, 6, 1)
    local online = world:add("online", "ENEMY", 100, 4.6, 1)
    local hair = world:add("hair", "ENEMY", 100, 4.6000001, 1)
    local justOut = world:add("justOut", "ENEMY", 100, 4.601, 1)
    local down = world:add("down", "ENEMY", 0, 3, 1)
    local walksIn = world:add("walksIn", "ENEMY", 100, 7, 1)
    local walksOut = world:add("walksOut", "ENEMY", 100, 3, 1.2)
    local sent = caster:CastForParticipant(homeParticipant, 4, { x = 3, y = 1 })
    check(sent.accepted == true, "sent: " .. tostring(sent.reason))
    check(inside.hp == 100 and walksOut.hp == 100, "nothing is hit at the send")
    caster:Advance(0.2)
    walksIn.TransformComponent.WorldPosition = { x = 3.2, y = 0.8 }
    walksOut.TransformComponent.WorldPosition = { x = 8, y = 1 }
    caster:Advance(0.2)
    check(inside.hp == 85, "an enemy inside the circle loses the fixed 15")
    check(online.hp == 85, "standing on the line counts as hit")
    check(hair.hp == 85, "so does a hair of float rounding past it")
    check(justOut.hp == 100 and outside.hp == 100, "just outside the line, or far away, is not hit")
    check(walksIn.hp == 85, "an enemy that walked in before the hit is struck, though it was outside when the skill was sent")
    check(walksOut.hp == 100, "an enemy that walked out before the hit escapes, though it was inside when the skill was sent")
    check(own.hp == 100 and down.hp == 0, "the caster's own side and a fallen enemy are never hit, inside or not")
    caster:Advance(1)
    check(inside.hp == 85, "the circle hits once, and does not follow anyone")
    -- The same coordinates serve the away side: its enemies are the home side's units.
    local home = world:add("homeUnit", "PLAYER", 100, 3, 1)
    check(caster:CastForParticipant(awayParticipant, 4, { x = 3, y = 1 }).accepted == true, "the away side casts at the same field point")
    caster:Advance(0.5)
    check(home.hp == 85 and inside.hp == 85, "it strikes the home side and leaves its own side alone")
end

-- POINT EFFECTS (#137): the pre-hit effect plays once at the centre when the skill is sent, the hit effect once at the centre when it hits, even if it hits nobody; neither lands on the enemies.
do
    local preRuid, hitRuid = string.rep("1", 32), string.rep("2", 32)
    resourceTypes[preRuid], resourceTypes[hitRuid] = ResourceType.AnimationClip, ResourceType.AnimationClip
    local world, caster = battlefield(pointCatalog({ PreHitEffectRUID = preRuid, HitEffectRUID = hitRuid }))
    local inside = world:add("inside", "ENEMY", 100, 3, 1)
    local far = world:add("far", "ENEMY", 100, 9, 1)
    check(caster:CastForParticipant(homeParticipant, 4, { x = 3, y = 1 }).accepted == true, "sent")
    check(#world.pointEffects == 1 and world.pointEffects[1].ruid == preRuid and world.pointEffects[1].x == 3 and world.pointEffects[1].y == 1, "the pre-hit effect plays once at the centre at the send")
    check(inside.pre == nil and far.pre == nil, "and not on the enemies")
    check(caster:CastForParticipant(homeParticipant, 4, { x = 5, y = 1 }).accepted == false and #world.pointEffects == 1, "a refused press shows nothing")
    caster:Advance(0.5)
    check(#world.pointEffects == 2 and world.pointEffects[2].ruid == hitRuid and world.pointEffects[2].x == 3 and world.pointEffects[2].y == 1, "the hit effect plays once at the centre at the hit")
    check(inside.hp == 85 and (inside.effects or 0) == 0, "the enemy in the circle takes the damage but carries no hit effect of its own")
    check(far.hp == 100, "an enemy out of the circle is untouched")
    -- An empty circle: the hit effect still plays, and the use is spent.
    elapse(caster, 8)
    check(caster:CastForParticipant(homeParticipant, 4, { x = -5, y = -2 }).accepted == true, "an empty patch of ground can be chosen")
    caster:Advance(0.5)
    check(#world.pointEffects == 4 and world.pointEffects[4].ruid == hitRuid and world.pointEffects[4].x == -5, "hitting nobody still plays the hit effect at the centre")
    check(caster:GetStatus("home", 4).usesLeft == 1, "and the use is not given back")
    -- A blank effect column shows nothing.
    local quiet, quietCaster = battlefield(pointCatalog())
    quiet:add("enemy", "ENEMY", 100, 3, 1)
    quietCaster:CastForParticipant(homeParticipant, 4, { x = 3, y = 1 })
    quietCaster:Advance(0.5)
    check(#quiet.pointEffects == 0, "no effects are asked for when the columns are blank")
end

-- POINT AND FIELD TOGETHER (#137): a point skill that takes longer than the shared second to hit locks nothing after that second, and does not wait for the next skill.
do
    local world, caster = battlefield(pointCatalog({ HitDelayFrames = "90" }))
    local target = world:add("target", "ENEMY", 100, 3, 1)
    check(caster:CastForParticipant(homeParticipant, 4, { x = 3, y = 1 }).accepted == true, "the slow point skill is sent")
    elapse(caster, 0.5)
    local early = caster:CastForParticipant(homeParticipant, 1, nil)
    check(early.accepted == false and early.reason == "SHARED_COOLDOWN", "inside the shared second another skill cannot be sent")
    check(caster:GetStatus("home", 1).usesLeft == 2, "and keeps its use")
    elapse(caster, 0.5)
    check(caster:GetPendingCount() == 1 and target.hp == 100, "after the shared second the point skill is still on its way")
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "the field skill, with uses and its own cooldown ready, is sent while the point skill is pending")
    elapse(caster, 0.3)
    check(target.hp == 80, "the field skill hits first, at its own delay")
    elapse(caster, 0.3)
    check(target.hp == 65 and caster:GetPendingCount() == 0, "the point skill hits at its own 1.5 s")
    elapse(caster, 0.5)
    local again = caster:CastForParticipant(homeParticipant, 4, { x = 3, y = 1 })
    check(again.accepted == false and again.reason == "SKILL_COOLDOWN", "once the second the field skill started is over, its own 8 s keeps it from being sent again")
end

-- BAR DATA: what the server publishes for the bottom bar. The definition is the table's slots (names and icons exactly as authored, blank stays blank); the state of a
-- player is the uses left and the moment the skill can really be cast again (the longer of the shared and the own cooldown), on the server's clock.
do
    _UtilLogic = { ServerElapsedSeconds = 1000 }
    local catalog = slotOneCatalog()
    local world, caster = battlefield(catalog)
    world:add("enemy", "ENEMY", 1000)
    local definition = caster:Snapshot("PLAYER").definition
    local slot1 = SHIPPED.rows[1]
    check(definition == "1\t" .. slot1.DisplayName .. "\t" .. slot1.IconRUID .. "\t2\t1\tFIELD\t0", "the definition lists slot, name, icon, uses a match, whether the skill can be cast, what it aims at and its radius: " .. definition)
    check(caster:GetStatus("home", 1).usesLeft == 2, "a fresh player has two uses")
    check(#world.published == 0, "nothing is published before a cast")
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "cast")
    check(#world.published == 1 and world.published[1].profile == "home", "an accepted cast publishes the caster's state once")
    local view = projectSkillBar(definition, "", world.published[1].text, 1000.5)[1]
    check(view.count == "1" and view.cooldownText == "14" and view.cooldownSource == "SKILL", "one use gone, ready after the individual 14 s")
    check(projectSkillBar(definition, "", world.published[1].text, 1014)[1].status == "READY", "the wait ends at the published deadline")
    caster:Advance(0.5)
    _UtilLogic.ServerElapsedSeconds = 1000.5
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == false, "the shared second refuses an immediate second press")
    check(#world.published == 1, "a refusal publishes nothing, so the bar keeps what the server last said")
    check(caster:GetStatus("away", 1).usesLeft == 2, "the other player still has two uses")
end

-- BAR SYNC: the ready moments are on the wall clock, the cooldowns on the battle clock; when the two drift apart (a stalled step) the bar is told again.
do
    _UtilLogic = { ServerElapsedSeconds = 1000 }
    local catalog = slotOneCatalog()
    local world, caster = battlefield(catalog)
    world:add("enemy", "ENEMY", 1000)
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true and #world.published == 1, "cast")
    for _ = 1, 180 do
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
        caster:Advance(1 / 60)
    end
    check(#world.published == 1, "clocks that agree send nothing more while it cools: " .. tostring(#world.published))
    _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 2
    for _ = 1, 120 do
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
        caster:Advance(1 / 60)
    end
    check(#world.published == 2 and world.published[2].profile == "home", "a drift of seconds publishes the corrected state once")
    local definition = caster:Snapshot("PLAYER").definition
    local text = world.published[2].text
    check(projectSkillBar(definition, "", text, 1015)[1].status == "COOLDOWN"
        and projectSkillBar(definition, "", text, 1016)[1].status == "READY", "resync moves the deadline by two seconds")
    for _ = 1, 180 do
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
        caster:Advance(1 / 60)
    end
    check(#world.published == 2, "and it is quiet again once they agree")
    -- Past the 14 s cooldown the skill is ready: that is told once, and an idle ready skill never makes the bar chatter after it.
    for _ = 1, 60 * 12 do
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
        caster:Advance(1 / 60)
    end
    check(#world.published == 3 and world.published[3].text == "1\t1\t0.000", "the end of the cooldown is told once: " .. tostring(world.published[3] and world.published[3].text))
    for _ = 1, 60 * 30 do
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
        caster:Advance(1 / 60)
    end
    check(#world.published == 3, "and then nothing for a whole idle half minute: " .. tostring(#world.published))
end

-- BAR SYNC, several slots: the shared second ends on the idle slots too, and that is told once, never every second.
do
    _UtilLogic = { ServerElapsedSeconds = 1000 }
    local base = SHIPPED.rows[1]
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, { copyRow(base, {}), copyRow(base, { SkillId = "skill_second", Slot = "2", CooldownSeconds = "3" }) })), "two built skills load")
    local world, caster = battlefield(catalog)
    world:add("enemy", "ENEMY", 1000)
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "cast slot 1")
    check(string.find(world.published[1].text, "\n2\t2\t1001.000", 1, true) ~= nil, "the idle slot waits for the shared second: " .. world.published[1].text)
    for _ = 1, 60 * 20 do
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
        caster:Advance(1 / 60)
    end
    local settled = #world.published
    check(settled >= 2 and settled <= 3, "the end of the shared second and of the cooldown are told, a few times at most: " .. tostring(settled))
    check(string.find(world.published[settled].text, "\n2\t2\t0.000", 1, true) ~= nil, "slot 2 reads ready")
    for _ = 1, 60 * 30 do
        _UtilLogic.ServerElapsedSeconds = _UtilLogic.ServerElapsedSeconds + 1 / 60
        caster:Advance(1 / 60)
    end
    check(#world.published == settled, "and nothing more while everything idles")
end

-- BAR CASTABLE: only a skill that is built can be requested; a point skill or a control effect is valid data and is shown, but marked not castable.
do
    local base = SHIPPED.rows[1]
    local rows = {
        copyRow(base, {}),
        copyRow(base, { SkillId = "skill_point_stun", Slot = "2", TargetType = "POINT", Radius = "1.4", ControlType = "STUN", StunSeconds = "1" }),
        copyRow(base, { SkillId = "skill_point_knockback", Slot = "3", TargetType = "POINT", Radius = "1.4", ControlType = "KNOCKBACK", KnockbackDistance = "0.8" }),
        copyRow(base, { SkillId = "skill_field_knockback", Slot = "4", ControlType = "KNOCKBACK", KnockbackDistance = "0.8" }),
    }
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), "the mixed table loads: " .. catalog.ErrorMessage)
    local _, caster = battlefield(catalog)
    local lines = {}
    for line in string.gmatch(caster:Snapshot("PLAYER").definition, "[^\n]+") do table.insert(lines, line) end
    check(string.sub(lines[1], -10) == "\t1\tFIELD\t0" and string.sub(lines[2], -12) == "\t1\tPOINT\t1.4", "the built skills are castable, the point stun among them (#139): " .. tostring(lines[2]))
    check(string.sub(lines[3], -12) == "\t1\tPOINT\t1.4", "so is the point knockback (#140): " .. tostring(lines[3]))
    check(string.sub(lines[4], -10) == "\t0\tFIELD\t0", "a field knockback, not built, is not: " .. tostring(lines[4]))
    local tabbed = instance(_PlayerSkillCatalog)
    check(tabbed:LoadFrom(dataset(SHIPPED.columns, { copyRow(base, { DisplayName = "a\tb" }) })) == false and string.find(tabbed.ErrorMessage, "DisplayName", 1, true) ~= nil, "a name with a tab would break the bar's rows: " .. tabbed.ErrorMessage)
    local lined = instance(_PlayerSkillCatalog)
    check(lined:LoadFrom(dataset(SHIPPED.columns, { copyRow(base, { DisplayName = "a\nb" }) })) == false, "and so would a line break")
    local iconed = instance(_PlayerSkillCatalog)
    check(iconed:LoadFrom(dataset(SHIPPED.columns, { copyRow(base, { IconRUID = "a\tb" }) })) == false, "or an icon with one")
end

-- Wire contract: exact legacy-compatible bytes and decoding through the same module.
do
    local codec = _SkillWireCodec
    local bar = codec:EncodeBar({
        { slot = 1, name = "", icon = "", maxUses = 2, castable = true, aims = false, radius = 0,
            detail = { damage = 20, cooldown = 14, controlType = "NONE", primary = 0, secondary = 0 } },
        { slot = 4, name = "緩速", icon = "icon", maxUses = 3, castable = false, aims = true, radius = 1.6,
            detail = { damage = 10, cooldown = 8, controlType = "SLOW", primary = 0.3, secondary = 2.5 } },
    })
    local state = codec:EncodeState({
        { slot = 1, usesLeft = 1, readyAt = 1014.125, cooldownDuration = 14, cooldownSource = "SKILL" },
        { slot = 4, usesLeft = 3, readyAt = 1001, cooldownDuration = 1, cooldownSource = "SHARED" },
    })
    check(bar.definition == "1\t\t\t2\t1\tFIELD\t0\n4\t緩速\ticon\t3\t0\tPOINT\t1.6", "definition bytes do not change")
    check(bar.details == "1\t20\t14\tNONE\t0\t0\t1\n4\t10\t8\tSLOW\t0.3\t2.5\t1", "tooltip appends the frozen Lv1 without altering details")
    check(state == "1\t1\t1014.125\n4\t3\t1001.000\nD\t1\t14\tSKILL\nD\t4\t1\tSHARED", "state order and precision do not change")
    local slots = codec:Decode(bar.definition, bar.details, state)
    check(slots[1].name == "" and slots[1].icon == "" and slots[1].maxUses == 2 and slots[1].castable and not slots[1].aims,
        "blank cells and definition flags round-trip")
    check(slots[2] == nil and slots[4].name == "緩速" and slots[4].icon == "icon" and not slots[4].castable and slots[4].aims and slots[4].radius == 1.6,
        "holes, Unicode, and point definitions round-trip")
    local detail = slots[4].detail
    check(detail.damage == 10 and detail.cooldown == 8 and detail.controlType == "SLOW" and detail.primary == 0.3 and detail.secondary == 2.5,
        "tooltip values round-trip")
    check(slots[1].usesLeft == 1 and slots[1].readyAt == 1014.125 and slots[1].cooldownDuration == 14 and slots[1].cooldownSource == "SKILL",
        "individual cooldown round-trips")
    check(slots[4].readyAt == 1001 and slots[4].cooldownDuration == 1 and slots[4].cooldownSource == "SHARED",
        "shared cooldown round-trips")
    local old = codec:Decode("1\t舊技能\t\t2\t1", "", "D\t1\t14\n1\t0\t1025")
    check(old[1].usesLeft == 0 and old[1].readyAt == 1025 and old[1].cooldownDuration == 14 and old[1].cooldownSource == nil,
        "legacy snapshot retains its duration without inventing a cooldown cause")
    local realtimeBar = codec:EncodeBar({
        { slot = 1, name = "天怒", icon = "", maxUses = 2, castable = true, aims = false, radius = 0,
            detail = { damage = 20, cooldown = 14, controlType = "NONE", primary = 0, secondary = 0, level = 1, leafCost = 3 } },
        { slot = 2, name = "無價", icon = "", maxUses = 2, castable = true, aims = false, radius = 0,
            detail = { damage = 10, cooldown = 1, controlType = "NONE", primary = 0, secondary = 0, level = 1, leafCost = 0 } },
    })
    check(realtimeBar.details == "1\t20\t14\tNONE\t0\t0\t1\t3\n2\t10\t1\tNONE\t0\t0\t1",
        "optional leafCost is appended only when positive: " .. tostring(realtimeBar.details))
    local decodedRealtime = codec:Decode(realtimeBar.definition, realtimeBar.details, "")
    check(decodedRealtime[1].detail.leafCost == 3 and decodedRealtime[2].detail.leafCost == 0, "leafCost round-trips and defaults to 0")
end

-- Realtime leaf cost projection in PlayerSkillBarState: shown and checked only when realtime is true.
do
    local model = newSkillBarState()
    local stubCaster = { CheckSkillPoint = function() return "" end }
    local def = "1\t天怒\t\t2\t1\tFIELD\t0\n2\t破陣\t\t10\t1\tPOINT\t1.4\n3\t未定\t\t2\t1\tFIELD\t0"
    local det = "1\t20\t14\tNONE\t0\t0\t1\t3\n2\t15\t1\tKNOCKBACK\t0.8\t0\t1\t2\n3\t10\t5\tNONE\t0\t0\t1"
    local function frame(isRealtime, leaves)
        return model:Sync({ caster = stubCaster, matchKey = isRealtime and "test:2" or "match-1",
            definition = def, details = det, state = "", realtime = isRealtime, leaves = leaves,
            toFieldX = function(x) return x end }, 0, 100, 4, nil)
    end
    local formal = frame(false, 0).bar.slots
    check(formal[1].leafCost == 0 and formal[1].affordable == true and formal[3].status == "READY", "formal mode ignores leaf cost")
    local live = frame(true, 2).bar.slots
    check(live[1].leafCost == 3 and live[1].affordable == false and live[1].status == "READY", "slot 1 shows unaffordable cost 3 at 2 leaves")
    check(live[2].leafCost == 2 and live[2].affordable == true and live[2].status == "READY", "slot 2 shows affordable cost 2 at 2 leaves")
    check(live[3].leafCost == 0 and live[3].affordable == false and live[3].status == "UNAVAILABLE", "unpriced skill is unavailable in realtime")
    frame(false, 0)
    local formalReq = model:Intent({ caster = stubCaster, matchKey = "match-1", definition = def, details = det, state = "",
        realtime = false, leaves = 0, toFieldX = function(x) return x end }, { kind = "PRESS", slot = 1 }, 0, 100)
    check(formalReq.request ~= nil and formalReq.request.serial == nil and formalReq.cancelSummon == true,
        "formal field cast omits serial")
    frame(true, 2)
    local shortField = model:Intent({ caster = stubCaster, matchKey = "test:2", definition = def, details = det, state = "",
        realtime = true, leaves = 2, toFieldX = function(x) return x end }, { kind = "PRESS", slot = 1 }, 0, 100)
    check(shortField.request ~= nil and shortField.request.serial == 1 and not shortField.cancelSummon,
        "unaffordable realtime field cast keeps armed summon card and carries a serial")
    frame(true, 3)
    local affordField = model:Intent({ caster = stubCaster, matchKey = "test:2", definition = def, details = det, state = "",
        realtime = true, leaves = 3, toFieldX = function(x) return x end }, { kind = "PRESS", slot = 1 }, 0, 100)
    check(affordField.request ~= nil and affordField.request.serial == 2 and affordField.cancelSummon == true,
        "affordable realtime field cast cancels armed summon card and increments serial")
    -- A cooling-down field skill with enough leaves must NOT cancel an armed summon card.
    local coolingBattle = { caster = stubCaster, matchKey = "test:2", definition = def, details = det, state = "1\t1\t114",
        realtime = true, leaves = 5, toFieldX = function(x) return x end }
    model:Sync(coolingBattle, 0, 100, 4, nil)
    local coolingField = model:Intent(coolingBattle, { kind = "PRESS", slot = 1 }, 0, 100)
    check(coolingField.request ~= nil and coolingField.cancelSummon == false,
        "cooling-down realtime field skill with enough leaves keeps armed summon card")
    frame(true, 1)
    local aimPoint = model:Intent({ caster = stubCaster, matchKey = "test:2", definition = def, details = det, state = "",
        realtime = true, leaves = 1, toFieldX = function(x) return x end }, { kind = "PRESS", slot = 2 }, 0, 100)
    check(aimPoint.cancelSummon == true, "point skill entering aim cancels armed summon card")
    -- While aiming a point skill, pressing an unaffordable field skill keeps the point aim intact and sends no request.
    local keptAim = model:Intent({ caster = stubCaster, matchKey = "test:2", definition = def, details = det, state = "",
        realtime = true, leaves = 2, toFieldX = function(x) return x end }, { kind = "PRESS", slot = 1 }, 0, 100)
    check(keptAim.request == nil and model:Sync({ caster = stubCaster, matchKey = "test:2", definition = def, details = det, state = "",
        realtime = true, leaves = 2, toFieldX = function(x) return x end }, 0, 100, 4, nil).aim.mode == "AIMING",
        "unaffordable field skill press keeps active point skill aim intact")
    check(model:Intent({ caster = stubCaster, matchKey = "test:2", definition = def, details = det, state = "",
        realtime = true, leaves = 2, toFieldX = function(x) return x end }, { kind = "PRESS", slot = 3 }, 0, 100).request == nil,
        "unpriced realtime skill sends no request")
end

-- BAR VIEW: one slot as the client shows it, from the published texts and the server clock.
do
    local def = "1\t天怒\ticonA\t2\t1\n3\t\t\t1\t1\n4\t點選技\t\t2\t0"
    local function view(slot, stateText, now) return projectSkillBar(def, "", stateText, now)[slot] end
    local ready = view(1, "", 100)
    check(ready.hasSkill and ready.key == "1" and ready.name == "天怒" and ready.icon == "iconA", "a ready slot shows key, name and icon")
    check(ready.status == "READY" and ready.count == "2" and ready.cooldownText == "", "full uses and no wait when nothing was cast")
    local cooling = view(1, "1\t1\t114", 100.2)
    check(cooling.status == "COOLDOWN" and cooling.count == "1" and cooling.cooldownText == "14", "cooling shows the wait rounded up: " .. cooling.cooldownText)
    check(view(1, "1\t1\t114", 113.5).cooldownText == "1" and view(1, "1\t1\t114", 114).status == "READY", "the last fraction shows 1, and the wait ends at the ready moment")
    check(cooling.cooldownSource == "UNKNOWN" and cooling.maskFill == 1, "legacy three-column state does not claim a source or duration")
    local legacy = view(1, "D\t1\t1\n1\t1\t101", 100.5)
    check(legacy.cooldownSource == "UNKNOWN" and legacy.maskFill == 0.5, "old D rows retain a sweep without guessing a source, in either order")
    local individual = view(1, "D\t1\t1\tSKILL\n1\t1\t101", 100.5)
    check(individual.cooldownSource == "SKILL" and individual.maskFill == 0.5, "an explicit short individual cooldown stays individual even before its state row")
    local spent = view(1, "1\t0\t114", 100)
    check(spent.status == "EXHAUSTED" and spent.count == "0" and spent.cooldownText == "" and spent.exhaustedText == "用完", "no uses: marked as used up with no countdown")
    local blank = view(3, "", 100)
    check(blank.name == "技能 3" and blank.icon == "" and blank.key == "3" and blank.status == "READY", "an empty name and icon keep the key and show the fallback name")
    local none = view(2, "", 100)
    check(none.hasSkill == false and none.status == "EMPTY", "a slot with no skill is empty and casts nothing")
    check(view(1, "garbage", 100).status == "READY", "an unreadable state falls back to the full definition")
    check(ready.mask == "" and cooling.mask == "DARK" and spent.mask == "GRAY" and none.mask == "", "a cooling slot is covered dark, a used-up one grey, a ready or empty one not at all")
    local locked = view(4, "", 100)
    check(locked.hasSkill and locked.name == "點選技" and locked.status == "UNAVAILABLE" and locked.mask == "GRAY" and locked.cooldownText == "", "a skill that is not built shows but sends nothing")
end

-- Exercise the HUD's three entry points, with no fake UI or access to private state.
do
    local model = newSkillBarState()
    local calls = 0
    local session = { CheckSkillPoint = function(_, x, y)
        calls = calls + 1
        if x < 0 then return "OUT_OF_BOUNDS" end
        if x == 2.5 then return "BLOCKED" end
        return ""
    end }
    local key, faction, state, now, serverNow = "first", "PLAYER", "", 0, 100
    local function battle()
        return { caster = session, matchKey = key, state = state,
            toFieldX = function(x) return _BattleView:ProjectX(x, faction == "ENEMY" and -1 or 1) end,
            definition = "1\tField\t\t2\t1\tFIELD\t0\n2\tLegacy\t\t2\t1\n4\tPoint\t\t3\t1\tPOINT\t1.6",
            details = "4\t15\t14\tKNOCKBACK\t0.8\t0" }
    end
    local function frame(pointer)
        return model:Sync(battle(), now, serverNow, 4, pointer ~= nil and function() return pointer end or nil)
    end
    local function press(slot) return model:Intent(battle(), { kind = "PRESS", slot = slot }, now, serverNow) end
    local function cancel() return model:Intent(battle(), { kind = "CANCEL" }, now, serverNow) end
    local function confirm(x, overUi)
        return model:Intent(battle(), { kind = "CONFIRM", x = x, y = 1, overUi = overUi }, now, serverNow).request
    end
    local function reply(serial, reason, matchKey, origin)
        return model:Reply(battle(), { origin = origin or session, matchKey = matchKey or key,
            serial = serial, accepted = reason == "", reason = reason }, now)
    end

    check(not press(4).playClick, "an undrawn slot does not respond")
    local initial = frame()
    check(initial.aim.mode == "NONE" and not initial.bar.slots[2].aims, "a legacy slot defaults to field")
    local area = initial.bar.slots[4]
    check(area.aims and area.radius == 1.6 and area.detail.primary == 0.8, "point preview and tooltip have their published facts")
    area.detail.primary = 99
    check(frame().bar.slots[4].detail.primary == 0.8, "a caller cannot change the decoded facts")
    check(press(4).playClick and frame().aim.slot == 4 and frame().aim.mode == "AIMING", "a point slot enters aim")
    check(not press(4).playClick and not press(3).request, "reselecting or pressing an empty slot has no effect")
    local overUi = frame({ x = 3, y = 1, overUi = true }).aim.point
    check(not overUi.shown and calls == 0, "the ring is hidden over the HUD and the field is not checked")
    check(not confirm(3, true) and not confirm(-1) and not confirm(2.5), "HUD, out-of-bounds and blocked points do not send")
    local blockedPoint = frame({ x = 2.5, y = 1 }).aim.point
    check(blockedPoint.shown and not blockedPoint.valid and blockedPoint.reason == "BLOCKED", "the blocked centre still previews")
    faction = "ENEMY"
    local mirrored = frame({ x = -2, y = 1 }).aim.point
    check(mirrored.shown and mirrored.valid and mirrored.shownX == -2 and mirrored.x == 3, "away preview renders at the cursor but validates the unmirrored point")
    local first = confirm(-2)
    check(first.slot == 4 and first.x == 3 and first.y == 1 and first.serial == 1, "confirmation sends the same point exactly once")
    check(not confirm(-2) and not press(1).request and not cancel().playClick, "a pending confirmation blocks another click, cast, or cancel")
    check(not reply(first.serial, "BAD_POINT", "old").rejection and not reply(first.serial, "BAD_POINT", nil, {}).rejection
        and not reply(first.serial + 1, "BAD_POINT").rejection and frame().aim.mode == "CONFIRMING",
        "wrong match, origin or serial cannot close or flash the selection")
    local refusal = reply(first.serial, "BAD_POINT").rejection
    check(refusal.slot == 4 and refusal.reason == "BAD_POINT" and frame().aim.mode == "NONE", "matching refusal closes and flashes the confirmed slot")
    press(4)
    check(not reply(first.serial, "BAD_POINT").rejection and frame().aim.mode == "AIMING", "an old reply does not touch a fresh selection")
    local second = confirm(-2)
    now = 2
    check(frame().aim.mode == "CONFIRMING", "the timeout boundary still permits a reply")
    now = 2.01
    check(not reply(second.serial, "BAD_POINT").rejection and frame().aim.mode == "NONE", "late replies are ignored even before the next frame")
    check(press(4).playClick and cancel().playClick and not cancel().playClick, "only an unsent selection can be cancelled")

    faction = "PLAYER"
    frame()
    press(4)
    local cooling = "1\t1\t114\nD\t1\t14\tSKILL"
    state = cooling
    local blocked = press(1)
    check(not blocked.request and blocked.bar.slots[1].status == "COOLDOWN", "a fresh cooldown keeps aim and immediately updates the ready-looking slot")
    state = "1\t1\t0"
    check(not press(1).request, "a clear before redraw cannot interrupt aim while the HUD still shows cooldown")
    state, serverNow = cooling, 115
    check(not press(1).request, "an elapsed deadline cannot override the drawn cooldown")
    local syncing = frame().bar.slots[1]
    check(syncing.status == "SYNCING" and syncing.displayCooldownText == "同步中" and not press(1).request,
        "the elapsed deadline shows SYNCING while aiming and still blocks the field skill")
    cancel()
    local cancelled = frame().bar.slots[1]
    check(cancelled.status == "READY" and not cancelled.flashReady, "cancel before authoritative clear does not flash")
    press(4)
    check(press(1).bar.slots[1].status == "SYNCING", "a ready-looking elapsed slot acknowledges the wait immediately")
    state = "1\t1\t0"
    check(not press(1).request, "the authoritative clear still needs to be drawn")
    check(frame().bar.slots[1].flashReady and not frame().bar.slots[1].flashReady, "clearing SYNCING flashes for one projection")
    check(press(1).request.slot == 1 and frame().aim.mode == "NONE", "a drawn and currently ready field slot replaces aim")
    check(not reply(0, "SKILL_COOLDOWN", "old").rejection and reply(0, "SKILL_COOLDOWN").rejection.slot == 1,
        "only the current field refusal routes to the last sent field slot")
    state = "1\t1\t129\nD\t1\t14\tSKILL\n4\t0\t0"
    check(press(1).request.slot == 1 and press(4).rejection.reason == "NO_USES",
        "idle cooldown defers to the server, exhausted skills refuse locally")

    state = ""
    press(4)
    local epoch = frame().bar.epoch
    key = "second"
    check(not confirm(3) and not press(1).request, "events before a new frame cannot use old match state")
    local nextFrame = frame()
    check(nextFrame.aim.mode == "NONE" and nextFrame.bar.epoch ~= epoch, "new match retires selection and drawn facts")
    press(4)
    local third = confirm(3)
    check(third.serial > second.serial, "serials are unique across matches")
    reply(third.serial, "")
    check(frame().aim.mode == "NONE", "a matching acceptance releases confirmation")
    press(4)
    session = { CheckSkillPoint = session.CheckSkillPoint }
    check(not press(1).request and frame().aim.mode == "NONE", "another session with the same key also retires old state")
    press(4)
    check(model:Sync(nil, now, serverNow, 4, nil).aim.mode == "NONE", "leaving the battle clears aim")
end

-- PERSONAL LOADOUT (#155): PlayerSkillCaster resolves per-player reordered/fifth/empty slots without disturbing legacy profiles.
do
    local fifth = copyRow(SHIPPED.rows[1], { SkillId = "fixture_fifth", Slot = "", DisplayName = "備戰第五招", Damage = "33", UsesPerMatch = "4", CooldownSeconds = "6", CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" })
    local stun = pointRow({ SkillId = "skill_point_stun", Slot = "2", Damage = "12", CooldownSeconds = "12", UsesPerMatch = "2", Radius = "1.4", ControlType = "STUN", StunSeconds = "1" })
    local knock = pointRow({ SkillId = "skill_point_knockback", Slot = "3", Damage = "15", CooldownSeconds = "9", UsesPerMatch = "2", Radius = "1.4", ControlType = "KNOCKBACK", KnockbackDistance = "0.8" })
    local rows = {
        copyRow(SHIPPED.rows[1], { CastEffectRUID = "", HitEffectRUID = "", PreHitEffectRUID = "", CastSoundRUID = "" }),
        stun,
        knock,
        pointRow({}),
        fifth,
    }
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), "five-skill catalog loads: " .. catalog.ErrorMessage)
    local world, caster = battlefield(catalog, { "fixture_fifth", "", "skill_field_damage", "skill_point_stun" }, "emptyUser", { "", "", "", "" })
    local enemy = world:add("enemy", "ENEMY", 200, 3, 1)

    check(caster:ResolveSkill("home", 1).SkillId == "fixture_fifth", "reordered fifth skill resolves in slot 1")
    check(caster:ResolveSkill("home", 2) == nil, "cleared slot 2 resolves to nil")
    check(caster:ResolveSkill("home", 3).SkillId == "skill_field_damage", "reordered field skill resolves in slot 3")
    check(caster:ResolveSkill("home", 4).SkillId == "skill_point_stun", "reordered point stun resolves in slot 4")
    check(caster:ResolveSkill("away", 1) == nil, "an unbound profile cannot borrow default slots")
    check(caster:ResolveSkill("emptyUser", 1) == nil and caster:ResolveSkill("emptyUser", 4) == nil, "all-empty loadout never falls back to defaults")

    local homeBar = caster:Snapshot("PLAYER")
    local decodedHome = _SkillWireCodec:Decode(homeBar.definition, homeBar.details, "")
    check(decodedHome[1].name == "備戰第五招" and decodedHome[2] == nil and decodedHome[3].name == SHIPPED.rows[1].DisplayName and decodedHome[4].aims,
        "bar definition aligns with player slot numbers and leaves cleared slots absent: " .. tostring(homeBar.definition))
    local emptyBar = caster:Snapshot("ENEMY")
    check(emptyBar.definition == "" and emptyBar.details == "" and #caster:CaptureSlotState("emptyUser") == 0,
        "all-empty loadout builds an empty bar and empty state")

    check(caster:CastForParticipant(homeParticipant, 2, nil).reason == "NO_SKILL", "cleared slot cannot be cast")
    check(caster:CastForParticipant({ profile = "emptyUser", side = "PLAYER" }, 1, nil).reason == "NO_SKILL", "all-empty loadout casts nothing")
    check(caster:CastForParticipant(homeParticipant, 3, { x = 3, y = 1 }).reason == "NOT_POINT_SKILL", "swapped field skill keeps field validation in its new slot")
    local firstCast = caster:CastForParticipant(homeParticipant, 1, nil)
    check(firstCast.accepted == true and firstCast.skillId == "fixture_fifth", "fifth skill casts from slot 1")
    elapse(caster, 1)
    check(caster:CastForParticipant(homeParticipant, 4, { x = 3, y = 1 }).accepted == true, "swapped point stun casts from slot 4")
    caster:Advance(0.5)
    check(enemy.hp == 200 - 33 - 12 and caster:GetStatus("home", 1).usesLeft == 3 and caster:GetStatus("home", 4).usesLeft == 1,
        "hits use the resolved skills and track uses per equipped skill")

    caster:Reset()
    check(caster:ResolveSkill("home", 1).SkillId == "fixture_fifth" and caster:GetStatus("home", 1).usesLeft == 4 and caster:GetPendingCount() == 0,
        "Reset keeps personal loadouts while resetting cooldowns, uses, and pending casts")

    world, caster = battlefield(catalog)
    check(caster:ResolveSkill("away", 1).SkillId == "skill_field_damage", "a bound side without loadout gets legacy order")
    check(caster:ResolveSkill("home", 1).SkillId == "skill_field_damage", "Configure starts a fresh match with cleared personal loadouts")
end

-- POINT (#137): pure PlayerSkillCaster rules over the 4-method BattleSession seam and a RectTileMap stub (no BattleSession fixture loaded).
do
    local function pointArena()
        local blocked, missing, units, queued = {}, {}, {}, {}
        local tiles = {
            ToCellPosition = function(_, pos) return { x = math.floor(pos.x), y = math.floor(pos.y) } end,
            GetTile = function(_, cell)
                local key = tostring(cell.x) .. "," .. tostring(cell.y)
                if missing[key] then return nil end
                return { IsCollidable = blocked[key] == true }
            end,
        }
        local sides = {
            ["u-home"] = { profile = "home", side = "PLAYER" },
            ["u-away"] = { profile = "away", side = "ENEMY" },
        }
        local session = { MatchKey = "match-1", SessionGeneration = 7, Phase = "DEPLOYMENT", active = true }
        function session:IsBattleActive() return self.active end
        function session:SkillSideForUser(userId) return sides[userId] end
        function session:GetLivingUnits(faction)
            local living = {}
            for _, unit in ipairs(units) do
                if unit.faction == faction and unit.hp > 0 then table.insert(living, unit) end
            end
            return living
        end
        function session:QueueSkillHit(target, skill, playEffectOnTarget, afterHit)
            target.hp = math.max(0, target.hp - skill.Damage)
            table.insert(queued, { target = target, amount = skill.Damage, playEffectOnTarget = playEffectOnTarget, afterHit = afterHit })
        end
        local entity = {
            GetChildByName = function(_, name)
                if name == "RectTileMap" then
                    return { GetComponent = function(_, typeName) if typeName == "RectTileMapComponent" then return tiles end end }
                end
            end,
            GetComponent = function(_, typeName)
                if typeName == "script.BattleSession" then return session end
            end,
        }
        local caster = instance(_PlayerSkillCaster)
        caster.Entity = entity
        caster._T.catalog, caster._T.session = shippedCatalog(), session
        caster._T.loadouts, caster._T.sides = {}, {}
        caster:Reset()
        assert(caster:BindSide("PLAYER", "home", nil))
        assert(caster:BindSide("ENEMY", "away", nil))
        session.Phase = "BATTLE"
        local function addUnit(name, faction, hp, x, y)
            local unit = { name = name, faction = faction, hp = hp, TransformComponent = { WorldPosition = { x = x, y = y } } }
            table.insert(units, unit)
            return unit
        end
        return { caster = caster, session = session, blocked = blocked, missing = missing, queued = queued, addUnit = addUnit }
    end

    local arena = pointArena()
    local caster = arena.caster
    local mine = arena.addUnit("home_1", "PLAYER", 400, 3.2, 1)
    local near = arena.addUnit("away_near", "ENEMY", 400, 3, 1)
    local far = arena.addUnit("away_far", "ENEMY", 400, -6, 0)
    arena.blocked["2,2"] = true
    arena.missing["5,5"] = true

    check(caster:CheckSkillPoint(0, 0) == "", "ordinary ground is a legal centre")
    check(caster:CheckSkillPoint(-15, -8) == "" and caster:CheckSkillPoint(14.99, 7.99) == "", "the smallest edge of the field is inside, up to just short of the largest")
    check(caster:CheckSkillPoint(15, 0) == "OUT_OF_BOUNDS" and caster:CheckSkillPoint(0, 8) == "OUT_OF_BOUNDS", "the largest edge is outside")
    check(caster:CheckSkillPoint(-15.01, 0) == "OUT_OF_BOUNDS" and caster:CheckSkillPoint(0, -8.01) == "OUT_OF_BOUNDS", "so is anything past the smallest edge")
    check(caster:CheckSkillPoint(0 / 0, 0) == "OUT_OF_BOUNDS", "a number that is not a number is outside")
    check(caster:CheckSkillPoint(2.5, 2.5) == "BLOCKED", "an obstacle cell is not a centre")
    check(caster:CheckSkillPoint(5.5, 5.5) == "BLOCKED", "a cell with no ground is not a centre")
    check(caster:CheckSkillPoint(7, 0) == "" and caster:CheckSkillPoint(-7, 0) == "", "either half of the field is open: the point is not bound to the caster's side")
    check(caster:CheckSkillPoint(3, 1) == "" and caster:CheckSkillPoint(3.2, 1) == "", "standing on or near a unit does not make it illegal")

    local home = caster:TryCastSkillForUser("u-home", 4, { x = 3, y = 1 })
    check(home.accepted == true and home.skillId == "skill_point_damage", "the home player sends the point skill: " .. tostring(home.reason))
    caster:Advance(1 / 60)
    check(near.hp == 390 and far.hp == 400 and mine.hp == 400, "it hits the enemy in the circle for the table's damage and nobody else")
    check(#arena.queued == 1 and arena.queued[1].amount == 10 and arena.queued[1].playEffectOnTarget == false and type(arena.queued[1].afterHit) == "function", "point hit delegates centre VFX and attaches control callback for SLOW slot")
    local away = caster:TryCastSkillForUser("u-away", 4, { x = 3, y = 1 })
    check(away.accepted == true, "the away player sends at the same field coordinates: " .. tostring(away.reason))
    caster:Advance(1 / 60)
    check(mine.hp == 390 and near.hp == 390, "it hits the home unit in the circle and spares its own side")
    for _, who in ipairs({ "u-home", "u-away" }) do
        local refused = caster:TryCastSkillForUser(who, 4, { x = 2.5, y = 2.5 })
        check(refused.accepted == false and refused.reason == "BAD_POINT", who .. " is refused the obstacle cell by the same rule: " .. tostring(refused.reason))
    end
    local stranger = caster:TryCastSkillForUser("u-spectator", 4, { x = 3, y = 1 })
    check(stranger.accepted == false and stranger.reason == "NOT_PARTICIPANT", "a spectator casts nothing")

    -- An obstacle between the centre and an enemy inside the circle blocks nothing: the damage has no line of sight.
    local walled = pointArena()
    local behind = walled.addUnit("away_behind", "ENEMY", 400, 4.4, 1.5)
    walled.blocked["3,1"] = true
    check(walled.caster:CheckSkillPoint(2.9, 1.5) == "" and walled.caster:CheckSkillPoint(3.5, 1.5) == "BLOCKED", "the centre is on open ground, the cell between it and the enemy is an obstacle")
    check(walled.caster:TryCastSkillForUser("u-home", 4, { x = 2.9, y = 1.5 }).accepted == true, "the cast is accepted")
    walled.caster:Advance(1 / 60)
    check(behind.hp == 390, "an enemy inside the circle behind an obstacle is struck all the same")

    -- The sender is told what became of every confirmation, once, with the match and the serial it sent.
    local replies = {}
    local fresh = pointArena()
    fresh.blocked["2,2"] = true
    fresh.caster.ReceiveCastReply = function(_, matchKey, serial, accepted, reason, targetUserId)
        table.insert(replies, { matchKey = matchKey, serial = serial, accepted = accepted, reason = reason, to = targetUserId })
    end
    local previousSender = senderUserId
    senderUserId = "u-home"
    fresh.caster:RequestCastPlayerSkillAt(4, 3, 1, 7)
    check(#replies == 1 and replies[1].serial == 7 and replies[1].accepted == true and replies[1].reason == "" and replies[1].matchKey == "match-1" and replies[1].to == "u-home", "an accepted confirmation is answered to its sender with its serial")
    senderUserId = "u-away"
    fresh.caster:RequestCastPlayerSkillAt(4, 2.5, 2.5, 3)
    check(#replies == 2 and replies[2].serial == 3 and replies[2].accepted == false and replies[2].reason == "BAD_POINT" and replies[2].to == "u-away", "a refused one is answered with the reason, to its sender only")
    check(fresh.caster:GetStatus("away", 4).usesLeft == 3, "and it cost nothing")
    senderUserId = "u-spectator"
    fresh.caster:RequestCastPlayerSkillAt(4, 3, 1, 1)
    check(#replies == 3 and replies[3].accepted == false and replies[3].reason == "NOT_PARTICIPANT" and replies[3].to == "u-spectator", "a spectator is answered too")
    fresh.session.active = false
    fresh.session.Phase = "RESULT"
    senderUserId = "u-away"
    fresh.caster:RequestCastPlayerSkillAt(4, 3, 1, 9)
    check(#replies == 4 and replies[4].accepted == false and replies[4].reason == "NOT_BATTLE" and replies[4].serial == 9, "a confirmation that arrives after the battle is over is refused, and answered")
    senderUserId = previousSender
end

print("[VRF][PlayerSkill] rules PASS checks=" .. tostring(checkCount()))
