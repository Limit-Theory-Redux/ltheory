-- The Loadout screen's card, at its foot: what the slot picked holds. A module's badge, name and revision, its
-- type, size and year, its health and its numbers (power, heat, mass, space and its type's stats); a weapon's
-- name and mount; an empty slot's size. Under them what that kind of module or weapon does, and what the ship
-- can't do without it (`ModuleTypeDefs`, `SlotDefs`); an empty slot that takes several kinds lists them
-- instead. A module of the store on offer shows there in place of what the slot holds, with what it changes
-- about the ship, what it costs and the button that buys it; so does taking a module out (`LoadoutPlan`).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local Economy = require("Modules.Economy.Components")
local FitRules = require("Modules.Fitting.FitRules")
local CloakMask = require("Modules.Sensors.CloakMask")
local Spectrum = require("Modules.Sensors.Spectrum")
local ModuleTypes = require("Shared.Definitions.ModuleTypeDefs")
local SlotDefs = require("Shared.Definitions.SlotDefs")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor
local number = LoadoutLook.number

local LoadoutCard = {}

local BADGE = 46
local PAD_X, GAP = 22, 18
local SIDE_W = 270
local BUTTON_H = 32

---What a slot takes, as a player reads it: "reactors", "laser and plasma weapons".
---@param data FittingTables
---@param slot HullSlot
---@return string
local function takesText(data, slot)
    local modules, weapons = {}, {}
    for what in pairs(data.slotTypes[slot.type] and data.slotTypes[slot.type].takes or {}) do
        local moduleType = data.types[what]
        if moduleType and not FitRules.leftTo(slot, what) then
            modules[#modules + 1] = moduleType.name:lower()
        elseif not moduleType then
            weapons[#weapons + 1] = what
        end
    end
    table.sort(modules)
    table.sort(weapons)
    local function list(names)
        if #names <= 1 then return names[1] or "" end
        return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
    end
    if #weapons > 0 then return list(weapons) .. " weapons" end
    return list(modules)
end

---What the module or weapon in a slot does, or the one kind an empty slot takes; nil for one that takes
---several.
---@param row LoadoutRow
---@param data FittingTables
---@return { about: string, without: string, planned: boolean|nil }|nil
local function kindOf(row, data)
    if row.module then return ModuleTypes[row.module.type] end
    local mount = SlotDefs.slotTypes[row.slot.type]
    if mount and mount.about then return mount end
    local takes = data.slotTypes[row.slot.type] and data.slotTypes[row.slot.type].takes or {}
    local only = next(takes)
    return only and next(takes, only) == nil and ModuleTypes[only] or nil
end

---A mining laser model's figures: its reach, its rate and its charge.
---@param laser LaserDesign
---@return string reach, string rate, string charge
local function laserFigures(laser)
    return string.format("%.1f km", laser.rangeM / 1000), string.format("%.1f on a vein", laser.rate),
        string.format("%d s, refills in %d s", laser.burnS, laser.rechargeS)
end

---What a cloak hides, and where that is on the frequency axis.
---@param stats { center: number, band: number }
---@return string part
---@return string reach
local function cloakFigures(stats)
    local from, to = CloakMask.reach(stats.center, stats.band)
    return CloakMask.partOf(stats.center).name, Spectrum.label(from) .. "–" .. Spectrum.label(to)
end

---@param power { idle: number, full: number }
---@return string text From idle to full work, or the one draw of a module that always takes the same
local function powerText(power)
    if power.idle == power.full then return number(power.full) .. " MW" end
    return string.format("%s–%s MW", number(power.idle), number(power.full))
end

---A module's numbers as label and value pairs: its power (a reactor: what it supplies) and heat, unless it
---has none, its mass and space, then its type's stats (a mining laser's: its model's; a cloak's: what it hides).
---@param module ShipModule
---@param data FittingTables
---@return { [1]: string, [2]: string }[]
function LoadoutCard.moduleStats(module, data)
    local list = {}
    if module.type == "reactor" then
        list[1] = { "Supplies", number(module.stats.output or 0) .. " MW" }
    elseif module.power.full > 0 then
        list[1] = { "Power", powerText(module.power) }
    end
    if module.heat > 0 then list[#list + 1] = { "Heat", number(module.heat) .. "/s" } end
    list[#list + 1] = { "Mass", number(module.mass / 1000) .. " t" }
    list[#list + 1] = { "Space", number(module.volume) .. " m³" }
    local laser = module.type == "mining-laser" and Economy.MiningLaser.modelOf(module.stats.model)
    if laser then
        local reach, rate, charge = laserFigures(laser)
        list[#list + 1] = { "Reach", reach }
        list[#list + 1] = { "Ore a second", rate }
        list[#list + 1] = { "Charge", charge }
        return list
    end
    if module.type == "cloak" then
        local part, reach = cloakFigures(module.stats)
        list[#list + 1] = { "Hides", part }
        list[#list + 1] = { "Where", reach }
        list[#list + 1] = { LoadoutLook.stat("lasts", module.stats.lasts) }
        return list
    end
    local moduleType = data.types[module.type]
    for _, name in ipairs(moduleType and moduleType.statOrder or {}) do
        local value = module.stats[name]
        if value ~= nil and not (module.type == "reactor" and name == "output") then
            list[#list + 1] = { LoadoutLook.stat(name, value) }
        end
    end
    return list
end

---Adds a row of label and value pairs, the label small and dim over its value.
---@param pairs { [1]: string, [2]: string }[]
local function statRow(pairs)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(26)
    for _, pair in ipairs(pairs) do
        Gui:beginVerticalContainer()
        Gui:setSpacing(3)
        Style.text(pair[1], 12, C.Ink3, F.Regular)
        Style.text(pair[2], 14, C.Ink, F.Number)
        Gui:endContainer()
    end
    Gui:endContainer()
end

---Adds what a kind of module does, and under it what the ship can't do without one.
---@param kind { about: string, without: string }
---@param vacant boolean Whether the slot is empty: then it is what the ship can't do now
---@param width number
local function kindText(kind, vacant, width)
    Style.wrapped(kind.about, 13, C.Ink2, F.Regular, width)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(5)
    Style.text(vacant and "Empty:" or "Without one:", 13, vacant and C.Warn or C.Ink, F.Semibold)
    Style.wrapped(kind.without, 13, C.Ink2, F.Regular, width - 100)
    Gui:endContainer()
end

---@class LoadoutCardText
---@field name string
---@field revision string|nil
---@field subline string
---@field stats { [1]: string, [2]: string }[]|nil
---@field hint string At the card's foot

---Adds the numbers a change moves: each one's name over what it was and what it would be, green for a gain and
---red for a loss.
---@param changes LoadoutChange[]
---@param planned boolean Whether its kind of module does nothing yet
local function changeRow(changes, planned)
    if #changes == 0 then
        Style.text(planned and "What it does isn't in the game yet: for now it only weighs and draws power."
            or "The ship's other numbers stay as they are.", 12, C.Ink3, F.Regular)
        return
    end
    Gui:beginHorizontalContainer()
    Gui:setSpacing(22)
    for _, change in ipairs(changes) do
        Gui:beginVerticalContainer()
        Gui:setSpacing(3)
        Style.text(change.label, 12, C.Ink3, F.Regular)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(6)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        Style.text(change.was, 14, C.Ink2, F.Number)
        Style.icon(Style.Icon.CaretRight, 11, C.Ink3)
        Style.text(change.now, 14, change.better and C.UpInk or C.DownInk, F.Number)
        Gui:endContainer()
        Gui:endContainer()
    end
    Gui:endContainer()
end

---Adds what the kind of module in `row` does, or what its slot takes.
---@param row LoadoutRow
---@param kind table|nil (`kindOf`)
---@param data FittingTables
---@param width number
local function aboutText(row, kind, data, width)
    if kind then return kindText(kind, row.name == nil, width) end
    Style.wrapped(string.format("Takes %s, up to size %s.", takesText(data, row.slot),
        LoadoutLook.sizeLetter(row.size)), 13, C.Ink2, F.Regular, width)
end

---Adds the card's middle: the name (and revision), the line under it, its stats, what its kind does (or what
---the slot takes), and at the foot what a change about to be made does, else a hint.
---@param row LoadoutRow
---@param text LoadoutCardText
---@param data FittingTables
---@param width number
---@param plan LoadoutPlan|nil
local function middle(row, text, data, width, plan)
    local kind = kindOf(row, data)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(4)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(text.name, 17, C.Ink, F.Medium)
    if text.revision then Style.text(text.revision, 13, C.Ink2, F.Number) end
    Gui:endContainer()
    Style.text(text.subline, 12, C.Ink2, F.Regular)
    Style.gap(nil, 6)
    if text.stats then
        statRow(text.stats)
        Style.gap(nil, 6)
    end
    -- A module on offer: the room of what the ship lacks without one goes to what it changes.
    if plan and plan.design and kind then
        Style.wrapped(kind.about, 13, C.Ink2, F.Regular, width)
    else
        aboutText(row, kind, data, width)
    end
    Style.fill()
    Style.rule()
    Style.gap(nil, 2)
    if plan and plan.after then
        changeRow(plan.changes, kind ~= nil and kind.planned == true)
    else
        Style.text(kind and kind.planned and "What it does isn't in the game yet." or text.hint, 11, C.Ink3, F.Regular)
    end
    Gui:endContainer()
end

---Adds a line of the bill: what it is for, and the sum.
---@param label string
---@param sum number
---@param size number
---@param color Color|nil
local function bill(label, sum, size, color)
    Gui:beginHorizontalContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(label, 12, C.Ink2, F.Regular)
    Style.fill()
    Style.money(sum, size, color)
    Gui:endContainer()
end

---Adds a button as wide as the card's right side; dim, and not to be clicked, unless `on`.
---@param title string
---@param on boolean
---@param look DockedButtonLook
---@return boolean clicked
local function wideButton(title, on, look)
    return Style.button(title, SIDE_W - 2, BUTTON_H, on and look or Style.Button.Off, 13)
end

---The right side for a module on offer: the slot it goes into and what comes out, the bill and the button.
---@param row LoadoutRow
---@param plan LoadoutPlan
---@return string|nil action
local function offerSide(row, plan)
    local quote = plan.quote
    if quote then
        Style.text("Goes into: " .. row.label, 12, C.Ink2, F.Regular)
        if quote.old then Style.text("In place of: " .. quote.old.archetype, 12, C.Ink2, F.Regular) end
    end
    Style.fill()
    if plan.yours then
        Style.text("You found it: fitting it is free.", 12, C.Ink2, F.Regular)
    else
        bill("Price", plan.price or 0, 13)
    end
    if quote and quote.old then
        if quote.keeps then
            Style.text("The old one stays yours.", 12, C.Ink2, F.Regular)
        else
            bill("Paid for the old one", -quote.refund, 13)
        end
        bill(quote.net < 0 and "You get" or "To pay", math.abs(quote.net), 16)
    end
    if plan.why then Style.text(plan.why, 12, C.DownInk, F.Regular) end
    return wideButton(plan.yours and "FIT IT" or "BUY AND FIT", not plan.why, Style.Button.Primary) and "buy" or nil
end

---The right side for a module in its slot: the slot and its health, and the button that takes it out, which
---first shows what the ship is without it.
---@param row LoadoutRow
---@param plan LoadoutPlan|nil
---@return string|nil action
local function fittedSide(row, plan)
    Style.text("Fitted in: " .. row.label, 12, C.Ink2, F.Regular)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    LoadoutLook.healthBar(row.condition, SIDE_W - 60, 4)
    Style.text(string.format("%d%%", math.floor(row.condition * 100 + 0.5)), 13, C.Ink, F.Number)
    Gui:endContainer()
    Style.fill()
    if not plan or not plan.quote then return nil end
    local keeps = plan.quote.keeps
    if keeps then
        Style.text("You found it: it stays yours.", 12, C.Ink2, F.Regular)
    else
        bill("Sells here for", plan.quote.refund, 13)
    end
    if not plan.after then return wideButton("TAKE OUT", true, Style.Button.Plain) and "takeOut" or nil end
    if plan.why then Style.text(plan.why, 12, C.DownInk, F.Regular) end
    local action = nil
    local title, look = keeps and "TAKE IT OUT" or "SELL IT", keeps and Style.Button.Primary or Style.Button.Sell
    if wideButton(title, not plan.why, look) then action = "sell" end
    if wideButton("KEEP IT", true, Style.Button.Plain) then action = "keep" end
    return action
end

---Adds the card's right side.
---@param row LoadoutRow
---@param plan LoadoutPlan|nil
---@return string|nil action
local function side(row, plan)
    local action = nil
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(SIDE_W)
    Gui:setVerticalAlignment(AlignVertical.Stretch)
    Gui:setSpacing(6)
    if plan and plan.design then
        action = offerSide(row, plan)
    elseif row.condition then
        action = fittedSide(row, plan)
    end
    Gui:endContainer()
    return action
end

---The words on a module's card, or a design's: it has the same fields.
---@param module ShipModule|ModuleDesign
---@param data FittingTables
---@return LoadoutCardText
local function moduleText(module, data)
    return { name = module.maker .. " " .. module.archetype, revision = string.format("v%.1f", module.revision),
        subline = string.format("%s · size %s · made Y%d", data.types[module.type].name,
            LoadoutLook.sizeLetter(module.size), module.year),
        stats = LoadoutCard.moduleStats(module, data),
        hint = "Pick another in the store to see what it would do in its place." }
end

---The words on the card of a slot, by what is in it.
---@param row LoadoutRow
---@param data FittingTables
---@return LoadoutCardText
local function textOf(row, data)
    if row.module then return moduleText(row.module, data) end
    local size = "size " .. LoadoutLook.sizeLetter(row.size)
    if row.weapon then
        return { name = row.name, subline = row.label .. " · slot " .. size,
            hint = "Refitting weapons isn't in the game yet." }
    end
    return { name = row.label, subline = size .. ", empty",
        hint = row.slot.kind == "mount" and "Refitting weapons isn't in the game yet."
            or "Pick a module in the store to fit it here." }
end

---A row as the design on offer would look in it.
---@param row LoadoutRow
---@param design ModuleDesign
---@return LoadoutRow
local function offeredRow(row, design)
    local group, icon = LoadoutLook.ofType(design.type)
    return { id = row.id, label = row.label, size = row.size, slot = row.slot, section = row.section, pin = row.pin,
        group = group, icon = icon, name = design.archetype, module = design }
end

---Draws the card for `row`, `width` x `height` with its border.
---@param row LoadoutRow|nil
---@param plan LoadoutPlan|nil What is about to change, or the module in the row would bring
---@param data FittingTables
---@param width number
---@param height number
---@return string|nil action What was clicked: "buy", "takeOut" (show what it does), "sell" or "keep"
function LoadoutCard.draw(row, plan, data, width, height)
    local action = nil
    if row and plan and plan.design then row = offeredRow(row, plan.design) end
    Style.beginPanel(width, height)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(PAD_X, 14)
    Gui:setSpacing(GAP)
    if not row then
        Style.placeholder("This ship has no slots.", 600)
    else
        Gui:beginVerticalContainer()
        Gui:setPadding(0, 4)
        LoadoutLook.beginDiamond(BADGE, Group[row.group], row.icon, row.name == nil, false)
        Gui:endContainer()
        Gui:endContainer()
        middle(row, textOf(row, data), data, width - 2 * PAD_X - BADGE - 2 * GAP - SIDE_W - 4, plan)
        action = side(row, plan)
    end
    Gui:endContainer()
    Style.endPanel()
    return action
end

return LoadoutCard
