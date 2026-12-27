-- Sensor tuning panel: the numbers behind the target's reading, and the dials,
-- for tuning the sensor model in a scene. A developer's view, not a player's.
--
-- Top: the target's spectrum at the sensor, on log axes: bright what the
-- sensor hears of it, dim what it is deaf to or what is in the way; the noise
-- (amber) and the response curve (pale) with it, and the stretch the sensor
-- hears the target by lit, with its SNR. Then how much the background raises
-- the noise, and why; how many resolution cells the target fills against the
-- L2 and L3 marks; the scan echo against the L3 and L4 marks and the pulse echo
-- against "found" (SNR 1); the tiers it has reached and why. Bottom: the dials,
-- each with ticks where the fighter, frigate and capital ship have it, the
-- selected one framed.
--
--   local panel = UIComponent.SensorTuningPanel {}
--   -- every frame, before rendering (nil hides it):
--   panel:update({ sensor = sensor, hull = "frigate", selected = 2 })
--
-- Places and sizes are pixels on a 1920 x 1080 screen, scaled with the window
-- height and kept relative to the bottom left corner.

local SensorModel = require("Modules.Sensors.SensorModel")
local SensorText = require("Modules.Sensors.SensorText")
local SensorTuning = require("Modules.Sensors.SensorTuning")
local Spectrum = require("Modules.Sensors.Spectrum")

---@class SensorTuningView
---@field sensor SensorComponent
---@field hull string the hull whose dials the sensor started from (a key of `SensorModel.hulls`)
---@field selected integer the selected dial, an index into `SensorTuning.dials`

---@class UIComponentSensorTuningPanel: UIComponent
---@field state UIComponentState
---@field update fun(self: UIComponentSensorTuningPanel, view: SensorTuningView|nil) nil hides the panel
---@field render fun(self: UIComponentSensorTuningPanel)

---@class UIComponentSensorTuningPanelConstructor
---@field visible boolean|(fun(): boolean)|nil
---@field scale number|(fun(): number)|nil sizes relative to 1080p; default window height / 1080

-- The panel's top left corner and size, and its columns: labels, bars (and
-- their width), values (right aligned at this edge).
local PANEL = { x = 36, y = 528, w = 480, h = 516 }
local COL = { label = 14, bar = 84, barW = 300, value = 466, dialW = 270 }
-- Rows: the middle of each bar, from the panel's top
local ROWS = {
    title = 26, decades = 152, noise = 178, cells = 200, cellMarks = 218,
    rule1 = 232, scan = 252, scanMarks = 270, pulse = 288, tiers = 314, rule2 = 340,
    dialsTitle = 362, dials = 386, dialStep = 20, footer = 500,
}
-- The spectrum's strip: the whole axis across, and up from `lo` powers of ten
-- round the sensor's own noise to at least `hi`
local STRIP = { x = 14, y = 48, w = 452, h = 90, lo = -2, hi = 4, labelled = 3 }
local BIN_W = STRIP.w / Spectrum.BINS
-- The SNR stands left of the lit stretch if that begins between these bins, else
-- right of it: clear of the words at the left and of the hump beside a planet's
local SNR_LEFT = { 30, 85 }
-- Log bars: the powers of ten at their ends
local SNR_BAR = { -1, 5 }   -- the pulse echo; SNR 1 sits at a sixth
local CELLS_BAR = { -2, 2 }
local SCAN_BAR = { 0, 6 }
local BAR_H, DIAL_H, CHOICE_W = 7, 4, 96
-- Fonts, with their size
local SMALL, BODY = { "Ubuntu", 11 }, { "Ubuntu", 12 }
local STRONG, TITLE = { "UbuntuBold", 12 }, { "UbuntuBold", 13 }

local function rgb(r, g, b) return { r / 255, g / 255, b / 255 } end

local STYLE = {
    hud = rgb(26, 153, 255),
    cyan = rgb(51, 230, 255),
    pale = rgb(190, 225, 255),
    grey = rgb(143, 163, 187),
    dim = rgb(91, 107, 128),
    amber = rgb(255, 170, 51),
    amberPale = rgb(255, 213, 154),
    back = { 0.03, 0.05, 0.08 },
}

local ALIGN = { left = AlignHorizontal.Left, center = AlignHorizontal.Center, right = AlignHorizontal.Right }

