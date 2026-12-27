-- Which ship the Loadout screen shows: the one the player flies, or one of their fleet docked at the
-- same station. The switcher names it, between arrows that step through those ships, and opens a list of
-- them. A visit starts with the ship flown, and goes back to it when the ship shown leaves. The other
-- ships are shown read only: a refit is for the ship flown (`PlayerMining:fit`).

local NameComponent = require("Modules.Core.Components.NameComponent")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local PlayerShipSales = require("Modules.Player.Managers.PlayerShipSales")
local PlayerShipSwap = require("Modules.Player.Managers.PlayerShipSwap")
local HullClasses = require("Shared.Economy.HullClasses")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local FleetsLook = require("UI.HmGui.Views.Gameplay.Docked.FleetsLook")
local Cache = require("UI.HmGui.Views.Gameplay.Docked.DockedCache")

local C = Style.Color
local F = Style.Font

local LoadoutShips = {}

local LIST = "loadout.ships"
local ARROW_W = 34
local FIELD_W = 360
local HEIGHT = 48
local ROW_H = 40
-- The most ships the list shows at once; the wheel scrolls through more.
local LIST_ROWS = 8

---@class LoadoutShip
---@field ship Entity
---@field flown boolean Whether the player flies it
---@field sizeTier integer|nil Its size tier (`ShipTierDefs`), for its icon
---@field name string
---@field kind string What it is, in words ("Hauler")

-- The ship shown, by id (nil: the one flown), and whether the list is open.
local state = { shown = nil, open = false }

---@param ship Entity
---@param flown boolean
---@param sizeTier integer|nil
---@return LoadoutShip
local function entryOf(ship, flown, sizeTier)
    local kind = PlayerShipInfo:kindOf(ship)
    return { ship = ship, flown = flown, sizeTier = sizeTier,
        name = PlayerShipInfo:nameOf(ship, ship:get(NameComponent)), kind = kind:sub(1, 1):upper() .. kind:sub(2) }
end

