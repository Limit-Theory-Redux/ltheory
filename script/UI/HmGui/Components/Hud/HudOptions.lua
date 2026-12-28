-- A HUD element type's options: its own fields, which the player sets in Edit
-- HUD's inspector beside the fields every element has (HudElement). hud.toml
-- keeps them in the element's items, by key. A mod's element declares them in
-- its manifest (HudMods); a built-in in its `fields`.
--
--   { key = "ticks", name = "Tick marks", type = "boolean", default = true }
--   { key = "width", name = "Width", type = "number", min = 8, max = 32, step = 1, default = 18 }
--   { key = "look", name = "Look", type = "choice", choices = { "bar", "dial" }, default = "bar" }
--   { key = "color", name = "Colour", type = "color", default = "#33d1ff" }
--
-- A number has a range (`min`, `max`) and a `step`; a choice its `choices`,
-- values or `{ value = v, name = "..." }`. A colour is "#rrggbb" or
-- "#rrggbbaa" in a file and a Color in an element's state.

local HudOptions = {}

HudOptions.TYPES = { "boolean", "number", "choice", "color" }
HudOptions.MAX = 8            -- the options an element type has at most
HudOptions.NAME_LENGTH = 24   -- an option's name, in bytes at most
local KEY_LENGTH = 32

local TYPES = {}
for _, kind in ipairs(HudOptions.TYPES) do TYPES[kind] = true end

-- Keys an option can't have: an item's and a state's own (HudElement.define
-- refuses the fields every element has)
local TAKEN = { element = true, id = true, declaration = true, visible = true }

--- The Color written `hex` ("#rrggbb" or "#rrggbbaa"), or nil.
---@param hex any
---@return Color|nil
function HudOptions.color(hex)
    if type(hex) ~= "string" then return nil end
    local digits = hex:match("^#(%x+)$")
    if not digits or (#digits ~= 6 and #digits ~= 8) then return nil end
    local function channel(i) return tonumber(digits:sub(i, i + 1), 16) / 255 end
    return (Color(channel(1), channel(3), channel(5), #digits == 8 and channel(7) or 1))
end

--- `color` written as hud.toml keeps it: "#rrggbb", with its alpha ("#rrggbbaa") below 1.
---@param color Color
---@return string
function HudOptions.hex(color)
    local function byte(v) return (math.floor(math.max(0, math.min(1, v)) * 255 + 0.5)) end
    local hex = string.format("#%02x%02x%02x", byte(color.r), byte(color.g), byte(color.b))
    if byte(color.a) < 255 then hex = hex .. string.format("%02x", byte(color.a)) end
    return hex
end

local function choiceValue(choice)
    if type(choice) == "table" then return choice.value end
    return choice
end

local function isChoice(field, v)
    for _, choice in ipairs(field.choices) do
        if choiceValue(choice) == v then return true end
    end
    return false
end

--- The value option `field` takes for `v` as a file has it, or nil and why:
--- a number kept in range, a colour from its hex text.
---@param field table a checked option (see `declare`)
---@param v any
---@return any|nil value
---@return string|nil problem
function HudOptions.value(field, v)
    local kind = field.type
    if kind == "number" then
        if type(v) ~= "number" or v ~= v then return nil, "not a number" end
        return (math.max(field.min, math.min(field.max, v)))
    elseif kind == "boolean" then
        if type(v) ~= "boolean" then return nil, "not true or false" end
        return v
    elseif kind == "choice" then
        if not isChoice(field, v) then return nil, "not one of its choices" end
        return v
    end
    local color = HudOptions.color(v)
    if not color then return nil, "not a colour (#rrggbb)" end
    return color
end

--- `value`, an option's value in an element's state, as a file keeps it.
---@param value any
---@return any
function HudOptions.fileValue(value)
    if type(value) == "cdata" then return HudOptions.hex(value) end
    return value
end

local function isPlain(v) return type(v) == "string" or (type(v) == "number" and v == v) end

--- Why `choices`, option `key`'s, can't be offered, or nil: each is a string,
--- a number or `{ value = v, name = "..." }`.
local function choicesProblem(key, choices)
    if type(choices) ~= "table" or #choices == 0 then return "option " .. key .. ": a choice needs its choices" end
    for i, choice in ipairs(choices) do
        local named = type(choice) == "table" and isPlain(choice.value)
            and (choice.name == nil or type(choice.name) == "string")
        if not (isPlain(choice) or named) then
            return string.format('option %s: choice %d is not a value or { value = v, name = "..." }', key, i)
        end
    end
    return nil
end

--- Why option `o`, the `i`th, can't be declared next to the keys `taken`, or nil.
local function problemOf(o, i, taken)
    if type(o) ~= "table" then return string.format("option %d is not a table", i) end
    local key = o.key
    if type(key) ~= "string" or #key > KEY_LENGTH or not key:match("^[%a_][%w_]*$") then
        return string.format("option %d has no key (letters, digits and _)", i)
    elseif taken[key] then
        return "option " .. key .. ": the key is taken"
    elseif not TYPES[o.type] then
        return "option " .. key .. ": type is one of " .. table.concat(HudOptions.TYPES, ", ")
    elseif o.type == "number" and not (type(o.min) == "number" and type(o.max) == "number" and o.min < o.max) then
        return "option " .. key .. ": a number needs a min below its max"
    elseif o.type == "number" and type(o.default) == "number" and (o.default < o.min or o.default > o.max) then
        return "option " .. key .. ": its default is outside its min and max"
    elseif o.type == "choice" then
        return choicesProblem(key, o.choices)
    end
    return nil
end

--- The options in `list` (a manifest's), checked: each with a key, a name, a
--- type and a default it can take; or nil and what is wrong.
---@param list any
---@return table[]|nil options
---@return string|nil problem
function HudOptions.declare(list)
    if list == nil then return {} end
    if type(list) ~= "table" then return nil, "options is not a list" end
    if #list > HudOptions.MAX then return nil, "more than " .. HudOptions.MAX .. " options" end
    local options, taken = {}, setmetatable({}, { __index = TAKEN })
    for i, o in ipairs(list) do
        local problem = problemOf(o, i, taken)
        if problem then return nil, problem end
        taken[o.key] = true
        local name = type(o.name) == "string" and o.name:sub(1, HudOptions.NAME_LENGTH) or o.key
        local field = { key = o.key, name = name, type = o.type, choices = o.choices }
        if o.type == "number" then
            field.min, field.max = o.min, o.max
            field.step = type(o.step) == "number" and o.step > 0 and o.step or (o.max - o.min) / 100
        end
        local default, why = HudOptions.value(field, o.default)
        if default == nil then return nil, "option " .. o.key .. ": its default is " .. why end
        field.default = default
        options[#options + 1] = field
    end
    return options
end

return HudOptions
