-- The Ship overview's ship column: the ship's name, which the player can type over (`ShipName`); the
-- ship from above as the Loadout screen's hologram, with a pin on each weapon mount and engine and the
-- HUD's side view in the corner (`LoadoutStage.plan`); its condition as segmented bars (hull, shield,
-- capacitor, afterburner fuel); and its flight and power as four tiles (top speed, mass,
-- travel drive, and the reactor's output against what the modules draw at full work, a block a module).
-- Data: `PlayerShipInfo:summary`.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local LoadoutStage = require("UI.HmGui.Views.Gameplay.Docked.LoadoutStage")
local RepairButton = require("UI.HmGui.Views.Gameplay.Docked.RepairButton")
local ShipName = require("UI.HmGui.Views.Gameplay.Docked.ShipName")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor

local ShipOverviewShip = {}

local STAGE_H = 420
local PAD = 20
local LABEL_W = 170
local VALUE_W = 110
local SEGMENTS = 20
local METER_H = 34
local REPAIR_W = 130
local TILE_H = 112

local shipName = ShipName.new({ size = 16, width = 270, height = 30 })

-- Font Awesome (solid) code points for the condition's rows.
local ICON = { hull = "\u{f21a}", shield = "\u{f3ed}", capacitor = "\u{f0e7}", fuel = "\u{f06d}" }

---A share of its most, 0 to 1; nil when there is no most.
---@param value number|nil
---@param most number|nil
---@return number|nil
local function share(value, most)
    if not value or not most or most <= 0 then return nil end
    return math.max(0, math.min(1, value / most))
end

---"value / most", whole numbers with thousands separated.
---@param value number|nil
---@param most number|nil
---@return string
local function outOf(value, most)
    return string.format("%s / %s", Style.thousands(math.floor(value or 0)), Style.thousands(math.floor(most or 0)))
end

---A section's head: its name in small capitals, a rule after it.
---@param title string
local function sectionHead(title)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(30)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(title:upper(), 11, C.Ink3, F.Semibold)
    Gui:beginStackContainer()
    Gui:setHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:setFixedHeight(1)
    Style.rule(C.Line3)
    Gui:endContainer()
    Gui:endContainer()
end

---A bar of `SEGMENTS` blocks `width` wide, `filled` of them (a share, 0 to 1) in `color`; nil draws an
---empty, dashed-looking track (nothing fitted).
---@param filled number|nil
---@param color Color
---@param width number
---@param dim boolean|nil
local function segments(filled, color, width, dim)
    local gap = 3
    local w = (width - (SEGMENTS - 1) * gap) / SEGMENTS
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, 12)
    Gui:setSpacing(gap)
    if not filled then
        Gui:setBorderWidth(1)
        Gui:setBorderColor(C.Line3)
    else
        local n = math.floor(filled * SEGMENTS + 0.5)
        local alpha = dim and 0.35 or 1
        for i = 1, SEGMENTS do
            local on = i <= n
            Style.rect(w, 12, on and Color(color.r, color.g, color.b, alpha) or C.Raise)
        end
    end
    Gui:endContainer()
end

---@class ShipOverviewMeter
---@field icon string
---@field label string
---@field filled number|nil How much of the bar is filled, 0 to 1; nil for none
---@field color Color
---@field value string
---@field dim boolean|nil
---@field actionW number|nil The width of what `action` draws between the bar and the value
---@field action fun()|nil

---A row of the condition: its icon and label, its bar and its value.
---@param m ShipOverviewMeter
---@param width number The column's width
local function meter(m, width)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(METER_H)
    Gui:setPadding(PAD, 0)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(m.icon, 18, 12, C.Ink2, F.Icon, AlignHorizontal.Center)
    Style.cell(m.label, LABEL_W - 28, 13, C.Ink, F.Regular)
    segments(m.filled, m.color, width - 2 * PAD - LABEL_W - VALUE_W - 20 - (m.action and m.actionW + 10 or 0), m.dim)
    if m.action then m.action() end
    Style.cell(m.value, VALUE_W, 13, m.dim and C.Ink3 or C.Ink, F.Number, AlignHorizontal.Right)
    Gui:endContainer()
    Style.rule()
end

---Adds the condition's rows: hull (with its repair, docked), shield, the capacitor and the afterburner's fuel.
---@param ctx DockedContext
---@param ship Entity
---@param s PlayerShipSummary
---@param width number
local function condition(ctx, ship, s, width)
    local hull = share(s.health, s.maxHealth) or 0
    local repair = RepairButton.has(ship) and function() RepairButton.draw(ctx, ship, REPAIR_W, 24, 11) end or nil
    meter({ icon = ICON.hull, label = "Hull", filled = hull, color = LoadoutLook.healthColor(hull),
        value = outOf(s.health, s.maxHealth), action = repair, actionW = REPAIR_W }, width)
    local shielded = s.maxShield and s.maxShield > 0
    meter({ icon = ICON.shield, label = "Shield", filled = shielded and share(s.shield, s.maxShield) or nil,
        color = C.Holo, value = shielded and outOf(s.shield, s.maxShield) or "none fitted", dim = not shielded },
        width)
    local pool = s.capacitor
    if pool then
        meter({ icon = ICON.capacitor, label = "Capacitor", filled = share(pool.charge, pool.maxCharge) or 0,
            color = Group.weapon, value = string.format("%d +%d/s", math.floor(pool.charge), math.floor(pool.rate)) },
            width)
    end
    local fuel = share(s.afterburnerFuel, s.afterburnerMax)
    if fuel then
        meter({ icon = ICON.fuel, label = "Afterburner fuel", filled = fuel, color = C.Holo,
            value = string.format("%d%%", math.floor(fuel * 100 + 0.5)) }, width)
    end
