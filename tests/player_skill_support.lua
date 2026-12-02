-- What the two player skill rules files share (#135), inlined before them by player_skill_lowering.cjs: the engine's globals as no-ops, the check counter, and
-- the shape of a UserDataSet as _DataService:GetTable returns it.
log = function() end
log_error = function() end
log_warning = function() end
isvalid = function(value) return value ~= nil end
_UtilLogic = { ServerElapsedSeconds = 1000 }
ResourceType = { AnimationClip = "AnimationClip", Sprite = "Sprite", AudioClip = "AudioClip" }

local checks = 0
local function check(condition, message)
    checks = checks + 1
    assert(condition, message)
end
local function checkCount() return checks end

-- Isolate each rules scenario using the same public initialization and projection the client uses.
local function newSkillBarState()
    local model = setmetatable({ _T = {} }, { __index = _PlayerSkillBarState })
    model:OnBeginPlay()
    return model
end

local function projectSkillBar(definition, details, state, serverNow)
    local model = newSkillBarState()
    return model:Sync({ session = {}, matchKey = "test", definition = definition, details = details, state = state },
        0, serverNow, 4, nil).bar.slots
end

-- Columns by name, rows with GetItem, like the native table.
local function dataset(columns, rows)
    local known = {}
    for _, name in ipairs(columns) do known[name] = true end
    return {
        Columns = { Contains = function(_, name) return known[name] == true end },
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
