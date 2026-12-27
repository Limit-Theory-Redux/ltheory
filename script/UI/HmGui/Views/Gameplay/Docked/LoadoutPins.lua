-- The pins on a ship seen from above (`LoadoutStage`): a diamond on each weapon mount and engine, in its
-- group's colour with its size pips under it. Pins that crowd are pushed apart, each with a line back
-- to its spot on the hull; a ship with many gets smaller ones without pips. `leader` draws the line
-- from a row of the slot list to its pin.
--
-- The lines sit in a container of their own: HmGui knows a widget by its place among its parent's
-- children, so a line that comes and goes beside the pins would make them lose the mouse for a frame.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")
local LoadoutPick = require("UI.HmGui.Views.Gameplay.Docked.LoadoutPick")

local C = Style.Color
local Group = LoadoutLook.GroupColor

local LoadoutPins = {}

-- A pin's size and the least room between two pins' middles, side by side and one over the other (its
-- size pips are under it), in design pixels; and those of a ship with more than `FEW` pins, without pips.
local PIN, GAP, RISE = 34, 36, 46
local SMALL_PIN, SMALL_GAP = 24, 25
local FEW = 8
-- How often the pins are pushed apart: a crowd spreads a little further each time.
local ROUNDS = 8
-- How far from its spot a pin gets a line back to it.
local LINE_FROM = 4
local LINE_COLOR = Color(120 / 255, 200 / 255, 1, 0.42)
local SPOT_COLOR = Color(160 / 255, 220 / 255, 1, 0.85)
local LEADER_COLOR = Color(C.Cyan.r, C.Cyan.g, C.Cyan.b, 0.9)

---@class LoadoutPin
---@field row LoadoutRow
---@field x number Its middle, in the stage's design pixels
---@field y number
---@field spotX number Where its slot is on the hologram
---@field spotY number

---Pushes crowded pins apart, half the way each, and keeps every one inside the box given.
---@param pins { x: number, y: number }[] Moved in place
---@param gap number The least room between two side by side
---@param rise number The least room between one and the next over it
---@param box { left: number, top: number, right: number, bottom: number }
function LoadoutPins.spread(pins, gap, rise, box)
    -- Measured with the height squeezed, so `rise` counts as much as `gap`.
    local squeeze = gap / rise
    for _ = 1, ROUNDS do
        for i = 1, #pins do
            for j = i + 1, #pins do
                local a, b = pins[i], pins[j]
                local dx, dy = b.x - a.x, (b.y - a.y) * squeeze
                local d = math.sqrt(dx * dx + dy * dy)
                if d < gap then
                    -- On the same spot: side by side.
                    if d < 0.5 then dx, dy, d = 1, 0, 1 end
                    local push = (gap - d) / 2 / d
                    dx, dy = dx * push, dy * push / squeeze
                    a.x, a.y, b.x, b.y = a.x - dx, a.y - dy, b.x + dx, b.y + dy
                end
            end
        end
        for _, pin in ipairs(pins) do
            pin.x = math.max(box.left, math.min(box.right, pin.x))
            pin.y = math.max(box.top, math.min(box.bottom, pin.y))
        end
    end
end

