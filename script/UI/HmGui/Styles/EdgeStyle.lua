--- The "Edge" look shared by the HUD and the game's screens: neutral greys,
--- one teal accent (orange for hostile), hairline rules, thin bars and
--- panels that fade into the edge of the screen rather than boxes.
---
--- Text is Roboto; numbers and keys are FiraMono. Small caps labels are
--- `EdgeStyle.label` (upper case, dim). Sizes are design pixels at 1080p:
--- callers scale their root container with `EdgeStyle.hudScale()`.
local Cache = require("Render.Cache")
local Sfx = require("Shared.Audio.Sfx")
local ScrollBar = require("UI.HmGui.Components.ScrollBar")
local Motion = require("UI.HmGui.Components.Motion")

-- A button's flash as it is pressed (Motion.press)
local PRESS_FILL = Color(0.45, 0.95, 0.88, 0.55)
local PRESS_EDGE = Color(0.85, 1.00, 0.97, 1.0)

local EdgeStyle = {}

EdgeStyle.MIN_DESIGN_PX = 12
EdgeStyle.MIN_EFFECTIVE_PX = 11

--- Semantic type scale (design pixels at 1080p, 1.0x HUD scale).
--- Every role is at least 12px; `EdgeStyle.effectiveSize` also enforces an
--- 11px on-screen floor when `GameState.ui.hudScale` shrinks the HUD.
EdgeStyle.type = {
    caption = 12, -- secondary metadata, badges, timestamps, keycaps
    label   = 12, -- uppercase section and field kickers (medium weight)
    mono    = 12, -- tabular numbers, counters, distances, shortcuts
    body    = 13, -- standard body copy, row labels, buttons
    title   = 14, -- panel and card headers
    value   = 15, -- primary numeric readouts
    display = 18, -- hero stats and large numeric figures
}

EdgeStyle.color = {
    text        = Color(0.89, 0.91, 0.93, 1.00),
    textBright  = Color(0.95, 0.96, 0.97, 1.00),
    sub         = Color(0.76, 0.79, 0.82, 1.00),
    dim         = Color(0.55, 0.58, 0.62, 1.00),
    muted       = Color(0.60, 0.63, 0.67, 0.85), -- secondary text labels/counters (AA contrast on HUD bg)
    disabled    = Color(0.56, 0.59, 0.63, 0.80), -- disabled controls and locked states (AA contrast on HUD bg)
    faint       = Color(0.55, 0.58, 0.62, 0.55), -- decorative non-text bars only (never for text widgets)
    teal        = Color(0.25, 0.82, 0.75, 1.00),
    tealSoft    = Color(0.25, 0.82, 0.75, 0.40),
    tealWash    = Color(0.25, 0.82, 0.75, 0.10),
    accentHi    = Color(0.53, 0.90, 0.86, 1.00),
    value       = Color(0.66, 0.86, 0.84, 1.00), -- soft teal for numeric figures, stations, scrollbars
    info        = Color(0.56, 0.80, 1.00, 1.00), -- soft cyan-blue for systems, patrol, reloading
    hostile     = Color(0.94, 0.54, 0.29, 1.00),
    hostileSoft = Color(0.94, 0.54, 0.29, 0.40),
    error       = Color(0.95, 0.34, 0.30, 1.00),
    friendly    = Color(0.48, 0.85, 0.55, 1.00),
    gold        = Color(0.92, 0.80, 0.48, 1.00),
    rock        = Color(0.90, 0.55, 0.40, 1.00), -- terracotta: apart from station gold
    lore        = Color(0.80, 0.66, 1.00, 1.00), -- words of the lore (always underlined too): violet, as rifts are
    white       = Color(1.00, 1.00, 1.00, 1.00),
    black       = Color(0.00, 0.00, 0.00, 1.00),
    halo        = Color(0.00, 0.02, 0.04, 0.65),
    hair        = Color(1.00, 1.00, 1.00, 0.08),
    hairSoft    = Color(1.00, 1.00, 1.00, 0.05),
    edge        = Color(1.00, 1.00, 1.00, 0.12),
    edgeBright  = Color(1.00, 1.00, 1.00, 0.16),
    track       = Color(1.00, 1.00, 1.00, 0.10),
    hover       = Color(1.00, 1.00, 1.00, 0.05),
    hoverSoft   = Color(1.00, 1.00, 1.00, 0.03),
    bg          = Color(0.03, 0.04, 0.055, 0.90),
    panel       = Color(0.03, 0.04, 0.055, 0.94),
    bgSolid     = Color(0.03, 0.04, 0.055, 0.97),
    bgDeep      = Color(0.024, 0.031, 0.047, 1.00),
    glass       = Color(0.03, 0.04, 0.055, 0.62), -- a frosted panel's tint (EdgeStyle.frost)
    overEdge    = Color(0.00, 0.01, 0.02, 0.55), -- round text straight over the scene (EdgeStyle.over)
    overHalo    = Color(0.00, 0.01, 0.02, 0.80),
    footLine    = Color(0.80, 0.84, 0.88, 0.55), -- the line along the foot of the flight HUD
    scrim       = Color(0.01, 0.015, 0.025, 0.70),
    ink         = Color(0.016, 0.024, 0.04, 1.00), -- dark text on teal fills
    hullEdge    = Color(0.40, 0.55, 0.55, 1.00), -- a ship drawn as an outline
    leader      = Color(0.27, 0.30, 0.33, 1.00), -- the line from a mount to its slot
    pressFill   = PRESS_FILL,
    pressEdge   = PRESS_EDGE,
    none        = Color(0, 0, 0, 0),
}

