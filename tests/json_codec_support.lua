-- Strict minimal JSON codec shared by offline economy tests so byte counts, empty containers,
-- exact integer formatting, and corrupt-byte fail-closed checks match native _HttpService.
local function jsonEncode(value)
    local kind = type(value)
    if kind == "number" then
        assert(value == value and value > -math.huge and value < math.huge, "non-finite json number")
        if value % 1 == 0 then return string.format("%.0f", value) end
        return tostring(value)
    elseif kind == "string" then
        local escaped = value:gsub("\\", "\\\\"):gsub('"', '\\"')
        return '"' .. escaped .. '"'
    elseif kind == "boolean" then
        return value and "true" or "false"
    elseif kind == "table" then
        local count, isArray = 0, true
        for k, _ in pairs(value) do
            count = count + 1
            if type(k) ~= "number" or k < 1 or k % 1 ~= 0 then isArray = false end
        end
        if count == 0 then error("empty Lua table rejected like native JSONEncode") end
        if isArray then
            local parts = {}
            for i = 1, count do
                if value[i] == nil then error("sparse array") end
                parts[i] = jsonEncode(value[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k, _ in pairs(value) do table.insert(keys, k) end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do
            table.insert(parts, jsonEncode(tostring(k)) .. ":" .. jsonEncode(value[k]))
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    error("unsupported json type: " .. kind)
end

local function jsonDecode(raw)
    assert(type(raw) == "string", "json input must be string")
    local pos = 1
    local function skipWs()
        while pos <= #raw and raw:sub(pos, pos):match("%s") do pos = pos + 1 end
    end
    local parseValue
    local function parseString()
        assert(raw:sub(pos, pos) == '"', "expected quote")
        pos = pos + 1
        local out = {}
        while pos <= #raw do
            local ch = raw:sub(pos, pos)
            if ch == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif ch == "\\" then
                pos = pos + 1
                local esc = raw:sub(pos, pos)
                if esc == '"' or esc == "\\" then table.insert(out, esc)
                else error("bad escape") end
                pos = pos + 1
            else
                table.insert(out, ch)
                pos = pos + 1
            end
        end
        error("unterminated string")
    end
    local function parseNumber()
        local s, e = raw:find("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        assert(s == pos, "expected number")
        local n = tonumber(raw:sub(s, e))
        assert(n ~= nil, "invalid number")
        pos = e + 1
        return n
    end
    local function parseArray()
        pos = pos + 1
        skipWs()
        local out = {}
        if raw:sub(pos, pos) == "]" then pos = pos + 1 return out end
        while true do
            skipWs()
            table.insert(out, parseValue())
            skipWs()
            local ch = raw:sub(pos, pos)
            if ch == "]" then pos = pos + 1 return out end
            assert(ch == ",", "expected comma in array")
            pos = pos + 1
        end
    end
    local function parseObject()
        pos = pos + 1
        skipWs()
        local out = {}
        if raw:sub(pos, pos) == "}" then pos = pos + 1 return out end
        while true do
            skipWs()
            local key = parseString()
            skipWs()
            assert(raw:sub(pos, pos) == ":", "expected colon")
            pos = pos + 1
            skipWs()
            out[key] = parseValue()
            skipWs()
            local ch = raw:sub(pos, pos)
            if ch == "}" then pos = pos + 1 return out end
            assert(ch == ",", "expected comma in object")
            pos = pos + 1
        end
    end
    parseValue = function()
        skipWs()
        local ch = raw:sub(pos, pos)
        if ch == '"' then return parseString()
        elseif ch == "[" then return parseArray()
        elseif ch == "{" then return parseObject()
        elseif ch == "-" or ch:match("%d") then return parseNumber()
        elseif raw:sub(pos, pos + 3) == "true" then pos = pos + 4 return true
        elseif raw:sub(pos, pos + 4) == "false" then pos = pos + 5 return false
        elseif raw:sub(pos, pos + 3) == "null" then pos = pos + 4 return nil
        end
        error("unexpected json char at " .. tostring(pos))
    end
    local value = parseValue()
    skipWs()
    assert(pos == #raw + 1, "trailing json characters")
    return value
end

_HttpService = {
    JSONEncode = function(_, value) return jsonEncode(value) end,
    JSONDecode = function(_, raw) return jsonDecode(raw) end,
}
