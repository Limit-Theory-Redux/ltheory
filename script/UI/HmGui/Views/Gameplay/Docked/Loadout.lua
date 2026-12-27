-- The Loadout screen of the docked station screens: the slots of the player's ship, or of another of theirs
-- docked here, and what is in them (`SlotsComponent`, doc/script/fitting.md). The header's switcher
-- (`LoadoutShips`) names the ship and steps through those docked, with its shields, hull and armor beside
-- it; the stage (`LoadoutStage`) shows the ship from above with a pin on each weapon mount and engine, and
-- lists every slot by section: hardpoints (the mounts and the mining laser), engines and systems (the
-- reactor, the thrusters and the internal slots). The tiles under it (`LoadoutTiles`) are its power and
-- its mass; the card (`LoadoutCard`) shows the selected slot's module, weapon or emptiness; for the mining
-- laser of the ship flown, the models it can be refitted with here. Another ship is read only. Data:
-- `PlayerShipInfo`, `PlayerMining` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local LoadoutStage = require("UI.HmGui.Views.Gameplay.Docked.LoadoutStage")
local LoadoutCard = require("UI.HmGui.Views.Gameplay.Docked.LoadoutCard")
local LoadoutShips = require("UI.HmGui.Views.Gameplay.Docked.LoadoutShips")
local LoadoutTiles = require("UI.HmGui.Views.Gameplay.Docked.LoadoutTiles")
local FittingComponents = require("Modules.Fitting.Components")
local FittingData = require("Modules.Fitting.FittingData")
local ShipModule = require("Modules.Fitting.ShipModule")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")

local C = Style.Color
local F = Style.Font

local Loadout = {}

-- Heights in design pixels: the content area is at least 995 high (1080, less the top strip, its rule
-- and the padding). The stage's and the tiles', with their borders.
local HEADER_H = 56
local CARD_H = 216
local SPACING = 14
local STAGE_H = 995 - HEADER_H - LoadoutTiles.HEIGHT - CARD_H - 3 * SPACING
local VITAL_W = 190

---@class LoadoutRow
---@field id string Its slot's id, or `mining-laser`
---@field kind string|nil `laser` for the mining laser of the ship flown, which can be refitted
---@field section string hardpoints, engines or systems
---@field group string Its colour (`LoadoutLook.GroupColor`)
---@field icon string
---@field name string|nil What is in it (a module's archetype), nil while it is empty
---@field revision string|nil Its module's revision ("v1.0")
---@field label string Its slot's name
---@field size string|nil Its slot's size
---@field moduleSize string|nil
---@field condition number|nil Its module's health share, 0 to 1
---@field slot HullSlot|nil
---@field module ShipModule|nil
---@field weapon string|nil
---@field pin boolean Whether the stage pins it (a mount's, an engine's)

---@type LoadoutPick
local state = { selected = nil, hot = nil, hotNext = nil }
local clock = nil
-- The ship last drawn: another one starts at its first row.
local shipId = nil

---The section a slot is listed in: a mining laser is a hardpoint, whichever slot it is in.
---@param slot HullSlot
---@param module ShipModule|nil
---@return string
local function sectionOf(slot, module)
    if slot.kind == "mount" or slot.type == "mining" or module and module.type == "mining-laser" then
        return "hardpoints"
    end
    return slot.kind == "engine" and "engines" or "systems"
end

---A slot's row: the module in it, the weapon on it (a mount's, by its socket), or its emptiness.
---@param slot HullSlot
---@param module ShipModule|nil
---@param weapons table<string, string> Weapon names by socket id
---@param data FittingTables
---@return LoadoutRow
local function slotRow(slot, module, weapons, data)
    local slotType = data.slotTypes[slot.type]
    local row = {
        id = slot.id, slot = slot, label = slotType and slotType.name or slot.type, size = slot.size,
        pin = slot.kind ~= "internal",
        section = sectionOf(slot, module),
    }
    if module then
        row.group, row.icon = LoadoutLook.ofType(module.type)
        row.module, row.moduleSize, row.condition = module, module.size, ShipModule.condition(module)
        row.name, row.revision = module.archetype, string.format("v%.1f", module.revision)
    else
        row.group, row.icon = LoadoutLook.ofSlot(slot)
        local socket = slot.socketId and tostring(slot.socketId) or slot.id:match("^mount%.(.+)$")
        row.weapon = slot.kind == "mount" and socket and weapons[socket] or nil
        row.name = row.weapon
    end
    return row
end