--- Return a copy of `c` with its alpha channel set to `a`.
---@param c Color
---@param a number
---@return Color
function EdgeStyle.alpha(c, a)
    return Color(c.r, c.g, c.b, a)
end

--- Convert an RGB triplet `{ r, g, b }` (each 0..1) into a `Color` with alpha `a` (default 1).
---@param rgb number[]
---@param a number|nil
---@return Color
function EdgeStyle.rgb(rgb, a)
    return Color(rgb[1] or 1, rgb[2] or 1, rgb[3] or 1, a or 1)
end

local FACE = {
    regular = "Roboto",
    light = "RobotoLight",
    medium = "RobotoMedium",
    bold = "RobotoBold",
    thin = "RobotoThin",
}

---@type number|nil
local activeScale = nil

--- Run `fn` with `scale` as the default scale for `EdgeStyle.effectiveSize`,
--- `EdgeStyle.textBoost`, `EdgeStyle.font`, `EdgeStyle.mono`, and `EdgeStyle.label`.
--- Restores the previous active scale even if `fn` errors.
---@param scale number|nil
---@param fn fun()
function EdgeStyle.withScale(scale, fn)
    local prev = activeScale
    activeScale = scale
    local ok, err = pcall(fn)
    activeScale = prev
    if not ok then error(err, 0) end
end

---@param size number|string
---@return number
local function resolveDesignPx(size)
    ---@type number
    local base
    if type(size) == "string" then
        base = EdgeStyle.type[size] or EdgeStyle.type.body
    else
        base = size
    end
    return math.max(EdgeStyle.MIN_DESIGN_PX, base)
end

---@param scale number|nil
---@return number|nil
local function resolveScale(scale)
    if scale ~= nil then
        return scale
    end
    if activeScale ~= nil then
        return activeScale
    end
    if Gui and Gui.containerScale then
        local cs = Gui:containerScale()
        if cs and cs > 0 then
            return cs
        end
    end
    if Window and GameState and GameState.ui then
        return EdgeStyle.hudScale()
    end
    return nil
end

--- Resolve a design pixel size (or semantic role name from `EdgeStyle.type`)
--- while enforcing the 12px design floor and the 11px effective on-screen
--- pixel floor for `scale` (defaults to the active scale set by
--- `EdgeStyle.withScale`, the active `Gui:containerScale()`, or
--- `EdgeStyle.hudScale()`).
---@param size number|string
---@param scale number|nil
---@return number
function EdgeStyle.effectiveSize(size, scale)
    local base = resolveDesignPx(size)
    local s = resolveScale(scale)
    if s and s > 0 and base * s < EdgeStyle.MIN_EFFECTIVE_PX then
        return math.ceil(EdgeStyle.MIN_EFFECTIVE_PX / s)
    end
    return base
