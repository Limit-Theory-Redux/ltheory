local Cache = require("Render.Cache")
local ItemTiers = require("Shared.Definitions.ItemTiers")
local Loaded = require("Shared.Helpers.Loaded")
local LoreData = require("Shared.Data.LoreData")
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

--- Text with its names picked out: the systems, factions, stations and items
--- a line mentions are coloured and hoverable (EntityTooltip, ItemTooltip),
--- found by name in plain text, so whoever writes a message just writes it.
---
--- The names come from an index of what the game knows of (the galaxy's
--- systems, the realms and clans and the player's faction, every station the
--- economy has a ledger for, every item), rebuilt when any of that changes.
--- A name matches as a whole word, case and all, the longest first ("Rodole
--- Market" before "Rodole"). An item may also be written `[Item Name]`.
---
--- Words of the lore (lore.toml) are picked out too, underlined as well as
--- coloured, and only where a text first uses them.
---@class (exact) RichText
---@field version integer
---@field refresh fun()
---@field parse fun(text: string): RichToken[]
---@field colorOf fun(ref: RichRef, base: Color): Color
---@field renderLink fun(tok: RichToken, font: Font, base: Color, over: boolean|nil)
---@field actions fun(ref: RichRef): ContextMenuAction[]
---@field openMenu fun(ref: RichRef)
---@field text fun(value: string|number, font: Font, color: Color)
---@field wrap fun(tokens: RichToken[], font: Font, width: number): RichToken[][]
---@field renderLine fun(line: RichToken[], font: Font, color: Color, over: boolean|nil)
---@field layout fun(holder: RichTextHolder, text: string, font: Font, width: number): RichToken[][]
---@field paragraph fun(text: string, fontName: string, size: number, color: Color, width: number, holder?: RichTextHolder|nil, spacing?: number|nil)
local RichText = {}

---@class (exact) RichRef
---@field kind string "system" | "faction" | "station" | "item" | "lore" (or "ship", for ShowInfo)
---@field id integer|string|nil a system id, a polity id, an item id, a lore word's name
---@field key string|nil a station's key
---@field systemId integer|nil a station's system
---@field name string what the text said
---@field entity Entity|nil a ship's (kind "ship": ShowInfo)

---@class (exact) RichToken
---@field text string
---@field ref RichRef|nil
---@field space boolean whitespace before it in the text

local SYSTEM_COLOR = C.accentHi
local STATION_COLOR = C.teal
local HOVER_BG = E.alpha(C.white, 0.10)

-- Which wins when two kinds share a name of the same length
local PRIORITY = { system = 5, faction = 4, station = 3, item = 2, lore = 1 }

---@type table<string, {name: string, ref: RichRef}[]>|nil by first word, longest first
local index = nil
---@type Galaxy|nil
local lastGalaxy = nil
---@type integer
local lastPolityCount = -1
---@type string
local lastPlayerName = ""
---@type integer
local lastEconomyEpoch = -1
---@type integer
local lastDockCount = -1
---@type StationDock[]|nil
local lastDocks = nil
--- Bumped when the index is rebuilt: cached parses older than it are redone
RichText.version = 0

---@param list {name: string, ref: RichRef}[]
---@param name string|nil
---@param kind string
---@param id integer|string|nil
---@param key string|nil
---@param systemId integer|nil
local function add(list, name, kind, id, key, systemId)
    if type(name) ~= "string" or #name < 3 or not name:find("%u") then return end
    list[#list + 1] = { name = name, ref = { kind = kind, id = id, key = key, systemId = systemId, name = name } }
end

local function rebuild()
    ---@type {name: string, ref: RichRef}[]
    local list = {}
    ---@type Meridian|nil
    local g = rawget(_G, "Meridian")
    if g and g.galaxy then
        for _, s in ipairs(g.galaxy.systems) do add(list, s.name, "system", s.id) end
    end
    local Polities = Loaded.get("Modules.NPC.Polities")
    if Polities then
        for _, p in ipairs(Polities.list) do
            add(list, p.name, "faction", p.id)
            -- A short name ("Elalan") picks out its ships ("Elalan Patrol")
            if p.short and p.short ~= p.name and #p.short >= 4 then
                add(list, p.short, "faction", p.id)
            end
        end
        local guild = Polities.guild
        if guild then add(list, guild.name, "faction", Polities.GUILD) end
    end
    local GalaxyEconomy = Loaded.get("Modules.Economy.Managers.GalaxyEconomy")
    if GalaxyEconomy then
        for key, ledger in pairs(GalaxyEconomy.stations) do
            add(list, ledger.label, "station", nil, key, ledger.systemId)
        end
    end
    local docks = g and g.npcs and g.npcs.places and g.npcs.places.docks
    if docks and g then
        for _, dock in ipairs(docks) do
            add(list, dock.label, "station", nil, dock.key, g.currentSystemId)
        end
    end
    local Items = Loaded.get("Shared.Registries.Items")
    if Items and Items.byName then
        for _, def in pairs(Items.byName) do
            if def.displayName and #def.displayName >= 4 then add(list, def.displayName, "item", def.id) end
        end
    end

    for _, word in ipairs(LoreData.words()) do
        for _, s in ipairs(word.spellings) do
            -- (not `add`: these may be all lower case)
            list[#list + 1] = { name = s, ref = { kind = "lore", id = word.name, name = word.name } }
        end
    end

    -- By first word; in a bucket the longest first, then the stronger kind
    ---@type table<string, {name: string, ref: RichRef}[]>
    local by = {}
    ---@type table<string, {name: string, ref: RichRef}>
    local seen = {}
    for _, e in ipairs(list) do
        if not seen[e.name] or PRIORITY[e.ref.kind] > PRIORITY[seen[e.name].ref.kind] then
            seen[e.name] = e
        end
    end
    for _, e in pairs(seen) do
        local first = e.name:match("^[%w']+")
        -- (a name like "Corsair's Hold" files under "Corsair's")
        if first then
            by[first] = by[first] or {}
            table.insert(by[first], e)
        end
    end
    for _, bucket in pairs(by) do
        table.sort(bucket, function(a, b)
            if #a.name ~= #b.name then return #a.name > #b.name end
            return a.name < b.name
        end)
    end
    index = by
    RichText.version = RichText.version + 1
end

--- Make sure the index is current (cheap when nothing changed).
function RichText.refresh()
    ---@type Meridian|nil
    local g = rawget(_G, "Meridian")
    local Polities = Loaded.get("Modules.NPC.Polities")
    local GalaxyEconomy = Loaded.get("Modules.Economy.Managers.GalaxyEconomy")
    local galaxy = g and g.galaxy or nil
    local polityCount = Polities and #Polities.list or 0
    local player = Polities and Polities.byId and Polities.byId[Polities.PLAYER]
    local playerName = player and player.name or ""
    local economyEpoch = GalaxyEconomy and GalaxyEconomy.epoch or 0
    local docks = g and g.npcs and g.npcs.places and g.npcs.places.docks or nil
    local dockCount = docks and #docks or 0
    if not index
        or galaxy ~= lastGalaxy
        or polityCount ~= lastPolityCount
        or playerName ~= lastPlayerName
        or economyEpoch ~= lastEconomyEpoch
        or dockCount ~= lastDockCount
        or docks ~= lastDocks then
        lastGalaxy = galaxy
        lastPolityCount = polityCount
        lastPlayerName = playerName
        lastEconomyEpoch = economyEpoch
        lastDockCount = dockCount
        lastDocks = docks
        rebuild()
    end
end

--- A letter or digit: a name starts and ends where these do not go on
---@param c string one character (or "")
---@return boolean
local function isWordChar(c)
    return c ~= "" and c:find("%w") ~= nil
end

--- Split text into tokens: words, and the names in it as single tokens.
---@param text string
---@return RichToken[]
function RichText.parse(text)
    RichText.refresh()
    local s = tostring(text or "")
    ---@type RichToken[]
    local tokens = {}
    local pos, len = 1, #s
    local space = false
    ---@type table<string, boolean>
    local told = {} -- the lore words this text has already used
    ---@type { text: string, space: boolean }|nil
    local word = nil -- the plain word being built
    local function flush()
        if word then
            tokens[#tokens + 1] = { text = word.text, space = word.space }
            word = nil
        end
    end
    while pos <= len do
        local c = s:sub(pos, pos)
        if c:find("%s") then
            flush()
            space = true
            pos = pos + 1
        else
            ---@type { len: integer, ref: RichRef, text: string }|nil
            local matched = nil
            local atWordStart = not isWordChar(s:sub(pos - 1, pos - 1))
            if c == "[" then
                -- An item written [Item Name]
                local close = s:find("]", pos + 1, true)
                local inner = close and s:sub(pos + 1, close - 1)
                local item = inner and ItemTiers.resolveItem(inner)
                if item and close then
                    matched = { len = close - pos + 1,
                        ref = { kind = "item", id = item.id, name = item.displayName }, text = item.displayName }
                end
            elseif atWordStart and index then
                -- The bucket of its first word, with an apostrophe in it
                -- ("Corsair's Hold") or without ("Elalan's warlord")
                ---@type string[]
                local candidates = {}
                local m1 = s:match("^[%w']+", pos)
                if m1 then candidates[#candidates + 1] = m1 end
                local m2 = s:match("^%w+", pos)
                if m2 then candidates[#candidates + 1] = m2 end
                for _, first in ipairs(candidates) do
                    local bucket = index[first]
                    if bucket then
                        for _, e in ipairs(bucket) do
                            local n = #e.name
                            if s:sub(pos, pos + n - 1) == e.name and not isWordChar(s:sub(pos + n, pos + n)) then
                                matched = { len = n, ref = e.ref, text = e.name }
                                break
                            end
                        end
                    end
                    if matched then break end
                end
            end
            if matched and matched.ref.kind == "lore" then
                local id = tostring(matched.ref.id)
                if told[id] then matched = nil end
                told[id] = true
            end
            if matched then
                flush()
                tokens[#tokens + 1] = { text = matched.text, ref = matched.ref, space = space }
                pos = pos + matched.len
            else
                if word then
                    word.text = word.text .. c
                else
                    word = { text = c, space = space }
                end
                pos = pos + 1
            end
            space = false
        end
    end
    flush()
    return tokens
end

------------------------------------------------------------------------------
-- Colour and hover

---@type Polities|nil
local Polities = nil
---@param ref RichRef
---@param base Color
---@return Color
function RichText.colorOf(ref, base)
    if ref.kind == "system" then return SYSTEM_COLOR end
    if ref.kind == "station" then return STATION_COLOR end
    if ref.kind == "lore" then return C.lore end
    if ref.kind == "item" then return ItemTiers.styleOf(ref.id).color end
    if ref.kind == "faction" then
        Polities = Polities or require("Modules.NPC.Polities")
        local _, c = Polities:holderName(tostring(ref.id))
        -- A dark faction colour is lifted toward white to read on the panels
        local r = c[1]
        local g = c[2]
        local b = c[3]
        local lum = 0.3 * r + 0.59 * g + 0.11 * b
        if lum < 0.45 then
            local k = (0.45 - lum) / 0.45 * 0.6
            return Color(r + (1 - r) * k, g + (1 - g) * k, b + (1 - b) * k, 1)
        end
        return E.rgb(c, 1)
    end
    return base
end

--- A name, drawn in its colour; while the mouse is on it, its card.
---@param tok RichToken
---@param font Font
---@param base Color
---@param bare boolean|nil it is straight over the scene (EdgeStyle.over)
function RichText.renderLink(tok, font, base, bare)
    local ref = tok.ref
    if not ref then return end
    Gui:beginStackContainer()
    local over = Gui:isMouseOver(FocusType.Mouse)
    if over then Gui:setBackgroundColor(HOVER_BG) end
    if bare then
        E.over(tok.text, font, RichText.colorOf(ref, base))
    else
        Gui:text(tok.text, font, RichText.colorOf(ref, base))
    end
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    if ref.kind == "lore" then
        -- Told apart without its colour
        Gui:beginStackContainer()
        Gui:setFixedHeight(1)
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Bottom)
        Gui:setBackgroundColor(E.alpha(C.lore, 0.7))
        Gui:endContainer()
    end
    Gui:endContainer()
    if not over then return end
    -- A left click: all that is known of it (ShowInfo)
    if Input:mouse():isPressed(MouseControl.Left) then
        require("UI.HmGui.Views.Gameplay.ShowInfo").open(ref)
    end
    if ref.kind == "item" then
        local ItemTooltip = require("UI.HmGui.Components.Hud.ItemTooltip")
        ItemTooltip.hover(ref.id)
        if Input:mouse():isPressed(MouseControl.Right) then
            local item = ItemTiers.resolveItem(ref.id)
            if item then require("UI.HmGui.Views.Gameplay.ItemActions").open(item, "link") end
        end
    else
        require("UI.HmGui.Components.Hud.EntityTooltip").hover(ref)
        if Input:mouse():isPressed(MouseControl.Right) then RichText.openMenu(ref) end
    end
end

--- What can be done with a system, station or faction named in text: the
--- right-click menu on its name.
---@param ref RichRef
---@return ContextMenuAction[]
function RichText.actions(ref)
    ---@type Meridian|nil
    local g = rawget(_G, "Meridian")
    ---@type ContextMenuAction[]
    local out = {}
    if not g or not g.galaxy then return out end
    local here = g.currentSystemId
    ---@param label string
    ---@param run fun()
    ---@param enabled boolean|nil
    local function action(label, run, enabled)
        out[#out + 1] = { label = label, enabled = enabled ~= false, run = function() run() end }
    end
    ---@param systemId integer
    local function course(systemId)
        if not here then return end
        local Gatefire = require("Modules.Navigation.Managers.Gatefire")
        local Navigators = require("Modules.Navigation.Managers.Navigators")
        local route = Gatefire.route(g.galaxy, here, systemId, g:playerHullClass(), Navigators.licensed())
        if route and #route > 0 then
            g:setCourse(route)
            local s = g.galaxy.systems[systemId]
            g:logMessage(string.format("Course plotted to %s.", s and s.name or "?"), { 0.6, 0.9, 1.0 })
        end
    end
    if ref.kind == "system" then
        local id = math.floor(tonumber(ref.id) or 0)
        action(id == here and "You are here" or "Set course", function() course(id) end, id ~= here)
    elseif ref.kind == "station" then
        local docks = g.npcs and g.npcs.places and g.npcs.places.docks
        local dock = nil
        if docks then
            for _, d in ipairs(docks) do
                if d.key == ref.key then dock = d break end
            end
        end
        if dock and (not ref.systemId or ref.systemId == here) then
            local isHere = g.docked and g.docked.key == dock.key
            action(isHere and "Docked here" or "Approach and dock", function() g:dockAt(dock) end,
                not isHere and not g.docked)
        elseif ref.systemId and ref.systemId ~= here then
            local targetSystemId = ref.systemId
            ---@cast targetSystemId -nil
            local s = g.galaxy.systems[targetSystemId]
            action("Set course to " .. (s and s.name or "its system"), function() course(targetSystemId) end)
        end
    elseif ref.kind == "faction" then
        action("Show standings", function() g:setDrawerTab("standings") end, not g.docked)
    end
    return out
end

--- Open the right-click menu for a name.
---@param ref RichRef
function RichText.openMenu(ref)
    require("UI.HmGui.Views.Gameplay.ContextMenu").open(ref.name or "?", function() return RichText.actions(ref) end,
        { info = ref })
end

-- One-line texts by text: their tokens, and whether any is a name
---@type table<string, { version: integer, tokens: RichToken[]|nil }>
local lineCache = {}
local lineCount = 0

--- Text on one line, names in it coloured, hoverable and right-clickable;
--- plain text (no names) is drawn as plain text.
---@param value string|number
---@param font Font
---@param color Color
function RichText.text(value, font, color)
    local text = tostring(value)
    -- (a name has a capital in it, an item may be written [Item], and a word
    -- of the lore has four small letters in a row: figures are none of these)
    if not text:find("[%u%[]") and not text:find("%l%l%l%l") then
        Gui:text(text, font, color)
        return
    end
    RichText.refresh()
    local c = lineCache[text]
    if not c or c.version ~= RichText.version then
        local tokens = RichText.parse(text)
        local named = false
        for _, t in ipairs(tokens) do
            if t.ref then named = true break end
        end
        if not c then
            lineCount = lineCount + 1
            if lineCount > 1500 then lineCache, lineCount = {}, 1 end
        end
        c = { version = RichText.version, tokens = named and tokens or nil }
        lineCache[text] = c
    end
    if not c.tokens then
        Gui:text(text, font, color)
        return
    end
    RichText.renderLine(c.tokens, font, color)
end

------------------------------------------------------------------------------
-- Wrapping and drawing

--- The tokens laid out in lines no wider than `width` pixels (at the font's
--- own size). A token with no space before it stays with the one before.
---@param tokens RichToken[]
---@param font Font
---@param width number
---@return RichToken[][]
function RichText.wrap(tokens, font, width)
    local spaceW = font:getSize("a a").z - font:getSize("aa").z
    ---@type RichToken[][]
    local lines = {}
    ---@type RichToken[]
    local line = {}
    local cur = { i = 1, used = 0 }
    while cur.i <= #tokens do
        local group = { j = cur.i, w = font:getSize(tokens[cur.i].text).z }
        while tokens[group.j + 1] and not tokens[group.j + 1].space do
            group.j = group.j + 1
            group.w = group.w + font:getSize(tokens[group.j].text).z
        end
        local lead = (#line > 0 and tokens[cur.i].space) and spaceW or 0
        if #line > 0 and cur.used + lead + group.w > width then
            lines[#lines + 1] = line
            line = {}
            cur.used = 0
            lead = 0
        end
        for k = cur.i, group.j do
            local t = tokens[k]
            line[#line + 1] = (k == cur.i and #line == 0 and t.space) and { text = t.text, ref = t.ref, space = false } or t
        end
        cur.used = cur.used + lead + group.w
        cur.i = group.j + 1
    end
    if #line > 0 then lines[#lines + 1] = line end
    if #lines == 0 then lines[1] = {} end
    return lines
end

--- One laid-out line: plain runs as text, names as links.
---@param line RichToken[]
---@param font Font
---@param color Color
---@param bare boolean|nil it is straight over the scene (EdgeStyle.over)
function RichText.renderLine(line, font, color, bare)
    local spaceW = font:getSize("a a").z - font:getSize("aa").z
    Gui:beginHorizontalContainer()
    Gui:setSpacing(0)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    ---@type string|nil
    local run = nil
    local function flushRun()
        if run then
            if bare then E.over(run, font, color) else Gui:text(run, font, color) end
            run = nil
        end
    end
    for _, t in ipairs(line) do
        if t.ref then
            flushRun()
            if t.space then
                Gui:beginStackContainer()
                Gui:setFixedSize(spaceW, 1)
                Gui:endContainer()
            end
            RichText.renderLink(t, font, color, bare)
        elseif run then
            run = run .. (t.space and " " or "") .. t.text
        else
            -- A run's own leading space is a gap box: text's edges may be trimmed
            if t.space then
                Gui:beginStackContainer()
                Gui:setFixedSize(spaceW, 1)
                Gui:endContainer()
            end
            run = t.text
        end
    end
    flushRun()
    Gui:endContainer()
end

---@class (exact) RichTextCache
---@field version integer
---@field width number
---@field font Font
---@field text string
---@field lines RichToken[][]

---@alias RichTextHolder { _rich?: RichTextCache }

--- Wrapped, cached on a table you keep (a log entry): the lines of `text`.
---@param holder RichTextHolder where the layout is cached
---@param text string
---@param font Font
---@param width number
---@return RichToken[][]
function RichText.layout(holder, text, font, width)
    RichText.refresh()
    local c = holder._rich
    if c and c.version == RichText.version and c.width == width and c.font == font and c.text == text then
        return c.lines
    end
    local lines = RichText.wrap(RichText.parse(text), font, width)
    holder._rich = { version = RichText.version, width = width, font = font, text = text, lines = lines }
    return lines
end

-- Layouts of paragraphs drawn without a holder, by text and size
---@type table<string, RichTextHolder>
local sharedByText = {}
local sharedCount = 0

--- A paragraph of rich text, wrapped to `width` pixels.
---@param text string
---@param fontName string
---@param size number
---@param color Color
---@param width number
---@param holder RichTextHolder|nil a table to cache the layout on (else a shared cache)
---@param spacing number|nil pixels between lines (2)
function RichText.paragraph(text, fontName, size, color, width, holder, spacing)
    local font = Cache.Font(fontName, size)
    if not holder then
        local key = text .. "|" .. width .. "|" .. fontName .. size
        holder = sharedByText[key]
        if not holder then
            sharedCount = sharedCount + 1
            if sharedCount > 300 then sharedByText, sharedCount = {}, 1 end
            holder = {}
            sharedByText[key] = holder
        end
    end
    local lines = RichText.layout(holder, text, font, width)
    Gui:beginVerticalContainer()
    Gui:setSpacing(spacing or 2)
    for _, line in ipairs(lines) do RichText.renderLine(line, font, color) end
    Gui:endContainer()
end

return RichText
