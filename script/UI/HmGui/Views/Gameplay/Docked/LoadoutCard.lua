-- The Loadout screen's card, under the stage: what the selected slot holds. A module's badge, name and
-- revision, its type, size and year, its health and its numbers (power, heat, mass, space and its
-- type's stats); a weapon's name and mount; an empty slot's size and what it takes. For the mining
-- laser, the models it can be refitted with here (`LaserDesigns`: bought from the station, or found by
-- the player), each with its stats, price and a button to fit it (`PlayerMining:fit`).

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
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

---A module's numbers as label and value pairs: its power (a reactor: what it supplies), heat, mass and
---space, then its type's stats (a capacitor: a pair a bank).
---@param module ShipModule
---@param data FittingTables
---@return { [1]: string, [2]: string }[]
local function moduleStats(module, data)
    local list = {}
    if module.type == "reactor" then
        list[1] = { "Supplies", number(module.stats.output or 0) .. " MW" }
    else
        list[1] = { "Power", string.format("%s–%s MW", number(module.power.idle), number(module.power.full)) }
    end
    list[#list + 1] = { "Heat", number(module.heat) .. "/s" }
    list[#list + 1] = { "Mass", number(module.mass / 1000) .. " t" }
    list[#list + 1] = { "Space", number(module.volume) .. " m³" }
    local moduleType = data.types[module.type]
    for _, name in ipairs(moduleType and moduleType.statOrder or {}) do
        local value = module.stats[name]
        if name == "banks" and type(value) == "table" then
            for _, bank in ipairs(value) do
                list[#list + 1] = { bank.group:sub(1, 1):upper() .. bank.group:sub(2) .. " bank",
                    string.format("%s +%s/s", number(bank.charge), number(bank.rate)) }
            end
        elseif value ~= nil and not (module.type == "reactor" and name == "output") then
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

---Adds the card's middle: the name (and revision), the line under it, `body` (stats or a sentence),
---and a hint at the foot.
local function middle(name, revision, subline, body, hint)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(4)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(6)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(name, 17, C.Ink, F.Medium)
    if revision then Style.text(revision, 13, C.Ink2, F.Number) end
    Gui:endContainer()
    Style.text(subline, 12, C.Ink2, F.Regular)
    Style.gap(nil, 12)
    body()
    Style.fill()
    Style.rule()
    Style.gap(nil, 4)
    Style.text(hint, 11, C.Ink3, F.Regular)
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
    Style.cell(name, 280, 14, isFitted and C.Cyan or C.Ink, F.Medium)
    Style.cell(string.format("%.1f km", laser.rangeM / 1000), 120, 13, C.Ink, F.Number)
    Style.cell(string.format("%.1f on a vein", laser.rate), 150, 13, C.Ink, F.Number)
    Style.cell(string.format("%d s, refills in %d s", laser.burnS, laser.rechargeS), 200, 13, C.Ink, F.Number)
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
    local fitted = PlayerMining:laserOf(ship):getStats()
    local lasers = LaserDesigns.list()
    local shown = math.min(LASER_ROWS, #lasers)
    local last = #lasers - shown + 1
    Style.beginPanel(nil, height)
    if last > 1 and Gui:isMouseOver(FocusType.Scroll) then
        local wheel = Input:mouse():scroll().y
        if wheel ~= 0 then firstLaser = firstLaser + (wheel > 0 and -1 or 1) end
    end
    firstLaser = math.max(1, math.min(last, firstLaser))
    Style.panelHead("Mining laser", fitted.name, last > 1 and function()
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
    Gui:setPadding(22, 16)
    Gui:setSpacing(18)
    if not row then
        Style.placeholder("This ship has no slots.", 600)
    else
        local vacant = row.name == nil
        Gui:beginVerticalContainer()
        Gui:setPadding(0, 4)
        LoadoutLook.beginDiamond(BADGE, Group[row.group], row.icon, vacant, false)
        Gui:endContainer()
        Gui:endContainer()
        local size = "size " .. LoadoutLook.sizeLetter(row.moduleSize or row.size)
        local takes = string.format("Takes %s up to size %s.", takesText(data, row.slot.type),
            LoadoutLook.sizeLetter(row.size))
        local function sentence() Style.wrapped(takes, 13, C.Ink2, F.Regular, 1000) end
        if row.module then
            local m = row.module
            local subline = string.format("%s · %s · made Y%d", data.types[m.type].name, size, m.year)
            middle(m.maker .. " " .. m.archetype, row.revision, subline, function() statRow(moduleStats(m, data)) end,
                "Refitting modules isn't in the game yet.")
            side(row)
        elseif row.weapon then
            middle(row.name, nil, row.label .. " · slot " .. size, sentence,
                "Refitting weapons isn't in the game yet.")
        else
            middle(row.label, nil, size .. ", empty", sentence, "Fitting modules isn't in the game yet.")
        end
    end
    Gui:endContainer()
    Style.endPanel()
end

return LoadoutCard
