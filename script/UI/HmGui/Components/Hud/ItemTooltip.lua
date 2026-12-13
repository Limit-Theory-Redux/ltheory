--- WoW/EVE-style hoverable `[Item]` links and floating Meridian Hybrid tooltip
--- card (Design 3: dark glass + 3 px color-blind-safe tier left accent stripe,
--- tinted header wash, tier pill, scannable stat rows, active
--- ability callout, and origin + mass/value footer).

local ItemTiers = require("Shared.Definitions.ItemTiers")

---@class ItemTooltip
local ItemTooltip = {}

local CARD_BG     = Color(0.025, 0.045, 0.080, 0.96)
local CARD_BORDER = Color(0.38, 0.56, 0.74, 0.36)
local RULE_COL    = Color(0.45, 0.62, 0.80, 0.20)
local LABEL_COL   = Color(0.56, 0.66, 0.76, 1.00)
local VALUE_COL   = Color(0.90, 0.94, 0.98, 1.00)
local GOOD_COL    = Color(0.28, 0.90, 0.55, 1.00)
local WARN_COL    = Color(1.00, 0.42, 0.48, 1.00)
local DESC_COL    = Color(0.68, 0.75, 0.83, 1.00)
local FOOTER_COL  = Color(0.48, 0.56, 0.66, 1.00)
local ABIL_BG     = Color(0.14, 0.52, 0.78, 0.16)
local ABIL_BORDER = Color(0.26, 0.74, 0.96, 0.36)
local ABIL_TEXT   = Color(0.76, 0.92, 1.00, 1.00)

local CARD_W = 296
local INNER_W = CARD_W - 26

---@type ItemRef|nil
local hoveredItem = nil

---@type { item: ItemDefinition, x: number, y: number }|nil
local contextMenu = nil

-- Whether an `[Item]` link held the mouse this frame, and last frame. HmGui
-- gives the hover to the innermost box only, so a link inside a clickable
-- row takes it from the row; the row asks `linkHeldMouse` to know it was
-- still pointed at (StationFrame.row).
local linkOver, linkWasOver = false, false

--- Whether an `[Item]` link had the mouse last frame.
---@return boolean
function ItemTooltip.linkHeldMouse()
    return linkWasOver
end

--- Register an item (ItemDefinition, id, fitting, or name) as hovered for this
--- frame so `ItemTooltip.renderOverlay()` draws its tooltip near the cursor.
---@param itemOrId ItemRef|nil
function ItemTooltip.hover(itemOrId)
    if itemOrId then
        hoveredItem = itemOrId
    end
end

local function clipText(str, maxChars)
    if not maxChars or #str <= maxChars then return str end
    return str:sub(1, math.max(1, maxChars - 1)) .. "…"
end

--- Render a tier-colored hoverable `[Item Name]` link inline in HmGui.
--- Automatically detects mouse hover and registers the item for the overlay.
--- Right-clicking opens a context menu with "View on Market".
---@param itemOrId ItemRef|nil
---@param opts { font?: string, size?: integer, maxChars?: integer, width?: number, brackets?: boolean }|nil
function ItemTooltip.link(itemOrId, opts)
    opts = opts or {}
    local item = ItemTiers.resolveItem(itemOrId)
    local style = ItemTiers.styleOf(item)
    local rawName = item and item.displayName or tostring(itemOrId or "?")
    local display = clipText(rawName, opts.maxChars)
    local fontName = opts.font or "TitilliumWebSemiBold"
    local fontSize = math.max(9, math.floor((opts.size or 13) + 0.5))

    Gui:beginHorizontalContainer()
    if opts.width then Gui:setFixedWidth(opts.width) end
    Gui:setPadding(4, 1)
    Gui:setSpacing(0)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setBackgroundColor(style.bg)
    if opts.brackets ~= false then
        Gui:text("[", Cache.Font(fontName, fontSize), style.color)
    end
    Gui:text(display .. (opts.brackets ~= false and "]" or ""), Cache.Font(fontName, fontSize), style.color)
    local isOver = Gui:isMouseOver(FocusType.Mouse)
    Gui:endContainer()

    if isOver then linkOver = true end
    if isOver and item then
        hoveredItem = item
        if Input:mouse():isPressed(MouseControl.Right) then
            local mp = Input:mouse():position()
            contextMenu = { item = item, x = mp and mp.x or 0, y = mp and mp.y or 0 }
        end
    end