local function color(c, alpha) return (Color(c[1], c[2], c[3], alpha or 1)) end

-- One white texel, for shapes without the shadow a widget's background throws;
-- made with the first view a panel gets, outside rendering
local white

local function makeWhite()
    white = Tex2D.Create(1, 1, TexFormat.RGBA8)
    white:clear(1, 1, 1, 1)
end

--- The panel's brush: shapes and words at places within the panel, in pixels
--- of a 1080p screen, `s` times as big, from its corner at `ox`, `oy` (window
--- pixels).
local function newBrush(s, ox, oy)
    local P = {}

    function P.rect(c, alpha, x, y, w, h)
        Gui:rect()
        Gui:setBackgroundColor(color(c, alpha))
        Gui:setFixedSize(math.max(1, w * s), math.max(1, h * s))
        Gui:setPosition(ox + x * s, oy + y * s)
    end

    --- A rectangle that throws no shadow: for shapes side by side.
    function P.fill(c, alpha, x, y, w, h)
        Gui:image(white)
        Gui:setImageColor(color(c, alpha))
        Gui:setFixedSize(math.max(1, w * s), math.max(1, h * s))
        Gui:setPosition(ox + x * s, oy + y * s)
    end

    function P.circle(c, alpha, x, y, r)
        Gui:circle(color(c, alpha), false)
        Gui:setFixedSize(2 * r * s, 2 * r * s)
        Gui:setPosition(ox + (x - r) * s, oy + (y - r) * s)
    end

    --- A box's outline, one pixel wide.
    function P.frame(c, alpha, x, y, w, h)
        P.rect(c, alpha, x, y, w, 1)
        P.rect(c, alpha, x, y + h - 1, w, 1)
        P.rect(c, alpha, x, y, 1, h)
        P.rect(c, alpha, x + w - 1, y, 1, h)
    end

    --- A mark across a bar at `at` (0 to 1), dotted for a "heard" line; gives where it is.
    function P.mark(c, y, at, half, dotted)
        local mx = COL.bar + at * COL.barW
        if dotted then
            for k = -half, half - 2, 4 do P.rect(c, 0.9, mx, y + k, 1, 2) end
        else
            P.rect(c, 0.9, mx, y - half, 1, 2 * half)
        end
        return mx
    end

    --- Text with its middle on row y; align "left" (default), "right" or "center".
    function P.text(str, x, y, font, c, align, alpha)
        local w, h = 440 * s, font[2] * 1.6 * s
        local left = ox + x * s
        if align == "right" then left = left - w elseif align == "center" then left = left - w / 2 end
        Gui:beginStackContainer()
        Gui:setClipping(false)
        Gui:setFixedSize(w, h)
        Gui:setPosition(left, oy + y * s - h / 2)
        Gui:text(str, Cache.Font(font[1], math.max(8, math.floor(font[2] * s + 0.5))), color(c, alpha))
        Gui:setAlignment(ALIGN[align or "left"], AlignVertical.Center)
        Gui:endContainer()
    end

    --- A row's bar: a faint track, and its fill up to `at` (0 to 1).
    function P.bar(c, alpha, y, at)
        P.rect(c, 0.12, COL.bar, y - BAR_H / 2, COL.barW, BAR_H)
        if at > 0 then P.rect(c, alpha, COL.bar, y - BAR_H / 2, at * COL.barW, BAR_H) end
    end

    return P
end

--- What the target is, how far, and the tier it has reached.
local function drawTitle(P, target, reading)
    local class = SensorModel.shipClass(target)
    local what = class > 0 and "CLASS " .. SensorText.roman[class] or string.upper(SensorModel.kinds[target.kind].name)
    local distance = string.upper(SensorText.distance(reading.passive.distance))
    P.text(string.format("L%d · %s · %s", reading.tier, what, distance), COL.value, ROWS.title, TITLE, STYLE.pale,
        "right")
end

--- A line over the strip, one height per bin, with its steps.
---@param heightOf fun(bin: integer): number from the panel's top
local function drawCurve(P, c, alpha, heightOf)
    local first, y = 1, heightOf(1)
    for i = 2, Spectrum.BINS + 1 do
        local next = i <= Spectrum.BINS and heightOf(i) or nil
        if next ~= y then
            P.fill(c, alpha, STRIP.x + (first - 1) * BIN_W, y, (i - first) * BIN_W, 1)
            if next then P.fill(c, alpha, STRIP.x + (i - 1) * BIN_W, math.min(y, next), 1, math.abs(next - y)) end
            first, y = i, next
        end
    end
