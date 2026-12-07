-- Component state: the values a component renders from, each read with a call,
-- `self.state.text()`. A value is a constant or a function. A function is a
-- getter that returns the current value (live data, like `getSomeState` in the
-- README) or a callback (`self.state.callback()` calls it).
--
-- An editor can override a constant: the override comes first until it is
-- cleared. Functions can't be overridden, as that would cut a getter off from
-- its data.
--
-- Two keys are not fields. `id` names the component, unique in its view: its
-- overrides are kept under it (see ComponentTree). `declaration` says what a
-- player may edit: names, limits and choices. Every other field can still be
-- edited by developers and modders, its type inferred from its value
-- (`ComponentState.fields`).
--
--   newText.state = UICore.ComponentState {
--       id = args.id,
--       declaration = Text.DECLARATION,
--       text = args.text or "",
--       size = args.size or 14,
--   }
--
-- A declaration lists its fields in the order an editor shows them:
--
--   Text.DECLARATION = {
--       name = "Text",
--       fields = {
--           { key = "text", name = "Text", type = "string" },
--           { key = "size", name = "Text size", type = "number", min = 6, max = 72, step = 1 },
--           { key = "font", name = "Font", type = "choice", choices = { "Exo2", "Exo2Bold" } },
--       },
--   }
--
-- A field's `type` is one of `ComponentState.TYPES`; left out, it is inferred
-- from the field's value, so a declaration shared by every component of a type
-- should give it. A "choice" lists its `choices`: values, or `{ value = v,
-- name = "..." }`. A declaration can carry keys of its own for the component
-- that reads it (a HUD element's kind or box).
--
-- The functions below take the state first, `ComponentState.set(state, "size",
-- 18)`, so a field can have any name.

local ffi = require('ffi')

local ComponentState = {}

local meta = {
    __call = function(cls, ...)
        return cls:new(...)
    end
}

-- The types a field can be edited as. "numbers" is a list of numbers of a fixed
-- length, such as a padding { x, y }.
ComponentState.TYPES = { "boolean", "number", "string", "choice", "color", "numbers" }
local EDITABLE = {}
for _, kind in ipairs(ComponentState.TYPES) do EDITABLE[kind] = true end

---@class UIComponentState
---@field visible fun(): boolean
---@class UIComponentStateConstructor
---@field visible boolean|nil
---@field id string|nil the component's id, unique in its view: its overrides are kept under it
---@field declaration table|nil what a player may edit, see the top of ComponentState.lua

-- Each state's own tables, by state: its raw values, overrides, getters, id
-- and declaration.
local inners = setmetatable({}, { __mode = "k" })

local function innerOf(state)
    return inners[state] or error("not a component state: " .. tostring(state), 3)
end

local function isNumbers(value)
    if type(value) ~= "table" or #value == 0 then return false end
    for k, v in pairs(value) do
        if type(k) ~= "number" or type(v) ~= "number" then return false end
    end
    return true
end

local function isColor(value)
    return type(value) == "cdata" and ffi.istype("Color", value)
end

--- The type a value is edited as: one of `TYPES` but "choice", or "live" (a
--- getter or callback), "table" (any other table) or "none" (nil); those three
--- can't be edited.
---@param value any
---@return string
function ComponentState.typeOf(value)
    local kind = type(value)
    if kind == "boolean" or kind == "number" or kind == "string" then return kind end
    if kind == "function" then return "live" end
    if kind == "nil" then return "none" end
    if isColor(value) then return "color" end
    if isNumbers(value) then return "numbers" end
    return "table"
end

-- A getter for `key`: its override if it has one, else its raw value, calling
-- a function with the arguments it was called with.
local function getterOf(inner, key)
    local overrides, raw = inner.overrides, inner.raw
    return function(...)
        local value = overrides[key]
        if value == nil then
            value = raw[key]
            if type(value) == "function" then
                return value(...)
            end
        end
        return value
    end
end

-- A field exists while it has a raw value or an override: `state.spacing` is nil
-- for a field that was never given, as components check.
local function refresh(inner, key)
    if inner.raw[key] == nil and inner.overrides[key] == nil then
        inner.getters[key] = nil
    elseif not inner.getters[key] then
        inner.getters[key] = getterOf(inner, key)
    end
end

-- What is wrong with field `field`, the `i`th of a declaration, next to the
-- fields `declared` before it: nil when nothing is.
local function fieldProblem(field, i, declared)
    if type(field) ~= "table" or type(field.key) ~= "string" then
        return string.format("declared field %d has no key", i)
    end
    local key, kind = field.key, field.type
    if declared[key] then
        return "field " .. key .. " is declared twice"
    elseif kind ~= nil and not EDITABLE[kind] then
        return string.format("field %s has the unknown type %s", key, tostring(kind))
    elseif kind == "choice" and (type(field.choices) ~= "table" or #field.choices == 0) then
        return "field " .. key .. " is a choice without choices"
    elseif field.min and field.max and field.min > field.max then
        return "field " .. key .. " has its min above its max"
    end
    return nil
end

local function checkDeclaration(inner)
    local declaration, where = inner.declaration, "ComponentState " .. (inner.id or "without id")
    if type(declaration) ~= "table" or type(declaration.fields or {}) ~= "table" then
        error(where .. ": a declaration is a table with a list of fields", 4)
    end
    for i, field in ipairs(declaration.fields or {}) do
        local problem = fieldProblem(field, i, inner.declared)
        if problem then
            error(where .. ": " .. problem, 4)
        end
        inner.declared[field.key] = field
    end
end

---returns a component state, or nil without args
---@param args UIComponentStateConstructor
---@return UIComponentState|nil
function ComponentState:new(args)
    if not args then
        return
    end

    local inner = {
        raw = {}, overrides = {}, getters = {}, declared = {}, id = args.id, declaration = args.declaration,
    }
    if inner.id ~= nil and (type(inner.id) ~= "string" or inner.id == "") then
        error("ComponentState: an id is a string that isn't empty, not " .. tostring(inner.id), 3)
    end
    if inner.declaration ~= nil then
        checkDeclaration(inner)
    end

    for key, value in pairs(args) do
        if key ~= "id" and key ~= "declaration" then
            inner.raw[key] = value
        end
    end
    -- visible is available everywhere
    if inner.raw.visible == nil then
        inner.raw.visible = true
    end
    for key in pairs(inner.raw) do
        inner.getters[key] = getterOf(inner, key)
    end

    -- The state itself stays empty: reads find the getters, and a write
    -- (`state.text = getText`) replaces the raw value, under any override.
    local state = setmetatable({}, {
        __index = inner.getters,
        __newindex = function(_, key, value)
            inner.raw[key] = value
            refresh(inner, key)
        end,
    })
    inners[state] = inner
    return state
end

--- Whether `value` is a component state.
---@param value any
---@return boolean
function ComponentState.isState(value)
    return inners[value] ~= nil
end

--- The component's id, or nil.
---@param state UIComponentState
---@return string|nil
function ComponentState.id(state)
    return innerOf(state).id
end

--- The component's declaration, or nil.
---@param state UIComponentState
---@return table|nil
function ComponentState.declaration(state)
    return innerOf(state).declaration
end

-- A choice is a value, or { value = ..., name = ... } to give it a name.
local function valueOf(choice)
    if type(choice) == "table" and choice.value ~= nil then return choice.value end
    return choice
end

-- Whether two choice values are the same: lists by their items, as an override
-- holds a copy of the list it was set to.
local function sameChoice(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    if #a ~= #b then return false end
    for i = 1, #a do
        if not sameChoice(a[i], b[i]) then return false end
    end
    return true
end

local function inRange(field, key, value)
    if field and field.min and value < field.min then
        return false, string.format("%s: %s is below %s", key, tostring(value), tostring(field.min))
    elseif field and field.max and value > field.max then
        return false, string.format("%s: %s is above %s", key, tostring(value), tostring(field.max))
    end
    return true
end

-- A check that `value` is a Lua value of type `kind`.
local function ofType(kind)
    return function(key, value)
        if type(value) ~= kind then return false, key .. " takes a " .. kind end
        return true
    end
end

-- Per type a field is edited as: whether field `key` can take `value`, given
-- its declaration `field` (or nil) and its raw value `raw`; true, or false and
-- why.
local CHECKS = {
    boolean = ofType("boolean"),
    string = ofType("string"),
    number = function(key, value, field)
        if type(value) ~= "number" or value ~= value then return false, key .. " takes a number" end
        return inRange(field, key, value)
    end,
    choice = function(key, value, field)
        for _, choice in ipairs(field.choices) do
            if sameChoice(valueOf(choice), value) then return true end
        end
        return false, string.format("%s: %s is not one of its choices", key, tostring(value))
    end,
    color = function(key, value)
        if not isColor(value) then return false, key .. " takes a colour" end
        return true
    end,
    numbers = function(key, value, field, raw)
        local count = field and field.count or (type(raw) == "table" and #raw or nil)
        if not isNumbers(value) or (count and #value ~= count) then
            return false, string.format("%s takes %s numbers", key, count and tostring(count) or "a list of")
        end
        for _, n in ipairs(value) do
            local ok, reason = inRange(field, key, n)
            if not ok then return false, reason end
        end
        return true
    end,
}

-- Whether field `key` can take `value` as an override: true, or false and why.
local function check(inner, key, value)
    local raw, field = inner.raw[key], inner.declared[key]
    if type(raw) == "function" then
        return false, key .. " is live data"
    elseif raw == nil and not field then
        return false, "there is no field " .. key
    end
    local checkType = CHECKS[field and field.type or ComponentState.typeOf(raw)]
    if not checkType then
        return false, key .. " can't be edited"
    end
    return checkType(key, value, field, raw)
end

--- Whether field `key` can take `value` as an override: its type, its declared
--- range or choices, and not live data.
---@param state UIComponentState
---@param key string
---@param value any
---@return boolean ok
---@return string|nil reason why not
function ComponentState.check(state, key, value)
    return check(innerOf(state), key, value)
end

--- Overrides field `key` with `value`, or clears its override for nil. A value
--- the field can't take (see `check`) is refused.
---@param state UIComponentState
---@param key string
---@param value any
---@return boolean ok
---@return string|nil reason why not
function ComponentState.set(state, key, value)
    local inner = innerOf(state)
    if value ~= nil then
        local ok, reason = check(inner, key, value)
        if not ok then return false, reason end
        if isColor(value) then
            value = value:clone()
        elseif type(value) == "table" then
            value = { unpack(value) }
        end
    end
    inner.overrides[key] = value
    refresh(inner, key)
    return true
end

--- Clears field `key`'s override, or every override without a key.
---@param state UIComponentState
---@param key string|nil
function ComponentState.reset(state, key)
    local inner = innerOf(state)
    if key ~= nil then
        inner.overrides[key] = nil
        refresh(inner, key)
        return
    end
    for k in pairs(inner.overrides) do
        inner.overrides[k] = nil
        refresh(inner, k)
    end
end

--- The overrides set on `state`, by field: a new table.
---@param state UIComponentState
---@return table<string, any>
function ComponentState.overrides(state)
    local copy = {}
    for key, value in pairs(innerOf(state).overrides) do copy[key] = value end
    return copy
end

---@class UIComponentStateField
---@field key string
---@field name string the declared name, or the key
---@field type string what it is edited as (see `typeOf`); a declared live field keeps its declared type
---@field declared table|nil its entry in the declaration
---@field live boolean a getter or callback: shown, not edited, and never called here
---@field editable boolean
---@field overridden boolean
---@field default any its raw value (nil while live)
---@field value any its override, or else its raw value (nil while live)

--- The fields an editor lists: the declared ones in their order (all a player's
--- editor shows), then with `all` every other field, by key, for developers
--- and modders.
---@param state UIComponentState
---@param all boolean|nil
---@return UIComponentStateField[]
function ComponentState.fields(state, all)
    local inner = innerOf(state)
    local list = {}
    local function add(key, field)
        local raw, override = inner.raw[key], inner.overrides[key]
        local live = type(raw) == "function"
        local kind = field and field.type or ComponentState.typeOf(raw)
        local default = raw
        if live then default = nil end
        local value = override
        if value == nil then value = default end
        list[#list + 1] = {
            key = key,
            name = field and field.name or key,
            type = kind,
            declared = field,
            live = live,
            editable = not live and EDITABLE[kind] == true,
            overridden = override ~= nil,
            default = default,
            value = value,
        }
    end

    local declared = inner.declaration and inner.declaration.fields or {}
    for _, field in ipairs(declared) do
        add(field.key, field)
    end
    if all then
        local keys = {}
        for key in pairs(inner.raw) do
            if not inner.declared[key] then keys[#keys + 1] = key end
        end
        table.sort(keys)
        for _, key in ipairs(keys) do add(key, nil) end
    end
    return list
end

setmetatable(ComponentState, meta)

-- Add to global UICore table
---@type UIComponentStateConstructor
UICore.ComponentState = ComponentState

return ComponentState