end

--- Render a line of text that may contain `[Item Name]` tokens; any token that
--- matches a known Meridian item renders as a tier-colored hoverable link.
---@param text string
---@param fontName string|nil
---@param size integer|nil
---@param baseColor Color|nil
function ItemTooltip.renderTextWithLinks(text, fontName, size, baseColor)
    local str = tostring(text or "")
    fontName = fontName or "TitilliumWeb"
    size = size or 13
    baseColor = baseColor or VALUE_COL

    if not str:find("%[.-%]") then
        Gui:text(str, Cache.Font(fontName, size), baseColor)
        return
    end

    Gui:beginHorizontalContainer()
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(2)

    local pos = 1
    local len = #str
    while pos <= len do
        local s, e, token = str:find("%[([^%]]+)%]", pos)
        if not s then
            local tail = str:sub(pos)
            if #tail > 0 then
                Gui:text(tail, Cache.Font(fontName, size), baseColor)
            end
            break
        end
        if s > pos then
            Gui:text(str:sub(pos, s - 1), Cache.Font(fontName, size), baseColor)
        end
        local item = ItemTiers.resolveItem(token)
        if item then
            ItemTooltip.link(item, { font = "TitilliumWebSemiBold", size = size })
        else
            Gui:text("[" .. token .. "]", Cache.Font(fontName, size), baseColor)
        end
        pos = e + 1
    end

    Gui:endContainer()
end

-- Text measuring, in the card's own (unscaled) pixels: the card is laid out
-- at scale 1 and scaled as a whole, so widths measured with the font at its
-- nominal size are the widths it draws at.
local function textWidth(fontName, size, text)
    if text == nil or text == "" then return 0 end
    return Cache.Font(fontName, size):getSize2(text).x
end

local function lineHeight(fontName, size)
    return Cache.Font(fontName, size):getLineHeight()
end