end

--- Resolve a design pixel size (or semantic role name from `EdgeStyle.type`)
--- into a screen-space integer pixel size for direct `DrawEx` rendering,
--- applying `scale` (defaults to `EdgeStyle.hudScale()`), the 12px design
--- floor, and the 11px effective on-screen pixel floor.
---@param size number|string
---@param scale number|nil
---@return integer
function EdgeStyle.screenFontSize(size, scale)
    local base = resolveDesignPx(size)
    local s = scale
    if s == nil then
        if Window and GameState and GameState.ui then
            s = EdgeStyle.hudScale()
        else
            s = 1
        end
    end
    if not s or s <= 0 then s = 1 end
    local px = math.floor(base * s + 0.5)
    if px < EdgeStyle.MIN_EFFECTIVE_PX then
        px = EdgeStyle.MIN_EFFECTIVE_PX
    end
    return px
end

--- Ratio by which minimum-size text is boosted above its design size at
--- `scale` (1.0 whenever `MIN_DESIGN_PX * scale >= MIN_EFFECTIVE_PX`).
--- Defaults to the active scale set by `EdgeStyle.withScale`, the active
--- `Gui:containerScale()`, or `EdgeStyle.hudScale()`.
---@param scale number|nil
---@return number
function EdgeStyle.textBoost(scale)
    local s = resolveScale(scale)
    if not s or s <= 0 then return 1 end
    local floorDesign = EdgeStyle.MIN_EFFECTIVE_PX / s
    if floorDesign <= EdgeStyle.MIN_DESIGN_PX then return 1 end
    return floorDesign / EdgeStyle.MIN_DESIGN_PX
end

--- Scale a tight fixed design width/height so boosted minimum-size text
--- still fits cleanly at low HUD scales without growing larger on screen
--- than its 1080p 1.0x footprint.
---@param designPx number
---@param scale number|nil
---@return number
function EdgeStyle.fitWidth(designPx, scale)
    local boost = EdgeStyle.textBoost(scale)
    if boost <= 1 then return designPx end
    return math.ceil(designPx * boost)
end

--- Roboto at `size` (number or semantic role; weight "regular", "light",
--- "medium", "bold" or "thin").
---@param size number|string
---@param weight string|nil
---@param scale number|nil
---@return Font
function EdgeStyle.font(size, weight, scale)
    return Cache.Font(FACE[weight or "regular"] or FACE.regular, EdgeStyle.effectiveSize(size, scale))
end

--- FiraMono at `size` (number or semantic role), for numbers, keys and the log.
---@param size number|string
---@param medium boolean|nil
---@param scale number|nil
---@return Font
function EdgeStyle.mono(size, medium, scale)
    return Cache.Font(medium and "FiraMonoMedium" or "FiraMono", EdgeStyle.effectiveSize(size, scale))
end

--- The HUD's scale: the window's height against 1080p, times the player's
--- HUD size setting.
---@return number
function EdgeStyle.hudScale()
    local h = Window and Window:height() or 1080
    local hud = (GameState and GameState.ui and GameState.ui.hudScale) or 1
    return math.max(0.7, math.min(1.3, h / 1080)) * hud
end

--- A small upper-case label, dim unless `color` is given.
---@param s string
---@param color Color|nil
---@param size number|string|nil
---@param scale number|nil
function EdgeStyle.label(s, color, size, scale)
    Gui:text(string.upper(s), EdgeStyle.font(size or EdgeStyle.type.label, "medium", scale), color or EdgeStyle.color.dim)
end

--- Text straight over the scene, with nothing behind it: a dark rim and a
--- soft shade round the letters keep it readable over a bright planet.
---@param text string
---@param font Font
---@param color Color
function EdgeStyle.over(text, font, color)
    Gui:textOutlined(text, font, color, EdgeStyle.color.overEdge, EdgeStyle.color.overHalo)
end

---@type table<string, string>
local truncated = {}
local truncatedCount = 0

