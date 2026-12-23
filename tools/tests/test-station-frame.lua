--[[----------------------------------------------------------------------------
  test-station-frame: headless regression tests for StationFrame.sentence
  casing normalization, StationFrame.button danger styling / hold guards, and
  StationFrame.strip scrolling (wheel and arrows).

  Usage:
      luajit tools/tests/test-station-frame.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-station%-frame%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

---@alias MockTimeStamp { _t: number }
---@alias TestColor { r: number, g: number, b: number, a: number }

local nowClock = 10.0

HeadlessEnv.setGlobal("TimeStamp", {
    Now = function()
        local captured = nowClock
        return {
            ---@param other MockTimeStamp
            ---@return number
            getDifference = function(_, other)
                return captured - (other._t or 0)
            end,
            getElapsed = function()
                return nowClock - captured
            end,
            _t = captured,
        }
    end,
})

HeadlessEnv.setGlobal("Config", {
    ui = {
        general = {
            holdToConfirm = 0.6,
        },
    },
})

HeadlessEnv.setGlobal("Window", {
    width = function() return 1920 end,
    height = function() return 1080 end,
    size = function() return { x = 1920, y = 1080 } end,
})

HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1, Scroll = 2 })
HeadlessEnv.setGlobal("MouseControl", { Left = 1, ScrollX = 8, ScrollY = 9 })
HeadlessEnv.setGlobal("Button", {
    KeyboardUp = 1,
    KeyboardDown = 2,
    KeyboardPageUp = 3,
    KeyboardPageDown = 4,
    KeyboardHome = 5,
    KeyboardEnd = 6,
    KeyboardEnter = 7,
    KeyboardNumpadEnter = 8,
    KeyboardTab = 9,
    KeyboardQ = 10,
    KeyboardE = 11,
    KeyboardLeft = 12,
    KeyboardRight = 13,
})

-- Controllable input and Gui capture mocks
local mouseState = { hover = false, pressed = false, down = false, scrollOver = false, wheel = 0, swipe = 0 }
HeadlessEnv.setGlobal("Input", {
    mouse = function()
        return {
            isPressed = function(_, btn) return btn == 1 and mouseState.pressed end,
            isDown = function(_, btn) return btn == 1 and mouseState.down end,
            position = function() return { x = 0, y = 0 } end,
            value = function(_, control) return control == 9 and mouseState.wheel or mouseState.swipe end,
        }
    end,
    isPressed = function() return false end,
    isDown = function() return false end,
    isKeyboardAltDown = function() return false end,
    isKeyboardShiftDown = function() return false end,
})

---@type { bg: TestColor[], border: TestColor[], arcs: { color: TestColor, thickness: number, startDeg: number, sweepDeg: number }[], texts: { text: string, color: TestColor }[] }
local drawLog = { bg = {}, border = {}, arcs = {}, texts = {} }
local function resetDrawLog()
    drawLog.bg = {}
    drawLog.border = {}
    drawLog.arcs = {}
    drawLog.texts = {}
end

