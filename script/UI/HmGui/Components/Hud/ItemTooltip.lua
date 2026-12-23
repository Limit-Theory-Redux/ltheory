--- WoW/EVE-style hoverable `[Item]` links and floating Meridian Hybrid tooltip
--- card (Design 3: dark glass + 3 px color-blind-safe tier left accent stripe,
--- tinted header wash, tier tag notched into the top-right corner, scannable stat rows, active
--- ability callout, and origin + mass/value footer).

local HoverIntent = require("UI.HmGui.Components.HoverIntent")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local E = require("UI.HmGui.Styles.EdgeStyle")
local TooltipFrame = require("UI.HmGui.Components.Hud.TooltipFrame")
local C = E.color

---@class (exact) ItemCardBand
---@field label string
---@field fill Color
---@field ink Color

---@class (exact) ItemCardOpts
---@field scale number screen pixels to a design pixel
---@field width number design pixels
---@field height number design pixels
---@field fill Color
---@field border Color
---@field count? integer how many there are, shown on the picture when more than one
---@field note? string a line under the attributes
---@field band? ItemCardBand a bar along the bottom: what state the card is in

---@class (exact) ItemTooltip
---@field linkHeldMouse fun(): boolean
---@field hover fun(itemOrId: ItemRef|nil)
---@field link fun(itemOrId: ItemRef|nil, opts?: { font?: string, size?: integer, maxChars?: integer, width?: number, brackets?: boolean }|nil)
---@field renderTextWithLinks fun(text: string, fontName?: string|nil, size?: integer|nil, baseColor?: Color|nil)
---@field openOnMarket fun(item: ItemDefinition)
---@field card fun(target: ItemRef, opts: ItemCardOpts): boolean
---@field renderOverlay fun()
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
-- The item's picture at the head of the card
local ICON = 38

local FONT_WEIGHT = {
    Roboto = "regular",
    RobotoLight = "light",
    RobotoMedium = "medium",
    RobotoBold = "bold",
    RobotoThin = "thin",
    regular = "regular",
    light = "light",
    medium = "medium",
    bold = "bold",
    thin = "thin",
}

--- Resolve an inline link font via `EdgeStyle.font` / `EdgeStyle.mono` so
--- every link enforces the 12px design / 11px effective on-screen floor.
---@param fontName string|nil
---@param size number|nil
---@return Font
local function resolveLinkFont(fontName, size)
    local reqSize = math.floor((size or E.type.body) + 0.5)
    if fontName == "FiraMono" or fontName == "FiraMonoMedium" then
        return E.mono(reqSize, fontName == "FiraMonoMedium")
    end
    local weight = FONT_WEIGHT[fontName or "RobotoMedium"] or "regular"
    return E.font(reqSize, weight)
end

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
    local linkFont = resolveLinkFont(opts.font or "RobotoMedium", opts.size or E.type.body)

    Gui:beginHorizontalContainer()
    if opts.width then Gui:setFixedWidth(opts.width) end
    Gui:setPadding(4, 1)
    Gui:setSpacing(0)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setBackgroundColor(style.bg)
    if opts.brackets ~= false then
        Gui:text("[", linkFont, style.color)
    end
    Gui:text(display .. (opts.brackets ~= false and "]" or ""), linkFont, style.color)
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
    local textSize = size or E.type.body
    local textFont = resolveLinkFont(fontName or "Roboto", textSize)
    baseColor = baseColor or VALUE_COL

    if not str:find("%[.-%]") then
        Gui:text(str, textFont, baseColor)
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
                Gui:text(tail, textFont, baseColor)
            end
            break
        end
        if s > pos then
            Gui:text(str:sub(pos, s - 1), textFont, baseColor)
        end
        local item = ItemTiers.resolveItem(token)
        if item then
            ItemTooltip.link(item, { font = "RobotoMedium", size = textSize })
        else
            Gui:text("[" .. token .. "]", textFont, baseColor)
        end
        pos = e + 1
    end

    Gui:endContainer()
