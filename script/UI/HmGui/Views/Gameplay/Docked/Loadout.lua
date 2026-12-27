-- The Loadout screen of the docked station screens: the slots of the player's ship, or of another of theirs
-- docked here, what is in them (`SlotsComponent`, doc/script/fitting.md), and refitting them from the station's
-- store. The header's switcher (`LoadoutShips`) names the ship and steps through those docked, with its
-- shields, hull and armor beside it; the stage (`LoadoutStage`) shows the ship from above with a pin on each
-- weapon mount and engine, and lists every slot by section: hardpoints (the mounts and the mining lasers),
-- engines and systems (the reactor, the thrusters and the other internal slots). The tiles under it
-- (`LoadoutTiles`) are its power and its mass; the card (`LoadoutCard`) shows the module, weapon or emptiness
-- of the slot picked, and the store beside them (`LoadoutStore`) the modules the station sells. A module
-- picked there, or about to be taken out, shows what the ship would be with the change (`LoadoutPlan`) before
-- the card's button makes it (`PlayerRefit`). Data: `PlayerShipInfo` (doc/script/player.md).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local LoadoutStage = require("UI.HmGui.Views.Gameplay.Docked.LoadoutStage")
local LoadoutCard = require("UI.HmGui.Views.Gameplay.Docked.LoadoutCard")
local LoadoutDrag = require("UI.HmGui.Views.Gameplay.Docked.LoadoutDrag")
local LoadoutPick = require("UI.HmGui.Views.Gameplay.Docked.LoadoutPick")
local LoadoutPlan = require("UI.HmGui.Views.Gameplay.Docked.LoadoutPlan")
local LoadoutStore = require("UI.HmGui.Views.Gameplay.Docked.LoadoutStore")
local LoadoutShips = require("UI.HmGui.Views.Gameplay.Docked.LoadoutShips")
local LoadoutTiles = require("UI.HmGui.Views.Gameplay.Docked.LoadoutTiles")
local FittingComponents = require("Modules.Fitting.Components")
local FittingData = require("Modules.Fitting.FittingData")
local ShipModule = require("Modules.Fitting.ShipModule")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")
local PlayerRefit = require("Modules.Player.Managers.PlayerRefit")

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
---@field id string Its slot's id
---@field section string hardpoints, engines or systems
---@field group string Its colour (`LoadoutLook.GroupColor`)
---@field icon string
---@field name string|nil What is in it (a module's archetype), nil while it is empty
---@field revision string|nil Its module's revision ("v1.0")
---@field label string Its slot's name
---@field size string|nil Its slot's size
---@field moduleSize string|nil
---@field condition number|nil Its module's health share, 0 to 1
---@field slot HullSlot
---@field module ShipModule|nil
---@field weapon string|nil
---@field pin boolean Whether the stage pins it (a mount's, an engine's)

---@type LoadoutPick
local state = {}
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

---The rows of the ship's slots.
---@param ship Entity
---@param summary PlayerShipSummary|nil
---@param data FittingTables
---@return LoadoutRow[]
local function rowsOf(ship, summary, data)
    local weapons, rows = {}, {}
    for _, mount in ipairs(summary and summary.mounts or {}) do weapons[tostring(mount.id)] = mount.weapon end
    local slots = ship:get(FittingComponents.Slots)
    for i, slot in ipairs(slots and slots:getSlots() or {}) do
        rows[i] = slotRow(slot, slots:getModule(slot.id), weapons, data)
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

---Picks a slot by its id, as a click on its row does (`LoadoutPick.slot`). An id without a row picks the first
---when the screen is next drawn.
---@param id string
function Loadout.select(id)
    LoadoutPick.slot(state, id)
end

---The selected row's id, as last drawn.
---@return string|nil
function Loadout.selected()
    return state.selected
end

---Puts a design of the store on offer for the ship shown, as a click on it there does (`LoadoutPick.offer`).
---@param station Entity
---@param design ModuleDesign
function Loadout.offer(station, design)
    local entry = LoadoutShips.shown(station)
    if entry then LoadoutPick.offer(state, entry.ship, design) end
end

---What the last frame showed as about to change, or what the module picked would bring; nil for neither.
---@return LoadoutPlan|nil
function Loadout.plan()
    return state.plan
end

---What a change made is told as.
---@param quote RefitQuote
---@return string
local function toldAs(quote)
    if not quote.design then
        if quote.keeps then return string.format("Took out the %s. It stays yours.", quote.old.archetype) end
        return string.format("Sold the %s for %s cr.", quote.old.archetype, Style.thousands(quote.refund))
    end
    local name = quote.design.archetype
    if quote.net == 0 then return string.format("Fitted the %s.", name) end
    return string.format(quote.net < 0 and "Fitted the %s, and got %s cr back." or "Fitted the %s for %s cr.", name,
        Style.thousands(math.abs(quote.net)))
end

---Makes the change planned, and tells what came of it.
---@param ctx DockedContext
---@param ship Entity
---@param plan LoadoutPlan
local function refit(ctx, ship, plan)
    local quote = plan.quote
    if not quote then return end
    local ok, why = PlayerRefit.refit(ctx.station, ship, quote.slot.id, plan.design)
    LoadoutPick.clear(state)
    ctx.refresh()
    if not ok then return ctx.notify(why or "It can't be done") end
    if plan.design then state.fitsOf = nil end
    ctx.notify(toldAs(quote))
end

---Does what was clicked on the card (`LoadoutCard.draw`).
---@param action string|nil
---@param ctx DockedContext
---@param ship Entity
---@param plan LoadoutPlan|nil
function Loadout.act(action, ctx, ship, plan)
    if action == "takeOut" then
        state.takeOut = true
    elseif action == "keep" then
        LoadoutPick.clear(state)
    elseif action and plan then
        refit(ctx, ship, plan)
    end
end

---Draws the ship's side of the screen, `width` wide: the stage, the tiles and the card.
---@param ship Entity
---@param s PlayerShipSummary
---@param rows LoadoutRow[]
---@param selected LoadoutRow|nil
---@param plan LoadoutPlan|nil
---@param width number
---@return string|nil action What was clicked on the card
local function shipSide(ship, s, rows, selected, plan, width)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(SPACING)
    -- The stage's border is outside its size.
    local border = Style.borderSize(LoadoutStage.BORDER)
    LoadoutStage.draw(ship, share(s.health, s.maxHealth) or 1, rows, state, width - 2 * border,
        STAGE_H - 2 * border, clock:getElapsed())
    LoadoutTiles.draw(s, width, plan and plan.after)
    local action = LoadoutCard.draw(selected, plan, FittingData.get(), width, CARD_H)
    Gui:endContainer()
    return action
end

---Draws the Loadout screen into the content area.
---@param ctx DockedContext
function Loadout.draw(ctx)
    clock = clock or TimeStamp.Now()
    state.hot, state.hotNext = state.hotNext, nil
    local entry = LoadoutShips.shown(ctx.station)
    local s = entry and PlayerShipInfo:summary(entry.ship)
    if not entry or not s then return Style.text("You have no ship.", 14, C.Ink2, F.Regular) end
    local ship = entry.ship
    if ship.id ~= shipId then
        if shipId then state = {} end
        shipId = ship.id
    end
    LoadoutDrag.follow(state)
    local rows = rowsOf(ship, s, FittingData.get())
    local selected = selectedOf(rows)
    state.selected = selected and selected.id
    local plan = LoadoutPlan.of(ctx.station, ship, s, state)
    state.plan = plan
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(SPACING)
    header(ctx.station, s, ship:get(FittingComponents.Slots))
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(SPACING)
    local action = shipSide(ship, s, rows, selected, plan, ctx.width - LoadoutStore.WIDTH - SPACING)
    LoadoutStore.draw(ctx.station, ship, state)
    Gui:endContainer()
    LoadoutDrag.draw(state, plan)
    Gui:endContainer()
    if LoadoutDrag.drop(state) then action = "buy" end
    Loadout.act(action, ctx, ship, plan)
end

return Loadout
