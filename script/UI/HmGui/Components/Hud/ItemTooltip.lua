--- WoW/EVE-style hoverable `[Item]` links and floating Meridian Hybrid tooltip
--- card (Design 3: dark glass + 3 px color-blind-safe tier left accent stripe,
--- tinted header wash, tier tag notched into the top-right corner, scannable stat rows, active
--- ability callout, and origin + mass/value footer).

local HoverIntent = require("UI.HmGui.Components.HoverIntent")
local Cache = require("Render.Cache")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

---@class ItemTooltip
local ItemTooltip = {}

local CARD_BG     = C.bgSolid
local CARD_BORDER = C.edgeBright
local RULE_COL    = C.hair
local LABEL_COL   = C.dim
local VALUE_COL   = C.text
local GOOD_COL    = C.friendly
local WARN_COL    = C.error
local DESC_COL    = C.sub
local FOOTER_COL  = C.muted
local ABIL_BG     = E.alpha(C.teal, 0.16)
local ABIL_BORDER = C.tealSoft
local ABIL_TEXT   = C.accentHi

local CARD_W = 296
local INNER_W = CARD_W - 26
-- The item's picture at the head of the card, and the header text beside it
local ICON = 38
local HEAD_W = INNER_W - ICON - 9

---@type ItemRef|nil
local hoveredItem = nil

---@type { item: ItemDefinition, x: number, y: number }|nil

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

---@param str string
---@param maxChars integer|nil
---@return string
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
    local fontName = opts.font or "RobotoMedium"
    local fontSize = math.max(12, math.floor((opts.size or 13) + 0.5))

    Gui:beginHorizontalContainer()
    if opts.width then Gui:setFixedWidth(opts.width) end
    Gui:setPadding(4, 1)
    Gui:setSpacing(0)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setBackgroundColor(style.bg)
    if opts.brackets ~= false then
        Gui:text("[", Cache.Font(fontName, fontSize) --[[@as Font]], style.color)
    end
    Gui:text(display .. (opts.brackets ~= false and "]" or ""), Cache.Font(fontName, fontSize) --[[@as Font]], style.color)
    local isOver = Gui:isMouseOver(FocusType.Mouse)
    Gui:endContainer()

    if isOver then linkOver = true end
    if isOver and item then
        hoveredItem = item
        -- The item's menu (ItemActions); a row the link sits in opens its
        -- own after this, which replaces it: one menu, the row's
        if Input:mouse():isPressed(MouseControl.Right) then
            require("UI.HmGui.Views.Gameplay.ItemActions").open(item, "link")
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
    fontName = fontName or "Roboto"
    size = size or 13
    baseColor = baseColor or VALUE_COL

    if not str:find("%[.-%]") then
        Gui:text(str, Cache.Font(fontName, size) --[[@as Font]], baseColor)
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
                Gui:text(tail, Cache.Font(fontName, size) --[[@as Font]], baseColor)
            end
            break
        end
        if s > pos then
            Gui:text(str:sub(pos, s - 1), Cache.Font(fontName, size) --[[@as Font]], baseColor)
        end
        local item = ItemTiers.resolveItem(token)
        if item then
            ItemTooltip.link(item, { font = "RobotoMedium", size = size })
        else
            Gui:text("[" .. token .. "]", Cache.Font(fontName, size) --[[@as Font]], baseColor)
        end
        pos = e + 1
    end

    Gui:endContainer()
end

-- Text measuring, in the card's own (unscaled) pixels: the card is laid out
-- at scale 1 and scaled as a whole, so widths measured with the font at its
-- nominal size are the widths it draws at.
---@param fontName string
---@param size number
---@param text string|nil
---@return number
local function textWidth(fontName, size, text)
    if text == nil or text == "" then return 0 end
    return (Cache.Font(fontName, size) --[[@as Font]]):getSize2(text).x
end

---@param fontName string
---@param size number
---@return number
local function lineHeight(fontName, size)
    return (Cache.Font(fontName, size) --[[@as Font]]):getLineHeight()
end