end

--- `text` broken into lines no wider than `maxW` (at spaces; a word wider
--- than a line is cut), at most `maxLines` of them, the last one ending in
--- an ellipsis when there was more.
---@param text string|nil
---@param font Font
---@param maxW number
---@param maxLines? integer
---@return string[]
local function wrapText(text, font, maxW, maxLines)
    ---@type string[]
    local lines = {}
    local cur = { line = "" }
    for word in tostring(text or ""):gmatch("%S+") do
        local candidate = cur.line == "" and word or (cur.line .. " " .. word)
        if TooltipFrame.textWidth(font, candidate) <= maxW then
            cur.line = candidate
        else
            if cur.line ~= "" then lines[#lines + 1] = cur.line end
            cur.line = E.truncate(word, font, maxW)
        end
    end
    if cur.line ~= "" then lines[#lines + 1] = cur.line end
    if maxLines and #lines > maxLines then
        ---@type string[]
        local kept = {}
        for i = 1, maxLines do kept[i] = lines[i] end
        -- The next line's first word didn't fit after this one, so this
        -- always cuts, and ends in the ellipsis
        kept[maxLines] = E.truncate(kept[maxLines] .. " " .. lines[maxLines + 1], font, maxW)
        lines = kept
    end
    return lines
end

local NAME_WEIGHT, NAME_SIZE   = "medium", 15
local TAG_WEIGHT, TAG_SIZE     = "medium", 12
local TAG_PAD_X, TAG_PAD_Y     = 5, 2
local TAG_SLANT                = 6  -- width of the tag's cut lower-left edge
local SMALL_WEIGHT, SMALL_SIZE = "regular", 12
-- Values and the footer: the same face as the labels, a weight heavier
local VALUE_WEIGHT             = "medium"
local ABIL_WEIGHT              = "medium"
local COLUMN_GAP               = 10 -- least room between a row's left and right text
local DESC_MAX_LINES           = 5
local ABIL_MAX_LINES           = 3

---@class (exact) ItemTooltipStatRow
---@field tone? string
---@field label string
---@field value? string
---@field below? string

---@class (exact) ItemTooltipLayout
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
---@param s number
---@param innerW number
---@param headW number
---@return ItemTooltipLayout
local function layout(data, style, s, innerW, headW)
    local nameFont = TooltipFrame.font(NAME_SIZE, NAME_WEIGHT, s)
    local tagFont = TooltipFrame.font(TAG_SIZE, TAG_WEIGHT, s)
    local smallFont = TooltipFrame.font(SMALL_SIZE, SMALL_WEIGHT, s)
    local valueFont = TooltipFrame.font(SMALL_SIZE, VALUE_WEIGHT, s)
    local abilFont = TooltipFrame.font(SMALL_SIZE, ABIL_WEIGHT, s)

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
    L.tagW = TAG_SLANT + TooltipFrame.textWidth(tagFont, L.tag) + 2 * TAG_PAD_X
    L.tagH = TooltipFrame.lineHeight(tagFont) + 2 * TAG_PAD_Y
    L.name = E.truncate(tostring(data.name or ""), nameFont, math.max(0, headW - L.tagW))
    -- Group and optional slot/class badge (omitted for plain commodities)
    local hasBadge = data.badge and data.badge ~= ""
    local badgeW = hasBadge and TooltipFrame.textWidth(valueFont, data.badge) or 0
    L.badge = hasBadge and E.truncate(data.badge, valueFont, headW) or nil
    L.group = E.truncate(tostring(data.group or ""), smallFont,
        hasBadge and math.max(0, headW - badgeW - COLUMN_GAP) or headW)
    -- Stats: the value is measured first; a value too wide to share the row
    -- with its label goes on a line of its own under it
    L.stats = {}
    for _, st in ipairs(data.stats) do
        local value = tostring(st.value or "")
        local valueW = TooltipFrame.textWidth(valueFont, value)
        local labelW = TooltipFrame.textWidth(smallFont, st.label)
        ---@type ItemTooltipStatRow
        local row
        if valueW + COLUMN_GAP + math.min(labelW, 60) <= innerW then
            row = {
                tone = st.tone,
                label = E.truncate(tostring(st.label or ""), smallFont, math.max(0, innerW - valueW - COLUMN_GAP)),
                value = value,
            }
        else
            row = {
                tone = st.tone,
                label = E.truncate(tostring(st.label or ""), smallFont, innerW),
                below = E.truncate(value, valueFont, innerW),
            }
        end
        L.stats[#L.stats + 1] = row
    end
    L.ability = data.ability and wrapText(data.ability, abilFont, math.max(0, innerW - 14), ABIL_MAX_LINES) or nil
    L.description = (data.description and #data.description > 0)
        and wrapText(data.description, smallFont, innerW, DESC_MAX_LINES) or nil
    -- Footer: mass and value on the right, the origin in what is left; both
    -- on their own lines when they can't share one
    L.footerRight = data.massText .. " · " .. data.priceText
    local rightW = TooltipFrame.textWidth(valueFont, L.footerRight)
    if rightW + COLUMN_GAP + 60 <= innerW then
        L.origin = E.truncate(tostring(data.origin or ""), valueFont, math.max(0, innerW - rightW - COLUMN_GAP))
    else
        L.footerStacked = true
        L.origin = E.truncate(tostring(data.origin or ""), valueFont, innerW)
        L.footerRight = E.truncate(L.footerRight, valueFont, innerW)
    end

    -- Height, as the containers below add it up (padding, spacing, lines)
    local small, value = TooltipFrame.lineHeight(smallFont), TooltipFrame.lineHeight(valueFont)
    local rows = TooltipFrame.lineHeight(nameFont)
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
        acc.body = acc.body + 10 + #L.ability * TooltipFrame.lineHeight(abilFont)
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
---@param font Font
---@param color Color
local function textLines(lines, font, color)
    Gui:beginVerticalContainer()
    Gui:setSpacing(0)
    for _, line in ipairs(lines) do
        Gui:text(line, font, color)
    end
    Gui:endContainer()
end

--- The head of the card, washed in the tier's colour: the item's picture,
--- its name and group beside it, and the tier tag on the corner above them.
---@param target ItemRef
---@param L ItemTooltipLayout
---@param style ItemTierStyle
---@param cardW number
---@param headW number
---@param s number
---@param count? integer how many there are, on the picture when more than one
local function header(target, L, style, cardW, headW, s, count)
    local nameFont = TooltipFrame.font(NAME_SIZE, NAME_WEIGHT, s)
    local tagFont = TooltipFrame.font(TAG_SIZE, TAG_WEIGHT, s)
    local smallFont = TooltipFrame.font(SMALL_SIZE, SMALL_WEIGHT, s)
    local valueFont = TooltipFrame.font(SMALL_SIZE, VALUE_WEIGHT, s)
    Gui:beginStackContainer()
    Gui:setFixedWidth(cardW - 3)
    Gui:setClipping(true)
    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(cardW - 3)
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
    if count and count > 1 then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
        Gui:setPadding(3, 0)
        Gui:setBackgroundColor(CARD_BG)
        Gui:text("×" .. count, smallFont, DESC_COL)
        Gui:endContainer()
    end
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(headW)
    Gui:setSpacing(3)

    -- Row 1: Item Name
    Gui:beginStackContainer()
    Gui:setFixedWidth(headW)
    Gui:setClipping(true)
    Gui:text(L.name, nameFont, style.color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    -- Row 2: Group + optional Slot/Class Badge
    Gui:beginStackContainer()
    Gui:setFixedWidth(headW)
    Gui:setClipping(true)
    Gui:text(L.group, smallFont, LABEL_COL)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if L.badge then
        Gui:text(L.badge, valueFont, LABEL_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    end
    Gui:endContainer()

    Gui:endContainer() -- name and group
    Gui:endContainer() -- picture and text

    -- Tier tag: a solid block in the tier colour, its lower-left edge cut
    -- on a slant (strips stepping down to it). The fade, past its edge, is for
    -- having no shadow: the strips' would add up to a black box.
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    for i = 1, TAG_SLANT do
        Gui:beginStackContainer()
        Gui:setFixedSize(1, L.tagH * i / (TAG_SLANT + 1))
        Gui:setBackgroundColor(style.color)
        Gui:setBackgroundFade("left", L.tagW, 0)
        Gui:endContainer()
    end
    Gui:beginStackContainer()
    Gui:setPadding(TAG_PAD_X, TAG_PAD_Y)
    Gui:setBackgroundColor(style.color)
    Gui:setBackgroundFade("left", L.tagW, 0)
    Gui:text(L.tag, tagFont, CARD_BG)
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer() -- header
end

--- One attribute: its label on the left, its value on the right (or on a
--- line of its own under it, when it is too long).
---@param row ItemTooltipStatRow
---@param innerW number
---@param s number
local function statRow(row, innerW, s)
    local smallFont = TooltipFrame.font(SMALL_SIZE, SMALL_WEIGHT, s)
    local valueFont = TooltipFrame.font(SMALL_SIZE, VALUE_WEIGHT, s)
    local vCol = row.tone == "good" and GOOD_COL or (row.tone == "warn" and WARN_COL or VALUE_COL)
    if row.below then
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(innerW)
        Gui:setSpacing(0)
        Gui:text(row.label, smallFont, LABEL_COL)
        Gui:text(row.below, valueFont, vCol)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    else
        Gui:beginStackContainer()
        Gui:setFixedWidth(innerW)
        Gui:text(row.label, smallFont, LABEL_COL)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(row.value, valueFont, vCol)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
end

--- The active ability's callout.
---@param ability string[]
---@param innerW number
---@param s number
local function abilityBox(ability, innerW, s)
    local abilFont = TooltipFrame.font(SMALL_SIZE, ABIL_WEIGHT, s)
    Gui:beginStackContainer()
    Gui:setFixedWidth(innerW)
    Gui:setPadding(7, 5)
    Gui:setBackgroundColor(ABIL_BG)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(ABIL_BORDER)
    textLines(ability, abilFont, ABIL_TEXT)
    Gui:endContainer()
end

local BAND_H = 24 -- a card's bar along the bottom
local CARD_PAD = 7

--- An item as a card on a page: the tooltip's head and attributes, without
--- its description and footer, at a fixed size so a row of them lines up.
--- Attributes that don't fit are left for the tooltip, which then shows on
--- hover. Returns whether the mouse is over it.
---@param target ItemRef
---@param opts ItemCardOpts
---@return boolean hover
function ItemTooltip.card(target, opts)
    local s, cardW = opts.scale, opts.width
    local data = ItemTiers.describe(target)
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setFixedSize(cardW, opts.height)
    Gui:setClipping(true)
    Gui:setBackgroundColor(opts.fill)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    if data then
        local style = data.style
        local innerW = cardW - 27
        local headW = innerW - ICON - 9
        local L = layout(data, style, s, innerW, headW)
        Gui:beginStackContainer()
        Gui:setFixedWidth(5)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
        Gui:setBackgroundColor(style.color)
        Gui:endContainer()

        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
        Gui:setFixedWidth(cardW - 5)
        header(target, L, style, cardW - 2, headW, s, opts.count)
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(cardW - 5)
        Gui:setPadding(11, CARD_PAD)
        Gui:setSpacing(3)
        -- Room for the attributes, down to the bar
        local smallFont = TooltipFrame.font(SMALL_SIZE, SMALL_WEIGHT, s)
        local line = math.max(TooltipFrame.lineHeight(smallFont),
            TooltipFrame.lineHeight(TooltipFrame.font(SMALL_SIZE, VALUE_WEIGHT, s)))
        local nameH = TooltipFrame.lineHeight(TooltipFrame.font(NAME_SIZE, NAME_WEIGHT, s))
        local room = opts.height - 16 - math.max(ICON, nameH + 3 + line) - 2 * CARD_PAD - BAND_H - 2
        if L.ability then room = room - (#L.ability * line + 13) end
        if opts.note then room = room - (line + 3) end
        local cut = false
        for _, row in ipairs(L.stats) do
            local h = row.below and 2 * line or line
            if room < h then
                cut = true
                break
            end
            room = room - h - 3
            statRow(row, innerW, s)
        end
        if L.ability then abilityBox(L.ability, innerW, s) end
        if opts.note then Gui:text(E.truncate(opts.note, smallFont, innerW), smallFont, C.gold) end
        Gui:endContainer()
        Gui:endContainer()
        if cut and hover then ItemTooltip.hover(target) end
    end
    local band = opts.band
    if band then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
        Gui:setFixedHeight(BAND_H)
        Gui:setPadding(12, 0)
        Gui:setBackgroundColor(band.fill)
        Gui:text(band.label, TooltipFrame.font(SMALL_SIZE, VALUE_WEIGHT, s), band.ink)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
    end
    -- The border last, over the stripe and the bar
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBorderWidth(2)
    Gui:setBorderColor(opts.border)
    Gui:endContainer()
    Gui:endContainer()
    return hover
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
    local s = TooltipFrame.scale()
    local cardW = TooltipFrame.fitWidth(CARD_W, s)
    local innerW = cardW - 26
    local headW = innerW - ICON - 9
    local L = layout(data, style, s, innerW, headW)

    local opened = TooltipFrame.begin({
        layout = "horizontal",
        width = cardW,
        boosted = true,
        height = L.height,
        scale = s,
        alpha = alpha,
        bg = CARD_BG,
        borderColor = CARD_BORDER,
        gapX = 12,
        offsetY = -6,
        margin = 8,
    })
    if not opened then return end

    local smallFont = TooltipFrame.font(SMALL_SIZE, SMALL_WEIGHT, s)
    local valueFont = TooltipFrame.font(SMALL_SIZE, VALUE_WEIGHT, s)

    -- 3 px tier-colored left accent stripe
    Gui:beginStackContainer()
    Gui:setFixedWidth(3)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setBackgroundColor(style.color)
    Gui:endContainer()

    -- Main content column
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(cardW - 3)

    header(target, L, style, cardW, headW, s)

    -- Divider
    Gui:beginStackContainer()
    Gui:setFixedSize(cardW - 3, 1)
    Gui:setBackgroundColor(RULE_COL)
    Gui:endContainer()

    -- Body
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(cardW - 3)
    Gui:setPadding(11, 8)
    Gui:setSpacing(5)
    Gui:setClipping(true)

    for _, row in ipairs(L.stats) do statRow(row, innerW, s) end
    if L.ability then abilityBox(L.ability, innerW, s) end

    -- Description
    local description = L.description
    if description then
        Gui:beginStackContainer()
        Gui:setFixedSize(innerW, 1)
        Gui:setBackgroundColor(RULE_COL)
        Gui:endContainer()
        textLines(description, smallFont, DESC_COL)
    end

    -- Footer: Origin + Mass / Base Value
    Gui:beginStackContainer()
    Gui:setFixedSize(innerW, 1)
    Gui:setBackgroundColor(RULE_COL)
    Gui:endContainer()

    if L.footerStacked then
        Gui:beginVerticalContainer()
        Gui:setFixedWidth(innerW)
        Gui:setSpacing(0)
        Gui:text(L.origin, valueFont, FOOTER_COL)
        Gui:text(L.footerRight, valueFont, VALUE_COL)
        Gui:endContainer()
    else
        Gui:beginStackContainer()
        Gui:setFixedWidth(innerW)
        Gui:text(L.origin, valueFont, FOOTER_COL)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(L.footerRight, valueFont, VALUE_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end

    Gui:endContainer() -- body
    Gui:endContainer() -- content col
    TooltipFrame.finish()
end

return ItemTooltip
