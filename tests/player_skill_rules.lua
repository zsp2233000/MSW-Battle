-- Player skill rules (#135): run through player_skill_local.cjs. Fakes only: the production PlayerSkillCatalog and PlayerSkillCaster bodies run unchanged.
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

local resourceTypes = {}
_ResourceService = { GetTypeAndWait = function(_, ruid) return resourceTypes[ruid] end }

local function instance(proto)
    local object = setmetatable({ _T = {} }, { __index = proto })
    if object.OnInitialize ~= nil then object:OnInitialize() end
    return object
end

-- A dataset of the shape _DataService:GetTable returns: columns by name, rows with GetItem.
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

local function copyRow(row, changes)
    local copy = {}
    for key, value in pairs(row) do copy[key] = value end
    for key, value in pairs(changes or {}) do copy[key] = value end
    return copy
end

-- LOAD: the shipped table is one valid field skill with the #134 test values. Whatever effect RUIDs the designer has filled in are taken as animation clips here.
do
    for _, row in ipairs(SHIPPED.rows) do
        for _, column in ipairs({ "CastEffectRUID", "HitEffectRUID" }) do
            if row[column] ~= "" then resourceTypes[row[column]] = ResourceType.AnimationClip end
        end
    end
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, SHIPPED.rows)) == true, "the shipped table loads: " .. catalog.ErrorMessage)
    local skill = catalog:GetSkillBySlot(1)
    check(skill ~= nil and skill.SkillId == "skill_field_damage", "slot 1 is the field damage skill")
    check(skill.TargetType == "FIELD" and skill.Damage == 20 and skill.HitDelaySeconds == 0.25, "field, 20 damage, 0.25 s to hit")
    check(skill.CooldownSeconds == 14 and skill.UsesPerMatch == 2, "14 s own cooldown, 2 uses a match")
    check(catalog:GetSkill("skill_field_damage") == skill, "found by its stable id too")
    check(catalog:GetSkillBySlot(2) == nil, "no skill on slot 2 yet")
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
    rejects("zero damage", { copyRow(base, { Damage = "0" }) }, "Damage")
    rejects("fractional damage", { copyRow(base, { Damage = "12.5" }) }, "Damage")
    rejects("negative hit delay", { copyRow(base, { HitDelaySeconds = "-0.1" }) }, "HitDelaySeconds")
    rejects("negative cooldown", { copyRow(base, { CooldownSeconds = "-1" }) }, "CooldownSeconds")
    rejects("no uses", { copyRow(base, { UsesPerMatch = "0" }) }, "UsesPerMatch")
    rejects("slot out of range", { copyRow(base, { Slot = "5" }) }, "Slot")
    rejects("blank id", { copyRow(base, { SkillId = "" }) }, "SkillId")
    rejects("unsupported target type", { copyRow(base, { TargetType = "POINT" }) }, "TargetType")
    rejects("duplicate slot", { base, copyRow(base, { SkillId = "skill_other" }) }, "Slot")
    rejects("duplicate id", { base, copyRow(base, { Slot = "2" }) }, "SkillId")
    rejects("RUID that is not 32 hex digits", { copyRow(base, { HitEffectRUID = "not-a-ruid" }) }, "HitEffectRUID")
    local sprite = string.rep("c", 32)
    resourceTypes[sprite] = ResourceType.Sprite
    rejects("effect that is not an animation clip", { copyRow(base, { CastEffectRUID = sprite }) }, "CastEffectRUID")
    rejects("no rows", {}, "no rows")
    local withoutColumn = {}
    for _, name in ipairs(SHIPPED.columns) do if name ~= "UsesPerMatch" then table.insert(withoutColumn, name) end end
    rejects("missing column", { base }, "UsesPerMatch", withoutColumn)
end

-- A small battlefield of the shape the caster needs from the session: it knows the two sides of the match, its living units, and it applies the damage it is handed.
local function battlefield(catalog)
    local world = { active = true, units = {}, sides = { home = "PLAYER", away = "ENEMY" }, casts = {} }
    function world:IsBattleActive() return self.active end
    function world:ParticipantSide(profile) return self.sides[profile] or "" end
    function world:GetLivingUnits(faction)
        local living = {}
        for _, unit in ipairs(self.units) do if unit.faction == faction and unit.hp > 0 then table.insert(living, unit) end end
        return living
    end
    function world:QueueSkillDamage(target, amount, effectRUID, offsetX, offsetY)
        target.hp = math.max(0, target.hp - amount)
        target.effects = (target.effects or 0) + (effectRUID ~= "" and 1 or 0)
    end
    function world:PlaySkillCastEffect(profile, effectRUID, offsetX, offsetY) table.insert(self.casts, { profile = profile, ruid = effectRUID }) end
    function world:add(name, faction, hp)
        local unit = { name = name, faction = faction, hp = hp or 100 }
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