--- `text` cut to fit `maxW` pixels, with an ellipsis when cut.
---@param text string|nil
---@param fontName string
---@param size integer
---@param maxW number
---@return string
local function fitText(text, fontName, size, maxW)
    text = tostring(text or "")
    if textWidth(fontName, size, text) <= maxW then return text end
    -- Where each character ends, so a cut never splits a UTF-8 sequence
    -- (the text goes to the engine, which wants valid UTF-8)
    ---@type integer[]
    local ends = {}
    for at in text:gmatch("[%z\1-\127\194-\244][\128-\191]*()") do ends[#ends + 1] = (at --[[@as integer]]) - 1 end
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
---@param text string|nil
---@param fontName string
---@param size integer
---@param maxW number
---@param maxLines? integer
---@return string[]
local function wrapText(text, fontName, size, maxW, maxLines)
    ---@type string[]
    local lines = {}
    local cur = { line = "" }
    for word in tostring(text or ""):gmatch("%S+") do
        local candidate = cur.line == "" and word or (cur.line .. " " .. word)
        if textWidth(fontName, size, candidate) <= maxW then
            cur.line = candidate
        else
            if cur.line ~= "" then lines[#lines + 1] = cur.line end
            cur.line = fitText(word, fontName, size, maxW)
        end
    end
    if cur.line ~= "" then lines[#lines + 1] = cur.line end
    if maxLines and #lines > maxLines then
        ---@type string[]
        local kept = {}
        for i = 1, maxLines do kept[i] = lines[i] end
        -- The next line's first word didn't fit after this one, so this
        -- always cuts, and ends in the ellipsis
        kept[maxLines] = fitText(kept[maxLines] .. " " .. lines[maxLines + 1], fontName, size, maxW)
        lines = kept
    end
    return lines
end

local NAME_FONT, NAME_SIZE   = "RobotoMedium", 15
local TAG_FONT, TAG_SIZE     = "RobotoMedium", 12
local TAG_PAD_X, TAG_PAD_Y   = 5, 2
local TAG_SLANT              = 6  -- width of the tag's cut lower-left edge
local SMALL_FONT, SMALL_SIZE = "Roboto", 12
-- Values and the footer: the same face as the labels, a weight heavier
local VALUE_FONT             = "RobotoMedium"
local ABIL_FONT              = "RobotoMedium"
local COLUMN_GAP             = 10 -- least room between a row's left and right text
local DESC_MAX_LINES         = 5
local ABIL_MAX_LINES         = 3

---@class ItemTooltipStatRow
---@field tone? string
---@field label string
---@field value? string
---@field below? string

---@class ItemTooltipLayout
---@field name string
---@field tag string
---@field tagW number
---@field tagH number
---@field badge string|nil
---@field group string
---@field stats ItemTooltipStatRow[]
---@field ability string[]|nil
---@field description string[]|nil
---@field footerRight string
---@field origin string
---@field footerStacked? boolean
---@field height number

--- How the card's text is laid out: every string cut or wrapped to the card
--- so no two pieces can overlap, and the card's height from the result.
---@param data ItemTooltipData
---@param style ItemTierStyle
---@return ItemTooltipLayout
local function layout(data, style)
    ---@type ItemTooltipLayout
    local L = {
        name = "",
        tag = "",
        tagW = 0,
        tagH = 0,
        group = "",
        stats = {},
        footerRight = "",
        origin = "",
        height = 0,
    }
    -- Tier tag in the card's top-right corner ("T4"), clear of the text
    -- flow; the name keeps out from under it
    L.tag = "T" .. tostring(style.tier or 1)
    L.tagW = TAG_SLANT + textWidth(TAG_FONT, TAG_SIZE, L.tag) + 2 * TAG_PAD_X
    L.tagH = lineHeight(TAG_FONT, TAG_SIZE) + 2 * TAG_PAD_Y
    L.name = fitText(data.name, NAME_FONT, NAME_SIZE, HEAD_W - L.tagW)
    -- Group and optional slot/class badge (omitted for plain commodities)
    local hasBadge = data.badge and data.badge ~= ""
    local badgeW = hasBadge and textWidth(VALUE_FONT, SMALL_SIZE, data.badge) or 0
    L.badge = hasBadge and data.badge or nil
    L.group = fitText(data.group, SMALL_FONT, SMALL_SIZE,
        hasBadge and math.max(0, HEAD_W - badgeW - COLUMN_GAP) or HEAD_W)
    -- Stats: the value is measured first; a value too wide to share the row
    -- with its label goes on a line of its own under it
    L.stats = {}
    for _, st in ipairs(data.stats) do
        local value = tostring(st.value or "")
        local valueW = textWidth(VALUE_FONT, SMALL_SIZE, value)
        local labelW = textWidth(SMALL_FONT, SMALL_SIZE, st.label)
        ---@type ItemTooltipStatRow
        local row
        if valueW + COLUMN_GAP + math.min(labelW, 60) <= INNER_W then
            row = {
                tone = st.tone,
                label = fitText(st.label, SMALL_FONT, SMALL_SIZE, INNER_W - valueW - COLUMN_GAP),
                value = value,
            }
        else
            row = {
                tone = st.tone,
                label = fitText(st.label, SMALL_FONT, SMALL_SIZE, INNER_W),
                below = fitText(value, VALUE_FONT, SMALL_SIZE, INNER_W),
            }
        end
        L.stats[#L.stats + 1] = row
    end
    L.ability = data.ability and wrapText(data.ability, ABIL_FONT, SMALL_SIZE, INNER_W - 14, ABIL_MAX_LINES) or nil
    L.description = (data.description and #data.description > 0)
        and wrapText(data.description, SMALL_FONT, SMALL_SIZE, INNER_W, DESC_MAX_LINES) or nil
    -- Footer: mass and value on the right, the origin in what is left; both
    -- on their own lines when they can't share one
    L.footerRight = data.massText .. " · " .. data.priceText
    local rightW = textWidth(VALUE_FONT, SMALL_SIZE, L.footerRight)
    if rightW + COLUMN_GAP + 60 <= INNER_W then
        L.origin = fitText(data.origin, VALUE_FONT, SMALL_SIZE, INNER_W - rightW - COLUMN_GAP)
    else
        L.footerStacked = true
        L.origin = fitText(data.origin, VALUE_FONT, SMALL_SIZE, INNER_W)
        L.footerRight = fitText(L.footerRight, VALUE_FONT, SMALL_SIZE, INNER_W)
    end

    -- Height, as the containers below add it up (padding, spacing, lines)
    local small, value = lineHeight(SMALL_FONT, SMALL_SIZE), lineHeight(VALUE_FONT, SMALL_SIZE)
    local rows = lineHeight(NAME_FONT, NAME_SIZE)
        + 3 + math.max(small, value)
    ---@type number
    local h = 8 + math.max(ICON, rows) + 8       -- header
    h = h + 1                                    -- divider
    ---@type { body: number, items: integer }
    local acc = { body = 0, items = 0 }
    for _, row in ipairs(L.stats) do
        acc.body = acc.body + (row.below and (small + value) or math.max(small, value))
        acc.items = acc.items + 1
    end
    if L.ability then
        acc.body = acc.body + 10 + #L.ability * lineHeight(ABIL_FONT, SMALL_SIZE)
        acc.items = acc.items + 1
    end
    if L.description then
        acc.body = acc.body + 1 + #L.description * small
        acc.items = acc.items + 2
    end
    acc.body = acc.body + 1 + (L.footerStacked and 2 * value or value)
    acc.items = acc.items + 2
    h = h + 8 + acc.body + math.max(0, acc.items - 1) * 5 + 8 + 2 -- body padding, spacing, border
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
        Gui:text(line, Cache.Font(fontName, size) --[[@as Font]], color)
    end
    Gui:endContainer()
end

--- Render the floating Meridian Hybrid item tooltip right beside the mouse cursor
--- if any `[Item]` link or item row was hovered this frame. Uses `beginLayerAtPos`
--- so positioning is in exact window pixels (never drifted by parent layout or scale)
--- and clamps strictly inside all four window edges.
---@param item ItemDefinition|nil
local function openItemOnMarket(item)
    if not item or not item.id then return end
    local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
    local st = S.state.market
    st.itemId = item.id
    require("UI.HmGui.Views.Gameplay.StationFrame").clearSearch("market")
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

--- Show an item on the Market tab (docked).
---@param item ItemDefinition
function ItemTooltip.openOnMarket(item)
    openItemOnMarket(item)
end

---@type HoverIntentState<ItemRef>
local intent = HoverIntent.new()

function ItemTooltip.renderOverlay()
    linkWasOver, linkOver = linkOver, false
    local hovered = hoveredItem
    hoveredItem = nil
    if require("UI.HmGui.Views.Gameplay.ContextMenu").isOpen() then hovered = nil end
    -- Shown after a short hover and faded in and out (HoverIntent), keyed by
    -- the item so a fitting or a row redrawn each frame counts as the same
    local def = hovered and ItemTiers.resolveItem(hovered)
    local key = def and tostring(def.id) or (hovered and tostring(hovered)) or nil
    local target, alpha = HoverIntent.step(intent, hovered, key)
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
    Gui:setAlpha(alpha)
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

    -- Header band with tier-tinted wash: the item's picture, then its name
    -- and group beside it, and the tier tag on the corner above them
    Gui:beginStackContainer()
    Gui:setFixedWidth(CARD_W - 3)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(CARD_W - 3)
    Gui:setPadding(11, 8)
    Gui:setSpacing(9)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setBackgroundColor(style.headerTint)

    local item = ItemTiers.resolveItem(target)
    local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")
    Gui:beginStackContainer()
    Gui:setFixedSize(ICON, ICON)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(style.border)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    local tex = StationFrame.itemTexture(item)
    if tex then
        Gui:image(tex)
        Gui:setFixedSize(ICON - 2, ICON - 2)
    else
        require("UI.HmGui.Components.LineIcon").draw(StationFrame.iconKind(item), ICON - 12, style.color)
    end
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(HEAD_W)
    Gui:setSpacing(3)

    -- Row 1: Item Name
    Gui:beginStackContainer()
    Gui:setFixedWidth(HEAD_W)
    Gui:text(L.name, Cache.Font(NAME_FONT, NAME_SIZE), style.color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    -- Row 2: Group + optional Slot/Class Badge
    Gui:beginStackContainer()
    Gui:setFixedWidth(HEAD_W)
    Gui:text(L.group, Cache.Font(SMALL_FONT, SMALL_SIZE), LABEL_COL)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if L.badge then
        Gui:text(L.badge, Cache.Font(VALUE_FONT, SMALL_SIZE), LABEL_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    end
    Gui:endContainer()

    Gui:endContainer() -- name and group
    Gui:endContainer() -- picture and text

    -- Tier tag: a solid block in the tier colour, its lower-left edge cut
    -- on a slant (strips stepping down to it)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    for i = 1, TAG_SLANT do
        Gui:beginStackContainer()
        Gui:setFixedSize(1, L.tagH * i / (TAG_SLANT + 1))
        Gui:setBackgroundColor(style.color)
        Gui:endContainer()
    end
    Gui:beginStackContainer()
    Gui:setPadding(TAG_PAD_X, TAG_PAD_Y)
    Gui:setBackgroundColor(style.color)
    Gui:text(L.tag, Cache.Font(TAG_FONT, TAG_SIZE), CARD_BG)
    Gui:endContainer()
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
            Gui:text(row.below, Cache.Font(VALUE_FONT, SMALL_SIZE), vCol)
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            Gui:endContainer()
        else
            Gui:beginStackContainer()
            Gui:setFixedWidth(INNER_W)
            Gui:text(row.label, Cache.Font(SMALL_FONT, SMALL_SIZE), LABEL_COL)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:text(row.value, Cache.Font(VALUE_FONT, SMALL_SIZE), vCol)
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
        textLines(ability, ABIL_FONT, SMALL_SIZE, ABIL_TEXT)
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
        Gui:text(L.origin, Cache.Font(VALUE_FONT, SMALL_SIZE), FOOTER_COL)
        Gui:text(L.footerRight, Cache.Font(VALUE_FONT, SMALL_SIZE), VALUE_COL)
        Gui:endContainer()
    else
        Gui:beginStackContainer()
        Gui:setFixedWidth(INNER_W)
        Gui:text(L.origin, Cache.Font(VALUE_FONT, SMALL_SIZE), FOOTER_COL)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(L.footerRight, Cache.Font(VALUE_FONT, SMALL_SIZE), VALUE_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end

    Gui:endContainer() -- body
    Gui:endContainer() -- content col
    Gui:endContainer() -- card
    Gui:endLayer()     -- screen overlay
end

return ItemTooltip
