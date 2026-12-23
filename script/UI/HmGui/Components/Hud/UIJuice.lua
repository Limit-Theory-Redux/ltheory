--- What the player gets, shown with some weight:
---   * The gain feed: a card for each thing gained (goods bought, credits from
---     a sale, a contract paid, a schematic unlocked), stacked at the right
---     of the screen. It slides in with a sheen across it, its figure counts
---     up, and the same gain again adds to its card (the figure rolls on, the
---     card flashes) rather than stacking a new one. Cards drift up as newer
---     ones come in and fade out after a few seconds.
---   * A top-centre banner for milestones (a contract signed, a bounty taken).
---   * The wallet's total rolling to its new value, its change tinted.
---
--- Rendered via `UIJuice.renderOverlay()` in Station.lua and InGame.lua.

---@class (exact) UIJuiceGain
---@field key string what merges into it
---@field kind string
---@field color number[]
---@field note string the small line over the figure ("PURCHASED")
---@field label string what it is ("Iron Ore")
---@field title string|nil the figure when there is no amount
---@field amount number|nil
---@field unit string|nil after the amount ("cr")
---@field from number the figure the count-up started from
---@field countT number seconds into the count-up
---@field t number seconds on screen
---@field life number seconds left to hold before fading
---@field flash number seconds since it last gained (the flash and the sheen)
---@field y number|nil its place on screen, easing to its slot

---@class (exact) UIJuiceBanner
---@field kicker string
---@field detail string
---@field t number
---@field duration number
---@field color number[]
---@field dismissed boolean|nil clicked away
---@field count integer|nil how many times it came (the same again stacks onto it)

local UIMouse = require("Input.UIMouse")
local Sfx = require("Shared.Audio.Sfx")
local E = require("UI.HmGui.Styles.EdgeStyle")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")

---@class (exact) UIJuice
---@field COLORS table<string, number[]>
---@field gain fun(kind: string, opts: { key: string|nil, amount: number|nil, unit: string|nil, title: string|nil, label: string|nil, note: string|nil })
---@field banner fun(kicker: string, detail?: string|nil, kindOrRgb?: string|ColorLike|nil, duration?: number|nil)
---@field walletDisplay fun(actual: number): integer, Color|nil, string|nil, Color|nil
---@field renderGains fun(dt: number, s: number, winW: number, winH: number)
---@field renderBanners fun(dt: number, s: number, winW: number)
---@field renderOverlay fun()
local UIJuice = {}

UIJuice.COLORS = {
    sell     = { 0.48, 0.85, 0.55 }, -- mint green
    buy      = { 0.94, 0.54, 0.29 }, -- warm coral
    craft    = { 0.25, 0.82, 0.75 }, -- edge teal
    contract = { 0.52, 0.86, 0.84 }, -- soft cyan
    bounty   = { 0.95, 0.79, 0.30 }, -- bounty gold
    research = { 0.66, 0.61, 0.96 }, -- violet-cyan
    error    = { 0.94, 0.42, 0.32 }, -- muted red-coral
}

---@type UIJuiceGain[]
local gains = {} -- oldest first
local MAX_GAINS = 5
local GAIN_HOLD = 2.8   -- seconds a card stays after its last gain
local GAIN_FADE = 0.45  -- seconds it takes to go
local COUNT_TIME = 0.45 -- seconds a figure takes to count up
local CARD_W = 300      -- a card's width (before the HUD scale)
---@type UIJuiceBanner|nil
local activeBanner = nil
-- Banners waiting for the one on screen to go (a few at most: older ones
-- give way)
---@type UIJuiceBanner[]
local queuedBanners = {}
local MAX_QUEUED_BANNERS = 4

---@type TimeStamp|nil
local lastTime = nil

-- Smooth wallet ticker state
local walletState = {
    initialized = false,
    actual = 0,
    displayed = 0,
    delta = 0,
    deltaTimer = 0,
    deltaDuration = 1.6,
    --- The roll to a new total: from what showed, over `rollDuration`
    from = 0,
    rollT = 0,
    rollDuration = 0.9,
}

