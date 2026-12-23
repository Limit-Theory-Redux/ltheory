--- The card a system, faction, station or lore word shows while the mouse is on it
--- (RichText): what it is, who holds it, how far, what it means to you.
--- Drawn after everything else (`renderOverlay`), beside the cursor, in the
--- look of the item card (ItemTooltip).
local HoverIntent = require("UI.HmGui.Components.HoverIntent")
local Loaded = require("Shared.Helpers.Loaded")
local LoreData = require("Shared.Data.LoreData")
local E = require("UI.HmGui.Styles.EdgeStyle")
local TooltipFrame = require("UI.HmGui.Components.Hud.TooltipFrame")
local C = E.color

---@class (exact) EntityTooltip
---@field hover fun(ref: RichRef)
---@field describe fun(ref: RichRef): EntityCard|nil
---@field renderOverlay fun()
local EntityTooltip = {}

local CARD_BG     = C.bgSolid
local CARD_BORDER = C.edgeBright
local RULE_COL    = C.hair
local LABEL_COL   = C.dim
local VALUE_COL   = C.text
local NOTE_COL    = C.sub
local GOOD_COL    = C.friendly
local BAD_COL     = C.error

local CARD_W = 280
local NAME_SIZE = 15
local PILL_SIZE = 12
local ROW_SIZE = 12
local MIN_ROW_H, MIN_NOTE_H = 18, 16

---@type RichRef|nil
local hovered = nil

--- Show this name's card this frame.
---@param ref RichRef
function EntityTooltip.hover(ref)
    hovered = ref
end

---@param c number[]
---@return Color
local function rgb(c)
    return E.rgb(c, 1)
end

local LEVEL_NAMES = { [0] = "Peaceful", "Secure", "Guarded", "Contested", "Lawless", "Interdicted" }
local ARCHETYPES = { tradeHub = "Trade hub", refinery = "Refinery", shipyard = "Shipyard", outpost = "Outpost" }

---@param systemId integer|nil
---@return string
local function distance(systemId)
    local g = rawget(_G, "Meridian")
    if not (g and g.galaxy and systemId) then return "?" end
    if systemId == g.currentSystemId then return "You are here" end
    local j = require("Modules.Economy.Managers.BountyBoard").jumpsBetween(g.galaxy, g.currentSystemId, systemId)
    return j and string.format("%d jump%s", j, j == 1 and "" or "s") or "No known route"
end

---@param systemId integer
---@return string
local function systemName(systemId)
    ---@type Meridian|nil
    local g = rawget(_G, "Meridian")
    local s = g and g.galaxy and g.galaxy.systems[systemId]
    return s and s.name or "?"
end

---@class (exact) EntityCard
---@field title string
---@field color Color
---@field pill string
---@field rows {[1]: string, [2]: string, [3]: Color|nil}[]
---@field note string|nil

