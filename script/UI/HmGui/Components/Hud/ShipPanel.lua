-- Your ship's panel, at the bottom left of the HUD (after the HUD modes mock):
-- your ship as a hologram in a circle, its shield as the ring round it, and
-- its shield and hull as numbers under it.
--
-- The hologram (`Render/Hologram.lua`) shows your ship from its left side, a
-- little from above, nose up, in the colour of its hull (HologramStyle: blue,
-- yellow from 50 %, red from 25 %, gone at 0 %). It leans into a turn, as far
-- as the turn is quick, and holds the lean while the turn lasts. A hit
-- flashes it and makes it flicker for a moment. The hull number blinks below
-- 25 %.
--
-- When it shows: `mode` "on" always; "popup" while it has news (the shield or
-- the hull dropped: a hit) and for `popupTime` seconds after, fading in and
-- out.
--
--   local panel = UIComponent.ShipPanel {
--       visible = function() return hudShown end,
--       mode = function() return "popup" end,
--       popupTime = function() return 5 end,
--   }
--   -- every frame, before rendering:
--   panel:update({ meshes = meshes, shield = 0.8, hull = 1, turn = { 0, 0.4, 0 } }, dt)
--
-- Places and sizes are pixels on a 1920 x 1080 screen, kept to the bottom left
-- corner, and scale with `scale` (default: the window height / 1080).

local Hologram = require("Render.Hologram")
local HologramStyle = require("UI.HmGui.Styles.HologramStyle")

---@class ShipPanelInput
---@field meshes Mesh[] the ship's meshes (its RenderComp's, in its own frame)
---@field shield number the shield, 0 to 1 (0 when it has none)
---@field hull number the hull, 0 to 1
---@field turn number[]|nil how fast it turns, radians per second about its own axes: { right (pitch), up (yaw), back (roll) }

---@class UIComponentShipPanel: UIComponent
---@field state UIComponentState
---@field update fun(self: UIComponentShipPanel, input: ShipPanelInput|nil, dt: number|nil) takes this frame's values; nil hides it
---@field render fun(self: UIComponentShipPanel)
---@field isShown fun(self: UIComponentShipPanel): boolean whether it shows now (or is fading)

---@class UIComponentShipPanelConstructor
---@field visible boolean|(fun(): boolean)|nil
---@field scale number|(fun(): number)|nil sizes relative to 1080p; default window height / 1080
---@field mode (fun(): string)|nil "on" or "popup" (the default)
---@field popupTime (fun(): number)|nil seconds a popup stays after its news; default 5
---@field offset (fun(): number, number)|nil window pixels it draws moved from the bottom left; default 0, 0

local DEG = math.pi / 180

local PANEL = { x = 200, y = 858, r = 128 }     -- the HUD vision's panel, from the bottom left
local READOUT = { gap = 25, dx = 54, label = 11, value = 23 }
local LEAN = { max = 14 * DEG, fullTurn = 1.2, ease = 3 } -- the most it leans, at this turn rate (rad/s), and how quickly
local HULL_EASE = 7                             -- the hologram's hull follows the real one this quickly
local HIT = { flash = 0.3, burst = 0.7 }        -- a hit's flash: seconds, and how much of it disturbs the picture
local FADE = { show = 0.25, hide = 0.6 }        -- seconds to fade in and out
local FONT, FONT_MIN = "UbuntuBold", 9
local VIEW = { view = "side", faceGain = 1, edgeGain = 1, edgeAngle = 24 }

local function clamp(x, lo, hi) return math.min(hi, math.max(lo, x)) end

--- The rotation (3x3, row-major) by `angle` radians about the unit axis x, y, z.
local function axisAngle(x, y, z, angle)
    local c, s = math.cos(angle), math.sin(angle)
    local t = 1 - c
    return {
        t * x * x + c, t * x * y - s * z, t * x * z + s * y,
        t * x * y + s * z, t * y * y + c, t * y * z - s * x,
        t * x * z - s * y, t * y * z + s * x, t * z * z + c,
    }
end

