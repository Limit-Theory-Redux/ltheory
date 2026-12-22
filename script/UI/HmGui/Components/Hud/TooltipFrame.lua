--- Stateless per-frame framing, scaling, viewport clamping, and typography
--- helpers shared by floating HUD/station tooltips (WeaponsPanel, ItemTooltip,
--- EntityTooltip).
---
--- Enforces `EdgeStyle.hudScale()`, boosted widths via `EdgeStyle.fitWidth`,
--- the 11px effective font floor via `EdgeStyle.font` / `EdgeStyle.mono`, and
--- clipped `Gui:beginLayerAtPos` card containers.

local E = require("UI.HmGui.Styles.EdgeStyle")

local TooltipFrame = {}

---@class (exact) TooltipClampOpts
---@field margin? number viewport edge margin in window px (default 8)
---@field gapX? number horizontal offset from cursor in window px (default 12)
---@field gapY? number vertical offset when `preferAbove` is true (default 12)
---@field offsetY? number vertical offset when `preferAbove` is false (default -6)
---@field preferAbove? boolean place above cursor when space allows, flipping below near top edge (default false)
---@field winW? number optional window width override (window px)
---@field winH? number optional window height override (window px)

---@class (exact) TooltipFrameOpts
---@field width number design-pixel width (at 1080p 1.0x), or already-boosted when `boosted = true`
---@field height number unscaled content height in tooltip design pixels
---@field scale? number optional precomputed HUD scale (defaults to `TooltipFrame.scale()`)
---@field layout? "vertical"|"horizontal" root container direction (default "vertical")
---@field alpha? number container alpha (default 1)
---@field bg? Color background color
---@field borderColor? Color border color
---@field borderWidth? number border width (default 1)
---@field paddingX? number horizontal padding on root container
---@field paddingY? number vertical padding on root container
---@field spacing? number child spacing on root container
---@field margin? number viewport edge margin in window px (default 8)
---@field gapX? number horizontal offset from cursor in window px (default 12)
---@field gapY? number vertical offset when `preferAbove` is true (default 12)
---@field offsetY? number vertical offset when `preferAbove` is false (default -6)
---@field preferAbove? boolean place above cursor when space allows, flipping below near top edge (default false)
---@field cursorX? number optional override cursor X in window px
---@field cursorY? number optional override cursor Y in window px
---@field winW? number optional window width override in window px
---@field winH? number optional window height override in window px
---@field boosted? boolean when true, `width` is already resolved via `TooltipFrame.fitWidth`

--- Active HUD scale factor (`EdgeStyle.hudScale()`).
---@return number
function TooltipFrame.scale()
    return E.hudScale()
end

--- Boost a tight design-pixel width so boosted minimum-size text still fits
--- cleanly at low HUD scales (`EdgeStyle.fitWidth`).
---@param designPx number
---@param scale? number
---@return number
function TooltipFrame.fitWidth(designPx, scale)
    return E.fitWidth(designPx, scale)
end

--- Roboto font backed by `EdgeStyle.font` (enforces 12px design / 11px effective floor).
---@param size number|string
---@param weight? string
---@param scale? number
---@return Font
function TooltipFrame.font(size, weight, scale)
    return E.font(size, weight, scale)
end

--- FiraMono font backed by `EdgeStyle.mono` (enforces 12px design / 11px effective floor).
---@param size number|string
---@param medium? boolean
---@param scale? number
---@return Font
function TooltipFrame.mono(size, medium, scale)
    return E.mono(size, medium, scale)
end

--- Measure unscaled text width in tooltip design pixels for `font`.
---@param font Font
---@param text string|nil
---@return number
function TooltipFrame.textWidth(font, text)
    if text == nil or text == "" then return 0 end
    return font:getSize(text).z
end

--- Line height in tooltip design pixels for `font`.
---@param font Font
---@return number
function TooltipFrame.lineHeight(font)
    return font:getLineHeight()
end

--- Compute viewport-clamped top-left coordinates (window px) for a
--- cursor-anchored tooltip of scaled size `scaledW` x `scaledH`.
---@param cursorX number
---@param cursorY number
---@param scaledW number
---@param scaledH number
---@param opts? TooltipClampOpts|TooltipFrameOpts
---@return number x, number y
function TooltipFrame.clampPosition(cursorX, cursorY, scaledW, scaledH, opts)
    local winW = (opts and opts.winW) or Window:width()
    local winH = (opts and opts.winH) or Window:height()
    local margin = (opts and opts.margin) or 8
    local gapX = (opts and opts.gapX) or 12

    local x = cursorX + gapX
    if x + scaledW > winW - margin then
        x = cursorX - scaledW - gapX
    end

    ---@type number
    local y
    if opts and opts.preferAbove then
        local gapY = opts.gapY or 12
        y = cursorY - scaledH - gapY
        if y < margin then
            y = cursorY + gapY + 2
        end
    else
        local offsetY = (opts and opts.offsetY) or -6
        y = cursorY + offsetY
        if y + scaledH > winH - margin then
            y = winH - scaledH - margin
        end
    end

    x = math.max(margin, math.min(winW - scaledW - margin, x))
    y = math.max(margin, math.min(winH - scaledH - margin, y))
    return x, y
end

--- Open a viewport-clamped, HUD-scaled, clipped floating tooltip layer and
--- root container. Returns `(scale, width)` in design pixels, or `(nil, nil)`
--- if cursor input is unavailable. Call `TooltipFrame.finish()` when done.
---@param opts TooltipFrameOpts
---@return number|nil scale, number|nil width
function TooltipFrame.begin(opts)
    local s = (opts.scale and opts.scale > 0) and opts.scale or TooltipFrame.scale()
    local cx, cy = opts.cursorX, opts.cursorY
    if cx == nil or cy == nil then
        local mouse = Input and Input:mouse()
        if not mouse then return nil, nil end
        local pos = mouse:position()
        cx = cx or pos.x
        cy = cy or pos.y
    end

    local w = opts.boosted and opts.width or TooltipFrame.fitWidth(opts.width, s)
    local scaledW = w * s
    local scaledH = opts.height * s
    local x, y = TooltipFrame.clampPosition(cx, cy, scaledW, scaledH, opts)

    Gui:beginLayerAtPos(Vec2f(x, y))
    if opts.layout == "horizontal" then
        Gui:beginHorizontalContainer()
    else
        Gui:beginVerticalContainer()
    end
    if opts.alpha ~= nil then
        Gui:setAlpha(opts.alpha)
    end
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setFixedWidth(w)
    Gui:setClipping(true)
    if opts.paddingX ~= nil or opts.paddingY ~= nil then
        Gui:setPadding(opts.paddingX or 0, opts.paddingY or 0)
    end
    if opts.spacing ~= nil then
        Gui:setSpacing(opts.spacing)
    end
    if opts.bg then
        Gui:setBackgroundColor(opts.bg)
    end
    local bw = opts.borderWidth ~= nil and opts.borderWidth or 1
    if bw > 0 then
        Gui:setBorderWidth(bw)
        if opts.borderColor then
            Gui:setBorderColor(opts.borderColor)
        end
    end
    return s, w
end

--- Close the root container and layer opened by `TooltipFrame.begin`.
function TooltipFrame.finish()
    Gui:endContainer()
    Gui:endLayer()
end

return TooltipFrame