---@param kindOrRgb string|ColorLike|nil
---@return number[]
local function resolveColor(kindOrRgb)
    if type(kindOrRgb) == "string" then
        return UIJuice.COLORS[kindOrRgb] or UIJuice.COLORS.craft
    end
    if type(kindOrRgb) == "cdata" then
        local c = Color.from(kindOrRgb)
        return { c.r, c.g, c.b }
    end
    if type(kindOrRgb) == "table" then
        return kindOrRgb
    end
    return UIJuice.COLORS.craft
end

---@param u number
---@return number
local function easeOutCubic(u)
    local inv = 1 - math.max(0, math.min(1, u))
    return 1 - inv * inv * inv
end

local function stepDt()
    local now = TimeStamp.Now()
    local dt = lastTime and Math.Clamp(now:getDifference(lastTime), 0.001, 0.05) or 0.016
    lastTime = now
    return dt
end

--- A number with thousands separators.
---@param n number
---@return string
local function grouped(n)
    local v = tostring(math.floor(math.abs(n) + 0.5))
    return (v:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

--- Something the player gained, as a card in the gain feed. With `amount`,
--- the card shows "+amount unit" and a gain with the same `key` while it is
--- up adds to it; without, it shows `title`.
---@param kind string "buy"|"sell"|"craft"|"contract"|"bounty"|"research"
---@param opts { key: string|nil, amount: number|nil, unit: string|nil, title: string|nil, label: string|nil, note: string|nil }
function UIJuice.gain(kind, opts)
    -- Credits in: a chime
    if opts.unit == "cr" and (opts.amount or 0) > 0 then Sfx.play("ui_credits", 0.7, 0.25) end
    local key = opts.key or (kind .. ":" .. (opts.label or opts.title or ""))
    for _, g in ipairs(gains) do
        if g.key == key and g.life > 0 then
            if opts.amount and g.amount then
                g.from = g.from + (g.amount - g.from) * easeOutCubic(g.countT / COUNT_TIME)
                g.amount = g.amount + opts.amount
                g.countT = 0
            end
            g.life, g.flash = GAIN_HOLD, 0
            return
        end
    end
    if #gains >= MAX_GAINS then
        -- the oldest makes room: it goes at once
        for _, g in ipairs(gains) do
            if g.life > 0 then
                g.life = 0
                break
            end
        end
    end
    gains[#gains + 1] = {
        key = key, kind = kind, color = resolveColor(kind),
        note = opts.note or "", label = opts.label or "", title = opts.title,
        amount = opts.amount, unit = opts.unit, from = 0, countT = 0,
        t = 0, life = GAIN_HOLD, flash = 0,
    }
end

--- Show a sleek top-center milestone banner that slides in, holds, and fades
--- out. One shows at a time: while one is up, the next waits its turn.
---@param kicker string
---@param detail string|nil
---@param kindOrRgb string|ColorLike|nil
---@param duration number|nil seconds on screen (default 2.2)
function UIJuice.banner(kicker, detail, kindOrRgb, duration)
    if not kicker or kicker == "" then return end
    detail = detail or ""
    -- The same banner again: counted on the one up (kept up, from the start
    -- of its time, without sliding in again) or the one waiting
    if activeBanner and not activeBanner.dismissed and activeBanner.t < activeBanner.duration
        and activeBanner.kicker == kicker and activeBanner.detail == detail then
        activeBanner.count = (activeBanner.count or 1) + 1
        activeBanner.t = math.min(activeBanner.t, 0.2)
        return
    end
    for _, queued in ipairs(queuedBanners) do
        if queued.kicker == kicker and queued.detail == detail then
            queued.count = (queued.count or 1) + 1
            return
        end
    end
    ---@type UIJuiceBanner
    local banner = {
        kicker = kicker,
        detail = detail or "",
        t = 0,
        duration = duration or 2.2,
        color = resolveColor(kindOrRgb),
    }
    if activeBanner and not activeBanner.dismissed and activeBanner.t < activeBanner.duration then
        queuedBanners[#queuedBanners + 1] = banner
        while #queuedBanners > MAX_QUEUED_BANNERS do table.remove(queuedBanners, 1) end
    else
        activeBanner = banner
    end
end

--- A text broken into lines no wider than `maxW` in `font`.
---@param font Font
---@param text string
---@param maxW number
---@return string[]
local function wrapLines(font, text, maxW)
    ---@type string[]
    local lines = {}
    local cur = { line = "" }
    for word in text:gmatch("%S+") do
        local try = cur.line == "" and word or (cur.line .. " " .. word)
        if cur.line ~= "" and font:getSize(try).z > maxW then
            lines[#lines + 1] = cur.line
            cur.line = word
        else
            cur.line = try
        end
    end
    if cur.line ~= "" then lines[#lines + 1] = cur.line end
    return lines
end

--- Smoothly animate a displayed wallet total toward `actual` credits.
--- Returns displayed integer credits, optional text tint Color, optional delta
--- string (e.g. "+12,450 cr"), and optional delta Color.
---@param actual number
---@return integer displayed, Color|nil tint, string|nil deltaText, Color|nil deltaColor
function UIJuice.walletDisplay(actual)
    actual = math.floor((actual or 0) + 0.5)
    if not walletState.initialized then
        walletState.initialized = true
        walletState.actual = actual
        walletState.displayed = actual
        walletState.rollT = walletState.rollDuration
        return actual, nil, nil, nil
    end

    if actual ~= walletState.actual then
        local diff = actual - walletState.actual
        if walletState.deltaTimer > 0 and ((diff > 0) == (walletState.delta > 0)) then
            walletState.delta = walletState.delta + diff
        else
            walletState.delta = diff
        end
        walletState.actual = actual
        walletState.deltaTimer = walletState.deltaDuration
        -- Roll from what shows now to the new total
        walletState.from = walletState.displayed
        walletState.rollT = 0
    end

    local dt = lastTime and Math.Clamp(TimeStamp.Now():getDifference(lastTime), 0.001, 0.05) or 0.016
    if walletState.rollT < walletState.rollDuration then
        walletState.rollT = math.min(walletState.rollDuration, walletState.rollT + dt)
        local u = easeOutCubic(walletState.rollT / walletState.rollDuration)
        walletState.displayed = walletState.from + (walletState.actual - walletState.from) * u
    else
        walletState.displayed = walletState.actual
    end

    local tint, deltaText, deltaColor = nil, nil, nil
    if walletState.deltaTimer > 0 then
        walletState.deltaTimer = math.max(0, walletState.deltaTimer - dt)
        local u = walletState.deltaTimer / walletState.deltaDuration
        local fade = math.min(1, u * 2.2)
        local c = walletState.delta >= 0 and UIJuice.COLORS.sell or UIJuice.COLORS.buy
        -- Subtle tint on the main credits figure while actively ticking
        local tintAmt = math.min(1, u * 1.6) * 0.65
        if tintAmt > 0.02 then
            local baseR, baseG, baseB = 0.89, 0.91, 0.93
            tint = Color(
                baseR + (c[1] - baseR) * tintAmt,
                baseG + (c[2] - baseG) * tintAmt,
                baseB + (c[3] - baseB) * tintAmt,
                1.0
            )
        end
        if fade > 0.02 and walletState.delta ~= 0 then
            local absVal = math.abs(math.floor(walletState.delta + 0.5))
            local s = tostring(absVal):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
            deltaText = (walletState.delta > 0 and "+" or "-") .. s .. " cr"
            deltaColor = E.rgb(c, fade * 0.92)
        end
    end

    return math.floor(walletState.displayed + 0.5), tint, deltaText, deltaColor
end

--- The gain feed: cards stacked up from a little below the middle of the
--- screen's right side, newest at the bottom.
---@param dt number
---@param s number scale
---@param winW number
---@param winH number
function UIJuice.renderGains(dt, s, winW, winH)
    local notePx = math.max(11, math.floor(12 * s + 0.5))
    local figurePx = math.max(14, math.floor(21 * s + 0.5))
    local labelPx = math.max(11, math.floor(13 * s + 0.5))
    local noteFont = require("Render.Cache").Font("RobotoMedium", notePx) --[[@as Font]]
    local figureFont = require("Render.Cache").Font("RobotoMedium", figurePx) --[[@as Font]]
    local labelFont = require("Render.Cache").Font("Roboto", labelPx) --[[@as Font]]
    local stripe = math.max(2, math.floor(3 * s + 0.5))
    local pad = math.floor(16 * s + 0.5)
    local padY = math.floor(9 * s + 0.5)
    local rowSpacing = math.floor(1 * s + 0.5)
    local borderW = 1
    local minCardH = math.ceil(notePx * 1.25) + math.ceil(math.max(figurePx, labelPx) * 1.25)
        + 2 * padY + rowSpacing + 2 * borderW
    local cardH = math.max(math.floor(58 * s + 0.5), minCardH)
    local gap, right = math.floor(8 * s + 0.5), math.floor(28 * s + 0.5)
    local defaultBottom = math.floor(winH * 0.78)
    local reservedTop = HudLanes.bottomRightTop()
    local bottom = reservedTop
        and math.min(defaultBottom, math.floor(reservedTop - HudLanes.toWindowPx(12, s) + 0.5))
        or defaultBottom
    local ceilingBottom = HudLanes.topRightBottom()
    local minTop = ceilingBottom
        and math.floor(ceilingBottom + HudLanes.toWindowPx(10, s) + 0.5)
        or math.floor(HudLanes.toWindowPx(16, s) + 0.5)
    bottom = math.max(cardH + math.floor(HudLanes.toWindowPx(16, s) + 0.5), bottom)

    -- Age them; the gone leave
    for i = #gains, 1, -1 do
        local g = gains[i]
        g.t, g.flash = g.t + dt, g.flash + dt
        g.countT = math.min(COUNT_TIME, g.countT + dt)
        g.life = g.life - dt
        if g.life <= -GAIN_FADE then table.remove(gains, i) end
    end

    local slot = 0
    for i = #gains, 1, -1 do
        local g = gains[i]
        local c = g.color
        -- Its slot from the bottom; it eases there (cards drift up as new ones come)
        local targetY = bottom - (slot + 1) * cardH - slot * gap
        slot = slot + 1
        g.y = g.y and (g.y + (targetY - g.y) * math.min(1, dt * 12)) or targetY

        local enter = easeOutCubic(math.min(1, g.t / 0.32))
        local leave = g.life < 0 and math.min(1, -g.life / GAIN_FADE) or 0
        local alpha = math.min(1, g.t / 0.16) * (1 - leave)
        if alpha > 0.01 and targetY >= minTop then
            ---@type string
            local figure
            if g.amount then
                local shown = g.from + (g.amount - g.from) * easeOutCubic(g.countT / COUNT_TIME)
                figure = (g.amount >= 0 and "+" or "-") .. grouped(shown) .. (g.unit and (" " .. g.unit) or "")
            else
                figure = g.title or g.label
            end
            local rawLabel = (g.amount or g.title) and g.label or ""
            -- One width for every card, so they line up as a column
            local w = math.floor(CARD_W * s + 0.5)
            local room = w - stripe - 2 * pad - figureFont:getSize(figure).z - 10 * s
            local label = rawLabel ~= "" and E.truncate(rawLabel, labelFont, room) or ""
            local x = math.floor(winW - right - w + (1 - enter) * 48 * s + leave * 24 * s + 0.5)
            local y = math.floor(g.y + 0.5)
            -- Freshly gained: the card and its stripe lit, fading over a third of a second
            local lit = math.max(0, 1 - g.flash / 0.35)

            Gui:beginLayerAtPos(Vec2f(x, y))
            Gui:beginStackContainer()
            Gui:setFixedSize(w, cardH)
            Gui:setClipping(true)
            -- A click clears it
            if Gui:isMouseOver(FocusType.Mouse) then
                UIMouse.claim()
                if g.life > 0 and Input:mouse():isPressed(MouseControl.Left) then g.life = 0 end
            end
            Gui:setBackgroundColor(Color(0.025 + c[1] * 0.06 * lit, 0.035 + c[2] * 0.06 * lit, 0.05 + c[3] * 0.06 * lit,
                0.92 * alpha))
            Gui:setBorderWidth(borderW)
            Gui:setBorderColor(E.rgb(c, (0.22 + 0.5 * lit) * alpha))

            -- A soft wash of its colour from the stripe in
            Gui:beginStackContainer()
            Gui:setFixedSize(math.floor(w * 0.45), cardH)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
            Gui:setBackgroundColor(E.rgb(c, 0.06 * alpha))
            Gui:endContainer()

            Gui:beginHorizontalContainer()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
            Gui:beginStackContainer()
            Gui:setFixedSize(stripe, cardH)
            Gui:setBackgroundColor(Color(math.min(1, c[1] + 0.3 * lit), math.min(1, c[2] + 0.3 * lit),
                math.min(1, c[3] + 0.3 * lit), alpha))
            Gui:endContainer()
            Gui:beginVerticalContainer()
            Gui:setFixedHeight(cardH)
            Gui:setPadding(pad, padY)
            Gui:setSpacing(rowSpacing)
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:text(g.note, noteFont, E.rgb(c, 0.85 * alpha))
            Gui:beginHorizontalContainer()
            Gui:setSpacing(math.floor(10 * s + 0.5))
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:text(figure, figureFont, Color(math.min(1, c[1] + 0.12), math.min(1, c[2] + 0.12),
                math.min(1, c[3] + 0.12), alpha))
            if label ~= "" then
                Gui:text(label, labelFont, E.alpha(E.color.text, 0.9 * alpha))
            end
            Gui:endContainer()
            Gui:endContainer()
            Gui:endContainer()

            -- The sheen: a pale band sweeping across as it arrives or gains again
            local sweep = g.flash / 0.55
            if sweep < 1 then
                local band = math.floor(56 * s + 0.5)
                local bx = math.floor(-band + (w + band) * easeOutCubic(sweep) + 0.5)
                local fade = (1 - sweep) * alpha
                for k, a in ipairs({ 0.03, 0.07, 0.03 }) do
                    local part = math.floor(band / 3 + 0.5)
                    local px0 = bx + (k - 1) * part
                    if px0 + part > 0 and px0 < w then
                        Gui:beginStackContainer()
                        Gui:setFixedSize(part, cardH)
                        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
                        Gui:setMarginEx(math.max(0, px0), 0, 0, 0)
                        Gui:setBackgroundColor(E.alpha(E.color.white, a * fade))
                        Gui:endContainer()
                    end
                end
            end

            Gui:endContainer()
            Gui:endLayer()
        end
    end
end

--- Render the top-center milestone banner below any reserved top-center lane.
---@param dt number
---@param s number scale
---@param winW number
function UIJuice.renderBanners(dt, s, winW)
    if not activeBanner then return end
    local b = activeBanner
    b.t = b.t + dt
    if b.t >= b.duration or b.dismissed then
        activeBanner = table.remove(queuedBanners, 1)
        return
    end
    local u = b.t / b.duration
    local slideIn = easeOutCubic(math.min(1, b.t / 0.18))
    local fadeIn = math.min(1, b.t / 0.14)
    local fadeOut = u > 0.78 and (1 - (u - 0.78) / 0.22) or 1
    local alpha = math.max(0, math.min(1, fadeIn * fadeOut))
    local c = b.color

    local kickPx = math.max(11, math.floor(12 * s + 0.5))
    local detPx = math.max(12, math.floor(13 * s + 0.5))
    local kickFont = require("Render.Cache").Font("RobotoMedium", kickPx) --[[@as Font]]
    local detFont = require("Render.Cache").Font("Roboto", detPx) --[[@as Font]]
    local maxTextW = 560 * s
    local kickText = (b.count or 1) > 1 and string.format("%s  ×%d", b.kicker, b.count) or b.kicker
    local kw = kickFont:getSize(kickText).z
    local lines = b.detail ~= "" and wrapLines(detFont, b.detail, maxTextW) or {}
    local dw = 0
    for _, line in ipairs(lines) do dw = math.max(dw, detFont:getSize(line).z) end
    local innerW = math.max(220 * s, math.min(maxTextW + 32 * s, math.max(kw, dw) + 32 * s))
    local padX = math.floor(14 * s + 0.5)
    local padY = math.floor(6 * s + 0.5)
    local lineSpacing = math.floor(2 * s + 0.5)
    local minBarH = math.ceil(kickPx * 1.25) + 2 * padY
    if #lines > 0 then
        minBarH = minBarH + #lines * math.ceil(detPx * 1.25) + #lines * lineSpacing
    end
    local barH = math.max(math.ceil((32 + 17 * #lines) * s), minBarH)
    local x = math.floor((winW - innerW) * 0.5 + 0.5)
    local defaultTop = HudLanes.toWindowPx(144, s)
    local reservedBottom = HudLanes.topCenterBottom()
    local baseTop = reservedBottom
        and math.max(defaultTop, reservedBottom + HudLanes.toWindowPx(12, s))
        or defaultTop
    local y = math.floor(baseTop - (1 - slideIn) * HudLanes.toWindowPx(12, s) + 0.5)

    Gui:beginLayerAtPos(Vec2f(x, y))
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(innerW)
    -- Claim mouse on hover; a left click clears it
    if Gui:isMouseOver(FocusType.Mouse) then
        UIMouse.claim()
        if Input:mouse():isPressed(MouseControl.Left) then
            b.dismissed = true
        end
    end
    Gui:setBackgroundColor(E.alpha(E.color.panel, 0.94 * alpha))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(E.rgb(c, 0.36 * alpha))

    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(innerW)

    -- Left accent stripe
    Gui:beginStackContainer()
    Gui:setFixedSize(math.max(3, math.floor(3 * s + 0.5)), barH)
    Gui:setBackgroundColor(E.rgb(c, 0.95 * alpha))
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(innerW - math.max(3, math.floor(3 * s + 0.5)))
    Gui:setFixedHeight(barH)
    Gui:setPadding(padX, padY)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(lineSpacing)
    Gui:text(kickText, kickFont, E.rgb(c, 0.95 * alpha))
    for _, line in ipairs(lines) do
        Gui:text(line, detFont, E.alpha(E.color.text, 0.92 * alpha))
    end
    Gui:endContainer()

    Gui:endContainer()

    -- Thin decay progress hairline along the bottom
    local remFrac = math.max(0, 1 - u)
    local progW = math.floor(innerW * remFrac + 0.5)
    if progW > 0 then
        Gui:beginStackContainer()
        Gui:setFixedSize(progW, math.max(1, math.floor(2 * s + 0.5)))
        Gui:setBackgroundColor(E.rgb(c, 0.55 * alpha))
        Gui:endContainer()
    end

    Gui:endContainer()
    Gui:endLayer()
end

--- Render all active UI juice overlays in window-pixel coordinates.
function UIJuice.renderOverlay()
    local dt = stepDt()
    if not activeBanner and #queuedBanners > 0 then
        activeBanner = table.remove(queuedBanners, 1)
    end
    if #gains == 0 and not activeBanner then return end

    local win = Window:size()
    local winW, winH = win.x, win.y
    local s = math.max(0.75, math.min(1.25, winH / 1080)) * (GameState and GameState.ui and GameState.ui.hudScale or 1)

    UIJuice.renderGains(dt, s, winW, winH)
    UIJuice.renderBanners(dt, s, winW)
end

return UIJuice
