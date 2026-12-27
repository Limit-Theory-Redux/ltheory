-- The fleet's order wheel (doc/script/player.md, "The fleet"): hold a group's digit in flight and a
-- wheel of direct orders for that group opens round the reticle, like the HUD mode wheel
-- (HudModeSwitcher). Move the mouse toward an order and let go of the digit to give it to the ships
-- picked (the group); let go in the middle to give none. An order the ships can't take now (attack
-- without a hostile target, resume with no order standing) is dim and does nothing. The game doesn't
-- pause. `FleetGroupKeys` drives it: it opens the wheel, steers it and lets go; this draws it.
--
--   local wheel = FleetOrderWheel.new { scale = function() return Window:height() / 1080 end }
--   wheel:open("Group 2", ships, slots)  -- slots: { { kind, name, hint, enabled } } clockwise from the top
--   wheel:steer(dx, dy)                  -- the mouse moved (1080p pixels)
--   local kind = wheel:letGo()           -- the order picked, or nil
--   view:addContent(wheel)

local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local HudModeSwitcher = require("UI.HmGui.Components.Hud.HudModeSwitcher")

local FleetOrderWheel = {}

-- The wheel's radii and dead middle, as the HUD mode wheel's (1080p pixels).
local OUTER, INNER, MIDDLE = HudModeSwitcher.OUTER, HudModeSwitcher.INNER, HudModeSwitcher.MIDDLE
local CX, CY = 960, 540
local GAP = 2.4
local FONT = "Unageo-Medium"
local NO_OUTLINE = Color(0, 0, 0, 0)

local COLOR = {
    dim = { 0, 0, 0 }, fill = Color(0.03, 0.06, 0.12, 0.70), fillHover = Color(0.24, 0.55, 0.94, 0.34),
    fillOff = Color(0.03, 0.04, 0.06, 0.55),
    edge = { 0.29, 0.64, 1.0 }, edgeHover = { 0.37, 0.89, 1.0 },
    name = Color(0.66, 0.83, 0.96, 1), nameHover = Color(1, 1, 1, 1), nameOff = Color(0.45, 0.52, 0.60, 0.6),
    hint = Color(0.66, 0.83, 0.96, 0.75), text = Color(1, 1, 1, 1), sub = Color(0.66, 0.83, 0.96, 1),
}

FleetOrderWheel.MIDDLE = MIDDLE
FleetOrderWheel.OUTER = OUTER

---@class FleetOrderSlot
---@field kind string the order (`PlayerFleet:command`)
---@field name string what the slot says
---@field hint string|nil what it goes to, or why it can't
---@field enabled boolean the ships can take it now

