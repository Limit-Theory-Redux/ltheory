-- The HUD elements for aiming and firing: the reticle with the flight's cursor, the gun pip, the
-- target's brackets and the leads (the `aim` feed; see Hud/Aim/AimReticle for what it draws), the
-- weapons' capacitor right of the reticle, with the cloak that runs on it (the `weapons` feed), the
-- warning under it while a guided missile homes on you (the `missiles` feed), and the weapon groups
-- left of the radar (the `weapons` feed; Hud/Aim/WeaponGroupsRow). See HudElement for what an element is.

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local AimReticle = require("UI.HmGui.Components.Hud.Aim.AimReticle")
local WeaponGroupsRow = require("UI.HmGui.Components.Hud.Aim.WeaponGroupsRow")
local ActionLine = require("UI.HmGui.Components.Hud.Aim.ActionLine")
local SensorHudStyle = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

HudElement.define {
    id = "aim-reticle", name = "Aiming reticle", kind = "reticle",
    about = "Your flight cursor, where your guns point, your target and where to lead it.",
    reads = { "aim" },
    anchor = "world",
    text = true,
    news = { "fire", "hit" },
    fields = {
        { key = "cone", name = "Assist cone", type = "boolean", default = true },
    },
    new = function()
        local painter = HudPainter.new()
        local aim
        local element = {}
        function element:update(feeds)
            aim = feeds.aim
        end
        function element:draw(view)
            if not aim then return end
            local s = view.s * view.size
            painter.beginFrame(s, view.alpha)
            Gui:beginStackContainer()
            Gui:setClipping(false)
            AimReticle.render(painter, aim, s, view.alpha, { cone = self.state.cone() })
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end
        return element
    end,
}

-- The capacitor, on the speed tape's circle right of the reticle (1080p pixels): its radius, how far
-- it reaches either side of the horizontal (degrees), its segments, the share of a segment left as a
-- gap, the line's width, and the charge below which it turns amber.
local CAPACITOR = { radius = 408, half = 19.8, segments = 12, gap = 0.25, width = 2.4, low = 0.25 }
local CHARGED, LOW = { 0.2, 0.9, 1 }, { 1, 0.67, 0.2 }
local EMPTY, LABEL, VALUE = { 0.1, 0.6, 1 }, { 0.1, 0.6, 1 }, { 0.75, 0.88, 1 }
-- The charge's label by whole percent, rounded down: it reads 100% only when the capacitor is full.
local PERCENT = {}
for i = 0, 100 do PERCENT[i] = string.format("%d%%", i) end

-- While a cloak runs on the capacitor: a lit segment is two thin lines, this far to either side of the circle
-- and this wide, and an empty one a thin line; the crossed-out eye's half width, its pupil's radius, and the
-- text size of the seconds left.
local CLOAK = { apart = 3, width = 1.1, eye = 8, pupil = 1.7, text = 14 }
local HIDDEN = SensorHudStyle.STYLE.cloak
-- The seconds left by whole second, each made when it is first shown.
local SECONDS = {}

---@param seconds number
---@return string
local function secondsText(seconds)
    local whole = math.ceil(seconds)
    SECONDS[whole] = SECONDS[whole] or string.format("%d s", whole)
    return SECONDS[whole]
end

--- One segment of the capacitor, from `start` degrees over `sweep`.
---@param painter table a HudPainter
---@param color number[]
---@param lit number How much of its charge it has, 0 to 1
---@param start number
---@param sweep number
---@param cloaked boolean
local function drawSegment(painter, color, lit, start, sweep, cloaked)
    local radius, width = CAPACITOR.radius, cloaked and CLOAK.width or CAPACITOR.width
    if lit <= 0 then
        painter.arc(cloaked and HIDDEN or EMPTY, 0.16, width, 0, 0, radius, start, sweep)
    elseif cloaked then
        painter.arc(color, 0.2 + 0.8 * lit, width, 0, 0, radius - CLOAK.apart, start, sweep, "neon")
        painter.arc(color, 0.2 + 0.8 * lit, width, 0, 0, radius + CLOAK.apart, start, sweep, "neon")
    else
        painter.arc(color, 0.2 + 0.8 * lit, width, 0, 0, radius, start, sweep, "neon")
    end
end

--- Draws the capacitor round the painter's anchor: its segments from the bottom up, lit as far as
--- `charge` (0 to 1) reaches, and its name and charge under the lowest. While a cloak runs on it, the
--- crossed-out eye and the seconds left take the name's place.
---@param painter table a HudPainter
---@param charge number
---@param cloakLeft number|nil Seconds the charge lasts the cloak; nil while none runs
local function drawCapacitor(painter, charge, cloakLeft)
    local c = CAPACITOR
    local bottom = 90 + c.half
    local step = 2 * c.half / c.segments
    local color = charge < c.low and LOW or cloakLeft and HIDDEN or CHARGED
    for i = 0, c.segments - 1 do
        drawSegment(painter, color, math.max(0, math.min(1, charge * c.segments - i)),
            bottom - (i + 1) * step + step * c.gap / 2, step * (1 - c.gap), cloakLeft ~= nil)
    end
    local rad = math.rad(c.half)
    local x, y = c.radius * math.cos(rad) + 14, c.radius * math.sin(rad) + 16
    if cloakLeft then
        painter.icon("eyeOff", x + CLOAK.eye, y - 5, CLOAK.eye, color, 1)
        painter.round("circle", color, 1, x + CLOAK.eye, y - 5, CLOAK.pupil)
        painter.text(secondsText(cloakLeft), x + 2 * CLOAK.eye + 6, y, CLOAK.text, VALUE, 1)
    else
        painter.text("CAPACITOR", x, y, 10, LABEL, 0.9)
    end
    painter.text(PERCENT[math.max(0, math.min(100, math.floor(charge * 100)))], x, y + 19, 16, VALUE, 1)