--- What the card says about a name.
---@param ref RichRef
---@return EntityCard|nil
function EntityTooltip.describe(ref)
    local Polities = require("Modules.NPC.Polities")
    ---@type Meridian|nil
    local g = rawget(_G, "Meridian")
    if ref.kind == "system" then
        local id = math.floor(tonumber(ref.id) or 0)
        if id <= 0 then return nil end
        local owner = Polities:ownerOf(id)
        local system = g and g.galaxy and g.galaxy.systems[id]
        local rows = {
            { "Held by", owner and owner.name or "No one", owner and rgb(owner.color) or nil },
            { "Danger", LEVEL_NAMES[system and system.hostility or 1] or "?" },
            { "Distance", distance(id) },
        }
        local mine = Polities:shareOf(id, Polities.PLAYER)
        if mine >= 0.005 then rows[#rows + 1] = { "Your share", string.format("%d%%", math.floor(mine * 100 + 0.5)), GOOD_COL } end
        local MarketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
        local event = MarketEvents and MarketEvents:affecting(id)[1]
        local note = event and (event.title .. ". " .. event.text .. ".") or nil
        return { title = system and system.name or ref.name, color = C.info,
            pill = owner and owner.capital == id and "CAPITAL" or "SYSTEM", rows = rows, note = note }
    elseif ref.kind == "faction" then
        local id = tostring(ref.id)
        if id == Polities.GUILD then
            local guild = Polities.guild
            return { title = guild and guild.name or ref.name, color = rgb(guild and guild.color or { 0.85, 0.85, 0.7 }),
                pill = "GUILD", rows = { { "Holds", "No systems" } },
                note = "The merchants trade everywhere and hold a little of every market." }
        end
        local p = Polities.byId[id]
        if not p then return nil end
        local held = Polities:heldBy(p.id)
        ---@type {[1]: string, [2]: string, [3]: Color|nil}[]
        local rows = {}
        if p.isPlayer then
            rows[#rows + 1] = { "Standing", "Your own faction", GOOD_COL }
        else
            local Reputation = require("Modules.NPC.Reputation")
            local standing = Reputation:describe(p.id)
            rows[#rows + 1] = { "Standing", standing:sub(1, 1):upper() .. standing:sub(2),
                Reputation:isHostile(p.id) and BAD_COL or (Reputation:isFriendly(p.id) and GOOD_COL or nil) }
        end
        rows[#rows + 1] = { "Holds", string.format("%d system%s", held, held == 1 and "" or "s") }
        if p.capital then rows[#rows + 1] = { "Capital", systemName(p.capital) } end
        local pirate = p.kind == "pirate"
        return { title = p.name, color = rgb(p.color),
            pill = p.isPlayer and "YOURS" or (pirate and "CLAN" or "REALM"), rows = rows,
            note = p.isPlayer and nil or (pirate
                and "Pirates. Their ships raid the realms' borders; their hideouts fence stolen goods."
                or "A lawful realm. Its navy keeps the peace in the systems it holds.") }
    elseif ref.kind == "station" then
        local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
        local ledger = ref.key and GalaxyEconomy.stations[ref.key]
        local systemId = ref.systemId or (ledger and ledger.systemId)
        local hideout = ledger and ledger.isHideout
        local owner = systemId and Polities:ownerOf(systemId)
        local rows = {
            { "System", systemId and systemName(systemId) or "?" },
            { "Distance", distance(systemId) },
        }
        if owner and not hideout then rows[#rows + 1] = { "Held by", owner.name, rgb(owner.color) } end
        if ledger and ledger.archetype then rows[#rows + 1] = { "Kind", ARCHETYPES[ledger.archetype] or "Station" } end
        local StationEquity = Loaded.get("Modules.Economy.Managers.StationEquity")
        local shares = ref.key and StationEquity and StationEquity:sharesIn(ref.key) or 0
        if shares > 0 then rows[#rows + 1] = { "Your shares", string.format("%.1f of 100", shares), GOOD_COL } end
        return { title = ref.name, color = C.value, pill = hideout and "HIDEOUT" or "STATION",
            rows = rows }
    elseif ref.kind == "lore" then
        local word = LoreData.byName(tostring(ref.id))
        if not word then return nil end
        ---@type {[1]: string, [2]: string, [3]: Color|nil}[]
        local rows = {}
        if word.faction then
            local Reputation = require("Modules.NPC.Reputation")
            local standing = Reputation:describe(word.faction)
            rows[1] = { "Standing", standing:sub(1, 1):upper() .. standing:sub(2),
                Reputation:isHostile(word.faction) and BAD_COL or (Reputation:isFriendly(word.faction) and GOOD_COL or nil) }
        end
        return { title = word.name, color = C.lore, pill = word.kind:upper(), rows = rows, note = word.text }
    end
    return nil
end

---@param text string
---@param font Font
---@param width number
---@return string[]
local function wrap(text, font, width)
    ---@type string[]
    local lines = {}
    local line = ""
    for word in text:gmatch("%S+") do
        ---@type string
        local try = #line > 0 and (line .. " " .. word) or word
        if #line > 0 and TooltipFrame.textWidth(font, try) > width then
            lines[#lines + 1] = line
            line = E.truncate(word, font, width)
        elseif #line == 0 and TooltipFrame.textWidth(font, word) > width then
            line = E.truncate(word, font, width)
        else
            line = try
        end
    end
    if #line > 0 then lines[#lines + 1] = line end
    return lines
end

--- Draw the card of the name hovered this frame, if any.
---@type HoverIntentState<RichRef>
local intent = HoverIntent.new()

function EntityTooltip.renderOverlay()
    local now = hovered
    hovered = nil
    if require("UI.HmGui.Views.Gameplay.ContextMenu").isOpen() then now = nil end
    -- Shown after a short hover and faded in and out (HoverIntent)
    local key = now and string.format("%s:%s:%s:%s", now.kind, tostring(now.id), tostring(now.key), now.name) or nil
    local ref, alpha = HoverIntent.step(intent, now, key)
    if not ref then return end
    local card = EntityTooltip.describe(ref)
    if not card then return end

    local s = TooltipFrame.scale()
    local cardW = TooltipFrame.fitWidth(CARD_W, s)
    local innerW = cardW - 26
    local nameFont = TooltipFrame.font(NAME_SIZE, "medium", s)
    local pillFont = TooltipFrame.font(PILL_SIZE, "medium", s)
    local labelFont = TooltipFrame.font(ROW_SIZE, "regular", s)
    local valueFont = TooltipFrame.font(ROW_SIZE, "medium", s)

    local note = card.note and wrap(card.note, labelFont, innerW) or nil
    local rowH = math.max(MIN_ROW_H, math.ceil(math.max(TooltipFrame.lineHeight(labelFont), TooltipFrame.lineHeight(valueFont))) + 2)
    local noteH = math.max(MIN_NOTE_H, math.ceil(TooltipFrame.lineHeight(labelFont)) + 1)
    local headerH = 16 + math.max(TooltipFrame.lineHeight(nameFont), TooltipFrame.lineHeight(pillFont) + 4)
    -- header + divider (1) + body padding (16) + rows + note + border (2)
    local cardH = headerH + 1 + 16 + #card.rows * rowH + (note and ((#card.rows > 0 and 8 or 0) + #note * noteH) or 0) + 2

    local opened = TooltipFrame.begin({
        layout = "horizontal",
        width = cardW,
        boosted = true,
        height = cardH,
        scale = s,
        alpha = alpha,
        bg = CARD_BG,
        borderColor = CARD_BORDER,
        gapX = 14,
        offsetY = -6,
        margin = 8,
    })
    if not opened then return end

    -- The accent stripe, in the name's colour
    Gui:beginStackContainer()
    Gui:setFixedWidth(3)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setBackgroundColor(card.color)
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(cardW - 3)
    -- Header: the name and what it is
    local pillText = E.truncate(card.pill, pillFont, innerW)
    local pillW = TooltipFrame.textWidth(pillFont, pillText) + 12
    local titleMaxW = math.max(20, innerW - pillW - 8)
    Gui:beginStackContainer()
    Gui:setFixedWidth(cardW - 3)
    Gui:setPadding(11, 8)
    Gui:setClipping(true)
    Gui:setBackgroundColor(E.alpha(card.color, 0.08))
    Gui:text(E.truncate(card.title, nameFont, titleMaxW), nameFont, card.color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setPadding(5, 1)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(E.alpha(card.color, 0.5))
    Gui:text(pillText, pillFont, card.color)
    Gui:endContainer()
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(cardW - 3, 1)
    Gui:setBackgroundColor(RULE_COL)
    Gui:endContainer()

    -- The facts
    Gui:beginVerticalContainer()
    Gui:setPadding(11, 8)
    Gui:setSpacing(0)
    Gui:setClipping(true)
    for _, row in ipairs(card.rows) do
        local labelW = TooltipFrame.textWidth(labelFont, row[1])
        local valMaxW = math.max(20, innerW - labelW - 10)
        Gui:beginStackContainer()
        Gui:setFixedSize(innerW, rowH)
        Gui:setClipping(true)
        Gui:text(E.truncate(row[1], labelFont, innerW), labelFont, LABEL_COL)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(E.truncate(row[2], valueFont, valMaxW), valueFont, row[3] or VALUE_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
    if note then
        if #card.rows > 0 then
            Gui:beginStackContainer()
            Gui:setFixedSize(innerW, 8)
            Gui:endContainer()
        end
        for _, l in ipairs(note) do
            Gui:beginStackContainer()
            Gui:setFixedSize(innerW, noteH)
            Gui:setClipping(true)
            Gui:text(E.truncate(l, labelFont, innerW), labelFont, NOTE_COL)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
        end
    end
    Gui:endContainer()
    Gui:endContainer()
    TooltipFrame.finish()
end

return EntityTooltip