--- Clamp `text` to `maxWidth` pixels in `font`, appending "…" when truncated.
--- Results are cached in a bounded table.
---@param text string
---@param font Font
---@param maxWidth number
---@return string
function EdgeStyle.truncate(text, font, maxWidth)
    if not text or text == "" or maxWidth <= 0 then return "" end
    local key = tostring(font) .. "|" .. tostring(maxWidth) .. "|" .. text
    local cached = truncated[key]
    if cached ~= nil then return cached end

    ---@type string
    local result
    if font:getSize(text).z <= maxWidth then
        result = text
    else
        -- Collect UTF-8 codepoint end byte indices so we never split a multi-byte char
        ---@type integer[]
        local ends = {}
        local i, len = 1, #text
        while i <= len do
            local b = text:byte(i) or 0
            local step = b >= 240 and 4 or (b >= 224 and 3 or (b >= 192 and 2 or 1))
            i = math.min(len + 1, i + step)
            ends[#ends + 1] = i - 1
        end
        local best = 0
        local lo, hi = 1, #ends
        while lo <= hi do
            local mid = math.floor((lo + hi) * 0.5)
            local candidate = text:sub(1, ends[mid]) .. "…"
            if font:getSize(candidate).z <= maxWidth then
                best = mid
                lo = mid + 1
            else
                hi = mid - 1
            end
        end
        if best > 0 then
            result = text:sub(1, ends[best]):gsub("%s+$", "") .. "…"
        elseif font:getSize("…").z <= maxWidth then
            result = "…"
        else
            result = ""
        end
    end

    truncatedCount = truncatedCount + 1
    if truncatedCount > 400 then truncated, truncatedCount = {}, 1 end
    truncated[key] = result
    return result
end

--- Text in a box `width` wide, aligned left, centre or right.
---@param s string
---@param width number
---@param font Font
---@param color Color
---@param align integer|nil AlignHorizontal
---@param over boolean|nil it is straight over the scene (EdgeStyle.over)
function EdgeStyle.cell(s, width, font, color, align, over)
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:setClipping(not over) -- (the shade spills past the letters)
    Gui:setChildrenAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    local shown = EdgeStyle.truncate(s, font, width)
    if over then EdgeStyle.over(shown, font, color) else Gui:text(shown, font, color) end
    Gui:setAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

---@class (exact) EdgeSplitRowOpts
---@field gap number|nil horizontal spacing between left and right slots (default 8)
---@field height number|nil optional fixed row height
---@field leftFont Font|nil font when `left` is a string (default `EdgeStyle.font(EdgeStyle.type.body)`)
---@field leftColor Color|nil color when `left` is a string (default `EdgeStyle.color.text`)
---@field rightFont Font|nil font when `right` is a string (default `EdgeStyle.mono(EdgeStyle.type.mono)`)
---@field rightColor Color|nil color when `right` is a string (default `EdgeStyle.color.sub`)
---@field rightWidth number|nil reserved width for right slot (required when `right` is a function; measured from `right` when string)
---@field minLeftWidth number|nil minimum width reserved for left slot (default 24)
---@field over boolean|nil its text is straight over the scene (EdgeStyle.over)
---@field alignVertical integer|nil AlignVertical for children (default `AlignVertical.Center`)

--- A clipped split row `width` wide: reserves right-side space for a value,
--- timer, badge, or action control and clips/truncates the left side with
--- `EdgeStyle.truncate` so left and right content never collide.
--- `left` may be a string or `fun(availW: number)`; `right` may be a string,
--- `fun(rightW: number)`, or `nil`.
---@param width number
---@param left string|(fun(availW: number))|nil
---@param right string|(fun(rightW: number))|nil
---@param opts EdgeSplitRowOpts|nil
function EdgeStyle.splitRow(width, left, right, opts)
    local totalW = math.max(0, width)
    local gap = opts and opts.gap or 8
    local over = opts ~= nil and opts.over == true
    ---@param text string
    ---@param font Font
    ---@param color Color
    local function write(text, font, color)
        if over then EdgeStyle.over(text, font, color) else Gui:text(text, font, color) end
    end
    local height = opts and opts.height or nil
    local alignV = opts and opts.alignVertical or AlignVertical.Center
    local minLeft = math.min(totalW, opts and opts.minLeftWidth or 24)

    ---@type Font|nil
    local rightFont = nil
    ---@type number
    local rightW = 0
    local optRightW = opts and opts.rightWidth or nil
    if type(right) == "string" then
        rightFont = opts and opts.rightFont or EdgeStyle.mono(EdgeStyle.type.mono)
        local requested = optRightW or (right ~= "" and math.ceil(rightFont:getSize(right).z) or 0)
        if requested > 0 then
            rightW = math.min(requested, math.max(0, totalW - minLeft - gap))
        end
    elseif optRightW and optRightW > 0 then
        rightW = math.min(optRightW, math.max(0, totalW - minLeft - gap))
    end

    local usedGap = rightW > 0 and math.min(gap, math.max(0, totalW - rightW)) or 0
    local leftW = math.max(0, totalW - rightW - usedGap)

    Gui:beginHorizontalContainer()
    if height then
        Gui:setFixedSize(totalW, height)
    else
        Gui:setFixedWidth(totalW)
    end
    Gui:setClipping(not over)
    Gui:setChildrenAlignment(AlignHorizontal.Left, alignV)

    Gui:beginStackContainer()
    if height then
        Gui:setFixedSize(leftW, height)
    else
        Gui:setFixedWidth(leftW)
    end
    Gui:setClipping(not over)
    Gui:setChildrenAlignment(AlignHorizontal.Left, alignV)
    if type(left) == "function" then
        left(leftW)
    elseif type(left) == "string" and left ~= "" then
        local leftFont = opts and opts.leftFont or EdgeStyle.font(EdgeStyle.type.body)
        local leftColor = opts and opts.leftColor or EdgeStyle.color.text
        write(EdgeStyle.truncate(left, leftFont, leftW), leftFont, leftColor)
        Gui:setAlignment(AlignHorizontal.Left, alignV)
    end
    Gui:endContainer()

    if rightW > 0 then
        if usedGap > 0 then EdgeStyle.gap(usedGap, 1) end
        Gui:beginStackContainer()
        if height then
            Gui:setFixedSize(rightW, height)
        else
            Gui:setFixedWidth(rightW)
        end
        Gui:setClipping(not over)
        Gui:setChildrenAlignment(AlignHorizontal.Right, alignV)
        if type(right) == "function" then
            right(rightW)
        elseif type(right) == "string" and right ~= "" then
            local rFont = rightFont or EdgeStyle.mono(EdgeStyle.type.mono)
            local rColor = opts and opts.rightColor or EdgeStyle.color.sub
            write(EdgeStyle.truncate(right, rFont, rightW), rFont, rColor)
            Gui:setAlignment(AlignHorizontal.Right, alignV)
        end
        Gui:endContainer()
    end

    Gui:endContainer()
end

--- A one pixel rule `width` wide (or as wide as its container).
---@param width number|nil
---@param color Color|nil
function EdgeStyle.hairline(width, color)
    Gui:beginStackContainer()
    if width then
        Gui:setFixedSize(width, 1)
    else
        Gui:setFixedHeight(1)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Default)
    end
    Gui:setBackgroundColor(color or EdgeStyle.color.hair)
    Gui:endContainer()
