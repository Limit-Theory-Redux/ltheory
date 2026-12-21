--- The card a system, faction or station name shows while the mouse is on it
--- (RichText): what it is, who holds it, how far, what it means to you.
--- Drawn after everything else (`renderOverlay`), beside the cursor, in the
--- look of the item card (ItemTooltip).
local HoverIntent = require("UI.HmGui.Components.HoverIntent")
local Cache = require("Render.Cache")
local E = require("UI.HmGui.Styles.EdgeStyle")

---@class EntityTooltip
local EntityTooltip = {}

local CARD_BG     = Color(0.025, 0.045, 0.080, 0.96)
local CARD_BORDER = Color(0.38, 0.56, 0.74, 0.36)
local RULE_COL    = Color(0.45, 0.62, 0.80, 0.20)
local LABEL_COL   = Color(0.56, 0.66, 0.76, 1.00)
local VALUE_COL   = Color(0.90, 0.94, 0.98, 1.00)
local NOTE_COL    = Color(0.62, 0.70, 0.79, 1.00)
local GOOD_COL    = Color(0.40, 0.92, 0.60, 1.00)
local BAD_COL     = Color(1.00, 0.45, 0.42, 1.00)

local CARD_W = 280
local INNER_W = CARD_W - 26
local NAME_FONT, NAME_SIZE = "TitilliumWebSemiBold", 15
local PILL_FONT, PILL_SIZE = "TitilliumWebSemiBold", 10
local ROW_FONT, ROW_SIZE = "TitilliumWeb", 12
local ROW_H, NOTE_H = 18, 16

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
    return Color(c[1], c[2], c[3], 1)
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
    local g = rawget(_G, "Meridian") --[[@as Meridian|nil]]
    local s = g and g.galaxy and g.galaxy.systems[systemId]
    return s and s.name or "?"
end

---@class EntityCard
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
    local g = rawget(_G, "Meridian") --[[@as Meridian|nil]]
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
        local MarketEvents = package.loaded["Modules.Economy.Managers.MarketEvents"] --[[@as MarketEvents|nil]]
        local event = MarketEvents and MarketEvents:affecting(id)[1]
        local note = event and (event.title .. ". " .. event.text .. ".") or nil
        return { title = system and system.name or ref.name, color = Color(0.56, 0.80, 1.00, 1),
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
        local StationEquity = package.loaded["Modules.Economy.Managers.StationEquity"] --[[@as StationEquity|nil]]
        local shares = ref.key and StationEquity and StationEquity:sharesIn(ref.key) or 0
        if shares > 0 then rows[#rows + 1] = { "Your shares", string.format("%.1f of 100", shares), GOOD_COL } end
        return { title = ref.name, color = Color(0.60, 0.92, 0.84, 1), pill = hideout and "HIDEOUT" or "STATION",
            rows = rows }
    end
    return nil
end

---@param text string
---@param width number
---@return string[]
local function wrap(text, width)
    local font = Cache.Font(ROW_FONT, ROW_SIZE) --[[@as Font]]
    ---@type string[]
    local lines = {}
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
    local note = card.note and wrap(card.note, INNER_W) or nil

    local winW, winH = Window:width(), Window:height()
    local s = math.max(0.75, math.min(1.25, winH / 1080)) * (GameState and GameState.ui and GameState.ui.hudScale or 1)
    local cardH = (12 + 24 + 8 + 1 + 10 + #card.rows * ROW_H + (note and (8 + #note * NOTE_H) or 0) + 10) * s
    local cardW = CARD_W * s
    local mp = Input:mouse():position()
    local x = mp.x + 14
    if x + cardW > winW - 8 then x = mp.x - cardW - 14 end
    local y = mp.y - 6
    if y + cardH > winH - 8 then y = winH - cardH - 8 end
    x = math.max(8, math.min(winW - cardW - 8, x))
    y = math.max(8, y)

    Gui:beginLayerAtPos(Vec2f(x, y))
    Gui:beginHorizontalContainer()
    Gui:setAlpha(alpha)
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setBackgroundColor(CARD_BG)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(CARD_BORDER)
    -- The accent stripe, in the name's colour
    Gui:beginStackContainer()
    Gui:setFixedWidth(3)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setBackgroundColor(card.color)
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setFixedWidth(CARD_W - 3)
    -- Header: the name and what it is
    local nameFont = Cache.Font(NAME_FONT, NAME_SIZE) --[[@as Font]]
    local pillFont = Cache.Font(PILL_FONT, PILL_SIZE) --[[@as Font]]
    local pillW = pillFont:getSize(card.pill).z + 12
    local titleMaxW = math.max(20, INNER_W - pillW - 8)
    Gui:beginStackContainer()
    Gui:setFixedWidth(CARD_W - 3)
    Gui:setPadding(11, 8)
    Gui:setClipping(true)
    Gui:setBackgroundColor(Color(card.color.r, card.color.g, card.color.b, 0.08))
    Gui:text(E.truncate(card.title, nameFont, titleMaxW), nameFont, card.color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setPadding(5, 1)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(Color(card.color.r, card.color.g, card.color.b, 0.5))
    Gui:text(card.pill, pillFont, card.color)
    Gui:endContainer()
    Gui:endContainer()
    Gui:beginStackContainer()
    Gui:setFixedSize(CARD_W - 3, 1)
    Gui:setBackgroundColor(RULE_COL)
    Gui:endContainer()

    -- The facts
    local labelFont = Cache.Font(ROW_FONT, ROW_SIZE) --[[@as Font]]
    local valueFont = Cache.Font("TitilliumWebSemiBold", ROW_SIZE) --[[@as Font]]
    Gui:beginVerticalContainer()
    Gui:setPadding(11, 8)
    Gui:setSpacing(0)
    for _, row in ipairs(card.rows) do
        local labelW = labelFont:getSize(row[1]).z
        local valMaxW = math.max(20, INNER_W - labelW - 10)
        Gui:beginStackContainer()
        Gui:setFixedSize(INNER_W, ROW_H)
        Gui:setClipping(true)
        Gui:text(row[1], labelFont, LABEL_COL)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(E.truncate(row[2], valueFont, valMaxW), valueFont, row[3] or VALUE_COL)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
    if note then
        Gui:beginStackContainer()
        Gui:setFixedSize(INNER_W, 8)
        Gui:endContainer()
        for _, l in ipairs(note) do
            Gui:beginStackContainer()
            Gui:setFixedSize(INNER_W, NOTE_H)
            Gui:text(l, Cache.Font(ROW_FONT, ROW_SIZE) --[[@as Font]], NOTE_COL)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:endContainer()
        end
    end
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
    Gui:endLayer()
end

return EntityTooltip