---The rows of the ship's slots, and, for the ship flown, the mining laser's among the hardpoints, in place
---of the row of the slot it is in.
---@param ship Entity
---@param summary PlayerShipSummary|nil
---@param data FittingTables
---@return LoadoutRow[]
local function rowsOf(ship, summary, data)
    local weapons = {}
    for _, mount in ipairs(summary and summary.mounts or {}) do weapons[tostring(mount.id)] = mount.weapon end
    -- (`laserOf` fits a ship that has none with its first one: the ship flown only.)
    local slots, laser = ship:get(FittingComponents.Slots), nil
    if ship == PlayerManager:getShip() then laser = PlayerMining:laserOf(ship) end
    local rows = {}
    for _, slot in ipairs(slots and slots:getSlots() or {}) do
        local module = slots:getModule(slot.id)
        if not (laser and module and module.type == "mining-laser") then
            rows[#rows + 1] = slotRow(slot, module, weapons, data)
        end
    end
    if laser then
        rows[#rows + 1] = { id = "mining-laser", kind = "laser", section = "hardpoints", group = "utility",
            icon = LoadoutLook.Icon.miningLaser, name = laser:getStats().name, label = "Mining laser", pin = false }
    end
    return rows
end

-- The rows as this screen lists them, for the Ship overview's loadout.
Loadout.rows = rowsOf

---Adds a vital: its label and value over a bar of its share (none without one).
local function vital(label, value, ratio, color)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(VITAL_W)
    Gui:setSpacing(6)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Style.text(label:upper(), 11, C.Ink2, F.Medium)
    Style.fill()
    Style.text(value, 13, C.Ink, F.Number)
    Gui:endContainer()
    if ratio then
        Gui:beginStackContainer()
        Gui:setFixedSize(VITAL_W, 6)
        Gui:setBackgroundColor(C.Line3)
        Style.rect(math.max(0, math.min(1, ratio)) * VITAL_W, 6, color)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    Gui:endContainer()
end

---@param value number|nil
---@param most number|nil
---@return number|nil
local function share(value, most)
    if not value or not most or most <= 0 then return nil end
    return value / most
end

---Adds the header: the switcher with the ship's name, kind and size, and its shields, hull and armor.
---@param station Entity|nil
---@param s PlayerShipSummary
---@param slots SlotsComponent|nil
local function header(station, s, slots)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(HEADER_H)
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    LoadoutShips.draw(station, slots and string.format("size %d · %d m", slots:getSizeClass(),
        math.floor(slots:getLengthM() + 0.5)))
    Style.fill()
    Gui:beginHorizontalContainer()
    Gui:setSpacing(28)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if s.maxShield and s.maxShield > 0 then
        vital("Shields", Style.thousands(math.floor(s.shield or 0)), share(s.shield, s.maxShield), C.Holo)
    end
    local hull = share(s.health, s.maxHealth) or 0
    vital("Hull", Style.thousands(math.floor(s.health or 0)), hull, LoadoutLook.healthColor(hull))
    vital("Armor", Style.thousands(math.floor(s.armor or 0)), nil, nil)
    Gui:endContainer()
    Gui:endContainer()
end

---The row selected, by its id; else the first.
---@param rows LoadoutRow[]
---@return LoadoutRow|nil
local function selectedOf(rows)
    for _, row in ipairs(rows) do
        if row.id == state.selected then return row end
    end
    return rows[1]
end

---Selects a row by its id (a slot's, or `mining-laser`), as a click on it does. An id without a row
---selects the first row when the screen is next drawn.
---@param id string
function Loadout.select(id)
    state.selected = id
end

---The selected row's id, as last drawn.
---@return string|nil
function Loadout.selected()
    return state.selected
end

---Draws the Loadout screen into the content area.
---@param ctx DockedContext
function Loadout.draw(ctx)
    clock = clock or TimeStamp.Now()
    state.hot, state.hotNext = state.hotNext, nil
    local entry = LoadoutShips.shown(ctx.station)
    local s = entry and PlayerShipInfo:summary(entry.ship)
    if not entry or not s then return Style.text("You have no ship.", 14, C.Ink2, F.Regular) end
    local ship, data = entry.ship, FittingData.get()
    if ship.id ~= shipId then
        if shipId then state.selected, state.hot = nil, nil end
        shipId = ship.id
    end
    local rows = rowsOf(ship, s, data)
    local selected = selectedOf(rows)
    state.selected = selected and selected.id
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(SPACING)
    header(ctx.station, s, ship:get(FittingComponents.Slots))
    -- The stage's border is outside its size.
    local border = Style.borderSize(LoadoutStage.BORDER)
    LoadoutStage.draw(ship, share(s.health, s.maxHealth) or 1, rows, state, ctx.width - 2 * border,
        STAGE_H - 2 * border, clock:getElapsed())
    LoadoutTiles.draw(s, ctx.width)
    LoadoutCard.draw(selected, ship, data, CARD_H)
    Gui:endContainer()
end

return Loadout
