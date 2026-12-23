--- Show info: one pane docked on the right of the screen with all the game
--- knows of a thing -- an item, a ship, a station, a system or a faction.
--- Opened by a left click on a name anywhere (RichText links) or "Show info"
--- in a right-click menu (ContextMenu, `opts.info`); closed by Escape, a
--- click outside it, or its own close mark. One at a time: opening another
--- replaces it.
---
--- An item: its icon, kind and tier, what it does (its stats), its
--- description, its price here over time (PriceHistory) against its base
--- price, and the recipes that make it and use it -- their goods are names
--- too, so a click walks the production chain.
---
--- Drawn over everything once a frame (`ShowInfo.render`, from the in-game
--- and station views).
local UIMouse = require("Input.UIMouse")
local Motion = require("UI.HmGui.Components.Motion")
local LineIcon = require("UI.HmGui.Components.LineIcon")
local RichText = require("UI.HmGui.Components.Hud.RichText")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local LoreData = require("Shared.Data.LoreData")
local Copy = require("Shared.Copy")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

---@class (exact) ShowInfo
---@field over boolean
---@field open fun(ref: RichRef)
---@field close fun(): boolean
---@field isOpen fun(): boolean
---@field action fun(ref: RichRef): ContextMenuAction
---@field roleLabel fun(role: string): string
---@field render fun()
local ShowInfo = {}

local WIDTH = 380
local PAD = 22
local INNER = WIDTH - 2 * PAD
local HEADER_TEXT_W = INNER - 40 - 12 - 22 - 8
local MAX_RECIPES = 6
local PANEL_BG = E.alpha(C.panel, 0.90)

---@type RichRef|nil
local shown = nil
--- Opened this frame: the click that opened it does not close it
local fresh = false
--- Incremented on each ShowInfo.open call so scroll position resets to top
local openSeq = 0

--- Whether the cursor was over the pane last frame.
ShowInfo.over = false

--- Show what is known of `ref`.
---@param ref RichRef
function ShowInfo.open(ref)
    shown = ref
    fresh = true
    openSeq = openSeq + 1
end

--- Close it. Returns whether it was open.
---@return boolean
function ShowInfo.close()
    local was = shown ~= nil
    shown = nil
    ShowInfo.over = false
    return was
end

---@return boolean
function ShowInfo.isOpen()
    return shown ~= nil
end

--- The menu entry for a right-click menu.
---@param ref RichRef
---@return ContextMenuAction
function ShowInfo.action(ref)
    return { label = "Show info", enabled = true, run = function() ShowInfo.open(ref) end }
end

------------------------------------------------------------------------------
-- Pieces

---@param text string
---@param size number
---@param color Color|nil
---@param weight string|nil
local function line(text, size, color, weight)
    RichText.text(text, E.font(size, weight), color or C.text)
end

--- A paragraph with the names in it as links.
---@param text string
---@param size number
---@param color Color
---@param width number
local function prose(text, size, color, width)
    RichText.paragraph(text, "Roboto", E.effectiveSize(size), color, width)
end

--- A label and its value on one line, the value right.
---@param width number
---@param label string
---@param value string
---@param color Color|nil
local function row(width, label, value, color)
    local labelFont = E.font(12)
    local valFont = E.mono(12)
    local valStr = tostring(value or "")
    local minLabelW = math.min(math.ceil(labelFont:getSize(label).z), math.floor(width * 0.45))
    local maxValW = math.max(24, width - minLabelW - 8)
    local rightW = math.min(math.ceil(valFont:getSize(valStr).z), maxValW)
    E.splitRow(width, label, function()
        RichText.text(valStr, valFont, color or C.text)
    end, {
        height = 20,
        leftFont = labelFont,
        leftColor = C.sub,
        rightWidth = rightW,
        minLeftWidth = minLabelW,
    })
end

---@param title string
---@param width number
local function section(title, width)
    E.gap(1, 6)
    E.label(title, C.dim)
    E.hairline(width)
end

