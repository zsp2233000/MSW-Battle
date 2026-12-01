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
local function battlefield(catalog)
    local world = { active = true, units = {}, casts = {}, sounds = {} }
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
    function world:PlaySkillCastEffect(profile, effectRUID, offsetX, offsetY) table.insert(self.casts, { profile = profile, ruid = effectRUID }) end
    function world:PlaySkillPreHitEffect(target, effectRUID) target.pre = (target.pre or 0) + 1; target.preRuid = effectRUID end
    -- A point skill's centre is judged by the session's one placement rule; the fake blocks whatever a test says is blocked. Its effects play at the point.
    world.pointEffects = {}
    function world:CheckSkillPoint(x, y)
        if self.blocked ~= nil and self.blocked(x, y) then return "BLOCKED" end
        return ""
    end
    function world:PlaySkillPointEffect(x, y, effectRUID, offsetX, offsetY) table.insert(self.pointEffects, { x = x, y = y, ruid = effectRUID, offsetX = offsetX, offsetY = offsetY }) end
    world.published = {}
    function world:PublishSkillState(profile, text) table.insert(self.published, { profile = profile, text = text }) end
    function world:PlaySkillCastSound(profile, soundRUID) table.insert(self.sounds, { profile = profile, ruid = soundRUID }) end
    function world:add(name, faction, hp, x, y)
        local unit = { name = name, faction = faction, hp = hp or 100, TransformComponent = { WorldPosition = { x = x or 0, y = y or 0 } } }
        table.insert(self.units, unit)
        return unit
    end
    local caster = instance(_PlayerSkillCaster)
    caster:Configure(catalog, world)
    return world, caster
end

