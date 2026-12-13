-- Which elements a HUD mode lists, and their options: what Edit HUD's Add,
-- Replace, Remove and Options change in the HUD profile in use (HudProfile).
--
-- Every mode lists every built-in element, so a built-in can't be added or
-- removed: Hidden keeps it listed but not drawn. A mod's element that's on
-- (HudMods) is added to a mode at its default place, shown always, and can be
-- removed again. Replace puts another element where one drew: the new one's
-- box centred on the old one's, at its size and text size, turned as it is,
-- shown and as opaque as it, its options at their defaults; the old one is
-- removed, or hidden when it's a built-in. A built-in the mode hides can
-- replace one too: it shows again there, its options as they were. Options
-- are kept per item (HudOptions).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudOptions = require("UI.HmGui.Components.Hud.HudOptions")
local HudPresets = require("UI.HmGui.Components.Hud.HudPresets")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudProfileCheck = require("UI.HmGui.Components.Hud.HudProfileCheck")

local HudProfileItems = {}

local BUILT_IN = {}
for _, id in ipairs(HudPresets.ELEMENTS) do BUILT_IN[id] = true end

--- Whether element `id` is a built-in (listed in every mode).
---@param id string
---@return boolean
function HudProfileItems.isBuiltIn(id)
    return BUILT_IN[id] == true
end

--- Whether element `id` can be added to mode `modeId` (default: the mode in
--- use): an element type defined now that the mode doesn't list.
---@param id string
---@param modeId string|nil
---@return boolean
function HudProfileItems.canAdd(id, modeId)
    return HudProfile.mode(modeId) ~= nil and HudElement.declaration(id) ~= nil
        and HudProfile.item(id, modeId) == nil
end

