-- The Loadout screen's budget tiles, in a row under the stage. Power: a bar of what the ship's modules draw
-- at full work, a block a module in its group's colour, against what its reactors supply (the white mark;
-- what is past it is red), with a dotted mark at what they draw idle. Mass: what the ship weighs, and
-- how fast it picks up speed and turns with that mass and its modules, against the nimblest kinds of ship.
-- While a change of its modules is about to be made they show the ship after it, and beside each number and bar
-- what it gains (green) or loses (red): of the power, a line over the bar for what is supplied and under it for
-- what is drawn. They read `PlayerShipInfo` and nothing else.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local PlayerShipInfo = require("Modules.Player.Managers.PlayerShipInfo")

local C = Style.Color
local F = Style.Font
local Group = LoadoutLook.GroupColor

local LoadoutTiles = {}

-- The tiles' height, with their border.
LoadoutTiles.HEIGHT = 100
local GAP = 10
local PAD_X, PAD_Y = 14, 10
local BAR_H = 14
-- How far the marks stick out of the bar, each way.
local MARK_OUT = 4
-- A full bar of the mass tile is this many times what the nimblest kinds of ship reach as they are built:
-- room for one with modules taken out, which is lighter.
local MEASURE_ROOM = 4 / 3
local MEASURE_LABEL_W, MEASURE_VALUE_W = 50, 84
-- The hatch over what the reactor can't supply: its lines' thickness and the room from one to the next.
local HATCH, HATCH_STEP = 2, 11

---The draws of a ship's modules by what they do, in the groups' order; within one, in slot order.
---@param draws PlayerShipDraw[]
---@return { group: { id: string, name: string }, draw: PlayerShipDraw }[]
local function byGroup(draws)
    local list = {}
    for _, group in ipairs(LoadoutLook.Groups) do
        for _, draw in ipairs(draws) do
            if LoadoutLook.ofType(draw.type) == group.id then list[#list + 1] = { group = group, draw = draw } end
        end
    end
    return list
end

---Adds a ship's power as a bar: a block for each module that draws, as wide as it draws at full work and
---in its group's colour, and the output left over as a dim block.
---@param power PlayerShipPower
---@param width number
---@param height number
---@param least number|nil The megawatts the bar has room for at least
---@return number scale How many pixels wide a megawatt is
function LoadoutTiles.powerBar(power, width, height, least)
    local most = math.max(power.output, power.full, least or 0)
    local scale = most > 0 and width / most or 0
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, height)
    Gui:setSpacing(1)
    for _, entry in ipairs(byGroup(power.draws)) do
        Style.rect(math.max(1, scale * entry.draw.full - 1), height, Group[entry.group.id])
    end
    if power.output > power.full then
        Style.rect(math.max(1, scale * (power.output - power.full) - 1), height, C.Raise)
    end
    Gui:endContainer()
    return scale
end

---Begins a tile `width` wide: its key in small capitals, and its value on the right, after how much it changes
---by. End it with `Gui:endContainer()`.
---@param key string
---@param value string
---@param width number
---@param color Color|nil The value's
---@param change string|nil
local function beginTile(key, value, width, color, change)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(width, LoadoutTiles.HEIGHT - 2 * Style.borderSize(1))
    Gui:setPadding(PAD_X, PAD_Y)
    Gui:setSpacing(6)
    Gui:setBackgroundColor(C.Panel)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    Gui:beginHorizontalContainer()
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.text(key:upper(), 11, C.Ink2, F.Medium)
    Style.fill()
    if change then
        Style.text(change, 13, C.Cyan, F.Number)
        Style.gap(12, nil)
    end
    Style.text(value, 16, color or C.Ink, F.Number)
    Gui:endContainer()
end

---A change as a signed number with its unit; nil for one too small to read.
---@param was number
---@param now number
---@param unit string
---@return string|nil
local function changeOf(was, now, unit)
    local by = now - was
    if math.abs(by) < 0.005 then return nil end
    return (by > 0 and "+" or "−") .. LoadoutLook.number(math.abs(by)) .. unit
end

---The power tile's legend: the colour of each group that draws.
---@param power PlayerShipPower
local function legend(power)
    local last = nil
    Gui:beginHorizontalContainer()
    Gui:setSpacing(12)
    for _, entry in ipairs(byGroup(power.draws)) do
        if entry.group ~= last then
            last = entry.group
            Gui:beginHorizontalContainer()
            Gui:setSpacing(5)
            Gui:setChildrenVerticalAlignment(AlignVertical.Center)
            Style.rect(8, 8, Group[entry.group.id])
            Style.text(entry.group.name, 11, C.Ink3, F.Regular)
            Gui:endContainer()
        end
    end
    Gui:endContainer()
end

---Adds red hatching over the bar from `x` on, `width` wide: the groups' colours stay to be read under it.
---@param x number
---@param width number
local function hatch(x, width)
    Gui:beginStackContainer()
    Gui:setPosition(x, MARK_OUT)
    Gui:setFixedSize(width, BAR_H)
    Gui:setClipping(true)
    for at = 0, width + BAR_H, HATCH_STEP do
        Gui:strokeBetween(C.Down, (at - BAR_H) / width, 1, at / width, 0, 0, HATCH)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    end
    Gui:endContainer()
end

---Adds a mark across the bar, `x` along it.
---@param x number
---@param width number
---@param color Color
local function mark(x, width, color)
    Style.rect(width, BAR_H + 2 * MARK_OUT, color)
    Gui:setPosition(x - width / 2, 0)
end