end

--- A thin bar `width` wide, `fraction` full of `color` on a faint track.
---@param fraction number
---@param width number
---@param color Color
---@param height number|nil
function EdgeStyle.bar(fraction, width, color, height)
    height = height or 2
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height)
    Gui:setBackgroundColor(EdgeStyle.color.track)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    local w = math.floor(width * math.max(0, math.min(1, fraction)) + 0.5)
    if w > 0 then
        Gui:beginStackContainer()
        Gui:setFixedSize(w, height)
        Gui:setBackgroundColor(color)
        Gui:endContainer()
    end
    Gui:endContainer()
end

--- An empty box `w` x `h`, for space.
---@param w number
---@param h number
function EdgeStyle.gap(w, h)
    Gui:beginStackContainer()
    Gui:setFixedSize(w, h)
    Gui:endContainer()
end

--- How much darker than its `alpha` a fade over the blurred scene is
--- tinted: frosted, the scene behind needs less covering to read over.
local FROST_TINT = 0.85

--- Behind the content of the current stack container: a frosted panel (the
--- scene behind it blurred, tinted dark by `alpha`) that is whole for `solid`
--- pixels from the screen edge `side` ("left", "right" or "bottom") and
--- fades out smoothly over `fade` pixels after that; it stretches along the
--- edge. The container must be a stack; call this first, before the
--- content, so the panel sits behind it.
---@param side string
---@param solid number
---@param fade number
---@param alpha number|nil
function EdgeStyle.fade(side, solid, fade, alpha)
    alpha = alpha or 0.90
    Gui:beginStackContainer()
    if side == "left" or side == "right" then
        Gui:setFixedWidth(solid + fade)
        Gui:setAlignment(side == "left" and AlignHorizontal.Left or AlignHorizontal.Right, AlignVertical.Stretch)
    else
        Gui:setFixedHeight(solid + fade)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
    end
    Gui:setBackgroundColor(Color(0.03, 0.04, 0.055, alpha * FROST_TINT))
    Gui:setBackdropBlur(1)
    Gui:setBackgroundFade(side, solid, fade)
    Gui:endContainer()