end

--- The axis under the strip: a tick for every power of ten, some with their name.
local function drawDecades(P)
    for decade = 0, Spectrum.DECADES do
        local x = STRIP.x + STRIP.w * decade / Spectrum.DECADES
        local named = decade % STRIP.labelled == 0
        P.fill(STYLE.grey, 0.9, x, STRIP.y + STRIP.h, 1, named and 6 or 3)
        if named then
            local align = decade == 0 and "left" or decade == Spectrum.DECADES and "right" or "center"
            P.text(Spectrum.label(decade), x, ROWS.decades, SMALL, STYLE.grey, align)
        end
    end
end

--- The target's spectrum at the sensor, against the noise and the response
--- curve, and the stretch the sensor hears it by.
local function drawSpectrum(P, dials, p)
    local strip = SensorTuning.strip(dials, p)
    local bottom = STRIP.y + STRIP.h
    local hi = math.max(STRIP.hi, strip.peak > 0 and math.ceil(math.log10(strip.peak)) + 1 or 0)
    local function heightOf(strength) return SensorTuning.logBar(strength, STRIP.lo, hi) * STRIP.h end

    P.fill(STYLE.hud, 0.06, STRIP.x, STRIP.y, STRIP.w, STRIP.h)
    local lit = STRIP.x + (p.first - 1) * BIN_W
    P.fill(STYLE.pale, 0.13, lit, STRIP.y, Spectrum.WINDOW * BIN_W, STRIP.h)
    for i = 1, Spectrum.BINS do
        local x = STRIP.x + (i - 1) * BIN_W
        local arrives, heard = heightOf(strip.arrives[i]), heightOf(strip.heard[i])
        if arrives > heard then P.fill(STYLE.dim, 0.75, x, bottom - arrives, BIN_W - 0.8, arrives - heard) end
        if heard > 0 then
            P.fill(STYLE.cyan, strip.heard[i] >= strip.noise[i] and 1 or 0.55, x, bottom - heard, BIN_W - 0.8, heard)
        end
    end
    drawCurve(P, STYLE.amber, 1, function(i) return bottom - heightOf(strip.noise[i]) end)
    P.text("noise", STRIP.x + 3, bottom - heightOf(strip.noise[1]) - 8, SMALL, STYLE.amberPale)
    drawCurve(P, STYLE.pale, 0.9, function(i) return STRIP.y + 3 + (1 - dials.response.gains[i]) * (STRIP.h - 6) end)
    P.text("response", STRIP.x + 3, STRIP.y + 12, SMALL, STYLE.pale)
    drawDecades(P)

    local left = p.first > SNR_LEFT[1] and p.first < SNR_LEFT[2]
    P.text("×" .. SensorText.number(p.snr), left and lit - 5 or lit + Spectrum.WINDOW * BIN_W + 5, STRIP.y + 16, STRONG,
        STYLE.pale, left and "right" or "left")
end

--- How much the background raises the noise, and what it is.
local function drawNoise(P, state, p)
    local why = #p.surroundings.backgroundWhy > 0 and table.concat(p.surroundings.backgroundWhy, ", ")
        or (p.surroundings.by ~= "" and p.surroundings.by or "open space")
    P.text("NOISE", COL.label, ROWS.noise, BODY, STYLE.grey)
    P.rect(p.backgroundFactor > 1.01 and STYLE.amber or STYLE.dim, 0.9, COL.bar, ROWS.noise - BAR_H / 2,
        math.max(4, 40 * math.min(4, 1 + math.log10(p.backgroundFactor))), BAR_H)
    P.text(string.format("×%s · %s", SensorText.number(p.backgroundFactor), why), COL.bar + 176, ROWS.noise, BODY,
        STYLE.pale)
    if state.resolutionRule == "dim" then
        P.text("dims ×" .. SensorText.number(p.dimmed), COL.value, ROWS.noise, BODY, STYLE.pale, "right")
    end
end