--- `text` cut to fit `maxW` pixels, with an ellipsis when cut.
local function fitText(text, fontName, size, maxW)
    text = tostring(text or "")
    if textWidth(fontName, size, text) <= maxW then return text end
    -- Where each character ends, so a cut never splits a UTF-8 sequence
    -- (the text goes to the engine, which wants valid UTF-8)
    local ends = {}
    for at in text:gmatch("[%z\1-\127\194-\244][\128-\191]*()") do ends[#ends + 1] = at - 1 end
    local lo, hi = 0, #ends
    while lo < hi do -- the most characters that fit with the ellipsis
        local mid = math.floor((lo + hi + 1) / 2)
        if textWidth(fontName, size, text:sub(1, ends[mid]) .. "…") <= maxW then lo = mid else hi = mid - 1 end
    end
    local kept = lo > 0 and text:sub(1, ends[lo]) or ""
    return (kept:gsub("%s+$", "")) .. "…"
end

--- `text` broken into lines no wider than `maxW` (at spaces; a word wider
--- than a line is cut), at most `maxLines` of them, the last one ending in
--- an ellipsis when there was more.
local function wrapText(text, fontName, size, maxW, maxLines)
    local lines, line = {}, ""
    for word in tostring(text or ""):gmatch("%S+") do
        local candidate = line == "" and word or (line .. " " .. word)
        if textWidth(fontName, size, candidate) <= maxW then
            line = candidate
        else
            if line ~= "" then lines[#lines + 1] = line end
            line = fitText(word, fontName, size, maxW)
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    if maxLines and #lines > maxLines then
        local kept = {}
        for i = 1, maxLines do kept[i] = lines[i] end
        -- The next line's first word didn't fit after this one, so this
        -- always cuts, and ends in the ellipsis
        kept[maxLines] = fitText(kept[maxLines] .. " " .. lines[maxLines + 1], fontName, size, maxW)
        lines = kept
    end
    return lines
end

local NAME_FONT, NAME_SIZE   = "RajdhaniBold", 15
local PILL_FONT, PILL_SIZE   = "DejaVuSansMonoBold", 9
local SMALL_FONT, SMALL_SIZE = "TitilliumWeb", 11
local MONO_FONT              = "FiraMono"
local ABIL_FONT              = "TitilliumWebSemiBold"
local COLUMN_GAP             = 10 -- least room between a row's left and right text
local DESC_MAX_LINES         = 5
local ABIL_MAX_LINES         = 3

--- How the card's text is laid out: every string cut or wrapped to the card
--- so no two pieces can overlap, and the card's height from the result.
local function layout(data, style)
    local L = {}
    -- Name and tier pill: the pill is measured, the name gets the rest
    local pillW = textWidth(PILL_FONT, PILL_SIZE, style.label) + 12
    L.name = fitText(data.name, NAME_FONT, NAME_SIZE, INNER_W - pillW - COLUMN_GAP)
    -- Group and optional slot/class badge (omitted for plain commodities)
    local hasBadge = data.badge and data.badge ~= ""
    local badgeW = hasBadge and textWidth(MONO_FONT, 10, data.badge) or 0
    L.badge = hasBadge and data.badge or nil
    L.group = fitText(data.group, SMALL_FONT, SMALL_SIZE,
        hasBadge and (INNER_W - badgeW - COLUMN_GAP) or INNER_W)
    -- Stats: the value is measured first; a value too wide to share the row
    -- with its label goes on a line of its own under it
    L.stats = {}
    for _, st in ipairs(data.stats) do
        local value = tostring(st.value or "")
        local valueW = textWidth(MONO_FONT, 11, value)
        local labelW = textWidth(SMALL_FONT, SMALL_SIZE, st.label)
        local row = { tone = st.tone }
        if valueW + COLUMN_GAP + math.min(labelW, 60) <= INNER_W then
            row.label = fitText(st.label, SMALL_FONT, SMALL_SIZE, INNER_W - valueW - COLUMN_GAP)
            row.value = value
        else
            row.label = fitText(st.label, SMALL_FONT, SMALL_SIZE, INNER_W)
            row.below = fitText(value, MONO_FONT, 11, INNER_W)
        end
        L.stats[#L.stats + 1] = row
    end
    L.ability = data.ability and wrapText(data.ability, ABIL_FONT, 11, INNER_W - 14, ABIL_MAX_LINES) or nil
    L.description = (data.description and #data.description > 0)
        and wrapText(data.description, SMALL_FONT, SMALL_SIZE, INNER_W, DESC_MAX_LINES) or nil
    -- Footer: mass and value on the right, the origin in what is left; both
    -- on their own lines when they can't share one
    L.footerRight = data.massText .. " · " .. data.priceText
    local rightW = textWidth(MONO_FONT, 10, L.footerRight)
    if rightW + COLUMN_GAP + 60 <= INNER_W then
        L.origin = fitText(data.origin, MONO_FONT, 10, INNER_W - rightW - COLUMN_GAP)
    else
        L.footerStacked = true
        L.origin = fitText(data.origin, MONO_FONT, 10, INNER_W)
        L.footerRight = fitText(L.footerRight, MONO_FONT, 10, INNER_W)
    end

    -- Height, as the containers below add it up (padding, spacing, lines)
    local small, mono11, mono10 = lineHeight(SMALL_FONT, SMALL_SIZE), lineHeight(MONO_FONT, 11), lineHeight(MONO_FONT, 10)
    local h = 8 + math.max(lineHeight(NAME_FONT, NAME_SIZE), lineHeight(PILL_FONT, PILL_SIZE) + 2)
        + 3 + math.max(small, mono10) + 8        -- header
    h = h + 1                                    -- divider
    local body, items = 0, 0
    for _, row in ipairs(L.stats) do
        body = body + (row.below and (small + mono11) or math.max(small, mono11))
        items = items + 1
    end
    if L.ability then
        body = body + 10 + #L.ability * lineHeight(ABIL_FONT, 11)
        items = items + 1
    end
    if L.description then
        body = body + 1 + #L.description * small
        items = items + 2
    end
    body = body + 1 + (L.footerStacked and 2 * mono10 or mono10)
    items = items + 2
    h = h + 8 + body + math.max(0, items - 1) * 5 + 8 + 2 -- body padding, spacing, border
    L.height = h
    return L
end

--- Lines of text, one under the other.
---@param lines string[]
---@param fontName string
---@param size number
---@param color Color
local function textLines(lines, fontName, size, color)
    Gui:beginVerticalContainer()
    Gui:setSpacing(0)
    for _, line in ipairs(lines) do
        Gui:text(line, Cache.Font(fontName, size), color)
    end
    Gui:endContainer()
end

--- Render the floating Meridian Hybrid item tooltip right beside the mouse cursor
--- if any `[Item]` link or item row was hovered this frame. Uses `beginLayerAtPos`
--- so positioning is in exact window pixels (never drifted by parent layout or scale)
--- and clamps strictly inside all four window edges.
local function openItemOnMarket(item)
    if not item or not item.id then return end
    local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
    local st = S.state.market
    st.itemId = item.id
    st.search = ""
    st.kinds = {}
    st.onlyHere = false
    st.view = "book"
    st.price = nil
    st.qty = nil
    local StationTabs = require("UI.HmGui.Views.Gameplay.StationTabs")
    if StationTabs.goTo then
        StationTabs.goTo("market")
    else
        require("UI.HmGui.Views.Gameplay.Station").tab = "market"
    end
end

local function renderContextMenu()
    if not contextMenu then return false end
    local item = contextMenu.item
    local style = ItemTiers.styleOf(item)
    local docked = Meridian and Meridian.docked ~= nil
    local win = Window:size()
    local winW, winH = win.x, win.y
    local s = math.max(0.75, math.min(1.25, winH / 1080)) * (GameState and GameState.ui and GameState.ui.hudScale or 1)

    local menuW, menuH = 196, 60
    local mx = math.max(8, math.min(winW - menuW * s - 8, contextMenu.x + 4))
    local my = math.max(8, math.min(winH - menuH * s - 8, contextMenu.y + 4))

    Gui:beginLayerAtPos(Vec2f(mx, my))
    Gui:beginVerticalContainer()
    Gui:setScale(s)
    Gui:setFixedWidth(menuW)
    Gui:setBackgroundColor(CARD_BG)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(CARD_BORDER)
    Gui:setPadding(8, 6)
    Gui:setSpacing(4)
    local overMenu = Gui:isMouseOver(FocusType.Mouse)

    Gui:text(fitText(item.displayName or "Item", NAME_FONT, 12, menuW - 16), Cache.Font(NAME_FONT, 12), style.color)

    Gui:beginStackContainer()
    Gui:setFixedSize(menuW - 16, 1)
    Gui:setBackgroundColor(RULE_COL)
    Gui:endContainer()

    Gui:beginStackContainer()
    Gui:setFixedSize(menuW - 16, 26)
    Gui:setPadding(6, 0)
    local overBtn = docked and Gui:isMouseOver(FocusType.Mouse)
    if overBtn then
        Gui:setBackgroundColor(Color(0.25, 0.82, 0.75, 0.24))
    end
    Gui:text(docked and "View on Market" or "View on Market (docked)",
        Cache.Font("TitilliumWebSemiBold", 12), docked and VALUE_COL or FOOTER_COL)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    Gui:endContainer()
    Gui:endLayer()

    local leftClick = Input:mouse():isPressed(MouseControl.Left)
    local esc = Input:keyboard():isPressed(Button.KeyboardEscape)
    if overBtn and leftClick then
        require("Shared.Audio.Sfx").play("ui_click", 0.7)
        openItemOnMarket(item)
        contextMenu = nil
        return true
    end
    if esc or (leftClick and not overMenu) then
        contextMenu = nil
    end
    return true
end

function ItemTooltip.renderOverlay()
    linkWasOver, linkOver = linkOver, false
    local target = hoveredItem
    hoveredItem = nil
    if renderContextMenu() then return end
    if not target then return end

    local data = ItemTiers.describe(target)
    if not data then return end

    local style = data.style
    local L = layout(data, style)
    local win = Window:size()
    local winW, winH = win.x, win.y
    local s = math.max(0.75, math.min(1.25, winH / 1080)) * (GameState and GameState.ui and GameState.ui.hudScale or 1)
    local mp = Input:mouse():position()
    local mx, my = mp.x, mp.y

    local cardW = CARD_W * s
    local cardH = L.height * s
    local margin = 8
    local gapX = 12

    -- Place closely to the right of the cursor and vertically aligned with it;
    -- flip to the left if it would overflow the right edge, and clamp strictly
    -- inside all four window bounds so it can never go off-screen.
    local x = mx + gapX
    if x + cardW > winW - margin then
        x = mx - cardW - gapX
    end
    local y = my - 6
    if y + cardH > winH - margin then
        y = winH - cardH - margin
    end
    x = math.max(margin, math.min(winW - cardW - margin, x))
    y = math.max(margin, math.min(winH - cardH - margin, y))

    Gui:beginLayerAtPos(Vec2f(x, y))

    -- Tooltip card with 3 px tier left accent stripe
    Gui:beginHorizontalContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setBackgroundColor(CARD_BG)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(CARD_BORDER)

    -- 3 px tier-colored left accent stripe
    Gui:beginStackContainer()
    Gui:setFixedWidth(3)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setBackgroundColor(style.color)
    Gui:endContainer()

    -- Main content column
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(CARD_W - 3)

    -- Header band with tier-tinted wash
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(CARD_W - 3)
    Gui:setPadding(11, 8)
    Gui:setSpacing(3)
    Gui:setBackgroundColor(style.headerTint)

    -- Row 1: Item Name + Tier Pill
    Gui:beginStackContainer()
    Gui:setFixedWidth(INNER_W)
    Gui:text(L.name, Cache.Font(NAME_FONT, NAME_SIZE), style.color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)

    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setPadding(5, 1)
    Gui:setBackgroundColor(style.bg)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(style.border)
    Gui:text(style.label, Cache.Font(PILL_FONT, PILL_SIZE), style.color)
    Gui:endContainer()
    Gui:endContainer()

    -- Row 2: Group + optional Slot/Class Badge
    Gui:beginStackContainer()
    Gui:setFixedWidth(INNER_W)
    Gui:text(L.group, Cache.Font(SMALL_FONT, SMALL_SIZE), LABEL_COL)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if L.badge then
        Gui:text(L.badge, Cache.Font(MONO_FONT, 10), LABEL_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    end
    Gui:endContainer()

    Gui:endContainer() -- header

    -- Divider
    Gui:beginStackContainer()
    Gui:setFixedSize(CARD_W - 3, 1)
    Gui:setBackgroundColor(RULE_COL)
    Gui:endContainer()

    -- Body
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(CARD_W - 3)
    Gui:setPadding(11, 8)
    Gui:setSpacing(5)

    -- Stats
    for _, row in ipairs(L.stats) do
        local vCol = row.tone == "good" and GOOD_COL or (row.tone == "warn" and WARN_COL or VALUE_COL)
        if row.below then
            Gui:beginVerticalContainer()
            Gui:setFixedWidth(INNER_W)
            Gui:setSpacing(0)
            Gui:text(row.label, Cache.Font(SMALL_FONT, SMALL_SIZE), LABEL_COL)
            Gui:text(row.below, Cache.Font(MONO_FONT, 11), vCol)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        else
            Gui:beginStackContainer()
            Gui:setFixedWidth(INNER_W)
            Gui:text(row.label, Cache.Font(SMALL_FONT, SMALL_SIZE), LABEL_COL)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:text(row.value, Cache.Font(MONO_FONT, 11), vCol)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        end
    end

    -- Active ability callout
    local ability = L.ability
    if ability then
        Gui:beginStackContainer()
        Gui:setFixedWidth(INNER_W)
        Gui:setPadding(7, 5)
        Gui:setBackgroundColor(ABIL_BG)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(ABIL_BORDER)
        textLines(ability, ABIL_FONT, 11, ABIL_TEXT)
        Gui:endContainer()
    end

    -- Description
    local description = L.description
    if description then
        Gui:beginStackContainer()
        Gui:setFixedSize(INNER_W, 1)
        Gui:setBackgroundColor(RULE_COL)
        Gui:endContainer()
        textLines(description, SMALL_FONT, SMALL_SIZE, DESC_COL)
    end

    -- Footer: Origin + Mass / Base Value
    Gui:beginStackContainer()
    Gui:setFixedSize(INNER_W, 1)
    Gui:setBackgroundColor(RULE_COL)
    Gui:endContainer()

    if L.footerStacked then
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(INNER_W)
        Gui:setSpacing(0)
        Gui:text(L.origin, Cache.Font(MONO_FONT, 10), FOOTER_COL)
        Gui:text(L.footerRight, Cache.Font(MONO_FONT, 10), VALUE_COL)
        Gui:endContainer()
    else
        Gui:beginStackContainer()
        Gui:setFixedWidth(INNER_W)
        Gui:text(L.origin, Cache.Font(MONO_FONT, 10), FOOTER_COL)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(L.footerRight, Cache.Font(MONO_FONT, 10), VALUE_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end

    Gui:endContainer() -- body
    Gui:endContainer() -- content col
    Gui:endContainer() -- card
    Gui:endLayer()     -- screen overlay
end

return ItemTooltip