end

--- Make the last widget's background frosted glass: the scene behind it
--- blurred, tinted by its background colour (`EdgeStyle.color.glass`).
function EdgeStyle.frost()
    Gui:setBackdropBlur(1)
end

--- A tab: its label and key, teal underline when active. Returns whether
--- it was hovered and clicked.
---@param label string
---@param key string|nil
---@param active boolean
---@return boolean hover, boolean clicked
function EdgeStyle.tab(label, key, active)
    local C = EdgeStyle.color
    Gui:beginVerticalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Default)
    local hover = (Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered())
    Gui:beginHorizontalContainer()
    Gui:setPadding(6, 9)
    Gui:setSpacing(4)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(label, EdgeStyle.font(12, "medium"), (active or hover) and C.text or C.dim)
    if key then EdgeStyle.keycap(key) end
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedHeight(2)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Default)
    Gui:setBackgroundColor(active and C.teal or C.none)
    Gui:endContainer()
    Gui:endContainer()
    return hover, hover and Input:mouse():isPressed(MouseControl.Left)
end

--- A text button: a hairline box that lights teal on hover, or filled
--- teal when `primary`. Returns whether it was clicked.
---@param label string
---@param width number|nil
---@param primary boolean|nil
---@param enabled boolean|nil
---@return boolean clicked
function EdgeStyle.button(label, width, primary, enabled)
    local C = EdgeStyle.color
    if enabled == nil then enabled = true end
    Gui:beginStackContainer()
    if width then Gui:setFixedWidth(width) end
    Gui:setPadding(16, 9)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    local hover = enabled and (Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered())
    if hover then Sfx.hover("edge.button|" .. label) end
    local glow = enabled and Motion.press("edge.button|" .. label, hover) or 0
    Gui:setBorderWidth(1)
    if primary then
        Gui:setBackgroundColor(Motion.mix(hover and C.teal or C.tealSoft, PRESS_FILL, glow))
        Gui:setBorderColor(Motion.mix(C.teal, PRESS_EDGE, glow))
    else
        Gui:setBackgroundColor(Motion.mix(hover and C.hover or C.none, PRESS_FILL, glow * 0.8))
        Gui:setBorderColor(Motion.mix(hover and C.teal or C.edge, PRESS_EDGE, glow))
    end
    Gui:text(label, EdgeStyle.font(EdgeStyle.type.body, "medium"),
        not enabled and C.disabled or (primary and hover and C.bgSolid or (hover and C.text or C.sub)))
    Gui:endContainer()
    return hover and Input:mouse():isPressed(MouseControl.Left) or false
end