--- Adds element `id` to mode `modeId` (default: the mode in use) at its
--- default place, shown always. Returns whether it did.
---@param id string
---@param modeId string|nil
---@return boolean
function HudProfileItems.add(id, modeId)
    if not HudProfileItems.canAdd(id, modeId) then return false end
    local items = HudProfile.mode(modeId).items
    items[#items + 1] = HudPresets.defaultItem(id, "always")
    HudProfile.markChanged()
    return true
end

--- Whether element `id` can be removed from mode `modeId` (default: the mode
--- in use): one it lists that isn't a built-in.
---@param id string
---@param modeId string|nil
---@return boolean
function HudProfileItems.canRemove(id, modeId)
    return not BUILT_IN[id] and HudProfile.item(id, modeId) ~= nil
end

--- Takes element `id` out of mode `modeId` (default: the mode in use).
--- Returns whether it did.
---@param id string
---@param modeId string|nil
---@return boolean
function HudProfileItems.remove(id, modeId)
    if not HudProfileItems.canRemove(id, modeId) then return false end
    local items = HudProfile.mode(modeId).items
    for i, item in ipairs(items) do
        if item.element == id then
            table.remove(items, i)
            break
        end
    end
    HudProfile.markChanged()
    return true
end

--- Whether element `id` is a built-in mode `modeId` hides: one Replace can
--- bring back.
local function hiddenBuiltIn(id, modeId)
    local item = BUILT_IN[id] and HudProfile.item(id, modeId)
    return item ~= nil and item ~= false and item.show == "hidden"
end

--- The elements that can replace element `id` in mode `modeId` (default: the
--- mode in use): of its kind, with a place, not listed in the mode or a
--- built-in it hides; by name.
---@param id string
---@param modeId string|nil
---@return string[]
function HudProfileItems.replacements(id, modeId)
    local def, list = HudElement.declaration(id), {}
    if not (def and HudProfile.item(id, modeId)) then return list end
    for _, other in ipairs(HudElement.ids()) do
        local o = HudElement.declaration(other)
        if other ~= id and o.kind == def.kind and o.anchor ~= "world"
            and (HudProfileItems.canAdd(other, modeId) or hiddenBuiltIn(other, modeId)) then
            list[#list + 1] = other
        end
    end
    local function nameOf(other) return HudElement.declaration(other).name:lower() end
    table.sort(list, function(a, b) return nameOf(a) < nameOf(b) end)
    return list
end

--- The middle of where an element of type `def` at `place` draws, in
--- reference pixels: on a window of 1920 x 1080 reference pixels at the UI Scale.
local function middleOf(def, place)
    local s = GameState.ui.hudScale
    local l, t, r, b = HudElement.boxOf(def, place, s, 1920 * s, 1080 * s)
    return (l + r) / (2 * s), (t + b) / (2 * s)
end

--- Replaces element `id` by `by` in mode `modeId` (default: the mode in use;
--- see the top). Returns whether it did.
---@param id string
---@param by string
---@param modeId string|nil
---@return boolean
function HudProfileItems.replace(id, by, modeId)
    local old, def = HudProfile.item(id, modeId), HudElement.declaration(id)
    local back = hiddenBuiltIn(by, modeId)
    if not (old and def and by ~= id and (back or HudProfileItems.canAdd(by, modeId))) then return false end
    local new = back and HudProfile.item(by, modeId) or HudPresets.defaultItem(by, old.show)
    new.show, new.opacity = old.show, old.opacity
    local oldPlace, newDef = HudProfile.placeOf(old), HudElement.declaration(by)
    if oldPlace and new.anchor then
        local place = { anchor = oldPlace.anchor, x = 0, y = 0, size = oldPlace.size, text = oldPlace.text,
            rotate = oldPlace.rotate, tiltBack = oldPlace.tiltBack, turnIn = oldPlace.turnIn }
        local ox, oy = middleOf(def, oldPlace)
        local nx, ny = middleOf(newDef, place) -- at 0, 0: its middle's offset from its point
        place.x, place.y = ox - nx, oy - ny
        HudProfileCheck.takePlace(new, place)
    end
    local items = HudProfile.mode(modeId).items
    for i, item in ipairs(items) do
        if item == old then
            if BUILT_IN[id] then
                item.show = "hidden"
                if not back then table.insert(items, i + 1, new) end
            elseif back then
                table.remove(items, i)
            else
                items[i] = new
            end
            break
        end
    end
    HudProfile.markChanged()
    return true
end

--- Option `key` of element `id` in mode `modeId` (default: the mode in use),
--- and its declaration; nil when it has none.
local function optionOf(id, key, modeId)
    local item, def = HudProfile.item(id, modeId), HudElement.declaration(id)
    if not (item and def) then return nil end
    for _, field in ipairs(def.options) do
        if field.key == key then return item, field end
    end
    return nil
end

--- Element `id`'s option `key` in mode `modeId` (default: the mode in use):
--- its value as the element's state takes it (a colour as a Color), its
--- default while unset; nil when there's no such option.
---@param id string
---@param key string
---@param modeId string|nil
---@return any
function HudProfileItems.option(id, key, modeId)
    local item, field = optionOf(id, key, modeId)
    if not item then return nil end
    if item[key] == nil then return field.default end
    -- false is a value: a boolean option turned off
    local value = HudOptions.value(field, item[key])
    if value == nil then return field.default end
    return value
end

--- Sets element `id`'s option `key` in mode `modeId` (default: the mode in
--- use) to `value` (as the element's state takes it), kept within its range.
--- Returns whether it could.
---@param id string
---@param key string
---@param value any
---@param modeId string|nil
---@return boolean
function HudProfileItems.setOption(id, key, value, modeId)
    local item, field = optionOf(id, key, modeId)
    local clean = item and HudOptions.value(field, HudOptions.fileValue(value))
    if clean == nil then return false end
    local text = HudOptions.fileValue(clean)
    if item[key] ~= text then
        item[key] = text
        HudProfile.markChanged()
    end
    return true
end

--- Puts element `id`'s options in mode `modeId` (default: the mode in use)
--- back to their defaults.
---@param id string
---@param modeId string|nil
function HudProfileItems.resetOptions(id, modeId)
    local item, def = HudProfile.item(id, modeId), HudElement.declaration(id)
    if not (item and def) then return end
    local any = false
    for _, field in ipairs(def.options) do
        any = any or item[field.key] ~= nil
        item[field.key] = nil
    end
    if any then HudProfile.markChanged() end
end

return HudProfileItems