-- CAST: a sent skill hits every living enemy for the fixed damage once its delay has passed, and nobody else.
do
    local world, caster = battlefield(shippedCatalog())
    local ownA, ownB = world:add("ownA", "PLAYER"), world:add("ownB", "PLAYER")
    local enemyA, enemyB, enemyC = world:add("enemyA", "ENEMY"), world:add("enemyB", "ENEMY", 15), world:add("enemyC", "ENEMY", 0)
    local result = caster:TryCast("home", 1)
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

    check(caster:TryCast("home", 1).accepted == true, "first cast")
    local sent = caster:GetStatus("home", 1)
    check(sent.usesLeft == 1, "sending spends exactly one use")
    check(approx(sent.cooldownRemaining, 14) and approx(sent.sharedRemaining, 1), "both cooldowns start at the send, not at the hit")

    local early = caster:TryCast("home", 1)
    check(early.accepted == false and early.reason == "SHARED_COOLDOWN", "a second press inside the shared second is refused")
    local unchanged = caster:GetStatus("home", 1)
    check(unchanged.usesLeft == 1 and approx(unchanged.cooldownRemaining, 14) and approx(unchanged.sharedRemaining, 1), "a refused press changes nothing")

    elapse(caster, 1)
    local own = caster:TryCast("home", 1)
    check(own.accepted == false and own.reason == "SKILL_COOLDOWN", "after the shared second the skill's own cooldown still holds")
    check(caster:GetStatus("home", 1).usesLeft == 1, "a refused press keeps the use")
    check(approx(caster:GetStatus("home", 1).cooldownRemaining, 13) and caster:GetStatus("home", 1).sharedRemaining == 0, "the shared second is over, 13 s remain")

    elapse(caster, 13)
    check(caster:TryCast("home", 1).accepted == true, "the skill is ready again after its 14 s")
    check(caster:GetStatus("home", 1).usesLeft == 0, "the second use is spent")

    elapse(caster, 60)
    local spent = caster:TryCast("home", 1)
    check(spent.accepted == false and spent.reason == "NO_USES", "a cooldown that ends does not give a use back")
    check(caster:GetStatus("home", 1).usesLeft == 0, "still no uses a minute later")

    caster:Reset()
    check(caster:GetStatus("home", 1).usesLeft == 2, "the next match starts with the full uses")
    check(caster:TryCast("home", 1).accepted == true, "and with no cooldown")
end

-- WHO: only a side of this match, only during the battle, only a skill that exists; the opponent's clock is its own.
do
    local world, caster = battlefield(shippedCatalog())
    local ownUnit = world:add("own", "PLAYER", 100)
    local enemyUnit = world:add("enemy", "ENEMY", 100)
    local stranger = caster:TryCast("spectator", 1)
    check(stranger.accepted == false and stranger.reason == "NOT_PARTICIPANT", "someone who is not a side of this match casts nothing")
    local missing = caster:TryCast("home", 2)
    check(missing.accepted == false and missing.reason == "NO_SKILL", "a slot without a skill casts nothing")
    world.active = false
    local closed = caster:TryCast("home", 1)
    check(closed.accepted == false and closed.reason == "NOT_BATTLE", "nothing is cast outside the battle")
    world.active = true
    check(caster:GetStatus("home", 1).usesLeft == 2, "none of those cost a use")

    check(caster:TryCast("home", 1).accepted == true, "the home side casts")
    check(caster:TryCast("away", 1).accepted == true, "the away side casts at once: its cooldowns are its own")
    caster:Advance(0.25)
    check(enemyUnit.hp == 80 and ownUnit.hp == 80, "each side's skill hit the other side's unit")
end

-- PENDING: a skill that has not hit yet blocks nothing, hits when its own delay is up, and is gone when the battle is.
do
    local base = SHIPPED.rows[1]
    local slowRuid, flashRuid = string.rep("a", 32), string.rep("b", 32)
    resourceTypes[slowRuid], resourceTypes[flashRuid] = ResourceType.AnimationClip, ResourceType.AnimationClip
    local rows = {
        copyRow(base, { HitDelaySeconds = "1.5", CastEffectRUID = slowRuid, HitEffectRUID = flashRuid }),
        copyRow(base, { SkillId = "skill_quick", Slot = "2", Damage = "5", HitDelaySeconds = "0.25", CooldownSeconds = "3", UsesPerMatch = "1", CastEffectRUID = "", HitEffectRUID = "" }),
    }
    local catalog = instance(_PlayerSkillCatalog)
    check(catalog:LoadFrom(dataset(SHIPPED.columns, rows)), "two field skills load: " .. catalog.ErrorMessage)
    local world, caster = battlefield(catalog)
    local enemy = world:add("enemy", "ENEMY", 100)

    check(caster:TryCast("home", 1).accepted == true, "the slow skill is sent")
    check(#world.casts == 1 and world.casts[1].profile == "home" and world.casts[1].ruid == slowRuid, "its cast effect plays on the caster when it is sent")
    local second = caster:TryCast("home", 2)
    check(second.accepted == false and second.reason == "SHARED_COOLDOWN", "another skill waits for the shared second")
    check(#world.casts == 1, "a refused cast plays no effect")
    elapse(caster, 1)
    check(caster:GetPendingCount() == 1, "the slow skill is still on its way")
    check(caster:TryCast("home", 2).accepted == true, "a skill that has not hit yet does not lock the next one")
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
    check(caster:TryCast("home", 1).accepted == true, "a skill is sent again")
    world.active = false
    caster:Advance(2)
    world.active = true
    caster:Advance(2)
    check(enemy.hp == 75, "a skill that was waiting when the battle ended never hits")
    check(caster:GetPendingCount() == 0, "and nothing stays queued")

    -- A new match drops whatever was waiting too.
    elapse(caster, 20)
    check(caster:TryCast("home", 2).accepted == false, "its only use is gone")
    caster:Reset()
    check(caster:TryCast("home", 1).accepted == true, "sent in the next match")
    caster:Reset()
    caster:Advance(5)
    check(enemy.hp == 75, "a reset match keeps no skill waiting")
end

print("[VRF][PlayerSkill] rules PASS checks=" .. tostring(checks))