--- A new wheel.
---@param args { scale: fun(): number, visible: (fun(): boolean)|nil }
function FleetOrderWheel.new(args)
    local visible = args.visible or function() return true end
    local painter = HudPainter.new()

    local wheel = {
        isOpen = false,
        label = "",   -- what the wheel orders ("Group 2", "All ships")
        count = 0,    -- how many ships
        slots = {},   ---@type FleetOrderSlot[]
        hover = nil,  -- the slot the pointer is toward
        px = 0, py = 0,
    }

    --- Opens the wheel for `count` ships called `label`, with these orders.
    ---@param label string
    ---@param count integer
    ---@param slots FleetOrderSlot[]
    function wheel:open(label, count, slots)
        self.isOpen, self.label, self.count, self.slots = true, label, count, slots
        self.px, self.py, self.hover = 0, 0, nil
    end

    --- Moves the pointer by the mouse's movement (1080p pixels), kept on the wheel.
    ---@param dx number
    ---@param dy number
    function wheel:steer(dx, dy)
        if not self.isOpen then return end
        local px, py = self.px + dx, self.py + dy
        local r = math.sqrt(px * px + py * py)
        if r > OUTER then px, py = px * OUTER / r, py * OUTER / r end
        self.px, self.py = px, py
        self.hover = HudModeSwitcher.slotAt(px, py, #self.slots)
    end

    --- Puts the pointer at `x`, `y` (-1 to 1 each, a stick's lean): the middle when it is upright.
    ---@param x number
    ---@param y number
    function wheel:point(x, y)
        if not self.isOpen then return end
        self.px, self.py = x * OUTER, y * OUTER
        self.hover = HudModeSwitcher.slotAt(self.px, self.py, #self.slots)
    end

    --- The slot the pointer is toward, or nil.
    ---@return FleetOrderSlot|nil
    function wheel:hovered()
        return self.isOpen and self.hover and self.slots[self.hover] or nil
    end

    --- Closes the wheel: the order picked (an enabled slot the pointer is toward), or nil.
    ---@return string|nil kind, FleetOrderSlot|nil slot the slot let go on, enabled or not
    function wheel:letGo()
        local slot = self:hovered()
        self.isOpen, self.hover = false, nil
        if slot and slot.enabled then return slot.kind, slot end
        return nil, slot
    end

    --- Closes the wheel with no order (the flight HUD went away).
    function wheel:cancel()
        self.isOpen, self.hover = false, nil
    end

    -- Drawing, at 1080p places through the painter.
    local s = 1
    local X, Y = painter.X, painter.Y

    local function band(color, r0, r1, start, sweep)
        Gui:wedge(color, (r1 - r0) * s, start, sweep, false)
        Gui:setFixedSize(2 * r1 * s, 2 * r1 * s)
        Gui:setPosition(X(CX) - r1 * s, Y(CY) - r1 * s)
    end

    local function text(str, x, y, size, color)
        local w, h = 700 * s, size * 1.6 * s
        Gui:beginStackContainer()
        Gui:setClipping(false)
        Gui:setFixedSize(w, h)
        Gui:setPosition(X(x) - w / 2, Y(y) - h / 2)
        Gui:textOutlined(str, Cache.Font(FONT, math.max(9, math.floor(size * s + 0.5))), color, NO_OUTLINE,
            Color(0, 0.02, 0.04, 0.6 * color.a))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
    end

    local function polar(a, r) return CX + math.sin(math.rad(a)) * r, CY - math.cos(math.rad(a)) * r end

    local function slotEdges(a0, sweep, hover, enabled)
        local edge, width, look, alpha = COLOR.edge, 1.5, "line", enabled and 0.38 or 0.18
        if hover and enabled then edge, width, look, alpha = COLOR.edgeHover, 2.5, "neon", 1 end
        painter.arc(edge, alpha, width, CX, CY, OUTER, a0, sweep, look)
        painter.arc(edge, alpha, width, CX, CY, INNER, a0, sweep, look)
        for _, a in ipairs({ a0, a0 + sweep }) do
            local x0, y0 = polar(a, INNER)
            local x1, y1 = polar(a, OUTER)
            painter.line(edge, alpha, width, x0, y0, x1, y1, look)
        end
    end

    local function drawSlot(i, slot, step)
        local hover = i == wheel.hover
        local c = (i - 1) * step
        local a0, sweep = c - step / 2 + GAP / 2, step - GAP
        local fill = not slot.enabled and COLOR.fillOff or hover and COLOR.fillHover or COLOR.fill
        band(fill, INNER, OUTER, a0, sweep)
        slotEdges(a0, sweep, hover, slot.enabled)
        local nx, ny = polar(c, (INNER + OUTER) / 2)
        local color = not slot.enabled and COLOR.nameOff or hover and COLOR.nameHover or COLOR.name
        text(string.upper(slot.name), nx, ny, 19, color)
    end

    local function drawMiddle()
        painter.round("circle", { 0.03, 0.06, 0.12 }, 0.82, CX, CY, INNER - 16)
        painter.round("ring", COLOR.edge, 0.3, CX, CY, INNER - 16)
        local slot = wheel:hovered()
        local title = slot and string.upper(slot.name) or string.upper(wheel.label)
        text(title, CX, CY - 14, 26, Color(1, 1, 1, slot and 1 or 0.75))
        local line
        if slot then
            line = slot.hint or (slot.enabled and "Let go to order" or "Not now")
        else
            line = wheel.count == 1 and "1 ship" or string.format("%d ships", wheel.count)
        end
        text(line, CX, CY + 14, 15, COLOR.sub)
        text(slot and "" or "Move toward an order", CX, CY + 34, 13, COLOR.hint)
    end

    local function drawWheel()
        local n = #wheel.slots
        if n == 0 then return end
        local step = 360 / n
        painter.round("circle", COLOR.dim, 0.35, CX, CY, OUTER + 50)
        for i, slot in ipairs(wheel.slots) do drawSlot(i, slot, step) end
        drawMiddle()
    end

    wheel.state = UICore.ComponentState {
        visible = function() return visible() and wheel.isOpen end,
    }

    function wheel:render()
        s = args.scale()
        local W, H = Window:width(), Window:height()
        painter.beginFrame(s)
        painter.anchor(W / 2 - CX * s, H / 2 - CY * s)
        Gui:beginStackContainer()
        Gui:setClipping(false)
        if self.isOpen then drawWheel() end
        Gui:endContainer()
        Gui:setPosition(0, 0)
        Gui:setPercentSize(100, 100)
    end

    return wheel
end

return FleetOrderWheel