local function shippedCatalog()
    local catalog = instance(_PlayerSkillCatalog)
    assert(catalog:LoadFrom(dataset(SHIPPED.columns, SHIPPED.rows)), catalog.ErrorMessage)
    return catalog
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
    for line in string.gmatch(_PlayerSkillSlotSnapshot:EncodeBar(catalog, caster).definition, "[^\n]+") do table.insert(lines, line) end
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
    local definition = _PlayerSkillSlotSnapshot:EncodeBar(catalog, caster).definition
    local slot1 = SHIPPED.rows[1]
    check(definition == "1\t" .. slot1.DisplayName .. "\t" .. slot1.IconRUID .. "\t2\t1\tFIELD\t0", "the definition lists slot, name, icon, uses a match, whether the skill can be cast, what it aims at and its radius: " .. definition)
    check(caster:GetStatus("home", 1).usesLeft == 2, "a fresh player has two uses")
    check(#world.published == 0, "nothing is published before a cast")
    check(caster:CastForParticipant(homeParticipant, 1, nil).accepted == true, "cast")
    check(#world.published == 1 and world.published[1].profile == "home", "an accepted cast publishes the caster's state once")
    local snapshot = _PlayerSkillSlotSnapshot:Decode(definition, "", world.published[1].text)
    local view = _PlayerSkillSlotSnapshot:SlotView(snapshot, 1, 1000.5)
    check(view.count == "1" and view.cooldownText == "14" and view.cooldownSource == "SKILL", "one use gone, ready after the individual 14 s")
    check(_PlayerSkillSlotSnapshot:SlotView(snapshot, 1, 1014).status == "READY", "the wait ends at the published deadline")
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
    local definition = _PlayerSkillSlotSnapshot:EncodeBar(catalog, caster).definition
    local updated = _PlayerSkillSlotSnapshot:Decode(definition, "", world.published[2].text)
    check(_PlayerSkillSlotSnapshot:SlotView(updated, 1, 1015).status == "COOLDOWN"
        and _PlayerSkillSlotSnapshot:SlotView(updated, 1, 1016).status == "READY", "resync moves the deadline by two seconds")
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
    for line in string.gmatch(_PlayerSkillSlotSnapshot:EncodeBar(catalog, caster).definition, "[^\n]+") do table.insert(lines, line) end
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

-- BAR VIEW: one slot as the client shows it, from the published texts and the server clock.
do
    local module = _PlayerSkillSlotSnapshot
    local def = "1\t天怒\ticonA\t2\t1\n3\t\t\t1\t1\n4\t點選技\t\t2\t0"
    local function view(slot, stateText, now) return module:SlotView(module:Decode(def, "", stateText), slot, now) end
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
    check(spent.canRequest == false and cooling.canRequest == true and ready.canRequest == true, "a used-up slot cannot send; a cooling one is left to the server")
    local blank = view(3, "", 100)
    check(blank.name == "技能 3" and blank.icon == "" and blank.key == "3" and blank.status == "READY" and blank.canRequest == true, "an empty name and icon keep the key and show the fallback name")
    local none = view(2, "", 100)
    check(none.hasSkill == false and none.canRequest == false, "a slot with no skill is empty and casts nothing")
    check(view(1, "garbage", 100).status == "READY", "an unreadable state falls back to the full definition")
    check(ready.mask == "" and cooling.mask == "DARK" and spent.mask == "GRAY" and none.mask == "", "a cooling slot is covered dark, a used-up one grey, a ready or empty one not at all")
    local locked = view(4, "", 100)
    check(locked.hasSkill and locked.name == "點選技" and locked.status == "UNAVAILABLE" and locked.canRequest == false and locked.mask == "GRAY" and locked.cooldownText == "", "a skill that is not built shows but sends nothing")
end

-- AIM (#137): the point skill's aiming as the client keeps it. The server is the one that decides; this is only the state of the pointing and what the cursor shows.
do
    local aimFlow = instance(_PlayerSkillAim)
    local def = "1\t天怒\ticonA\t2\t1\tFIELD\t0\n4\t高空箭\t\t3\t1\tPOINT\t1.6\n2\t舊技\t\t2\t1"
    local function views(stateText, now)
        local snapshot = _PlayerSkillSlotSnapshot:Decode(def, "", stateText)
        local shown = {}
        for slot = 1, 4 do shown[slot] = _PlayerSkillSlotSnapshot:SlotView(snapshot, slot, now) end
        return shown
    end
    check(not views("", 100)[2].aims and views("", 100)[2].radius == 0, "a legacy definition defaults to a field skill with no radius")
    check(views("", 100)[4].aims == true and views("", 100)[1].aims == false, "a point skill is a slot that aims")
    check(views("", 100)[4].radius == 1.6, "and its slot carries the radius the ring is drawn with")

    -- What the cursor shows: nothing over the HUD, the ring over the field, red where the field's rule refuses the centre.
    local calls = {}
    local session = { MatchKey = "match-1", CheckSkillPoint = function(_, x, y)
        table.insert(calls, { x = x, y = y })
        if x < 0 then return "OUT_OF_BOUNDS" end
        if x == 2.5 then return "BLOCKED" end
        return ""
    end }
    local over = aimFlow:Preview(session, "PLAYER", Vector2(3, 1), true)
    check(over.shown == false and over.valid == false and #calls == 0, "over the HUD the ring is hidden and the field is not asked")
    local good = aimFlow:Preview(session, "PLAYER", Vector2(3, 1), false)
    check(good.shown and good.valid and good.x == 3 and good.y == 1 and good.shownX == 3 and good.shownY == 1, "over legal ground the ring shows, legal")
    local outside = aimFlow:Preview(session, "PLAYER", Vector2(-1, 0), false)
    check(outside.shown and outside.valid == false and outside.reason == "OUT_OF_BOUNDS", "outside the field the ring shows, red")
    check(aimFlow:Preview(session, "PLAYER", Vector2(2.5, 1), false).valid == false, "an obstacle is red as well")
    local mirrored = aimFlow:Preview(session, "ENEMY", Vector2(-2, 1), false)
    check(calls[#calls].x == 3 and calls[#calls].y == 1, "the away viewer's cursor is asked of the field at the turned-back point")
    check(mirrored.shown and mirrored.valid and mirrored.x == 3 and mirrored.shownX == -2, "and the ring stays where the viewer sees the cursor")

    -- The pointing: a slot that aims starts it, any other available slot sends at once, and nothing is sent until the field is clicked.
    local bar = views("", 100)
    local function aim() return aimFlow:View() end
    local function press(slot)
        local view = bar[slot]
        return aimFlow:PressSlot(session, slot, view, view.status == "READY", 0)
    end
    check(aim().mode == "NONE", "nothing is being aimed at the start")
    local pressed = press(4)
    check(pressed.kind == "AIM" and aim().mode == "AIMING" and aim().slot == 4, "pressing the point skill starts aiming at it")
    check(press(4).kind == "IGNORE" and aim().mode == "AIMING", "pressing it again changes nothing")
    check(aimFlow:Cancel(session, 10.1) == true and aim().mode == "NONE", "Esc or the right button cancels the aiming")
    check(aimFlow:Cancel(session, 10.1) == false, "and has nothing to cancel the second time")
    press(4)
    local cast = press(1)
    check(cast.kind == "CAST_FIELD" and cast.slot == 1 and aim().mode == "NONE", "the field skill's key closes the aiming and sends at once")
    check(press(1).kind == "CAST_FIELD" and aim().mode == "NONE", "and sends at once when nothing was being aimed at")
    check(press(3).kind == "IGNORE", "an empty slot does nothing")
    bar = views("4\t0\t0", 100)
    local emptyUses = press(4)
    check(emptyUses.kind == "REJECT" and emptyUses.reason == "NO_USES" and aim().mode == "NONE", "a used-up point skill only shows refusal feedback")
    -- Only an available field skill closes the aiming: one still cooling would only be refused, so it leaves the pointing alone; with nothing aimed it still goes to the server.
    bar = views("1\t1\t114", 100)
    press(4)
    check(press(1).kind == "IGNORE" and aim().mode == "AIMING" and aim().slot == 4, "a field skill that is still cooling leaves the aiming alone")
    aimFlow:Cancel(session, 10.1)
    check(press(1).kind == "CAST_FIELD", "with nothing aimed, a press a hair early still goes to the server")
    bar = views("", 100)

    -- The click: only on legal ground and only off the HUD; the others change nothing and keep the aiming.
    press(4)
    check(aimFlow:ConfirmAt(session, "PLAYER", Vector2(3, 1), true, 10).kind == "IGNORE" and aim().mode == "AIMING", "a click on the HUD sends nothing and keeps aiming")
    check(aimFlow:ConfirmAt(session, "PLAYER", Vector2(-1, 0), false, 10).kind == "IGNORE" and aim().mode == "AIMING", "a click outside the field sends nothing and keeps aiming")
    check(aimFlow:ConfirmAt(session, "PLAYER", Vector2(2.5, 1), false, 10).kind == "IGNORE" and aim().mode == "AIMING", "a click on an obstacle sends nothing and keeps aiming")
    local sent = aimFlow:ConfirmAt(session, "PLAYER", Vector2(3, 1), false, 10)
    check(sent.kind == "SEND" and sent.slot == 4 and sent.x == 3 and sent.y == 1 and sent.serial == 1, "a click on legal ground sends the field point with a serial")
    check(aim().mode == "CONFIRMING", "and waits for the server's word")
    check(aimFlow:ConfirmAt(session, "PLAYER", Vector2(3, 1), false, 10.1).kind == "IGNORE", "a second click while waiting sends nothing")
    check(press(1).kind == "IGNORE" and aimFlow:Cancel(session, 10.1) == false and aim().mode == "CONFIRMING", "nor does a key, nor a cancel")

    -- The server's word: only the answer to the confirmation in flight, from the match it was sent in, counts.
    aimFlow:Reply(session, "match-1", 7, false, "BAD_POINT", 10.2)
    check(aim().mode == "CONFIRMING", "an answer to another confirmation is ignored")
    aimFlow:Reply(session, "old-match", 1, false, "NOT_BATTLE", 10.2)
    check(aim().mode == "CONFIRMING", "so is an answer from another match")
    aimFlow:Reply(session, "match-1", 1, true, "", 10.2)
    check(aim().mode == "NONE", "the accepted answer ends the pointing")
    aimFlow:Reply(session, "match-1", 1, false, "NOT_BATTLE", 10.2)
    check(aim().mode == "NONE", "an answer that arrives with nothing in flight never opens the pointing again")
    press(4)
    aimFlow:Reply(session, "match-1", 1, false, "BAD_POINT", 10.2)
    check(aim().mode == "AIMING", "an old answer does not touch a new pointing either")
    local second = aimFlow:ConfirmAt(session, "PLAYER", Vector2(3, 1), false, 20)
    check(second.kind == "SEND" and second.serial == 2, "the next confirmation has the next serial")
    local rejected = aimFlow:Reply(session, "match-1", second.serial, false, "BAD_POINT", 20.1)
    check(rejected.kind == "REJECT" and rejected.slot == 4 and rejected.reason == "BAD_POINT" and aim().mode == "NONE",
        "a refusal leaves aim, with slot and reason for the HUD")
    check(press(4).kind == "AIM", "and it can")
    check(aimFlow:ConfirmAt(session, "ENEMY", Vector2(-2, 1), false, 30).x == 3, "the away viewer's click is sent at the turned-back field point")

    -- A word that never comes does not hold the pointing for ever.
    aimFlow:Advance(session, 31.9)
    check(aim().mode == "CONFIRMING", "inside the wait nothing changes")
    aimFlow:Advance(session, 32.1)
    check(aim().mode == "NONE", "after the wait the pointing is released")

    -- Leaving the battle, or a new match, ends whatever was being pointed at.
    press(4)
    aimFlow:Advance(session, 33)
    check(aim().mode == "AIMING", "the same match keeps it")
    session.MatchKey = "match-2"
    aimFlow:Advance(session, 34)
    check(aim().mode == "NONE", "another match drops it")
    press(4)
    aimFlow:Advance(nil, 35)
    check(aim().mode == "NONE", "leaving the battle drops it")
end

-- Drive the actual client inputs and observe requests at the BattleSession boundary, not at private aim fields.
do
    local input = instance(_PlayerSkillInput)
    input._T.partsReady, input._T.parts, input._T.views, input._T.shown = true, {}, {}, {}
    local requests = {}
    local session = {
        RequireMatchedFormations = true, Phase = "BATTLE", Result = "", MatchKey = "leaving",
        SkillBarDefinition = "1\tField\t\t2\t1\tFIELD\t0\n4\tPoint\t\t3\t1\tPOINT\t1.6",
        SkillStateForProfile = function(self) return self.SkillState or "" end,
        ParticipantSide = function() return "PLAYER" end,
        CheckSkillPoint = function() return "" end,
        RequestCastPlayerSkillAt = function(self, slot, x, y, serial)
            table.insert(requests, { match = self.MatchKey, slot = slot, x = x, y = y, serial = serial })
        end,
        RequestCastPlayerSkill = function(self, slot) table.insert(requests, { match = self.MatchKey, slot = slot }) end,
    }
    _UserService = { LocalPlayer = { PlayerComponent = { ProfileCode = "home" }, CurrentMap = { GetComponent = function() return session end } } }
    _InputService = { IsPointerOverUI = function() return false end }
    _UILogic = { ScreenToWorldPosition = function(_, screen) return screen end }
    local touch = { TouchId = 1, TouchPoint = { x = 3, y = 1 } }

    _PlayerSkillAim:Reset()
    _UtilLogic.ElapsedSeconds = 100
    input:Refresh(session)
    input:Cast(4)
    -- Sync can change the match before the frame loop. A click must not send the old selection to the new match.
    session.MatchKey = "arriving"
    input:HandleScreenTouch(touch)
    check(#requests == 0, "a click before the next HUD frame cannot send the previous match's selection")
    input:Cast(1)
    check(#requests == 0, "a press before the new HUD frame cannot act on the previous match's slot")

    local feedback = {}
    input.TriggerRejectFeedback = function(_, slot, reason) table.insert(feedback, { slot = slot, reason = reason }) end
    input:Refresh(session)
    input:Cast(1)
    check(#requests == 1 and requests[1].slot == 1 and requests[1].match == "arriving", "a drawn field slot sends to the current match")
    input:OnCastReply(session, "leaving", 0, false, "NOT_BATTLE")
    check(#feedback == 0, "a late field reply cannot flash the new match's slot")
    input:OnCastReply(session, "arriving", 0, false, "SKILL_COOLDOWN")
    check(#feedback == 1 and feedback[1].slot == 1 and feedback[1].reason == "SKILL_COOLDOWN", "the current field refusal still flashes")

    input:Cast(4)
    -- Replication can land after drawing the ready slot but before its button or key is pressed.
    _UtilLogic.ServerElapsedSeconds = 1000
    session.SkillState = "1\t1\t1014\nD\t1\t14\tSKILL"
    input:Cast(1)
    check(#requests == 1, "a freshly synced cooldown must suppress the field request even before redrawing")
    input:Refresh(session)
    -- Only the client's projected deadline has passed; the player still sees a cooling slot.
    _UtilLogic.ServerElapsedSeconds = 1014.01
    input:Cast(1)
    check(#requests == 1, "a slot still drawn as cooling must not interrupt aim just because the projected deadline passed")
    input:Refresh(session)
    input:Cast(1)
    check(#requests == 1, "even a redrawn countdown cannot interrupt aim until the server clears its cooldown")
    input:HandleScreenTouch(touch)
    input:HandleScreenTouch(touch)
    check(#requests == 2 and requests[2].slot == 4 and requests[2].x == 3 and requests[2].y == 1,
        "two ground clicks send only one request")
    local previous = requests[2].serial

    session.MatchKey = "next"
    input:Refresh(session)
    input:Cast(4)
    input:HandleScreenTouch(touch)
    check(#requests == 3 and requests[3].serial > previous and requests[3].match == "next", "a new match can confirm")
    local current = requests[3].serial
    input:OnCastReply(session, "arriving", current, false, "NOT_BATTLE")
    input:OnCastReply(session, "next", previous, false, "NOT_BATTLE")
    input:OnCastReply({ MatchKey = "next" }, "next", current, false, "NOT_BATTLE")
    session.SkillState = ""
    input:Cast(1)
    check(#requests == 3 and #feedback == 1, "neither an old match nor an old serial closes or flashes the new confirmation")
    input:OnCastReply(session, "next", current, false, "BAD_POINT")
    check(#feedback == 2 and feedback[2].slot == 4, "the matching refusal is presented for the confirmed slot")
    input:Cast(4)
    input:HandleScreenTouch(touch)
    check(#requests == 4, "after a refusal the skill can be aimed again")
    _UtilLogic.ElapsedSeconds = 103
    input:OnCastReply(session, "next", requests[4].serial, false, "BAD_POINT")
    check(#feedback == 2, "a reply that arrives after the deadline is ignored even before the next frame")
    input:Cast(4)
    input:HandleScreenTouch(touch)
    check(#requests == 5 and requests[5].serial > requests[4].serial, "a timed-out confirmation no longer blocks a new one")
    input:OnCastReply(session, "next", requests[5].serial, true, "")
    session.SkillState = "1\t1\t1014\nD\t1\t14\tSKILL"
    _UtilLogic.ServerElapsedSeconds = 1000
    input:Refresh(session)
    input:Cast(4)
    session.SkillState = "1\t1\t0"
    input:Cast(1)
    check(#requests == 5, "a server clear before redraw cannot interrupt the aim while the HUD still shows cooldown")
    input:Refresh(session)
    input:Cast(1)
    check(#requests == 6 and requests[6].slot == 1, "a field slot drawn and currently ready still replaces aiming")
    input:HandleScreenTouch(touch)
    check(#requests == 6, "the ready field cast closed the old point selection")
end

print("[VRF][PlayerSkill] rules PASS checks=" .. tostring(checkCount()))