---@param ship Entity The one flown
---@param station Entity|nil
---@return LoadoutShip[]
local function listShips(ship, station)
    local taken = PlayerShipSwap:flownEntry(ship)
    local list = { entryOf(ship, true, taken and HullClasses:tierOf(taken.kind) or nil) }
    if not station then return list end
    for _, row in ipairs(PlayerFleet:ships()) do
        if PlayerShipSales.isDockedAt(station, row.ship) then
            list[#list + 1] = entryOf(row.ship, false, row.sizeTier)
        end
    end
    return list
end

---The player's ships docked at `station`: the one flown first, then the fleet's in the order they were
---bought. Empty without a ship.
---@param station Entity|nil
---@return LoadoutShip[]
function LoadoutShips.docked(station)
    local ship = PlayerManager:getShip()
    if not ship then return {} end
    return Cache.get(string.format("%s:%s:%s", LIST, station and station.id or 0, ship.id), listShips, ship, station)
end

---The ship shown, its place in the list, and the list. Nil without a ship.
---@param station Entity|nil
---@return LoadoutShip|nil entry, integer index, LoadoutShip[] list
function LoadoutShips.shown(station)
    local list = LoadoutShips.docked(station)
    for i, entry in ipairs(list) do
        if entry.ship.id == state.shown then return entry, i, list end
    end
    state.shown = nil
    return list[1], 1, list
end

---Shows a ship, by its id; nil: the one the player flies.
---@param id integer|nil
function LoadoutShips.show(id)
    state.shown, state.open = id, false
end

---Shows the ship `by` places further down the list, around its ends.
---@param station Entity|nil
---@param by integer
function LoadoutShips.step(station, by)
    local _, index, list = LoadoutShips.shown(station)
    if #list > 0 then LoadoutShips.show(list[(index - 1 + by) % #list + 1].ship.id) end
end

---Opens the list of ships, or closes it: it closes when another screen opens.
---@param open boolean
function LoadoutShips.setOpen(open)
    state.open = open
end

---An arrow beside the ship's name; dim, and not to be clicked, with one ship to show.
---@param icon string
---@param on boolean
---@return boolean clicked
local function arrow(icon, on)
    Gui:beginStackContainer()
    Gui:setFixedSize(ARROW_W, HEIGHT)
    local hover = on and Style.hover()
    Gui:setBackgroundColor(hover and C.Raise or C.Panel)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(on and C.Line or C.Line3)
    Style.icon(icon, 12, on and (hover and C.Ink or C.Ink2) or C.Ink3)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    return hover and Style.pressed()
end

---A ship's size icon, its name, and a line under it.
---@param entry LoadoutShip
---@param size number The name's
---@param sub string
local function label(entry, size, sub)
    FleetsLook.hullIcon(entry.sizeTier, 24, entry.flown and C.Holo or C.Ink2)
    Gui:beginVerticalContainer()
    Gui:setSpacing(3)
    Style.text(entry.name, size, C.Ink, F.Semibold)
    Style.text(sub, 12, C.Ink2, F.Regular)
    Gui:endContainer()
end

---The list under the field: a row for each ship, `LIST_ROWS` at a time.
---@param list LoadoutShip[]
---@param index integer The ship shown
---@return boolean over Whether the mouse is on it
local function drawList(list, index)
    Gui:beginLayerBelow()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setFixedWidth(FIELD_W)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Holo)
    local over = false
    local first, last = Style.beginList(LIST, #list, ROW_H, LIST_ROWS)
    for i = first, last do
        local entry = list[i]
        Gui:beginHorizontalContainer()
        Gui:setFixedHeight(ROW_H)
        Gui:setPadding(12, 0)
        Gui:setSpacing(12)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        local hover = Style.hover()
        Gui:setBackgroundColor((hover or i == index) and C.HoloDim or C.Clear)
        label(entry, 14, entry.kind .. (entry.flown and " · you fly it" or ""))
        Gui:endContainer()
        if hover then
            over = true
            if Style.pressed() then LoadoutShips.show(entry.ship.id) end
        end
    end
    Style.endList(LIST)
    -- The rows take the mouse first, so the list has it only beside them.
    over = Style.hover() or over
    Gui:endContainer()
    Gui:endLayer()
    return over
end

---The ship shown, between the arrows: its name, what it is, how large, and where it is in the list.
---@param entry LoadoutShip
---@param sub string
---@param many boolean Whether there are more to show: then a click opens the list, or closes it
---@return boolean hover
local function field(entry, sub, many)
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(FIELD_W, HEIGHT)
    Gui:setPadding(12, 0)
    Gui:setSpacing(12)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setClipping(true)
    local hover = Style.hover() and many
    if hover and Style.pressed() then state.open = not state.open end
    Gui:setBackgroundColor(hover and C.Raise or C.Panel)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(many and state.open and C.Holo or C.Line)
    label(entry, 18, sub)
    Style.fill()
    if many then Style.icon(state.open and Style.Icon.CaretUp or Style.Icon.CaretDown, 11, C.Ink2) end
    Gui:endContainer()
    return hover
end

---Adds the switcher: the ship shown, between its arrows, over the list while it is open. A click outside
---the list closes it.
---@param station Entity|nil
---@param size string|nil How large the ship shown is, for the line under its name
function LoadoutShips.draw(station, size)
    local entry, index, list = LoadoutShips.shown(station)
    if not entry then return end
    local many, sub = #list > 1, { entry.kind, size }
    if many then sub[#sub + 1] = string.format("%d of %d docked", index, #list) end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(4)
    if arrow(Style.Icon.ChevronLeft, many) then LoadoutShips.step(station, -1) end
    Gui:beginVerticalContainer()
    local hover = field(entry, table.concat(sub, " · "), many)
    if many and state.open then
        local over = drawList(list, index)
        if Style.pressed() and not over and not hover then state.open = false end
    end
    Gui:endContainer()
    if arrow(Style.Icon.ChevronRight, many) then LoadoutShips.step(station, 1) end
    Gui:endContainer()
end

return LoadoutShips