end

HudElement.define {
    id = "capacitor", name = "Capacitor", kind = "weapons",
    about = "Your capacitor: the charge your weapons, your boost and your cloak draw on, right of the reticle.",
    reads = { "weapons" },
    anchor = "ret", home = { 960, 540 },
    box = { 372, -146, 470, 178 },
    text = true,
    news = { "fire" },
    new = function()
        local painter = HudPainter.new()
        local weapons
        local element = {}
        function element:update(feeds)
            weapons = feeds.weapons
        end
        -- News while it isn't full or a cloak runs on it: it shows while it recharges.
        function element:hasNews()
            return weapons ~= nil and weapons.charge ~= nil and (weapons.charge < 1 or weapons.cloakLeft ~= nil)
        end
        function element:draw(view)
            if not weapons or not weapons.charge then return end
            painter.beginFrame(view.s * view.size, view.alpha)
            painter.anchor(view.x, view.y)
            Gui:beginStackContainer()
            Gui:setClipping(false)
            drawCapacitor(painter, weapons.charge, weapons.cloakLeft)
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end
        return element
    end,
}

-- The missile warning, round its home under the reticle (1080p pixels): the triangle's half width,
-- its top and bottom, the text's size and baseline, and how it blinks: bright for `on` of each
-- `period` seconds, else at `dim`. It is one of the few things the HUD blinks for.
local WARNING = {
    half = 14, top = -14, bottom = 10, text = 13, baseline = 32, period = 1 / 2.2, on = 0.7, dim = 0.25,
}
local RED = { 1, 0.27, 0.27 }

--- Draws the missile warning round the painter's anchor, `clock` seconds after it started.
---@param painter table a HudPainter
---@param clock number
local function drawMissileWarning(painter, clock)
    local w = WARNING
    local alpha = (clock / w.period) % 1 < w.on and 1 or w.dim
    painter.polyline(RED, alpha, 1.5, { { 0, w.top }, { w.half, w.bottom }, { -w.half, w.bottom }, { 0, w.top } },
        "neon")
    painter.line(RED, alpha, 1.6, 0, -4, 0, 2, "neon")
    painter.round("circle", RED, alpha, 0, 6.5, 1.1)
    painter.text("LOCK DETECTED", 0, w.baseline, w.text, RED, alpha, "center")
end

HudElement.define {
    id = "missile-warning", name = "Missile warning", kind = "warning",
    about = "A blinking warning under the reticle while a guided missile homes on you.",
    reads = { "missiles" },
    anchor = "ret", home = { 960, 790 },
    box = { -64, -18, 64, 38 },
    text = true,
    news = { "missile" },
    new = function()
        local painter = HudPainter.new()
        local missiles, clock = nil, 0
        local element = {}
        function element:update(feeds, dt)
            missiles = feeds.missiles
            clock = missiles and clock + (dt or 0) or 0 -- it starts bright
        end
        function element:draw(view)
            if not missiles then return end
            painter.beginFrame(view.s * view.size, view.alpha)
            painter.anchor(view.x, view.y)
            Gui:beginStackContainer()
            Gui:setClipping(false)
            drawMissileWarning(painter, clock)
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end
        return element
    end,
}

HudElement.define {
    id = "weapon-groups", name = "Weapon groups", kind = "weapons",
    about = "Your weapon groups: the one your trigger fires, picked with the mouse wheel, left of the radar.",
    reads = { "weapons" },
    anchor = "bc", home = { 650, 954 },
    box = { -36, -20, 100, 40 },
    text = true,
    news = { "group", "fire" },
    new = function()
        local painter = HudPainter.new()
        local weapons, time, pickedAgo
        local element = {}
        function element:update(feeds)
            weapons, time = feeds.weapons, feeds.time or 0
            pickedAgo = feeds.since and feeds:since("group") or math.huge
        end
        -- News while the mining laser is on: its charge is read here.
        function element:hasNews()
            for _, group in ipairs(weapons and weapons.groups or {}) do
                if group.charge then return true end
            end
            return false
        end
        function element:draw(view)
            if not weapons then return end
            painter.beginFrame(view.s * view.size, view.alpha)
            painter.anchor(view.x, view.y)
            Gui:beginStackContainer()
            Gui:setClipping(false)
            WeaponGroupsRow.render(painter, weapons, time, pickedAgo)
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end
        return element
    end,
}

HudElement.define {
    id = "action-line", name = "Action line", kind = "action",
    about = "What you can do now or are doing, beside the reticle: a station, wreck or rock and its key.",
    reads = { "action" },
    anchor = "ret", home = { 1044, 546 },
    box = { 0, -20, 260, 34 },
    text = true,
    new = function()
        local painter = HudPainter.new()
        local action
        local element = {}
        function element:update(feeds) action = feeds.action end
        function element:hasNews() return action ~= nil end
        function element:draw(view)
            if not action then return end
            painter.beginFrame(view.s * view.size, view.alpha)
            painter.anchor(view.x, view.y)
            Gui:beginStackContainer()
            Gui:setClipping(false)
            ActionLine.render(painter, action)
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end
        return element
    end,
}