---@param _ table
---@param args UIComponentShipPanelConstructor
---@return UIComponentShipPanel|nil
local function new(_, args)
    if not args then return end

    local panel = {}
    panel.state = UICore.ComponentState {
        visible = args.visible,
        scale = args.scale or function() return Window:height() / 1080 end,
    }
    local mode = args.mode or function() return "popup" end
    local popupTime = args.popupTime or function() return 5 end
    local offset = args.offset or function() return 0, 0 end

    local holo = Hologram.Create()
    ---@type ShipPanelInput|nil
    local input
    local clock = 0
    local last              -- the shield and hull of the frame before
    local newsAt, hitAt = -math.huge, -math.huge
    local alpha = 0         -- how much it shows, fading in and out
    local hullShown         -- the hull the hologram shows, easing toward the real one
    local lean = { 0, 0, 0 } -- its lean: axis times angle, in its own frame

    function panel:update(newInput, dt)
        dt = dt or 0
        input = newInput
        clock = clock + dt
        if not input then
            last, hullShown = nil, nil
            alpha = 0
            return
        end

        if last and (input.shield < last.shield - 1e-4 or input.hull < last.hull - 1e-4) then
            newsAt, hitAt = clock, clock
        end
        last = { shield = input.shield, hull = input.hull }

        local on = mode() == "on" or clock - newsAt < popupTime()
        alpha = clamp(alpha + (on and dt / FADE.show or -dt / FADE.hide), 0, 1)

        hullShown = hullShown or input.hull
        hullShown = hullShown + (input.hull - hullShown) * math.min(1, dt * HULL_EASE)

        local t = input.turn or { 0, 0, 0 }
        local rate = math.sqrt(t[1] * t[1] + t[2] * t[2] + t[3] * t[3])
        local want = rate > 1e-6 and LEAN.max * clamp(rate / LEAN.fullTurn, 0, 1) / rate or 0
        local k = math.min(1, dt * LEAN.ease)
        for i = 1, 3 do lean[i] = lean[i] + (t[i] * want - lean[i]) * k end
    end

    function panel:isShown() return input ~= nil and alpha > 0 end

    function panel:render()
        if not input or alpha <= 0 or not self.state.visible() then return end

        local s = self.state.scale()
        local W, H = Window:width(), Window:height()
        local ox, oy = offset()
        local function X(x) return ox + x * s end
        local function Y(y) return oy + H - 1080 * s + y * s end
        local cx, cy, R = X(PANEL.x), Y(PANEL.y), PANEL.r * s
        local c = HologramStyle.color

        local function color(rgb, a) return Color(rgb[1], rgb[2], rgb[3], math.max(0, a)) end

        local function font(size) return Cache.Font(FONT, math.max(FONT_MIN, math.floor(size * s + 0.5))) end

        local function text(str, x, y, size, rgb, a)
            local w, h = 300 * s, size * 1.6 * s
            Gui:beginStackContainer()
            Gui:setClipping(false)
            Gui:setFixedSize(w, h)
            Gui:setPosition(X(x) - w / 2, Y(y) - size * 1.15 * s)
            Gui:textOutlined(str, font(size), color(rgb, a), Color(0, 0, 0, 0), Color(0, 0.02, 0.04, 0.6 * a))
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:endContainer()
        end

        Gui:beginStackContainer()
        Gui:setClipping(false)

        Gui:circle(color(c.hud, 0.06 * alpha), false)
        Gui:setFixedSize(2 * R, 2 * R)
        Gui:setPosition(cx - R, cy - R)

        -- the hologram: leaning into the turn, in its hull's colour, flashing on a hit
        local hit = clamp(1 - (clock - hitAt) / HIT.flash, 0, 1) ^ 2 * 0.8
        local band = HologramStyle.band(hullShown)
        local angle = math.sqrt(lean[1] ^ 2 + lean[2] ^ 2 + lean[3] ^ 2)
        VIEW.rotation = angle > 1e-6 and axisAngle(lean[1] / angle, lean[2] / angle, lean[3] / angle, angle) or nil
        VIEW.rim, VIEW.fill = band.rim, band.fill
        VIEW.flash, VIEW.burst = hit, hit * HIT.burst
        VIEW.brightness = 0.82 + 0.18 * hullShown
        VIEW.time, VIEW.pixelScale = clock, s
        if holo:draw(input.meshes, 2 * R, VIEW) then
            Gui:image(holo:texture())
            Gui:setImageColor(Color(1, 1, 1, alpha))
            Gui:setFixedSize(2 * R, 2 * R)
            Gui:setPosition(cx - R, cy - R)
        end

        HologramStyle.shieldRing(cx, cy, R, input.shield, s, alpha)

        -- the shield and the hull under it; the hull blinks below 25 %
        local yl = PANEL.y + PANEL.r + READOUT.gap
        local yv = yl + READOUT.gap
        local hull = input.hull
        text("SHIELD", PANEL.x - READOUT.dx, yl, READOUT.label, c.hud, alpha)
        text("HULL", PANEL.x + READOUT.dx, yl, READOUT.label, c.hud, alpha)
        local shieldOn = input.shield > 0.001
        text(string.format("%d%%", math.floor(input.shield * 100 + 0.5)), PANEL.x - READOUT.dx, yv, READOUT.value,
            shieldOn and c.pale or c.hud, (shieldOn and 1 or 0.6) * alpha)
        local blink = hull < 0.25 and (math.sin(clock * 9) > 0 and 1 or 0.45) or 1
        text(string.format("%d%%", math.floor(hull * 100 + 0.5)), PANEL.x + READOUT.dx, yv, READOUT.value,
            HologramStyle.hullColor(hull), blink * alpha)

        Gui:endContainer()
        Gui:setPosition(0, 0)
        Gui:setPercentSize(100, 100)
    end

    return panel
end

UIComponent.ShipPanel = setmetatable({}, { __call = new })

return UIComponent.ShipPanel
