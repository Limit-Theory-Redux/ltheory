--[[----------------------------------------------------------------------------
  test-item-tooltip: headless regression tests verifying that ItemTooltip
  layout() and renderOverlay() use matching SMALL_SIZE (12px) font metrics
  for badges, stats, abilities, footers, and bottom-edge viewport clamping.

  Usage:
      luajit tools/tests/test-item-tooltip.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-item%-tooltip%.lua$")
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

---@alias TooltipColor { r: number, g: number, b: number, a: number }
---@alias TooltipVec2 { x: number, y: number }
---@alias TooltipVec3 { x: number, y: number, z: number }
---@alias TooltipMockFont { name: string, size: number, getSize: fun(self: TooltipMockFont, text: string): TooltipVec3, getSize2: fun(self: TooltipMockFont, text: string): TooltipVec2, getLineHeight: fun(self: TooltipMockFont): number }
---@alias FontCallLog { phase: string, op: string, fontName: string, fontSize: number, text?: string }
---@alias DrawnTextLog { text: string, fontName: string, fontSize: number, color: TooltipColor, container: string }
---@alias MockItemDef { id: string, displayName: string }
---@alias MockTooltipStat { label: string, value: string, tone?: string }
---@alias MockTooltipData { name: string, group: string, badge?: string, stats: MockTooltipStat[], ability?: string, description?: string, massText: string, priceText: string, origin: string, style: { tier?: integer, label: string, color: TooltipColor, bg: TooltipColor, border: TooltipColor, headerTint: TooltipColor } }

local nowClock = 1.0
local frameDt = 0.05
local windowSize = { x = 1920, y = 1080 }
local mousePos = { x = 100, y = 100 }
local hudScale = 1.0

HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1 })
HeadlessEnv.setGlobal("MouseControl", { Left = 1, Right = 2 })

HeadlessEnv.setGlobal("Window", {
    size = function() return { x = windowSize.x, y = windowSize.y } end,
    width = function() return windowSize.x end,
    height = function() return windowSize.y end,
})

HeadlessEnv.setGlobal("Input", {
    mouse = function()
        return {
            isPressed = function() return false end,
            position = function() return { x = mousePos.x, y = mousePos.y } end,
        }
    end,
})

local gameStateUi = { hudScale = 1.0 }
HeadlessEnv.setGlobal("GameState", {
    ui = gameStateUi,
})

---@param text string
---@return integer
local function utf8Len(text)
    local count = 0
    for _ in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        count = count + 1
    end
    return count
end

---@param fontName string
---@param size number
---@return number
local function charWidth(fontName, size)
    return size * (fontName == "RobotoMedium" and 0.6 or 0.55)
end

---@param fontName string
---@param size number
---@param text string
---@return number
local function measureText(fontName, size, text)
    return utf8Len(text) * charWidth(fontName, size)
end

---@param size number
---@return number
local function metricLineHeight(size)
    return size * 1.25
end

local inLayer = false
---@type FontCallLog[]
local fontLog = {}
---@type DrawnTextLog[]
local drawnTexts = {}
---@type string[]
local containerStack = {}
---@type TooltipVec2|nil
local layerPos = nil
---@type number|nil
local layerScale = nil

local function resetCapture()
    inLayer = false
    fontLog = {}
    drawnTexts = {}
    containerStack = {}
    layerPos = nil
    layerScale = nil
end