--- A price over time: a line through the samples, scaled to their range.
---@param samples (number|false)[]
---@param w number
---@param h number
local function sparkline(samples, w, h)
    local lo, hi = math.huge, -math.huge
    ---@type { [1]: integer, [2]: number }[]
    local pts = {}
    for i, v in ipairs(samples) do
        if v then
            lo, hi = math.min(lo, v), math.max(hi, v)
            pts[#pts + 1] = { i, v }
        end
    end
    Gui:beginStackContainer()
    Gui:setFixedSize(w, h)
    Gui:setBackgroundColor(C.hairSoft)
    if #pts >= 2 then
        local n = #samples
        local span = math.max(hi - lo, hi * 0.02, 1e-6)
        local rising = pts[#pts][2] >= pts[1][2]
        local color = rising and C.friendly or C.hostile
        for i = 2, #pts do
            local a, b = pts[i - 1], pts[i]
            local x1, x2 = (a[1] - 1) / (n - 1), (b[1] - 1) / (n - 1)
            local y1 = 0.9 - 0.8 * (a[2] - lo) / span
            local y2 = 0.9 - 0.8 * (b[2] - lo) / span
            Gui:strokeBetween(color, x1, y1, x2, y2, 0, 1.5)
            Gui:setFixedSize(w, h)
        end
    end
    Gui:endContainer()
end

--- The station whose prices to show: the one docked at, else one in this
--- system with a price record for the item.
---@param itemId integer
---@return (number|false)[]|nil samples, string|nil station name
local function priceSeries(itemId)
    local PriceHistory = require("Modules.Economy.Managers.PriceHistory")
    ---@type Meridian|nil
    local g = rawget(_G, "Meridian")
    if g and g.docked and g.docked.key then
        local s = PriceHistory:get(g.docked.key, itemId)
        if s then return s, g.docked.label end
    end
    local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
    local here = g and g.currentSystemId
    for key, ledger in pairs(GalaxyEconomy.stations or {}) do
        if ledger.systemId == here then
            local s = PriceHistory:get(key, itemId)
            if s then return s, ledger.label end
        end
    end
    return nil, nil
end

--- "2 Iron Ore + 1 Carbon" (names are links)
---@param list { item: ItemDefinition, count: integer }[]
---@return string
local function goods(list)
    ---@type string[]
    local parts = {}
    for _, io in ipairs(list) do
        parts[#parts + 1] = string.format("%d %s", io.count, io.item.displayName)
    end
    return table.concat(parts, " + ")
end

---@param item ItemDefinition
---@param width number
local function recipes(item, width)
    local Productions = require("Shared.Registries.Productions")
    ---@type ProductionDefinition[]
    local made = {}
    ---@type ProductionDefinition[]
    local used = {}
    for _, def in ipairs(Productions:getAll()) do
        for _, o in ipairs(def.outputs) do
            if o.item.id == item.id then made[#made + 1] = def break end
        end
        for _, i in ipairs(def.inputs) do
            if i.item.id == item.id then used[#used + 1] = def break end
        end
    end
    ---@param title string
    ---@param list ProductionDefinition[]
    ---@param side string "inputs" or "outputs": what to list of each
    local function block(title, list, side)
        if #list == 0 then return end
        section(string.format("%s (%d)", title, #list), width)
        for i = 1, math.min(#list, MAX_RECIPES) do
            local def = list[i]
            line(def.displayName, 13, C.text, "medium")
            prose(goods(def[side]), 12, C.sub, width)
        end
        if #list > MAX_RECIPES then line(string.format("and %d more", #list - MAX_RECIPES), 12, C.dim) end
    end
    block("Made by", made, "inputs")
    block("Used by", used, "outputs")
end

------------------------------------------------------------------------------
-- What it says of each kind

---@param ref RichRef
---@param width number
local function itemBody(ref, width)
    local item = ItemTiers.resolveItem(ref.id)
    local d = item and ItemTiers.describe(item)
    if not item or not d then
        line("Nothing is known of it.", 13, C.dim)
        return
    end
    for _, st in ipairs(d.stats or {}) do
        local tone = st.tone == "warn" and C.hostile or (st.tone == "good" and C.friendly or nil)
        row(width, st.label, tostring(st.value or ""), tone)
    end
    if d.ability then
        E.gap(1, 4)
        E.para(d.ability, E.font(12, "medium"), C.teal, width)
    end
    if d.description and #d.description > 0 then
        E.gap(1, 4)
        prose(d.description, 13, C.sub, width)
    end
    section("Price", width)
    row(width, "Base price", d.priceText)
    local samples, where = priceSeries(item.id)
    if samples then
        local last = nil
        for i = #samples, 1, -1 do
            if samples[i] then last = samples[i] break end
        end
        if last then row(width, "At " .. (where or "this station"), PlayerWallet.format(last)) end
        E.gap(1, 2)
        sparkline(samples, width, 44)
    else
        line("No price record here yet.", 12, C.dim)
    end
    row(width, "Volume / Mass", d.massText)
    if d.origin then row(width, "From", d.origin) end
    recipes(item, width)
end

--- Human-readable label for an NPC role key (from res/data/npcs.toml, with a
--- camelCase fallback if a role key is missing from config).
---@param role string
---@return string
function ShowInfo.roleLabel(role)
    return Copy.roleLabel(role)
end

---@param ref RichRef
---@param width number
local function shipBody(ref, width)
    ---@type Meridian|nil
    local g = rawget(_G, "Meridian")
    local entity = ref.entity
    local record = entity and g and g.npcs and g.npcs:recordOf(entity) or nil
    if not g or not record then
        line("Out of sensor range.", 13, C.dim)
        return
    end
    local Factions = require("Modules.NPC.Factions")
    local Reputation = require("Modules.NPC.Reputation")
    row(width, "Faction", Factions.name(record.faction))
    if record.faction ~= Factions.Player then
        local standing = Reputation:describe(record.faction)
        row(width, "Standing", standing:sub(1, 1):upper() .. standing:sub(2),
            Reputation:isHostile(record.faction) and C.hostile or (Reputation:isFriendly(record.faction) and C.friendly or nil))
    end
    if record.role then row(width, "Role", ShowInfo.roleLabel(record.role)) end
    local here = g:shipPosition()
    if here and entity and entity:isValid() then
        local PhysicsComponents = require("Modules.Physics.Components")
        local tf = entity:get(PhysicsComponents.Transform)
        if tf then
            local p = tf:getPos()
            local dx, dy, dz = p.x - here.x, p.y - here.y, p.z - here.z
            local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
            row(width, "Distance", UniverseScaleConfig:formatDistance(math.sqrt(dx * dx + dy * dy + dz * dz)))
        end
    end
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    for _, c in ipairs(BountyBoard.contracts) do
        if c.record == record then
            row(width, "Bounty", PlayerWallet.format(c.reward or 0), C.gold)
            break
        end
    end
end

---@param ref RichRef
---@param width number
local function entityBody(ref, width)
    local card = require("UI.HmGui.Components.Hud.EntityTooltip").describe(ref)
    if not card then
        line("Nothing is known of it.", 13, C.dim)
        return
    end
    for _, r in ipairs(card.rows) do row(width, r[1], r[2], r[3]) end
    if card.note then
        E.gap(1, 4)
        prose(card.note, 13, C.sub, width)
    end
end

--- The icon for a kind of thing.
---@param ref RichRef
---@return string
local function iconOf(ref)
    if ref.kind == "item" then
        local item = ItemTiers.resolveItem(ref.id)
        local StationFrame = require("UI.HmGui.Views.Gameplay.StationFrame")
        return StationFrame.iconKind(item)
    end
    return ({ ship = "ship", station = "station", faction = "faction", system = "planet", lore = "info" })[ref.kind] or "info"
end

---@param ref RichRef
---@return string
local function kindOf(ref)
    if ref.kind == "item" then
        local d = ItemTiers.describe(ref.id)
        if not d then return "Item" end
        return d.badge and d.badge ~= "" and (d.group .. "  ·  " .. d.badge) or d.group
    end
    if ref.kind == "lore" then
        local word = LoreData.byName(tostring(ref.id))
        return word and word.kind or ""
    end
    return ({ ship = "Ship", station = "Station", faction = "Faction", system = "Star system" })[ref.kind] or ""
end

------------------------------------------------------------------------------

--- Draw the pane, if open.
function ShowInfo.render()
    if not shown then
        ShowInfo.over = false
        return
    end
    local ref = shown
    local s = E.hudScale()

    Gui:beginLayer()
    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Stretch)
    Gui:setPaddingEx(0, 64, 16, 72)

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(WIDTH)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Top)
    local over = Gui:isMouseOver(FocusType.Scroll)
    Gui:setBackgroundColor(PANEL_BG)
    E.frost()
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.hair)
    Gui:setPadding(PAD, 18)
    Gui:setSpacing(6)
    Gui:setClipping(true)
    Gui:setAlpha(Motion.appear("showInfo." .. tostring(ref.kind) .. tostring(ref.id or ref.key or ref.name)))

    -- Header: icon, name, kind; the close mark on the right
    local closeClicked = false
    Gui:beginStackContainer()
    Gui:setFixedWidth(INNER)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(12)
    Gui:beginStackContainer()
    Gui:setFixedSize(40, 40)
    Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.edge)
    local picture = ref.kind == "item"
        and require("UI.HmGui.Views.Gameplay.StationFrame").itemTexture(ItemTiers.resolveItem(ref.id)) or nil
    if picture then
        Gui:image(picture)
        Gui:setFixedSize(38, 38)
    else
        LineIcon.draw(iconOf(ref), 24, C.sub)
    end
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    local nameFont = E.font(17, "medium")
    local kindFont = E.font(12)
    Gui:text(E.truncate(ref.name or "?", nameFont, HEADER_TEXT_W), nameFont,
        ref.kind == "item" and ItemTiers.colorOf(ref.id) or ref.kind == "lore" and C.lore or C.text)
    Gui:text(E.truncate(kindOf(ref), kindFont, HEADER_TEXT_W), kindFont, C.dim)
    Gui:endContainer()
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(22, 22)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    local closeHover = Gui:isMouseOver(FocusType.Mouse)
    Gui:strokeBetween(closeHover and C.text or C.dim, 0.25, 0.25, 0.75, 0.75, 0, 1.5)
    Gui:setFixedSize(22, 22)
    Gui:strokeBetween(closeHover and C.text or C.dim, 0.75, 0.25, 0.25, 0.75, 0, 1.5)
    Gui:setFixedSize(22, 22)
    Gui:endContainer()
    if closeHover and Input:mouse():isPressed(MouseControl.Left) then closeClicked = true end
    Gui:endContainer()
    E.gap(1, 4)
    E.hairline(INNER)
    E.gap(1, 2)

    local bodyH = math.max(120, Window:height() / s - 64 - 72 - 116)
    E.scrollPane("showInfo", bodyH, function(contentW)
        local w = contentW or INNER
        if ref.kind == "item" then
            itemBody(ref, w)
        elseif ref.kind == "ship" then
            shipBody(ref, w)
        else
            entityBody(ref, w)
        end
    end, {
        width = INNER,
        spacing = 6,
        over = over,
        resetKey = tostring(openSeq),
    })

    Gui:endContainer()
    Gui:endContainer()
    Gui:endLayer()

    ShowInfo.over = over
    if over then UIMouse.claim() end
    local mouse = Input:mouse()
    if closeClicked then
        ShowInfo.close()
    elseif fresh then
        fresh = false
    elseif not over and shown == ref and (mouse:isPressed(MouseControl.Left) or mouse:isPressed(MouseControl.Right)) then
        -- A click outside closes it (a click on another name opens that one:
        -- it is drawn before this, so `fresh` is set again)
        ShowInfo.close()
    end
end

return ShowInfo