--- A compact button for a row of text (CLAIM, TAKE): `height` tall, so the
--- row is the same height with it or without it. Returns whether clicked.
---@param label string
---@param width number
---@param primary boolean|nil
---@param enabled boolean|nil
---@param height number|nil (20)
---@return boolean clicked
function EdgeStyle.rowButton(label, width, primary, enabled, height)
    local C = EdgeStyle.color
    if enabled == nil then enabled = true end
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height or 20)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    local hover = enabled and (Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered())
    if hover then Sfx.hover("edge.row|" .. label) end
    local glow = enabled and Motion.press("edge.row|" .. label, hover) or 0
    Gui:setBorderWidth(1)
    if primary and enabled then
        Gui:setBackgroundColor(Motion.mix(hover and C.teal or C.tealSoft, PRESS_FILL, glow))
        Gui:setBorderColor(Motion.mix(C.teal, PRESS_EDGE, glow))
    else
        Gui:setBackgroundColor(Motion.mix(hover and C.hover or C.none, PRESS_FILL, glow * 0.8))
        Gui:setBorderColor(Motion.mix(hover and C.teal or C.edge, PRESS_EDGE, glow))
    end
    Gui:text(label, EdgeStyle.font(EdgeStyle.type.caption, "medium"),
        not enabled and C.disabled or (primary and hover and C.bgSolid or (hover and C.text or C.sub)))
    Gui:endContainer()
    return hover and Input:mouse():isPressed(MouseControl.Left) or false
end

---@type table<string, string[]>
local wrapped = {}
local wrappedCount = 0