HeadlessEnv.setGlobal("Gui", {
    beginLayerAtPos = function() end,
    endLayer = function() end,
    beginStackContainer = function() end,
    beginHorizontalContainer = function() end,
    beginVerticalContainer = function() end,
    endContainer = function() end,
    setFixedWidth = function() end,
    setFixedHeight = function() end,
    setFixedSize = function() end,
    setPosition = function() end,
    setPadding = function() end,
    setPaddingEx = function() end,
    setMarginEx = function() end,
    setSpacing = function() end,
    setAlignment = function() end,
    setChildrenAlignment = function() end,
    setBorderWidth = function() end,
    setAlpha = function() end,
    ---@param c TestColor
    setBackgroundColor = function(_, c) drawLog.bg[#drawLog.bg + 1] = c end,
    ---@param c TestColor
    setBorderColor = function(_, c) drawLog.border[#drawLog.border + 1] = c end,
    ---@param c TestColor
    ---@param thickness number
    ---@param startDeg number
    ---@param sweepDeg number
    arc = function(_, c, thickness, startDeg, sweepDeg)
        drawLog.arcs[#drawLog.arcs + 1] = {
            color = c,
            thickness = thickness,
            startDeg = startDeg,
            sweepDeg = sweepDeg,
        }
    end,
    ---@param focus integer
    isMouseOver = function(_, focus)
        if focus == 2 then return mouseState.scrollOver end
        return mouseState.hover
    end,
    setClipping = function() end,
    triangle = function() end,
    containerPos = function() return { x = 0, y = 0 } end,
    containerSize = function() return { x = 1000, y = 200 } end,
    containerScale = function() return 1 end,
})

-- Preload UI and gameplay dependencies needed by StationFrame.lua
HeadlessEnv.setPreload("Render.Cache", function()
    return {
        ---@param name string
        ---@param size number
        Font = function(name, size)
            return {
                name = name,
                size = size,
                ---@param text string
                getSize = function(_, text)
                    return { x = 0, y = 0, z = #tostring(text or "") * 7, w = size }
                end,
            }
        end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.RichText", function()
    return {
        ---@param value string|number
        ---@param _font { name: string, size: number }|nil
        ---@param color TestColor
        text = function(value, _font, color)
            drawLog.texts[#drawLog.texts + 1] = { text = tostring(value), color = color }
        end,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerWallet", function()
    return {
        get = function() return 1000 end,
        format = function(n) return tostring(n) .. " cr" end,
        formatNumber = tostring,
    }
end)
HeadlessEnv.setPreload("Modules.Economy.Managers.PlayerCargo", function()
    return { getLoad = function() return 0, 100 end }
end)
HeadlessEnv.setPreload("Modules.Constructs.Managers.PlayerFleet", function()
    return { active = function() return { name = "Scout" } end }
end)
HeadlessEnv.setPreload("Modules.Economy.Systems.MarketSystem", function() return {} end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return { play = function() end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.TextEntry", function() return {} end)
HeadlessEnv.setPreload("UI.HmGui.Components.Default.TextView", function()
    return { typing = function() return false end }
end)
HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.ContextMenu", function()
    return { isOpen = function() return false end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.LineIcon", function() return {} end)
HeadlessEnv.setPreload("UI.HmGui.Components.Motion", function()
    return {
        now = function() return nowClock end,
        press = function() return 0 end,
        mix = function(a, _b, _t) return a end,
        key = function(base) return base end,
        flash = function() return 0 end,
        appear = function() return 1 end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.UIJuice", function()
    return {
        ---@param v number
        ---@return number, nil, nil, nil
        walletDisplay = function(v) return v, nil, nil, nil end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.ScrollBar", function()
    return {
        anyHovered = function() return false end,
        hovered = function() return false end,
        dragging = function() return false end,
        drag = function() return nil end,
        draw = function() end,
    }
end)
HeadlessEnv.setPreload("UI.HmGui.Styles.EdgeStyle", function()
    return {
        MIN_DESIGN_PX = 12,
        MIN_EFFECTIVE_PX = 11,
        type = { caption = 12, label = 12, mono = 12, body = 13, title = 14, value = 15, display = 18 },
        color = {
            none = Color(0, 0, 0, 0),
            tealWash = Color(0.25, 0.82, 0.75, 0.10),
            hover = Color(1, 1, 1, 0.05),
            hoverSoft = Color(1, 1, 1, 0.04),
            hair = Color(1, 1, 1, 0.08),
            hairSoft = Color(1, 1, 1, 0.05),
            edge = Color(1, 1, 1, 0.12),
            edgeBright = Color(1, 1, 1, 0.22),
            text = Color(0.89, 0.91, 0.93, 1.00),
            textBright = Color(0.95, 0.97, 0.99, 1.00),
            sub = Color(0.76, 0.79, 0.82, 1.00),
            dim = Color(0.55, 0.58, 0.62, 1.00),
            teal = Color(0.25, 0.82, 0.75, 1.00),
            accent = Color(0.25, 0.82, 0.75, 1.00),
            accentHi = Color(0.45, 0.92, 0.85, 1.00),
            hostile = Color(0.94, 0.54, 0.29, 1.00),
            error = Color(0.92, 0.34, 0.30, 1.00),
            warn = Color(1.00, 0.78, 0.28, 1.00),
            gold = Color(0.94, 0.78, 0.36, 1.00),
            value = Color(0.95, 0.80, 0.36, 1.00),
            info = Color(0.55, 0.80, 0.96, 0.94),
            ok = Color(0.32, 0.84, 0.58, 1.00),
            friendly = Color(0.48, 0.85, 0.55, 1.00),
            white = Color(1, 1, 1, 1),
            black = Color(0, 0, 0, 1),
            panel = Color(0.03, 0.04, 0.055, 0.94),
            bgDeep = Color(0.016, 0.024, 0.04, 1.00),
            bgSolid = Color(0.02, 0.03, 0.045, 0.96),
            ink = Color(0.02, 0.03, 0.04, 1.00),
            pressFill = Color(0.25, 0.82, 0.75, 0.16),
            pressEdge = Color(0.25, 0.82, 0.75, 0.55),
        },
        ---@param c Color
        ---@param a number
        ---@return Color
        alpha = function(c, a) return Color(c.r, c.g, c.b, a) end,
        ---@param t number[]
        ---@param a? number
        ---@return Color
        rgb = function(t, a) return Color(t[1], t[2], t[3], a or 1) end,
    }
end)
HeadlessEnv.setPreload("Shared.Definitions.ItemTiers", function()
    return { colorOf = function() return Color(1, 1, 1, 1) end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Hud.ItemTooltip", function() return {} end)

local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

---@param actual string
---@param expected string
---@param label string
local function checkEq(actual, expected, label)
    if actual == expected then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s: expected %q, got %q\n", label, tostring(expected), tostring(actual)))
    end
end

---@param a TestColor|nil
---@param b TestColor|nil
---@param eps? number
---@return boolean
local function colorClose(a, b, eps)
    eps = eps or 1e-4
    return a ~= nil and b ~= nil
        and math.abs(a.r - b.r) <= eps
        and math.abs(a.g - b.g) <= eps
        and math.abs(a.b - b.b) <= eps
        and math.abs(a.a - b.a) <= eps
end

-- 1. Short ALL-CAPS labels (<= 3 chars)
checkEq(StationFrame.sentence("WAR"), "War", "short ALL-CAPS WAR")
checkEq(StationFrame.sentence("BUY"), "Buy", "short ALL-CAPS BUY")
checkEq(StationFrame.sentence("ON"), "On", "short ALL-CAPS ON")
checkEq(StationFrame.sentence("X"), "X", "single-letter X")

-- 2. Currency and unit-suffixed ALL-CAPS labels
checkEq(StationFrame.sentence("PACT 5k cr"), "Pact 5k cr", "currency suffix 5k cr")
checkEq(StationFrame.sentence("TRUCE 12.5k cr"), "Truce 12.5k cr", "decimal currency suffix 12.5k cr")
checkEq(StationFrame.sentence("PACT 1.25M cr"), "Pact 1.25M cr", "mega currency suffix preserves M")
checkEq(StationFrame.sentence("REPAIR FLEET (2.4B cr)"), "Repair fleet (2.4B cr)", "parenthesized B cr suffix")
checkEq(StationFrame.sentence("SELL 5  ·  9,500 cr"), "Sell 5  ·  9,500 cr", "grouped credits with separator")
checkEq(StationFrame.sentence("FORTIFY  +5% SHARE  (12.5k cr)"), "Fortify  +5% share  (12.5k cr)", "percent + currency")
checkEq(StationFrame.sentence("BUY 40 u"), "Buy 40 u", "unit suffix u")
checkEq(StationFrame.sentence("CARGO 50 m³"), "Cargo 50 m³", "unit suffix m³")
checkEq(StationFrame.sentence("BUY 5x"), "Buy 5x", "multiplier suffix x")
checkEq(StationFrame.sentence("BUY 10k"), "Buy 10k", "number with k suffix only")

-- 3. Roman numerals
checkEq(StationFrame.sentence("MK II PATTERNS"), "Mk II patterns", "Roman numeral II")
checkEq(StationFrame.sentence("MK III HULL"), "Mk III hull", "Roman numeral III")
checkEq(StationFrame.sentence("MK IV ENGINE"), "Mk IV engine", "Roman numeral IV")

-- 4. Existing acronyms preserved
checkEq(StationFrame.sentence("AI"), "AI", "acronym AI")
checkEq(StationFrame.sentence("HQ"), "HQ", "acronym HQ")
checkEq(StationFrame.sentence("XL"), "XL", "acronym XL")
checkEq(StationFrame.sentence("ID"), "ID", "acronym ID")
checkEq(StationFrame.sentence("OK"), "OK", "acronym OK")
checkEq(StationFrame.sentence("ETA"), "ETA", "acronym ETA")
checkEq(StationFrame.sentence("AI CORE"), "AI core", "acronym AI in phrase")
checkEq(StationFrame.sentence("STATION HQ"), "Station HQ", "acronym HQ in phrase")
checkEq(StationFrame.sentence("ETA 5 min"), "ETA 5 min", "acronym ETA with unit suffix")

-- 5. Punctuation-prefixed and standard ALL-CAPS
checkEq(StationFrame.sentence("THIS BASE (3)"), "This base (3)", "standard ALL-CAPS with count")
checkEq(StationFrame.sentence("+ NEW FLEET"), "+ New fleet", "punctuation-prefixed ALL-CAPS")
checkEq(StationFrame.sentence("REVERSE-ENGINEER"), "Reverse-engineer", "hyphenated ALL-CAPS")

-- 6. Mixed-case, lowercase, and non-alphabetic strings left untouched
checkEq(StationFrame.sentence("Sell 5"), "Sell 5", "mixed-case Sell 5 untouched")
checkEq(StationFrame.sentence("Sell 5k cr"), "Sell 5k cr", "mixed-case with currency untouched")
checkEq(StationFrame.sentence("1st Fleet (3)"), "1st Fleet (3)", "dynamic fleet name untouched")
checkEq(StationFrame.sentence("Vespera Prime"), "Vespera Prime", "proper noun untouched")
checkEq(StationFrame.sentence("PACT 5k cr (Vespera)"), "PACT 5k cr (Vespera)", "mixed-case entity inside caps untouched")
checkEq(StationFrame.sentence("already lower"), "already lower", "lowercase string untouched")
checkEq(StationFrame.sentence("+1"), "+1", "numeric-only untouched")
checkEq(StationFrame.sentence("×"), "×", "symbol-only untouched")
checkEq(StationFrame.sentence(""), "", "empty string untouched")

-- 7. StationFrame.button danger styling (enabled idle, enabled hover, disabled)
local C = StationFrame.C
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

resetDrawLog()
mouseState.hover, mouseState.pressed, mouseState.down = false, false, false
StationFrame.button("WAR", { kind = "danger" })
check(#drawLog.texts == 1 and drawLog.texts[1].text == "War", "danger button normalizes WAR -> War")
check(colorClose(drawLog.texts[1].color, C.ERROR), "enabled danger button text uses C.ERROR")
check(
    drawLog.bg[1]
        and math.abs(drawLog.bg[1].r - C.ERROR.r) < 1e-4
        and math.abs(drawLog.bg[1].g - C.ERROR.g) < 1e-4
        and math.abs(drawLog.bg[1].b - C.ERROR.b) < 1e-4
        and drawLog.bg[1].a > 0,
    "enabled danger button idle fill uses C.ERROR tint"
)
check(
    drawLog.border[1]
        and math.abs(drawLog.border[1].r - C.ERROR.r) < 1e-4
        and math.abs(drawLog.border[1].g - C.ERROR.g) < 1e-4
        and math.abs(drawLog.border[1].b - C.ERROR.b) < 1e-4,
    "enabled danger button idle border uses C.ERROR"
)

local idleAlpha = drawLog.bg[1].a
resetDrawLog()
mouseState.hover = true
StationFrame.button("WAR", { kind = "danger" })
check(drawLog.bg[1] and drawLog.bg[1].a > idleAlpha, "hovered danger button increases fill tint alpha")
check(colorClose(drawLog.border[1], C.ERROR), "hovered danger button border uses full C.ERROR")

resetDrawLog()
mouseState.hover = false
StationFrame.button("WAR", { kind = "danger", enabled = false })
check(colorClose(drawLog.bg[1], C.NONE), "disabled danger button fill falls back to C.NONE")
check(colorClose(drawLog.border[1], C.RULE), "disabled danger button border falls back to C.RULE")
check(colorClose(drawLog.texts[1].color, C.DIM), "disabled danger button text falls back to C.DIM")

-- 8. Danger hold button: quick tap does not fire; full hold fills C.ERROR ring and fires
-- Press on frame 1
resetDrawLog()
nowClock = 20.0
mouseState.hover, mouseState.pressed, mouseState.down = true, true, true
local firedOnPress = StationFrame.button("DISBAND FLEET", { kind = "danger", hold = true })
check(not firedOnPress, "hold danger button does not fire on initial press")

-- Release early on frame 2 (tap)
resetDrawLog()
nowClock = 20.1
mouseState.hover, mouseState.pressed, mouseState.down = true, false, false
local firedOnTap = StationFrame.button("DISBAND FLEET", { kind = "danger", hold = true })
check(not firedOnTap, "hold danger button does not fire on early release")

-- Start a fresh hold, advance halfway to verify the C.ERROR fill, then complete hold
-- Note: holdState keys by (buttonNo .. "|" .. label), so we use keyHeld to verify the
-- fill color directly and test press+hold across matching button indices via
-- a fresh StationFrame.screen frame or matching index.
resetDrawLog()
mouseState.hover, mouseState.pressed, mouseState.down = false, false, false
StationFrame.button("STRIP ALL", { kind = "danger", hold = true, keyHeld = 0.5 })
check(#drawLog.arcs == 0, "hold button draws no ring")
check(#drawLog.bg == 2 and colorClose(drawLog.bg[2], EdgeStyle.alpha(C.ERROR, 0.45)), "held danger button fills with C.ERROR")

resetDrawLog()
StationFrame.button("CONFIRM", { kind = "primary", hold = true, keyHeld = 0.5 })
check(#drawLog.bg == 2 and colorClose(drawLog.bg[2], EdgeStyle.alpha(C.ACCENT_HI, 0.45)), "held button fills with C.ACCENT_HI")
resetDrawLog()
StationFrame.button("UNDOCK", { hold = true, key = "F", keyHeld = 0.5 })
check(colorClose(drawLog.bg[2], EdgeStyle.alpha(C.ACCENT_HI, 0.45)), "with a key, the key cap fills instead")
resetDrawLog()
StationFrame.button("UNDOCK", { hold = true, key = "F" })
check(#drawLog.bg == 1, "nothing fills until it is held")

-- 9. StationFrame.button outline styling (enabled idle, enabled hover, disabled, vs plain)
resetDrawLog()
mouseState.hover, mouseState.pressed, mouseState.down = false, false, false
StationFrame.button("REFRESH", { kind = "outline" })
check(#drawLog.texts == 1 and drawLog.texts[1].text == "Refresh", "outline button normalizes REFRESH -> Refresh")
check(colorClose(drawLog.bg[1], C.NONE), "enabled outline button idle fill is transparent (C.NONE)")
check(colorClose(drawLog.border[1], C.ACCENT), "enabled outline button idle border uses C.ACCENT")
check(colorClose(drawLog.texts[1].color, C.ACCENT), "enabled outline button text uses C.ACCENT")

local outlineBorder = drawLog.border[1]
resetDrawLog()
mouseState.hover = false
StationFrame.button("REFRESH", {})
check(not colorClose(outlineBorder, drawLog.border[1]), "outline button border differs from plain button border")

resetDrawLog()
mouseState.hover = true
StationFrame.button("REFRESH", { kind = "outline" })
check(colorClose(drawLog.bg[1], C.SELECT), "hovered outline button fill uses C.SELECT")
check(colorClose(drawLog.border[1], C.ACCENT_HI), "hovered outline button border brightens to C.ACCENT_HI")
check(colorClose(drawLog.texts[1].color, C.ACCENT), "hovered outline button text stays C.ACCENT")

resetDrawLog()
mouseState.hover = false
StationFrame.button("REFRESH", { kind = "outline", enabled = false })
check(colorClose(drawLog.bg[1], C.NONE), "disabled outline button fill is C.NONE")
check(colorClose(drawLog.border[1], C.RULE), "disabled outline button border uses C.RULE")
check(colorClose(drawLog.texts[1].color, C.DIM), "disabled outline button text uses C.DIM")

-- 10. popupHold = true tap behavior: shows floating holdPopup without inline text in row
---@param texts { text: string, color: TestColor }[]
---@param needle string
---@return boolean
local function hasText(texts, needle)
    for i = 1, #texts do
        if texts[i].text == needle then return true end
    end
    return false
end

---@param startIdx integer
---@param endIdx integer
---@param needle string
---@return boolean
local function hasTextRange(startIdx, endIdx, needle)
    for i = startIdx, endIdx do
        if drawLog.texts[i] and drawLog.texts[i].text == needle then return true end
    end
    return false
end

-- Frame 1: press DISMISS (popupHold = true)
resetDrawLog()
nowClock = 30.0
mouseState.hover, mouseState.pressed, mouseState.down = false, true, true
StationFrame.draw({
    title = "Test Station",
    body = function()
        mouseState.hover = true
        local fired = StationFrame.button("DISMISS", { kind = "danger", hold = true, popupHold = true })
        mouseState.hover = false
        check(not fired, "popupHold button does not fire on press")
    end,
})

-- Frame 2: early release (tap) triggers floating holdPopup, not inline text
resetDrawLog()
nowClock = 30.1
mouseState.hover, mouseState.pressed, mouseState.down = false, false, false
local bodyStart, bodyEnd = 0, 0
StationFrame.draw({
    title = "Test Station",
    body = function()
        bodyStart = #drawLog.texts + 1
        mouseState.hover = true
        local fired = StationFrame.button("DISMISS", { kind = "danger", hold = true, popupHold = true })
        mouseState.hover = false
        bodyEnd = #drawLog.texts
        check(not fired, "popupHold button does not fire on tap release")
    end,
})
check(not hasTextRange(bodyStart, bodyEnd, "Hold to confirm"), "popupHold tap does not render inline Hold to confirm on release frame")
check(hasTextRange(bodyEnd + 1, #drawLog.texts, "Hold to confirm"), "popupHold tap renders floating holdPopup after body")

-- Frame 3: subsequent frame still has no inline text inside body and still shows floating popup
resetDrawLog()
nowClock = 30.5
mouseState.hover, mouseState.pressed, mouseState.down = false, false, false
StationFrame.draw({
    title = "Test Station",
    body = function()
        bodyStart = #drawLog.texts + 1
        StationFrame.button("DISMISS", { kind = "danger", hold = true, popupHold = true })
        bodyEnd = #drawLog.texts
    end,
})
check(not hasTextRange(bodyStart, bodyEnd, "Hold to confirm"), "popupHold button never injects inline Hold to confirm into row")
check(hasTextRange(bodyEnd + 1, #drawLog.texts, "Hold to confirm"), "floating holdPopup persists during display window")

-- Frame 4: advance past popup duration (2.2s) and verify hold = true uses floating popup by default
resetDrawLog()
nowClock = 35.0
mouseState.hover, mouseState.pressed, mouseState.down = false, true, true
StationFrame.draw({
    title = "Test Station",
    body = function()
        mouseState.hover = true
        StationFrame.button("SCRAP", { kind = "danger", hold = true })
        mouseState.hover = false
    end,
})
resetDrawLog()
nowClock = 35.1
mouseState.hover, mouseState.pressed, mouseState.down = false, false, false
StationFrame.draw({
    title = "Test Station",
    body = function()
        mouseState.hover = true
        StationFrame.button("SCRAP", { kind = "danger", hold = true })
        mouseState.hover = false
    end,
})
resetDrawLog()
nowClock = 35.2
mouseState.hover, mouseState.pressed, mouseState.down = false, false, false
StationFrame.draw({
    title = "Test Station",
    body = function()
        bodyStart = #drawLog.texts + 1
        StationFrame.button("SCRAP", { kind = "danger", hold = true })
        bodyEnd = #drawLog.texts
    end,
})
check(not hasTextRange(bodyStart, bodyEnd, "Hold to confirm"), "hold button without popupHold does not inject inline Hold to confirm into row")
check(hasTextRange(bodyEnd + 1, #drawLog.texts, "Hold to confirm"), "hold button without popupHold defaults to floating holdPopup")
check(not hasText(drawLog.texts, "unexpected"), "sanity helper check")

-- A row of cards wider than the page: the wheel and the arrows move it
do
    local first, last = 0, 0
    ---@param total integer
    ---@param arrow? integer press this one of its arrows (1 back, 2 on)
    local function frame(total, arrow)
        resetDrawLog()
        mouseState.hover = false
        nowClock = nowClock + 0.05
        StationFrame.draw({
            title = "Test Station",
            body = function()
                bodyStart = #drawLog.texts + 1
                mouseState.hover, mouseState.pressed = arrow == 1, arrow ~= nil
                first, last = StationFrame.strip("cards", total, 100, 1000, 200, 10)
                mouseState.hover = arrow == 2
                StationFrame.endStrip(200)
                mouseState.hover, mouseState.pressed = false, false
                bodyEnd = #drawLog.texts
            end,
        })
        mouseState.wheel, mouseState.swipe = 0, 0
    end
    frame(9)
    check(first == 1 and last == 9, "strip shows every card when they fit")
    check(not hasTextRange(bodyStart, bodyEnd, "more"), "strip that fits has no arrows")
    frame(20)
    check(first == 1 and last >= 7 and last <= 8, "strip starts at the first card, with room for its arrows")
    check(hasTextRange(bodyStart, bodyEnd, "more") and hasTextRange(bodyStart, bodyEnd, "13"), "arrow says how many cards are past the end")
    mouseState.wheel = -1
    frame(20)
    check(first == 1, "wheel elsewhere leaves the strip alone")
    mouseState.scrollOver, mouseState.wheel = true, -1
    frame(20)
    check(first == 4, "wheel down over the strip moves it on three cards")
    mouseState.wheel = 1
    frame(20)
    check(first == 1, "wheel up moves it back")
    mouseState.swipe = 1
    frame(20)
    check(first == 4, "a sideways swipe moves it on")
    for _ = 1, 10 do
        mouseState.wheel = -1
        frame(20)
    end
    check(first == 14 and last == 20, "wheel stops at the last card")
    check(hasTextRange(bodyStart, bodyEnd, "13"), "at the end the back arrow counts the cards before")
    frame(20, 1)
    frame(20)
    check(first == 7, "back arrow moves it a page")
    frame(20, 2)
    frame(20)
    check(first == 14, "forward arrow moves it a page")
    mouseState.scrollOver = false
end

if failed > 0 then
    io.stderr:write(string.format("\ntest-station-frame: %d passed, %d FAILED\n", passed, failed))
    os.exit(1)
end

print(string.format("test-station-frame: %d passed, 0 failed", passed))
