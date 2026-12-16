--- Subtle, restrained UI feedback ("juice") for station & gameplay actions:
---   * Hairline confirmation frame pulse at the cursor on click
---   * Rising, fading floating delta / status tags near the cursor
---   * Sleek top-center milestone toast banner (contracts, bounties, crafting)
---   * Smooth ticking wallet counter with fading +/- credit delta tint
---
--- Rendered via `UIJuice.renderOverlay()` in Station.lua and InGame.lua.

---@class UIJuicePulse
---@field x number
---@field y number
---@field t number
---@field duration number
---@field color number[]
---@field startW number
---@field startH number
---@field endW number
---@field endH number

---@class UIJuiceFloat
---@field x number
---@field y number
---@field text string
---@field t number
---@field duration number
---@field color number[]

---@class UIJuiceBanner
---@field kicker string
---@field detail string
---@field t number
---@field duration number
---@field color number[]
---@field dismissed boolean|nil clicked away

---@class UIJuice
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

---@type UIJuicePulse[]
local pulses = {}
---@type UIJuiceFloat[]
local floats = {}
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

local function resolveColor(kindOrRgb)
    if type(kindOrRgb) == "string" then
        return UIJuice.COLORS[kindOrRgb] or UIJuice.COLORS.craft
    end
    if type(kindOrRgb) == "table" then
        return kindOrRgb
    end
    return UIJuice.COLORS.craft
end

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

--- Spawn a restrained expanding hairline confirmation frame at the cursor.
---@param kindOrRgb string|number[]|nil
---@param opts table|nil { x, y, duration, endW, endH }
function UIJuice.pulse(kindOrRgb, opts)
    opts = opts or {}
    local mp = Input:mouse():position()
    local x = opts.x or (mp and mp.x) or (Window:width() * 0.5)
    local y = opts.y or (mp and mp.y) or (Window:height() * 0.5)
    if #pulses >= 8 then table.remove(pulses, 1) end
    pulses[#pulses + 1] = {
        x = x,
        y = y,
        t = 0,
        duration = opts.duration or 0.40,
        color = resolveColor(kindOrRgb),
        startW = opts.startW or 20,
        startH = opts.startH or 16,
        endW = opts.endW or 86,
        endH = opts.endH or 50,
    }
end

--- Spawn a floating, fading feedback pill near the cursor.
---@param text string
---@param kindOrRgb string|number[]|nil
---@param opts table|nil { x, y, duration }
function UIJuice.float(text, kindOrRgb, opts)
    if not text or text == "" then return end
    opts = opts or {}
    local mp = Input:mouse():position()
    local x = opts.x or (mp and mp.x) or (Window:width() * 0.5)
    local y = (opts.y or (mp and mp.y) or (Window:height() * 0.5)) - 16
    -- Nudge slightly if another recent float is right on top of this spot
    for _, f in ipairs(floats) do
        if f.t < 0.35 and math.abs(f.x - x) < 40 and math.abs(f.y - y) < 22 then
            y = y - 24
        end
    end
    if #floats >= 6 then table.remove(floats, 1) end
    floats[#floats + 1] = {
        x = x,
        y = y,
        text = text,
        t = 0,
        duration = opts.duration or 1.15,
        color = resolveColor(kindOrRgb),
    }
end