HeadlessEnv.setGlobal("Gui", {
    ---@param pos TooltipVec2
    beginLayerAtPos = function(_, pos)
        inLayer = true
        layerPos = { x = pos.x, y = pos.y }
    end,
    endLayer = function()
        inLayer = false
    end,
    beginHorizontalContainer = function()
        containerStack[#containerStack + 1] = "horizontal"
    end,
    beginVerticalContainer = function()
        containerStack[#containerStack + 1] = "vertical"
    end,
    beginStackContainer = function()
        containerStack[#containerStack + 1] = "stack"
    end,
    endContainer = function()
        containerStack[#containerStack] = nil
    end,
    setAlpha = function() end,
    ---@param s number
    setScale = function(_, s) layerScale = s end,
    setAlignment = function() end,
    setChildrenAlignment = function() end,
    setBackgroundColor = function() end,
    setBackgroundFade = function() end,
    setBorderWidth = function() end,
    setBorderColor = function() end,
    setFixedWidth = function() end,
    setFixedHeight = function() end,
    setFixedSize = function() end,
    setClipping = function() end,
    setPadding = function() end,
    setSpacing = function() end,
    image = function() end,
    isMouseOver = function() return false end,
    ---@param str string
    ---@param font TooltipMockFont
    ---@param color TooltipColor
    text = function(_, str, font, color)
        drawnTexts[#drawnTexts + 1] = {
            text = tostring(str),
            fontName = font.name,
            fontSize = font.size,
            color = color,
            container = containerStack[#containerStack] or "none",
        }
    end,
})

HeadlessEnv.setPreload("Render.Cache", function()
    return {
        ---@param name string
        ---@param size number
        ---@return TooltipMockFont
        Font = function(name, size)
            local phase = inLayer and "render" or "layout"
            fontLog[#fontLog + 1] = {
                phase = phase,
                op = "Font",
                fontName = name,
                fontSize = size,
            }
            return {
                name = name,
                size = size,
                ---@param _self TooltipMockFont
                ---@param text string
                ---@return TooltipVec3
                getSize = function(_self, text)
                    local s = tostring(text or "")
                    fontLog[#fontLog + 1] = {
                        phase = inLayer and "render" or "layout",
                        op = "getSize",
                        fontName = name,
                        fontSize = size,
                        text = s,
                    }
                    return { x = 0, y = metricLineHeight(size), z = measureText(name, size, s) }
                end,
                ---@param _self TooltipMockFont
                ---@param text string
                ---@return TooltipVec2
                getSize2 = function(_self, text)
                    local s = tostring(text or "")
                    fontLog[#fontLog + 1] = {
                        phase = inLayer and "render" or "layout",
                        op = "getSize2",
                        fontName = name,
                        fontSize = size,
                        text = s,
                    }
                    return { x = measureText(name, size, s), y = metricLineHeight(size) }
                end,
                ---@return number
                getLineHeight = function()
                    fontLog[#fontLog + 1] = {
                        phase = inLayer and "render" or "layout",
                        op = "getLineHeight",
                        fontName = name,
                        fontSize = size,
                    }
                    return metricLineHeight(size)
                end,
            }
        end,
    }
end)

HeadlessEnv.setPreload("UI.HmGui.Components.Motion", function()
    return {
        now = function() return nowClock end,
        dt = function() return frameDt end,
    }
end)

HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.ContextMenu", function()
    return { isOpen = function() return false end }
end)

HeadlessEnv.setPreload("UI.HmGui.Views.Gameplay.StationFrame", function()
    return {
        itemTexture = function() return nil end,
        iconKind = function() return "cargo" end,
    }
end)

HeadlessEnv.setPreload("UI.HmGui.Components.LineIcon", function()
    return { draw = function() end }
end)

HeadlessEnv.setPreload("Shared.Audio.Sfx", function()
    return {
        hover = function() end,
        play = function() end,
    }
end)

HeadlessEnv.setPreload("UI.HmGui.Components.ScrollBar", function()
    return {
        anyHovered = function() return false end,
        drag = function() return nil end,
        draw = function() end,
        dragging = function() return false end,
        hovered = function() return false end,
    }
end)

---@type table<string, MockTooltipData>
local itemDescriptions = {}

HeadlessEnv.setPreload("Shared.Definitions.ItemTiers", function()
    return {
        ---@param itemOrId MockItemDef|string|nil
        ---@return MockItemDef|nil
        resolveItem = function(itemOrId)
            if type(itemOrId) == "table" then return itemOrId end
            if type(itemOrId) == "string" then return { id = itemOrId, displayName = itemOrId } end
            return nil
        end,
        ---@param target MockItemDef|string
        ---@return MockTooltipData|nil
        describe = function(target)
            local id = type(target) == "table" and target.id or tostring(target)
            return itemDescriptions[id]
        end,
    }
end)

local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")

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

---@param actual number
---@param expected number
---@param eps number
---@param label string
local function checkNear(actual, expected, eps, label)
    if math.abs(actual - expected) <= eps then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s: expected %.4f, got %.4f\n", label, expected, actual))
    end
end

---@param a TooltipColor
---@param b TooltipColor
---@return boolean
local function colorEq(a, b)
    return math.abs(a.r - b.r) < 1e-4
        and math.abs(a.g - b.g) < 1e-4
        and math.abs(a.b - b.b) < 1e-4
        and math.abs(a.a - b.a) < 1e-4
end

local DEFAULT_STYLE = {
    label = "MK II",
    color = Color(0.45, 0.85, 0.95, 1.0),
    bg = Color(0.10, 0.20, 0.25, 0.8),
    border = Color(0.45, 0.85, 0.95, 0.6),
    headerTint = Color(0.08, 0.14, 0.18, 0.9),
}

local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
local ABIL_TEXT_COLOR = EdgeStyle.color.accentHi
local FOOTER_COL = EdgeStyle.color.muted
local LABEL_COL = EdgeStyle.color.dim
local VALUE_COL = EdgeStyle.color.text

local CARD_W = 296
local INNER_W = CARD_W - 26
local ICON = 38
local HEAD_W = INNER_W - ICON - 9
local COLUMN_GAP = 10

local tooltipActive = false

--- Hover `itemId` and render its tooltip overlay, advancing HoverIntent past its
--- initial delay the first time.
---@param itemId string
local function renderTooltipFor(itemId)
    gameStateUi.hudScale = hudScale
    local item = { id = itemId, displayName = itemId }
    if not tooltipActive then
        resetCapture()
        ItemTooltip.hover(item)
        ItemTooltip.renderOverlay()
        nowClock = nowClock + 0.2
        tooltipActive = true
    else
        nowClock = nowClock + frameDt
    end
    resetCapture()
    ItemTooltip.hover(item)
    ItemTooltip.renderOverlay()
end

---@param text string
---@return DrawnTextLog|nil
local function findDrawn(text)
    for _, entry in ipairs(drawnTexts) do
        if entry.text == text then return entry end
    end
    return nil
end

--- Compute the exact expected unscaled tooltip height at SMALL_SIZE (12px).
---@param opts { statRows: { stacked: boolean }[], abilityLines?: integer, descLines?: integer, footerStacked: boolean }
---@return number
local function expectedUnscaledHeight(opts)
    local small = metricLineHeight(12)
    local value = metricLineHeight(12)
    local rows = math.max(metricLineHeight(15), metricLineHeight(12) + 2) + 3 + math.max(small, value)
    local h = 8 + math.max(ICON, rows) + 8 + 1
    ---@type { body: number, items: integer }
    local acc = { body = 0, items = 0 }
    for _, row in ipairs(opts.statRows) do
        acc.body = acc.body + (row.stacked and (small + value) or math.max(small, value))
        acc.items = acc.items + 1
    end
    if opts.abilityLines and opts.abilityLines > 0 then
        acc.body = acc.body + 10 + opts.abilityLines * metricLineHeight(12)
        acc.items = acc.items + 1
    end
    if opts.descLines and opts.descLines > 0 then
        acc.body = acc.body + 1 + opts.descLines * small
        acc.items = acc.items + 2
    end
    acc.body = acc.body + 1 + (opts.footerStacked and 2 * value or value)
    acc.items = acc.items + 2
    return h + 8 + acc.body + math.max(0, acc.items - 1) * 5 + 8 + 2
end

-- ============================================================================
-- 1. Font-size parity: layout() and renderOverlay() both use SMALL_SIZE (12px)
-- ============================================================================
itemDescriptions["parity_item"] = {
    name = "Pulse Lance Mk II",
    group = "Energy Weaponry",
    badge = "MED TURRET",
    stats = {
        { label = "Damage", value = "142 DPS", tone = "good" },
        { label = "Calibration Bonus", value = "+18% optimal range & tracking", tone = "warn" },
    },
    ability = "Overcharges capacitors for 8s, boosting fire rate and beam focus across all linked mounts.",
    description = "Precision directed-energy cannon tuned for mid-range frigate engagements.",
    massText = "12.5 t",
    priceText = "48,200 cr",
    origin = "Vespera Forge",
    style = DEFAULT_STYLE,
}

renderTooltipFor("parity_item")
check(layerPos ~= nil, "parity_item renders overlay layer")

local sub12LayoutCalls = 0
local sub12RenderCalls = 0
for _, call in ipairs(fontLog) do
    if call.fontSize < 12 then
        if call.phase == "layout" then
            sub12LayoutCalls = sub12LayoutCalls + 1
        else
            sub12RenderCalls = sub12RenderCalls + 1
        end
    end
end
check(sub12LayoutCalls == 0, "layout() never requests sub-12px font sizes (got " .. tostring(sub12LayoutCalls) .. ")")
check(sub12RenderCalls == 0, "renderOverlay() never requests sub-12px font sizes (got " .. tostring(sub12RenderCalls) .. ")")

-- Verify matching font sizes between layout measurement and render for badge, stat, ability, footer
local badgeMeasuredAt12 = false
local statValMeasuredAt12 = false
local footerMeasuredAt12 = false
for _, call in ipairs(fontLog) do
    if call.phase == "layout" and (call.op == "getSize" or call.op == "getSize2") then
        if call.text == "MED TURRET" and call.fontName == "RobotoMedium" and call.fontSize == 12 then
            badgeMeasuredAt12 = true
        elseif call.text == "142 DPS" and call.fontName == "RobotoMedium" and call.fontSize == 12 then
            statValMeasuredAt12 = true
        elseif call.text == "12.5 t · 48,200 cr" and call.fontName == "RobotoMedium" and call.fontSize == 12 then
            footerMeasuredAt12 = true
        end
    end
end
check(badgeMeasuredAt12, "layout() measures badge at VALUE_FONT 12px")
check(statValMeasuredAt12, "layout() measures stat value at VALUE_FONT 12px")
check(footerMeasuredAt12, "layout() measures footerRight at VALUE_FONT 12px")

local drawnBadge = findDrawn("MED TURRET")
local drawnInlineStat = findDrawn("142 DPS")
local drawnFooterRight = findDrawn("12.5 t · 48,200 cr")
check(drawnBadge ~= nil and drawnBadge.fontSize == 12 and drawnBadge.fontName == "RobotoMedium",
    "renderOverlay() draws badge at VALUE_FONT 12px")
check(drawnInlineStat ~= nil and drawnInlineStat.fontSize == 12 and drawnInlineStat.fontName == "RobotoMedium",
    "renderOverlay() draws inline stat value at VALUE_FONT 12px")
check(drawnFooterRight ~= nil and drawnFooterRight.fontSize == 12 and drawnFooterRight.fontName == "RobotoMedium",
    "renderOverlay() draws footerRight at VALUE_FONT 12px")

-- ============================================================================
-- 2. Header badge truncation & extreme badge width edge case
-- ============================================================================
-- Badge of 18 chars at 12px = 129.6px -> group budget = 223 - 129.6 - 10 = 83.4px.
-- Group "Heavy Industrial Mining" (23 chars * 6.6 = 151.8px) must truncate within 83.4px.
itemDescriptions["badge_trunc"] = {
    name = "Ore Stripper",
    group = "Heavy Industrial Mining",
    badge = "LARGE UTILITY SLOT",
    stats = {},
    massText = "5 t",
    priceText = "100 cr",
    origin = "Core",
    style = DEFAULT_STYLE,
}
renderTooltipFor("badge_trunc")
local badgeBudget = HEAD_W - measureText("RobotoMedium", 12, "LARGE UTILITY SLOT") - COLUMN_GAP
local groupEntry = drawnTexts[2] -- [1]=name, [2]=group, [3]=badge; the tier tag is drawn last
check(groupEntry ~= nil and colorEq(groupEntry.color, LABEL_COL), "group text captured at expected header slot")
if groupEntry then
    local groupW = measureText("Roboto", 12, groupEntry.text)
    check(groupW <= badgeBudget + 1e-6, "truncated group width fits beside 12px badge")
    check(groupEntry.text:sub(-3) == "…", "long group truncates with ellipsis")
end

-- Extreme badge wider than HEAD_W (223px): 35 chars * 7.2 = 252px -> HEAD_W - badgeW - 10 < 0
itemDescriptions["extreme_badge"] = {
    name = "Prototype",
    group = "Experimental Module",
    badge = "ULTRA_LONG_EXPERIMENTAL_CAPITAL_BADGE",
    stats = {},
    massText = "1 t",
    priceText = "10 cr",
    origin = "Lab",
    style = DEFAULT_STYLE,
}
renderTooltipFor("extreme_badge")
local extremeGroup = drawnTexts[2]
check(extremeGroup ~= nil and extremeGroup.text == "",
    "extreme badge safely truncates non-empty group to empty string without negative-width error")

itemDescriptions["extreme_badge_empty_group"] = {
    name = "Prototype",
    group = "",
    badge = "ULTRA_LONG_EXPERIMENTAL_CAPITAL_BADGE",
    stats = {},
    massText = "1 t",
    priceText = "10 cr",
    origin = "Lab",
    style = DEFAULT_STYLE,
}
renderTooltipFor("extreme_badge_empty_group")
local extremeEmptyGroup = drawnTexts[2]
check(extremeEmptyGroup ~= nil and extremeEmptyGroup.text == "",
    "extreme badge leaves empty group empty instead of emitting stray ellipsis")

-- Tier tag: "T<n>" with no shape, drawn last on the card's corner; the old
-- pill label is gone
itemDescriptions["tier_tag"] = {
    name = "Starbolt Turret Mk II",
    group = "Module",
    badge = "Small · Module",
    stats = {},
    massText = "1 t",
    priceText = "10 cr",
    origin = "Lab",
    style = {
        tier = 4,
        label = "T4 MK II ★",
        color = DEFAULT_STYLE.color,
        bg = DEFAULT_STYLE.bg,
        border = DEFAULT_STYLE.border,
        headerTint = DEFAULT_STYLE.headerTint,
    },
}
renderTooltipFor("tier_tag")
local tagEntry = drawnTexts[4]
check(tagEntry ~= nil and tagEntry.text == "T4", "tier tag reads T4 with no shape")
local pillDrawn = false
for _, entry in ipairs(drawnTexts) do
    if entry.text == "T4 MK II ★" then pillDrawn = true end
end
check(not pillDrawn, "tier pill label is no longer drawn")
check(drawnTexts[1] ~= nil and drawnTexts[1].text == "Starbolt Turret Mk II",
    "name fits beside the tier tag")

-- ============================================================================
-- 3. Inline vs stacked stat transitions at 12px boundary
-- ============================================================================
-- INNER_W = 270, COLUMN_GAP = 10, label "Threshold" = 9*6.6 = 59.4 (< 60).
-- Inline requires valueW + 10 + 59.4 <= 270 => valueW <= 200.6.
-- 29-char value: at 11px = 191.4 (would have been inline!), at 12px = 208.8 (must stack!).
-- 20-char value: at 12px = 144.0 (stays inline).
local boundaryStatVal = "12345678901234567890123456789" -- 29 chars
local shortStatVal = "12345678901234567890" -- 20 chars
itemDescriptions["stat_transition"] = {
    name = "Stat Check",
    group = "Module",
    stats = {
        { label = "Short", value = shortStatVal },
        { label = "Threshold", value = boundaryStatVal },
    },
    massText = "2 t",
    priceText = "500 cr",
    origin = "Dock",
    style = DEFAULT_STYLE,
}
renderTooltipFor("stat_transition")
local shortStatDraw = findDrawn(shortStatVal)
local stackedStatDraw = findDrawn(boundaryStatVal)
check(shortStatDraw ~= nil and shortStatDraw.container == "stack",
    "short stat value renders inline in stack container")
check(stackedStatDraw ~= nil and stackedStatDraw.container == "vertical",
    "29-char stat value stacks into vertical container at 12px")
if stackedStatDraw then
    check(measureText("RobotoMedium", 12, stackedStatDraw.text) <= INNER_W + 1e-6,
        "stacked stat value fits within INNER_W at 12px")
end

-- ============================================================================
-- 4. Ability line wrapping within INNER_W - 14 (256px) at 12px
-- ============================================================================
-- 38-char line would have fit at 11px (250.8 <= 256) but overflows at 12px (273.6 > 256).
itemDescriptions["ability_wrap"] = {
    name = "Flux Projector",
    group = "Utility",
    stats = {},
    ability = "Activates a synchronized plasma field around allied frigates, restoring shield resonance and suppressing incoming missile lock-ons for twelve seconds.",
    massText = "4 t",
    priceText = "9,000 cr",
    origin = "Relay",
    style = DEFAULT_STYLE,
}
renderTooltipFor("ability_wrap")
---@type DrawnTextLog[]
local abilityLines = {}
for _, entry in ipairs(drawnTexts) do
    if colorEq(entry.color, ABIL_TEXT_COLOR) then
        abilityLines[#abilityLines + 1] = entry
    end
end
check(#abilityLines == 3, "long ability wraps and caps at ABIL_MAX_LINES (3), got " .. tostring(#abilityLines))
for i, entry in ipairs(abilityLines) do
    local w = measureText("RobotoMedium", 12, entry.text)
    check(entry.fontSize == 12 and entry.fontName == "RobotoMedium",
        "ability line " .. tostring(i) .. " rendered at ABIL_FONT 12px")
    check(w <= (INNER_W - 14) + 1e-6,
        string.format("ability line %d width (%.1f) fits within INNER_W - 14 (%d)", i, w, INNER_W - 14))
end
if #abilityLines == 3 then
    check(abilityLines[3].text:sub(-3) == "…", "truncated 3rd ability line ends with ellipsis")
end

-- ============================================================================
-- 5. Inline vs stacked footer transitions at 12px boundary
-- ============================================================================
-- Footer inline requires rightW + 10 + 60 <= 270 => rightW <= 200.
-- "123,456.7 t · 9,876,543,210 cr" is 30 chars:
--   at 10px = 180.0 (would have stayed inline!), at 12px = 216.0 (must stack!).
itemDescriptions["footer_inline"] = {
    name = "Small Crate",
    group = "Cargo",
    stats = {},
    massText = "10 t",
    priceText = "2,500 cr",
    origin = "Vespera Prime",
    style = DEFAULT_STYLE,
}
renderTooltipFor("footer_inline")
local inlineOrigin = findDrawn("Vespera Prime")
local inlineFooterRight = findDrawn("10 t · 2,500 cr")
check(inlineOrigin ~= nil and inlineOrigin.container == "stack" and colorEq(inlineOrigin.color, FOOTER_COL),
    "short footer origin renders inline in stack container")
check(inlineFooterRight ~= nil and inlineFooterRight.container == "stack" and colorEq(inlineFooterRight.color, VALUE_COL),
    "short footerRight renders inline in stack container")

itemDescriptions["footer_stacked"] = {
    name = "Capital Hull",
    group = "Capital Ship",
    stats = {},
    massText = "123,456.7 t",
    priceText = "9,876,543,210 cr",
    origin = "Outer Rim Sovereign Shipyard",
    style = DEFAULT_STYLE,
}
renderTooltipFor("footer_stacked")
local stackedOrigin = findDrawn("Outer Rim Sovereign Shipyard")
local stackedFooterRight = findDrawn("123,456.7 t · 9,876,543,210 cr")
check(stackedOrigin ~= nil and stackedOrigin.container == "vertical" and stackedOrigin.fontSize == 12,
    "long footer origin stacks into vertical container at 12px")
check(stackedFooterRight ~= nil and stackedFooterRight.container == "vertical" and stackedFooterRight.fontSize == 12,
    "30-char footerRight stacks into vertical container at 12px")
if stackedOrigin and stackedFooterRight then
    check(measureText("RobotoMedium", 12, stackedOrigin.text) <= INNER_W + 1e-6,
        "stacked footer origin fits within INNER_W at 12px")
    check(measureText("RobotoMedium", 12, stackedFooterRight.text) <= INNER_W + 1e-6,
        "stacked footerRight fits within INNER_W at 12px")
end

-- ============================================================================
-- 6. Bottom-edge y clamping uses 12px card height calculation
-- ============================================================================
itemDescriptions["clamp_item"] = {
    name = "Siege Torpedo Bay",
    group = "Ordnance",
    badge = "HEAVY",
    stats = {
        { label = "Damage", value = "480" },
        { label = "Threshold", value = boundaryStatVal }, -- stacked
    },
    ability = "Launches a three-salvo barrage of armored torpedoes with proximity fuses and EMP warheads.",
    description = "Heavy siege launcher built for station assaults.",
    massText = "123,456.7 t",
    priceText = "9,876,543,210 cr", -- stacked footer
    origin = "Outer Rim Sovereign Shipyard",
    style = DEFAULT_STYLE,
}

-- Test at 1080p, hudScale = 1.0 (s = 1.0), cursor near bottom edge
windowSize = { x = 1920, y = 1080 }
hudScale = 1.0
mousePos = { x = 400, y = 1060 }
renderTooltipFor("clamp_item")

local clampAbilityLines = 0
local clampDescLines = 0
local DESC_COL = Color(0.76, 0.79, 0.82, 1.00)
for _, entry in ipairs(drawnTexts) do
    if colorEq(entry.color, ABIL_TEXT_COLOR) then
        clampAbilityLines = clampAbilityLines + 1
    elseif colorEq(entry.color, DESC_COL) then
        clampDescLines = clampDescLines + 1
    end
end

local expectedH = expectedUnscaledHeight({
    statRows = { { stacked = false }, { stacked = true } },
    abilityLines = clampAbilityLines,
    descLines = clampDescLines,
    footerStacked = true,
})
local margin = 8
check(layerPos ~= nil and layerScale ~= nil, "clamp_item sets layerPos and layerScale")
if layerPos and layerScale then
    checkNear(layerScale, 1.0, 1e-6, "1080p scale is 1.0")
    local expectedY = windowSize.y - expectedH * layerScale - margin
    checkNear(layerPos.y, expectedY, 1e-4, "bottom-edge y clamp matches 12px unscaled card height")
    check(layerPos.y + expectedH * layerScale <= windowSize.y - margin + 1e-6,
        "clamped tooltip bottom edge stays inside viewport margin")
end

-- Test at 1440p with hudScale = 1.1 (EdgeStyle.hudScale = min(1.3, 1440/1080) * 1.1 = 1.3 * 1.1 = 1.43)
windowSize = { x = 2560, y = 1440 }
hudScale = 1.1
mousePos = { x = 2500, y = 1420 }
renderTooltipFor("clamp_item")
if layerPos and layerScale then
    local expectedScale = 1.3 * 1.1
    checkNear(layerScale, expectedScale, 1e-6, "1440p + 1.1 hudScale computes expected scale")
    local expectedY = windowSize.y - expectedH * expectedScale - margin
    checkNear(layerPos.y, expectedY, 1e-4, "scaled bottom-edge y clamp matches 12px card height")
    local expectedX = mousePos.x - CARD_W * expectedScale - 12
    checkNear(layerPos.x, expectedX, 1e-4, "right-edge x flips to left of cursor")
end

-- An item as a card on a page: its attributes without the description, a
-- count when there is more than one, and its state along the bottom
do
    itemDescriptions["card_item"] = {
        name = "Card Gun", group = "Weapon", badge = "Mid · Weapon",
        stats = { { label = "DPS", value = "72.0" }, { label = "Range", value = "60 km" } },
        description = "Words for the tooltip only.",
        massText = "1 t", priceText = "10 cr", origin = "Market", style = DEFAULT_STYLE,
    }
    ---@param count integer
    ---@param height number
    local function card(count, height)
        resetCapture()
        ItemTooltip.card("card_item", {
            scale = 1, width = 264, height = height, fill = VALUE_COL, border = VALUE_COL, count = count,
            band = { label = "Fitted now", fill = VALUE_COL, ink = LABEL_COL },
        })
    end
    card(1, 260)
    check(findDrawn("Card Gun") ~= nil and findDrawn("DPS") ~= nil and findDrawn("60 km") ~= nil, "card shows the name and attributes")
    check(findDrawn("Fitted now") ~= nil, "card shows its state")
    check(findDrawn("Words for the tooltip only.") == nil and findDrawn("×1") == nil, "card leaves out the description and a count of one")
    card(3, 260)
    check(findDrawn("×3") ~= nil, "card counts more than one")
    card(1, 125)
    check(findDrawn("DPS") ~= nil and findDrawn("Range") == nil, "a short card leaves out what doesn't fit")
end

if failed > 0 then
    io.stderr:write(string.format("\ntest-item-tooltip: %d passed, %d FAILED\n", passed, failed))
    os.exit(1)
end

print(string.format("test-item-tooltip: %d passed, 0 failed", passed))