--- Text wrapped to `width`, measured line by line, so the page knows its
--- real height (a scrolling page needs that; engine-wrapped text reports
--- one line).
---@param text string
---@param font Font
---@param color Color
---@param width number
function EdgeStyle.para(text, font, color, width)
    local key = tostring(font) .. "|" .. width .. "|" .. text
    local lines = wrapped[key]
    if not lines then
        lines = {}
        ---@type string
        local line = ""
        for word in text:gmatch("%S+") do
            ---@type string
            local try = #line > 0 and (line .. " " .. word) or word
            if #line > 0 and font:getSize(try).z > width then
                lines[#lines + 1] = line
                line = word
            else
                line = try
            end
        end
        if #line > 0 then lines[#lines + 1] = line end
        wrappedCount = wrappedCount + 1
        if wrappedCount > 400 then wrapped, wrappedCount = {}, 1 end
        wrapped[key] = lines
    end
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    for _, l in ipairs(lines) do Gui:text(l, font, color) end
    Gui:endContainer()
end

--- A menu entry, `width` wide: its label, lit with a teal bar on its left
--- edge and a wash when focused or hovered. Returns whether it is hovered
--- and whether it was clicked.
---@param label string
---@param width number
---@param focused boolean
---@param muted boolean|nil dim when idle (Exit)
---@return boolean hover, boolean clicked
function EdgeStyle.menuItem(label, width, focused, muted)
    local C = EdgeStyle.color
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(width, 44)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    local hover = (Gui:isMouseOver(FocusType.Mouse) and not ScrollBar.anyHovered())
    if hover then Sfx.hover("edge.menu|" .. label) end
    local lit = focused or hover
    Gui:setBackgroundColor(lit and C.tealWash or C.none)
    Gui:beginStackContainer()
    Gui:setFixedSize(2, 44)
    Gui:setBackgroundColor(lit and C.teal or C.none)
    Gui:endContainer()
    EdgeStyle.gap(18, 1)
    Gui:text(label, EdgeStyle.font(16, lit and "medium" or "regular"),
        lit and C.text or (muted and C.dim or C.sub))
    Gui:endContainer()
    return hover, hover and Input:mouse():isPressed(MouseControl.Left)
end

--- A key cap: `key` in mono in a hairline box.
---@param key string
function EdgeStyle.keycap(key)
    Gui:beginStackContainer()
    Gui:setPadding(6, 1)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(EdgeStyle.color.edge)
    Gui:text(key, EdgeStyle.mono(EdgeStyle.type.mono), EdgeStyle.color.dim)
    Gui:endContainer()
end

EdgeStyle.SCROLLBAR_GUTTER = 16

---@class (exact) EdgeScrollPaneOpts
---@field width number|nil fixed width (default: stretch horizontally)
---@field paddingX number|nil inner horizontal padding (default 0)
---@field paddingY number|nil inner vertical padding (default 0)
---@field spacing number|nil vertical spacing between children (default 0)
---@field wheelStep number|nil pixels per mouse wheel notch (default 40)
---@field barWidth number|nil scrollbar visual width in design pixels (default 4)
---@field scrollbarGutter number|nil right-side gutter reserved when overflowing in design pixels (default 16)
---@field over boolean|nil whether wheel scrolling is active (default: FocusType.Scroll on the pane)
---@field reset boolean|nil when true, reset scroll position to top
---@field resetKey string|nil when changed since last frame for `id`, reset scroll position to top

---@type table<string, string>
local scrollResetKeys = {}
---@type table<string, boolean>
local scrollOverflow = {}

--- A fixed-height scrollable vertical pane with mouse-wheel scrolling and a
--- draggable right-edge scrollbar (matching WindowsPanel's ScrollBar pattern).
--- When content overflows, reserves a right-side gutter (`scrollbarGutter`,
--- default 16 design px) so content stays clear of the scrollbar track and drag
--- strip, and passes the available inner width to `content(contentWidth)` when
--- `opts.width` is set.
---@param id string unique scrollbar id
---@param height number fixed height in design pixels
---@param content fun(contentWidth: number|nil) renders the pane's children
---@param opts EdgeScrollPaneOpts|nil
---@return number needY measured content height in screen pixels
---@return number paneScale container scale factor
function EdgeStyle.scrollPane(id, height, content, opts)
    local width = opts and opts.width or nil
    local paddingX = opts and opts.paddingX or 0
    local paddingY = opts and opts.paddingY or 0
    local spacing = opts and opts.spacing or 0
    local wheelStep = opts and opts.wheelStep or 40
    local barWidth = opts and opts.barWidth or 4
    local scrollbarGutter = opts and opts.scrollbarGutter or EdgeStyle.SCROLLBAR_GUTTER

    local shouldReset = (opts and opts.reset) and true or false
    if opts and opts.resetKey ~= nil then
        if scrollResetKeys[id] ~= opts.resetKey then
            scrollResetKeys[id] = opts.resetKey
            shouldReset = true
        end
    end
    if shouldReset then
        scrollOverflow[id] = false
    end

    local overflowing = scrollOverflow[id] == true
    local rightPad = overflowing and math.max(paddingX, scrollbarGutter) or paddingX
    local contentWidth = width and math.max(0, width - paddingX - rightPad) or nil

    Gui:beginStackContainer()
    if width then
        Gui:setFixedWidth(width)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    else
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
    end
    Gui:setFixedHeight(height)
    Gui:setClipping(true)
    ---@type boolean
    local paneOver
    if opts and opts.over ~= nil then
        paneOver = opts.over
    else
        paneOver = Gui:isMouseOver(FocusType.Scroll)
    end
    local panePos, paneScale = Gui:containerPos(), Gui:containerScale()

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setClipping(true)
    if paddingX ~= 0 or rightPad ~= 0 or paddingY ~= 0 then
        Gui:setPaddingEx(paddingX, paddingY, rightPad, paddingY)
    end
    if spacing ~= 0 then Gui:setSpacing(spacing) end
    content(contentWidth)
    local size, need = Gui:containerSize(), Gui:containerMinSize()
    local maxOffset = math.max(0, need.y - size.y)
    scrollOverflow[id] = maxOffset > 0
    local offset = Gui:updateContainerOffset(Vec2f(0, maxOffset)).y
    Gui:endContainer()

    if shouldReset then
        Gui:updateElementOffset(Vec2f(0, 1e6))
        offset = 0
    elseif paneOver and maxOffset > 0 then
        local wheel = Input:mouse():scroll()
        if math.abs(wheel.y) > 0.01 then
            Gui:updateElementOffset(Vec2f(0, wheel.y * wheelStep))
        end
    end

    if maxOffset > 0 and need.y > 0 and paneScale > 0 then
        local shown = size.y / need.y
        local hit = 16 * paneScale
        local f = ScrollBar.drag(id, panePos.x + size.x - hit, panePos.y, hit, size.y, offset / maxOffset, shown)
        if f then
            Gui:updateElementOffset(Vec2f(0, offset - f * maxOffset))
            offset = f * maxOffset
        end
        ScrollBar.draw(barWidth, size.y / paneScale, offset / maxOffset, shown,
            ScrollBar.dragging(id), ScrollBar.hovered(id))
    end
    Gui:endContainer()
    return need.y, paneScale
end

--- The scale for a full screen (menus, pause, death): the window's height
--- against 1080p.
---@return number
function EdgeStyle.screenScale()
    return math.max(0.6, Window:height() / 1080)
end

return EdgeStyle