--- Show a sleek top-center milestone banner that slides in, holds, and fades
--- out. One shows at a time: while one is up, the next waits its turn.
---@param kicker string
---@param detail string|nil
---@param kindOrRgb string|number[]|nil
---@param duration number|nil seconds on screen (default 2.2)
function UIJuice.banner(kicker, detail, kindOrRgb, duration)
    if not kicker or kicker == "" then return end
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
    local lines, line = {}, ""
    for word in text:gmatch("%S+") do
        local try = line == "" and word or (line .. " " .. word)
        if line ~= "" and font:getSize(try).z > maxW then
            lines[#lines + 1] = line
            line = word
        else
            line = try
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    return lines
end

--- Trigger a coordinated pulse + floating tag + optional milestone banner.
---@param kind string "sell"|"buy"|"craft"|"contract"|"bounty"|"research"|"error"
---@param floatText string|nil
---@param bannerKicker string|nil
---@param bannerDetail string|nil
function UIJuice.action(kind, floatText, bannerKicker, bannerDetail)
    local col = resolveColor(kind)
    UIJuice.pulse(col)
    -- Money shows on the credits figure (it rolls to the new total), not
    -- in a tag floating off the cursor
    if floatText and not floatText:match("^[+-]%d") then UIJuice.float(floatText, col) end
    if bannerKicker then UIJuice.banner(bannerKicker, bannerDetail, col) end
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
            deltaColor = Color(c[1], c[2], c[3], fade * 0.92)
        end
    end

    return math.floor(walletState.displayed + 0.5), tint, deltaText, deltaColor
end

--- Render all active UI juice overlays in window-pixel coordinates.
function UIJuice.renderOverlay()
    local dt = stepDt()
    if not activeBanner and #queuedBanners > 0 then
        activeBanner = table.remove(queuedBanners, 1)
    end
    if #pulses == 0 and #floats == 0 and not activeBanner then return end

    local win = Window:size()
    local winW, winH = win.x, win.y
    local s = math.max(0.75, math.min(1.25, winH / 1080)) * (GameState and GameState.ui and GameState.ui.hudScale or 1)

    -- 1. Expanding hairline frame pulses
    for i = #pulses, 1, -1 do
        local p = pulses[i]
        p.t = p.t + dt
        if p.t >= p.duration then
            table.remove(pulses, i)
        else
            local u = p.t / p.duration
            local e = easeOutCubic(u)
            local alpha = (1 - u) * (1 - u)
            local w = (p.startW + (p.endW - p.startW) * e) * s
            local h = (p.startH + (p.endH - p.startH) * e) * s
            local x = math.floor(p.x - w * 0.5 + 0.5)
            local y = math.floor(p.y - h * 0.5 + 0.5)
            local c = p.color
            Gui:beginLayerAtPos(Vec2f(x, y))
            Gui:beginStackContainer()
            Gui:setFixedSize(w, h)
            Gui:setBackgroundColor(Color(c[1], c[2], c[3], alpha * 0.08))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(Color(c[1], c[2], c[3], alpha * 0.78))
            Gui:endContainer()
            Gui:endLayer()
        end
    end

    -- 2. Rising floating feedback pills
    local floatFont = Cache.Font("FiraMonoMedium", math.max(11, math.floor(12 * s + 0.5)))
    for i = #floats, 1, -1 do
        local f = floats[i]
        f.t = f.t + dt
        if f.t >= f.duration then
            table.remove(floats, i)
        else
            local u = f.t / f.duration
            local e = easeOutCubic(u)
            local fadeIn = math.min(1, f.t / 0.08)
            local fadeOut = u > 0.55 and (1 - (u - 0.55) / 0.45) or 1
            local alpha = math.max(0, math.min(1, fadeIn * fadeOut))
            local textW = floatFont:getSize(f.text).z
            local pillW = textW + 18 * s
            local pillH = 24 * s
            local x = math.max(12, math.min(winW - pillW - 12, f.x - pillW * 0.5))
            local y = math.max(12, f.y - e * 38 * s - pillH * 0.5)
            local c = f.color

            Gui:beginLayerAtPos(Vec2f(x, y))
            Gui:beginHorizontalContainer()
            Gui:setBackgroundColor(Color(0.03, 0.04, 0.055, 0.90 * alpha))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(Color(c[1], c[2], c[3], 0.45 * alpha))

            Gui:beginStackContainer()
            Gui:setFixedSize(math.max(2, math.floor(2 * s + 0.5)), pillH)
            Gui:setBackgroundColor(Color(c[1], c[2], c[3], 0.95 * alpha))
            Gui:endContainer()

            Gui:beginStackContainer()
            Gui:setFixedHeight(pillH)
            Gui:setPadding(math.floor(8 * s + 0.5), 0)
            Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:text(f.text, floatFont, Color(c[1], c[2], c[3], alpha))
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:endContainer()

            Gui:endContainer()
            Gui:endLayer()
        end
    end

    -- 3. Top-center milestone action banner
    if activeBanner then
        local b = activeBanner
        b.t = b.t + dt
        if b.t >= b.duration or b.dismissed then
            activeBanner = table.remove(queuedBanners, 1)
        else
            local u = b.t / b.duration
            local slideIn = easeOutCubic(math.min(1, b.t / 0.18))
            local fadeIn = math.min(1, b.t / 0.14)
            local fadeOut = u > 0.78 and (1 - (u - 0.78) / 0.22) or 1
            local alpha = math.max(0, math.min(1, fadeIn * fadeOut))
            local c = b.color

            local kickFont = Cache.Font("RobotoMedium", math.max(10, math.floor(11 * s + 0.5)))
            local detFont = Cache.Font("Roboto", math.max(12, math.floor(13 * s + 0.5)))
            local maxTextW = 560 * s
            local kw = kickFont:getSize(b.kicker).z
            local lines = b.detail ~= "" and wrapLines(detFont, b.detail, maxTextW) or {}
            local dw = 0
            for _, line in ipairs(lines) do dw = math.max(dw, detFont:getSize(line).z) end
            local innerW = math.max(220 * s, math.min(maxTextW + 32 * s, math.max(kw, dw) + 32 * s))
            local barH = (32 + 17 * #lines) * s
            local x = math.floor((winW - innerW) * 0.5 + 0.5)
            local y = math.floor((144 - (1 - slideIn) * 12) * s + 0.5)

            Gui:beginLayerAtPos(Vec2f(x, y))
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(innerW)
            -- A click clears it
            if Gui:isMouseOver(FocusType.Mouse) and Input:mouse():isPressed(MouseControl.Left) then
                b.dismissed = true
            end
            Gui:setBackgroundColor(Color(0.035, 0.048, 0.065, 0.94 * alpha))
            Gui:setBorderWidth(1)
            Gui:setBorderColor(Color(c[1], c[2], c[3], 0.36 * alpha))

            Gui:beginHorizontalContainer()
            Gui:setFixedWidth(innerW)

            -- Left accent stripe
            Gui:beginStackContainer()
            Gui:setFixedSize(math.max(3, math.floor(3 * s + 0.5)), barH)
            Gui:setBackgroundColor(Color(c[1], c[2], c[3], 0.95 * alpha))
            Gui:endContainer()

            Gui:beginVerticalContainer()
            Gui:setFixedWidth(innerW - math.max(3, math.floor(3 * s + 0.5)))
            Gui:setFixedHeight(barH)
            Gui:setPadding(math.floor(14 * s + 0.5), math.floor(6 * s + 0.5))
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(math.floor(2 * s + 0.5))
            Gui:text(b.kicker, kickFont, Color(c[1], c[2], c[3], 0.95 * alpha))
            for _, line in ipairs(lines) do
                Gui:text(line, detFont, Color(0.89, 0.91, 0.93, 0.92 * alpha))
            end
            Gui:endContainer()

            Gui:endContainer()

            -- Thin decay progress hairline along the bottom
            local remFrac = math.max(0, 1 - u)
            local progW = math.floor(innerW * remFrac + 0.5)
            if progW > 0 then
                Gui:beginStackContainer()
                Gui:setFixedSize(progW, math.max(1, math.floor(2 * s + 0.5)))
                Gui:setBackgroundColor(Color(c[1], c[2], c[3], 0.55 * alpha))
                Gui:endContainer()
            end

            Gui:endContainer()
            Gui:endLayer()
        end
    end
end

return UIJuice