---The pins of the rows with one, where they show on a hologram drawn `size` across from `x, y`.
---@param rows LoadoutRow[]
---@param hologram Hologram As last drawn
---@param x number
---@param y number
---@param size number
---@return LoadoutPin[] pins
---@return boolean many Whether they are the small ones
function LoadoutPins.place(rows, hologram, x, y, size)
    local pins = {}
    for _, row in ipairs(rows) do
        local p = row.pin and row.slot.position
        local u, v = nil, nil
        if p then u, v = hologram:project(p.x, p.y, p.z) end
        if u and v then
            local spotX, spotY = x + u * size, y + v * size
            pins[#pins + 1] = { row = row, x = spotX, y = spotY, spotX = spotX, spotY = spotY }
        end
    end
    local many = #pins > FEW
    local margin = (many and SMALL_PIN or PIN) / 2
    LoadoutPins.spread(pins, many and SMALL_GAP or GAP, many and SMALL_GAP or RISE,
        { left = x + margin, top = y + margin, right = x + size - margin, bottom = y + size - margin })
    return pins, many
end

---Begins a layer `width` x `height` over the stage, for lines between two points of it. End it with
---`Gui:endContainer()`.
---@param width number
---@param height number
---@return fun(color: Color, thickness: number, x1: number, y1: number, x2: number, y2: number) line Adds one
local function beginLines(width, height)
    Gui:beginStackContainer()
    Gui:setPosition(0, 0)
    Gui:setFixedSize(width, height)
    return function(color, thickness, x1, y1, x2, y2)
        Gui:strokeBetween(color, x1 / width, y1 / height, x2 / width, y2 / height, 0, thickness)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    end
end

---Adds a dot `size` across at a point of the layer begun.
local function dot(color, x, y, size)
    Gui:circle(color, false)
    Gui:setPosition(x - size / 2, y - size / 2)
    Gui:setFixedSize(size, size)
end

---Adds a green ring round the pin just begun, over its edge.
---@param size number The pin's
local function ring(size)
    Gui:annulus(C.UpInk, 2, false)
    Gui:setFixedSize(size, size)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
end

---Draws one pin, `size` across, on the stage's layer.
---@param pin LoadoutPin
---@param size number
---@param many boolean
---@param state LoadoutPick
local function drawPin(pin, size, many, state)
    local row = pin.row
    Gui:beginVerticalContainer()
    Gui:setPosition(pin.x - size / 2, pin.y - size / 2)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
    Gui:setSpacing(3)
    LoadoutLook.beginDiamond(size, Group[row.group], row.icon, row.name == nil,
        state.hot == row.id or state.selected == row.id)
    LoadoutPins.track(row, state)
    if state.lit and state.lit[row.id] then ring(size) end
    Gui:endContainer()
    if not many then
        local slotRank, moduleRank = LoadoutLook.sizeRank(row.size), LoadoutLook.sizeRank(row.moduleSize)
        LoadoutLook.pips(math.max(slotRank, moduleRank), moduleRank)
    end
    Gui:endContainer()
end

---Draws the pins on a stage `width` x `height`, those off their spots with a line back to them and those of
---slots the module on offer fits with a green ring. Hovering one notes its row in `state.hotNext`, a click
---picks its slot.
---@param pins LoadoutPin[]
---@param many boolean
---@param state LoadoutPick
---@param width number
---@param height number
function LoadoutPins.draw(pins, many, state, width, height)
    local line = beginLines(width, height)
    for _, pin in ipairs(pins) do
        local dx, dy = pin.x - pin.spotX, pin.y - pin.spotY
        if dx * dx + dy * dy > LINE_FROM * LINE_FROM then
            local lit = state.hot == pin.row.id or state.selected == pin.row.id
            line(lit and C.Ink or LINE_COLOR, lit and 1.5 or 1, pin.x, pin.y, pin.spotX, pin.spotY)
            dot(lit and C.Ink or SPOT_COLOR, pin.spotX, pin.spotY, 5)
        end
    end
    Gui:endContainer()
    local size = many and SMALL_PIN or PIN
    for _, pin in ipairs(pins) do drawPin(pin, size, many, state) end
end

---Notes a hover over the widget just begun as `row`'s, and picks its slot at a click (`LoadoutPick.slot`).
---@param row LoadoutRow
---@param state LoadoutPick
function LoadoutPins.track(row, state)
    if not Style.hover() then return end
    state.hotNext = row.id
    if Style.pressed() then LoadoutPick.slot(state, row.id) end
end

---Draws the line from a row of the slot list to its pin: level out of the list, then across to it.
---Nothing without a pin.
---@param pin LoadoutPin|nil
---@param x number The list's edge
---@param y number|nil The row's middle; nil draws nothing
---@param width number The stage's
---@param height number
function LoadoutPins.leader(pin, x, y, width, height)
    local line = beginLines(width, height)
    if pin and y then
        local bend = math.min(pin.x, x + math.max(24, (pin.x - x) * 0.35))
        line(LEADER_COLOR, 1.3, x, y, bend, y)
        Gui:setStrokeDash(4, 3, 0)
        line(LEADER_COLOR, 1.3, bend, y, pin.x, pin.y)
        Gui:setStrokeDash(4, 3, 0)
        dot(C.Cyan, x, y, 5)
    end
    Gui:endContainer()
end

return LoadoutPins
