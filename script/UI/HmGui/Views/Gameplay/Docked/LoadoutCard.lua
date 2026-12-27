-- The Loadout screen's card, at its foot: what the selected slot holds. A module's badge, name and
-- revision, its type, size and year, its health and its numbers (power, heat, mass, space and its
-- type's stats); a weapon's name and mount; an empty slot's size. Under them what that kind of module or
-- weapon does, and what the ship can't do without it (`ModuleTypeDefs`, `SlotDefs`); an empty slot that
-- takes several kinds lists them instead. For the mining laser of the ship flown, the models it can be
-- refitted with here (`LaserDesigns`: bought from the station, or found by the player), each with its
-- stats, price and a button to fit it (`PlayerMining:fit`).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local Economy = require("Modules.Economy.Components")
local ModuleTypes = require("Shared.Definitions.ModuleTypeDefs")
local SlotDefs = require("Shared.Definitions.SlotDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerMining = require("Modules.Player.Managers.PlayerMining")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor
local number = LoadoutLook.number

local LoadoutCard = {}

local BADGE = 46
local SIDE_W = 240
local TEXT_W = 1200
local LASER_COLUMNS = { { "Laser", 280 }, { "Reach", 120 }, { "Ore a second", 150 }, { "Capacitor", 200 },
    { "Price", 150 }, { "", nil } }

-- The lasers' rows take this much of the card: three at their full height, a fourth by all being lower. The
-- wheel scrolls to more.
local LASER_ROWS_H, LASER_ROW_H, LASER_ROWS = 96, 32, 4

-- The first laser shown.
local firstLaser = 1

-- What the last refit came to: shown under the lasers until the next.
local refitNote = nil

---What a slot of `slotType` takes, as a player reads it: "reactors", "laser and plasma weapons".
---@param data FittingTables
---@param slotType string
---@return string
local function takesText(data, slotType)
    local modules, weapons = {}, {}
    for what in pairs(data.slotTypes[slotType] and data.slotTypes[slotType].takes or {}) do
        if data.types[what] then
            modules[#modules + 1] = data.types[what].name:lower()
        else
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

---A module's numbers as label and value pairs: its power (a reactor: what it supplies) and heat, unless it
---has none, its mass and space, then its type's stats (a mining laser's: its model's).
---@param module ShipModule
---@param data FittingTables
---@return { [1]: string, [2]: string }[]
local function moduleStats(module, data)
    local list = {}
    if module.type == "reactor" then
        list[1] = { "Supplies", number(module.stats.output or 0) .. " MW" }
    elseif module.power.full > 0 then
        list[1] = { "Power", string.format("%s–%s MW", number(module.power.idle), number(module.power.full)) }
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
local function kindText(kind, vacant)
    Style.wrapped(kind.about, 13, C.Ink2, F.Regular, TEXT_W)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(5)
    Style.text(vacant and "Empty:" or "Without one:", 13, vacant and C.Warn or C.Ink, F.Semibold)
    Style.wrapped(kind.without, 13, C.Ink2, F.Regular, TEXT_W - 100)
    Gui:endContainer()
end

---@class LoadoutCardText
---@field name string
---@field revision string|nil
---@field subline string
---@field stats { [1]: string, [2]: string }[]|nil
---@field hint string At the card's foot

---Adds the card's middle: the name (and revision), the line under it, its stats, what its kind does (or what
---the slot takes), and a hint at the foot.
---@param row LoadoutRow
---@param text LoadoutCardText
---@param data FittingTables
local function middle(row, text, data)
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
    local kind = kindOf(row, data)
    if kind then
        kindText(kind, row.name == nil)
    else
        Style.wrapped(string.format("Takes %s, up to size %s.", takesText(data, row.slot.type),
            LoadoutLook.sizeLetter(row.size)), 13, C.Ink2, F.Regular, TEXT_W)
    end
    Style.fill()
    Style.rule()
    Style.gap(nil, 2)
    Style.text(kind and kind.planned and "What it does isn't in the game yet, nor is refitting it." or text.hint, 11,
        C.Ink3, F.Regular)
    Gui:endContainer()
end

---Adds the card's right side: the slot it is fitted in, and its health.
local function side(row)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(SIDE_W)
    Gui:setSpacing(6)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Style.text("Fitted in: " .. row.label, 12, C.Ink2, F.Regular)
    if row.condition then
        Gui:beginHorizontalContainer()
        Gui:setSpacing(8)
        Gui:setChildrenVerticalAlignment(AlignVertical.Center)
        LoadoutLook.healthBar(row.condition, 160, 4)
        Style.text(string.format("%d%%", math.floor(row.condition * 100 + 0.5)), 13, C.Ink, F.Number)
        Gui:endContainer()
    end
    Gui:endContainer()
end

---Adds a laser's row: its stats, price and a button to fit it.
---@param laser LaserDesign
---@param ship Entity
---@param fitted LaserDesign
---@param height number
local function laserRow(laser, ship, fitted, height)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(height)
    Gui:setPadding(16, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local isFitted, buttonH = laser.model == fitted.model, math.min(24, height - 3)
    local name = laser.year and string.format("%s, Y%d", laser.name, laser.year) or laser.name
    local price = laser.state and "yours" or laser.price > 0 and (Style.thousands(laser.price) .. " cr") or "-"
    local reach, rate, charge = laserFigures(laser)
    Style.cell(name, 280, 14, isFitted and C.Cyan or C.Ink, F.Medium)
    Style.cell(reach, 120, 13, C.Ink, F.Number)
    Style.cell(rate, 150, 13, C.Ink, F.Number)
    Style.cell(charge, 200, 13, C.Ink, F.Number)
    Style.cell(price, 150, 13, C.Ink, F.Number)
    Style.fill()
    local affordable = PlayerManager:credits() >= laser.price
    if isFitted then
        Style.button("FITTED", 96, buttonH, Style.Button.Off, 12)
    elseif laser.state == "fitted" then
        Style.button("IN USE", 96, buttonH, Style.Button.Off, 12)
    elseif Style.button("FIT", 96, buttonH, affordable and Style.Button.Primary or Style.Button.Off, 12)
        and affordable then
        local ok, why = PlayerMining:fit(ship, laser.model)
        refitNote = ok and string.format("Fitted the %s.", laser.name) or why
    end
    Gui:endContainer()
end

---Adds the mining laser's card: the models and the note under them.
local function laserCard(ship, height)
    local own = PlayerMining:laserOf(ship)
    local fitted = own and own:getStats() or { name = "broken" }
    local lasers = LaserDesigns.list()
    local shown = math.min(LASER_ROWS, #lasers)
    local last = #lasers - shown + 1
    Style.beginPanel(nil, height)
    if last > 1 and Gui:isMouseOver(FocusType.Scroll) then
        local wheel = Input:mouse():scroll().y
        if wheel ~= 0 then firstLaser = firstLaser + (wheel > 0 and -1 or 1) end
    end
    firstLaser = math.max(1, math.min(last, firstLaser))
    local kind = ModuleTypes["mining-laser"]
    local about = string.format("%s · %s Without one: %s", fitted.name, kind.about, kind.without)
    Style.panelHead("Mining laser", about, last > 1 and function()
        Style.text(string.format("%d–%d of %d · the wheel scrolls", firstLaser, firstLaser + shown - 1, #lasers), 11,
            C.Ink3, F.Regular)
    end or nil)
    Style.columnHeads(LASER_COLUMNS)
    local rowH = math.min(LASER_ROW_H, LASER_ROWS_H / shown)
    for i = firstLaser, firstLaser + shown - 1 do laserRow(lasers[i], ship, fitted, rowH) end
    Style.fill()
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 8)
    local note = "A refit is paid to this station; the laser you take off isn't bought back."
    if #lasers > #Config.game.mining.lasers then note = note .. " One you found stays yours." end
    Style.text(refitNote or note, 12,
        refitNote and C.Ink2 or C.Ink3, F.Regular)
    Gui:endContainer()
    Style.endPanel()
end

---The words on the card of a slot, by what is in it.
---@param row LoadoutRow
---@param data FittingTables
---@return LoadoutCardText
local function textOf(row, data)
    local size = "size " .. LoadoutLook.sizeLetter(row.moduleSize or row.size)
    local module = row.module
    if module then
        local laser = module.type == "mining-laser"
        return { name = module.maker .. " " .. module.archetype, revision = row.revision,
            subline = string.format("%s · %s · made Y%d", data.types[module.type].name, size, module.year),
            stats = moduleStats(module, data),
            hint = laser and "Its mining laser can be refitted while you fly it."
                or "Refitting modules isn't in the game yet." }
    elseif row.weapon then
        return { name = row.name, subline = row.label .. " · slot " .. size,
            hint = "Refitting weapons isn't in the game yet." }
    end
    return { name = row.label, subline = size .. ", empty", hint = "Fitting modules isn't in the game yet." }
end

---Draws the card for `row`, `height` high, across the content area.
---@param row LoadoutRow|nil
---@param ship Entity
---@param data FittingTables
---@param height number
function LoadoutCard.draw(row, ship, data, height)
    if row and row.kind == "laser" then return laserCard(ship, height) end
    Style.beginPanel(nil, height)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(22, 14)
    Gui:setSpacing(18)
    if not row then
        Style.placeholder("This ship has no slots.", 600)
    else
        Gui:beginVerticalContainer()
        Gui:setPadding(0, 4)
        LoadoutLook.beginDiamond(BADGE, Group[row.group], row.icon, row.name == nil, false)
        Gui:endContainer()
        Gui:endContainer()
        middle(row, textOf(row, data), data)
        if row.module then side(row) end
    end
    Gui:endContainer()
    Style.endPanel()
end

return LoadoutCard