--- Marks across a log bar, each a value and its word under it.
local function drawMarks(P, c, bar, y, wordsY, marks)
    for _, m in ipairs(marks) do
        local mx = P.mark(c, y, SensorTuning.logBar(m[1], bar[1], bar[2]), 8)
        P.text(m[2], mx, wordsY, SMALL, c, "center", 0.9)
    end
end

--- Its size in resolution cells, against L2 and L3.
local function drawCells(P, p)
    P.text("CELLS", COL.label, ROWS.cells, BODY, STYLE.grey)
    P.bar(STYLE.cyan, 0.8, ROWS.cells, SensorTuning.logBar(p.cells, CELLS_BAR[1], CELLS_BAR[2]))
    drawMarks(P, STYLE.pale, CELLS_BAR, ROWS.cells, ROWS.cellMarks,
        { { SensorModel.constants.classCells, "L2" }, { SensorModel.constants.identifyCells, "L3" } })
    P.text(SensorModel.formatCells(p.cells), COL.value, ROWS.cells, BODY, STYLE.pale, "right")
end

--- The active echoes: the scan against L3 and L4, the pulse against "found".
local function drawEchoes(P, state, target, p)
    local scan = SensorModel.scanEcho(state, p)
    P.text("SCAN", COL.label, ROWS.scan, BODY, STYLE.amber)
    P.bar(STYLE.amber, 0.8, ROWS.scan, SensorTuning.logBar(scan.snr, SCAN_BAR[1], SCAN_BAR[2]))
    drawMarks(P, STYLE.amberPale, SCAN_BAR, ROWS.scan, ROWS.scanMarks,
        { { SensorModel.constants.scanL3Snr, "L3" }, { SensorModel.constants.scanL4Snr, "L4" } })
    P.text(SensorText.number(scan.snr), COL.value, ROWS.scan, BODY, STYLE.amberPale, "right")

    local pulse = SensorModel.pulseEcho(state, target, p)
    P.text("PULSE", COL.label, ROWS.pulse, BODY, STYLE.amber)
    P.bar(STYLE.amber, 0.8, ROWS.pulse, SensorTuning.logBar(pulse.snr, SNR_BAR[1], SNR_BAR[2]))
    P.mark(STYLE.amberPale, ROWS.pulse, SensorTuning.logBar(1, SNR_BAR[1], SNR_BAR[2]), 8, true)
    P.text(SensorText.number(pulse.snr), COL.value, ROWS.pulse, BODY, STYLE.amberPale, "right")
end

--- The tiers it has reached, and why.
local function drawTiers(P, reading)
    for t = 1, 4 do
        local x = COL.bar + (t - 1) * 42
        if t <= reading.tier then
            P.rect(STYLE.cyan, 0.85, x, ROWS.tiers - 9, 36, 18)
            P.text("L" .. t, x + 18, ROWS.tiers, STRONG, STYLE.back, "center")
        else
            P.frame(STYLE.dim, 1, x, ROWS.tiers - 9, 36, 18)
            P.text("L" .. t, x + 18, ROWS.tiers, BODY, STYLE.grey, "center")
        end
    end
    P.text(reading.why, COL.value, ROWS.tiers, BODY, STYLE.pale, "right", 0.9)
end

--- A dial's two choices side by side, the one it has lit.
local function drawChoices(P, spec, value, y)
    for i, choice in ipairs(spec.choices) do
        local x = COL.bar + (i - 1) * (CHOICE_W + 4)
        P.rect(STYLE.hud, choice == value and 0.55 or 0.12, x, y - 8, CHOICE_W, 16)
        P.text(spec.format(choice), x + CHOICE_W / 2, y, SMALL, choice == value and STYLE.pale or STYLE.grey, "center")
    end
end

--- A dial's slider, with ticks where the hulls have it.
local function drawSlider(P, spec, value, y, selected)
    local track, knob = selected and STYLE.amber or STYLE.hud, selected and STYLE.amber or STYLE.pale
    P.rect(track, selected and 0.25 or 0.15, COL.bar, y - DIAL_H / 2, COL.dialW, DIAL_H)
    for _, key in ipairs(SensorModel.hullOrder) do
        local tx = COL.bar + SensorTuning.position(spec, SensorModel.hulls[key][spec.key]) * COL.dialW
        P.rect(STYLE.pale, 0.5, tx, y - 6, 1, 12)
    end
    P.circle(knob, 1, COL.bar + SensorTuning.position(spec, value) * COL.dialW, y, 4.5)