end

---Begins a tile: a bordered box `width` wide with its key in small capitals. End it with
---`Gui:endContainer()`.
---@param key string
---@param width number
---@param good boolean|nil a green border (ready)
local function beginTile(key, width, good)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(width, TILE_H)
    Gui:setPadding(12, 12)
    Gui:setSpacing(6)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(good and Color(C.Up.r, C.Up.g, C.Up.b, 0.5) or C.Line3)
    Style.text(key:upper(), 10, C.Ink3, F.Semibold)
end

---A tile's value: a number with its unit after it.
---@param number string
---@param unit string
---@param color Color|nil
local function tileValue(number, unit, color)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(5)
    Gui:setChildrenVerticalAlignment(AlignVertical.Bottom)
    Style.text(number, 22, color or C.Ink, F.Number)
    Style.text(unit, 12, C.Ink3, F.Number)
    Gui:endContainer()
end

---The power tile's bar: a block for each module that draws, as wide as it draws at full work and in
---its group's colour, and the output left over as a dim block.
---@param power PlayerShipPower
---@param width number
local function powerBar(power, width)
    local most = math.max(power.output, power.full)
    if most <= 0 then return end
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, 6)
    Gui:setSpacing(1)
    for _, draw in ipairs(power.draws) do
        local group = LoadoutLook.ofType(draw.type)
        Style.rect(math.max(1, width * draw.full / most - 1), 6, Group[group] or C.Ink2)
    end
    if power.output > power.full then
        Style.rect(math.max(1, width * (power.output - power.full) / most - 1), 6, C.Raise)
    end
    Gui:endContainer()
end

---Adds the four tiles: top speed, mass, travel drive and power.
---@param s PlayerShipSummary
---@param width number The column's width
local function tiles(s, width)
    local gap = 10
    local w = (width - 2 * PAD - 3 * gap) / 4
    Gui:beginHorizontalContainer()
    Gui:setPadding(PAD, 8)
    Gui:setSpacing(gap)
    beginTile("Top speed", w)
    tileValue(Style.thousands(math.floor(s.maxSpeed)), "m/s")
    Style.wrapped("without the travel drive", 11, C.Ink3, F.Regular, w - 24)
    Gui:endContainer()
    beginTile("Mass", w)
    tileValue(Style.thousands(math.floor(s.mass)), "kg")
    Style.wrapped("with its modules and cargo", 11, C.Ink3, F.Regular, w - 24)
    Gui:endContainer()
    beginTile("Travel drive", w, s.travelDrive)
    Style.text(s.travelDrive and "Ready" or "None", 18, s.travelDrive and C.UpInk or C.Ink3, F.Semibold)
    Style.wrapped(s.travelDrive and "fitted: the long hauls between bodies" or "not fitted", 11, C.Ink3, F.Regular,
        w - 24)
    Gui:endContainer()
    beginTile("Power", w)
    local power = s.power
    if power then
        local over = power.full > power.output
        tileValue(string.format("%g", power.full), string.format("/ %g MW", power.output), over and C.Warn or nil)
        powerBar(power, w - 24)
        Style.wrapped(string.format("%.1f MW idle · all at full work", power.idle), 11, C.Ink3, F.Regular, w - 24)
    else
        Style.text("No modules", 14, C.Ink3, F.Regular)
    end
    Gui:endContainer()
    Gui:endContainer()
end

---Draws the ship column, `width` wide: its head, the stage, the condition and the tiles. Hovering a pin
---notes its loadout row in `state.hotNext`; a row hovered elsewhere (`state.hot`) lights its pin.
---@param ctx DockedContext
---@param ship Entity
---@param s PlayerShipSummary
---@param rows LoadoutRow[]
---@param state { selected: string|nil, hot: string|nil, hotNext: string|nil }
---@param width number
---@param clock number Seconds, for the holograms' grain
function ShipOverviewShip.draw(ctx, ship, s, rows, state, width, clock)
    Style.beginPanel(width, nil)
    local note = { s.class or s.type, s.profile .. " profile" }
    if s.sizeClass then note[#note + 1] = string.format("size class %d", s.sizeClass) end
    Style.panelHead(function() shipName:draw(ctx, ship, s.name) end, table.concat(note, " · "))
    Gui:beginVerticalContainer()
    Gui:setPadding(16, 12)
    Gui:setSpacing(6)
    LoadoutStage.plan(ship, share(s.health, s.maxHealth) or 1, rows, state, width - 32, STAGE_H, clock)
    Style.text("Hover a pin or a loadout row to find it on the other.", 11, C.Ink3, F.Regular)
    Gui:endContainer()
    sectionHead("Condition")
    condition(ctx, ship, s, width)
    Style.gap(nil, 8)
    sectionHead("Flight and power")
    tiles(s, width)
    Style.fill()
    Style.endPanel()
end

return ShipOverviewShip