---Adds a line along the bar's edge for what a number gains (green) or loses (red) in a change.
---@param y number
---@param was number In pixels along the bar, as `now` is
---@param now number
---@param better boolean
local function changeLine(y, was, now, better)
    if math.abs(now - was) < 1 then return end
    Style.rect(math.abs(now - was), 2, better and C.UpInk or C.Down)
    Gui:setPosition(math.min(was, now), y)
end

---@param power PlayerShipPower|nil
---@param width number
---@param was PlayerShipPower|nil What it was before the change shown; nil without one
local function powerTile(power, width, was)
    if not power then
        beginTile("Power", "–", width)
        Style.text("No modules", 12, C.Ink3, F.Regular)
        Gui:endContainer()
        return
    end
    local over = power.full > power.output
    beginTile("Power", string.format("%s / %s MW", LoadoutLook.number(power.full), LoadoutLook.number(power.output)),
        width, over and C.Warn or nil, was and changeOf(was.full, power.full, " MW"))
    -- The bar stops short of the tile's edge, so the reactor's mark shows when it is at the end of it.
    local barW = (width - 2 * PAD_X) / 1.04
    Gui:beginStackContainer()
    Gui:setFixedSize(width - 2 * PAD_X, BAR_H + 2 * MARK_OUT)
    Gui:beginStackContainer()
    Gui:setPosition(0, MARK_OUT)
    Gui:setFixedSize(barW, BAR_H)
    local scale = LoadoutTiles.powerBar(power, barW, BAR_H, was and math.max(was.full, was.output))
    Gui:endContainer()
    if over then hatch(scale * power.output, scale * (power.full - power.output)) end
    -- What the modules draw idle, as dots down the bar.
    for i = 0, 3 do
        Style.rect(2, 3, C.Ink)
        Gui:setPosition(scale * power.idle - 1, 1.5 + i * 5.5)
    end
    mark(scale * power.output, 2, C.Ink)
    if was then
        changeLine(0, scale * was.output, scale * power.output, power.output > was.output)
        changeLine(BAR_H + 2 * MARK_OUT - 2, scale * was.full, scale * power.full, power.full < was.full)
    end
    Gui:endContainer()
    Gui:beginHorizontalContainer()
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    legend(power)
    Style.fill()
    Style.text(over and string.format("Short by %s MW with everything at full work",
        LoadoutLook.number(power.full - power.output)) or "With everything at full work", 11.5,
        over and C.Warn or C.Ink3, F.Regular)
    Style.text(string.format("  ·  %s MW idle, dotted", LoadoutLook.number(power.idle)), 11.5, C.Ink3, F.Regular)
    Gui:endContainer()
    Gui:endContainer()
end

---A measure of the mass tile: its label, a bar of its share of `full`, and its value; what a change gains is
---green on the bar, and what it loses red.
---@param label string
---@param value number
---@param full number
---@param unit string
---@param width number
---@param was number|nil What it was before the change shown; nil without one
local function measure(label, value, full, unit, width, was)
    local function along(n) return math.max(0, math.min(1, n / full)) end
    was = was or value
    local barW = width - MEASURE_LABEL_W - MEASURE_VALUE_W
    Gui:beginHorizontalContainer()
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.cell(label, MEASURE_LABEL_W, 12, C.Ink2, F.Regular)
    Gui:beginStackContainer()
    Gui:setFixedSize(barW, 6)
    Gui:setBackgroundColor(C.Raise)
    Style.rect(math.min(along(value), along(was)) * barW, 6, Group.engine)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Style.rect(math.abs(along(value) - along(was)) * barW, 6, value > was and C.UpInk or C.Down)
    Gui:setPosition(math.min(along(value), along(was)) * barW, 0)
    Gui:endContainer()
    Style.cell(LoadoutLook.number(value) .. unit, MEASURE_VALUE_W, 13, C.Ink, F.Number, AlignHorizontal.Right)
    Gui:endContainer()
end

---What a full bar of the mass tile stands for.
---@return number thrust m/s2 along the nose
---@return number turn deg/s of full steering
function LoadoutTiles.fullMeasures()
    local thrust, turn = PlayerShipInfo:nimblest()
    return MEASURE_ROOM * thrust, MEASURE_ROOM * turn
end

---@param s PlayerShipSummary
---@param width number
---@param was PlayerShipSummary|nil
local function massTile(s, width, was)
    local thrust, turn = LoadoutTiles.fullMeasures()
    beginTile("Mass", Style.mass(s.mass), width, nil, was and changeOf(was.mass / 1000, s.mass / 1000, " t"))
    measure("Thrust", s.acceleration, thrust, " m/s²", width - 2 * PAD_X, was and was.acceleration)
    measure("Turn", s.turnRate, turn, "°/s", width - 2 * PAD_X, was and was.turnRate)
    Style.text("Hull, modules and cargo all weigh in.", 11.5, C.Ink3, F.Regular)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:endContainer()
end

-- The tiles, left to right, with their shares of the row's width.
local TILES = {
    { share = 1.5, draw = function(s, width, was) powerTile(s.power, width, was and was.power) end },
    { share = 1, draw = massTile },
}

---Adds the tiles in a row `width` wide.
---@param s PlayerShipSummary
---@param width number
---@param after PlayerShipSummary|nil The ship after the change about to be made: shown in place of `s`
function LoadoutTiles.draw(s, width, after)
    local shares, border = 0, Style.borderSize(1)
    for _, tile in ipairs(TILES) do shares = shares + tile.share end
    -- A tile's border is outside its size.
    local room = width - (#TILES - 1) * GAP - #TILES * 2 * border
    Gui:beginHorizontalContainer()
    Gui:setSpacing(GAP)
    for _, tile in ipairs(TILES) do tile.draw(after or s, room * tile.share / shares, after and s) end
    Gui:endContainer()
end

return LoadoutTiles