end

--- Whether a sensor's dials are no longer those of the hull it started from.
local function isEdited(dials, hull)
    for _, spec in ipairs(SensorTuning.dials) do
        if hull and dials[spec.key] ~= hull[spec.key] then return true end
    end
    return false
end

--- The dials: a slider or two choices each, the selected one framed.
local function drawDials(P, dials, view)
    local edited = isEdited(dials, SensorModel.hulls[view.hull])
    local hull = string.upper(SensorModel.hullNames[view.hull] or "?")
    P.text("DIALS · " .. hull .. (edited and " · EDITED" or ""), COL.label, ROWS.dialsTitle, TITLE,
        edited and STYLE.amber or STYLE.hud)
    for i, spec in ipairs(SensorTuning.dials) do
        local y = ROWS.dials + (i - 1) * ROWS.dialStep
        local selected = i == view.selected
        if selected then
            P.rect(STYLE.amber, 0.08, COL.label - 6, y - 9, PANEL.w - 2 * COL.label + 12, 18)
            P.frame(STYLE.amber, 0.7, COL.label - 6, y - 9, PANEL.w - 2 * COL.label + 12, 18)
        end
        local words = selected and STYLE.amberPale or STYLE.pale
        P.text(spec.name, COL.label, y, BODY, selected and words or STYLE.grey)
        if spec.choices then
            drawChoices(P, spec, dials[spec.key], y)
        else
            drawSlider(P, spec, dials[spec.key], y, selected)
            P.text(spec.format(dials[spec.key]), COL.value, y, BODY, words, "right")
        end
    end
end

--- Everything about the target: what the sensor makes of it, and why.
local function drawReading(P, state, dials, target, reading)
    local p = reading.passive
    drawTitle(P, target, reading)
    drawSpectrum(P, dials, p)
    drawNoise(P, state, p)
    drawCells(P, p)
    P.rect(STYLE.hud, 0.25, COL.label, ROWS.rule1, PANEL.w - 2 * COL.label, 1)
    drawEchoes(P, state, target, p)
    drawTiers(P, reading)
end

---@param _ table
---@param args UIComponentSensorTuningPanelConstructor
---@return UIComponentSensorTuningPanel|nil
local function new(_, args)
    if not args then return end

    local panel = {}
    panel.state = UICore.ComponentState {
        visible = args.visible,
        scale = args.scale or function() return Window:height() / 1080 end,
    }

    ---@type SensorTuningView|nil
    local view

    function panel:update(newView)
        if newView and not white then makeWhite() end
        view = newView
    end

    function panel:render()
        if not view or not self.state.visible() then return end

        local s = self.state.scale()
        -- The panel's corner is kept to the window's bottom left
        local P = newBrush(s, PANEL.x * s, Window:height() - 1080 * s + PANEL.y * s)
        local sensor = view.sensor
        local dials = sensor:getDials()
        local target = sensor:getTarget()
        local reading = target and sensor:getReadings()[target]

        Gui:beginStackContainer()
        Gui:setClipping(false)

        P.rect(STYLE.back, 0.82, 0, 0, PANEL.w, PANEL.h)
        P.frame(STYLE.hud, 0.45, 0, 0, PANEL.w, PANEL.h)
        P.text("BEHIND THE SCENES", COL.label, ROWS.title, TITLE, STYLE.hud)
        if reading then
            drawReading(P, sensor:getState(), dials, target, reading)
        else
            P.text("NO TARGET · TAB PICKS ONE", COL.value, ROWS.title, TITLE, STYLE.grey, "right")
        end
        P.rect(STYLE.hud, 0.25, COL.label, ROWS.rule2, PANEL.w - 2 * COL.label, 1)
        drawDials(P, dials, view)

        P.text("ticks: fighter, frigate, capital ship", COL.label, ROWS.footer, SMALL, STYLE.dim)
        P.text("↑ ↓ dial · ← → change · Backspace hull values · 8 hide", COL.value, ROWS.footer, SMALL, STYLE.dim,
            "right")

        Gui:endContainer()
        Gui:setPosition(0, 0)
        Gui:setPercentSize(100, 100)
    end

    return panel
end

UIComponent.SensorTuningPanel = setmetatable({ style = STYLE }, { __call = new })

return UIComponent.SensorTuningPanel
