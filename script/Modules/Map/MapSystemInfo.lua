local DrawEx = require("UI.DrawEx")
local Registry = require("Core.ECS.Registry")
local MapStyle = require("Modules.Map.MapStyle")
local Resources = require("Modules.Map.Modes.Resources")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CoreComponents = require("Modules.Core.Components")
local Economy = require("Modules.Economy.Components")
local Items = require("Shared.Registries.Items")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local StarTypes = require("Config.UI.StarTypes")
local Market = require("Shared.History.Civ.MarketProcess")
local Chronicle = require("Shared.History.Chronicle")
local Narrator = require("Shared.History.Narrator")
local MapScroll = require("Modules.Map.MapScroll")
local ColonyInfo = require("Modules.Colonies.ColonyInfo")

-- The map's overview of the system it shows (doc/script/map.md), in the selection panel's place
-- while nothing is selected: its star and bodies, who holds it, its economy and security, what it is
-- rich in and the traffic in contact. The live parts come from the map's entries, so they hold what
-- the player knows; the galaxy's parts (the history's holders, wealth, security, richness) show only
-- in a galaxy. Drawn immediately in the docked screens' style.

local MapSystemInfo = {}

local C, F = MapStyle.Color, MapStyle.Font

-- Faction rows shown at most; the rest are summed into one.
local MAX_HOLDERS = 4
-- Ore kinds shown at most.
local MAX_ORES = 4
-- The market's goods shown, and the chronicle's lines.
local MAX_GOODS, MAX_CHRONICLE, MAX_ERAS = 3, 3, 2

-- The stances of the traffic, in the order its bar shows them, with their colours (the panel's).
local STANCES = {
    { "own", "Yours", C.Cyan },
    { "friendly", "Friendly", C.UpInk },
    { "neutral", "Neutral", C.Warn },
    { "hostile", "Hostile", C.DownInk },
}

---What a star is: its class and type ("G2 yellow dwarf", `Config/UI/StarTypes`) and its luminosity in
---suns.
---@param star Entity
---@return string
local function starKind(star)
    local typeCmp = star:get(CoreComponents.Type)
    local temperature = star:get(CelestialComponents.Temperature)
    local kind = StarTypes.label(typeCmp and typeCmp:getSubtype(), temperature and temperature:getTemperature())
    local lum = star:get(CelestialComponents.Luminosity)
    local l = lum and lum:getLuminosity()
    if not l then return kind end
    return string.format(l < 10 and "%s · %.2g× sun" or "%s · %.0f× sun", kind, l)
end

---A count with thousands grouped: 12,345.
local function grouped(n)
    local s = tostring(math.floor(n + 0.5))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

---A large amount, short: 2.5 T, 340 M, 12 K, 950.
local function compact(n)
    for _, u in ipairs({ { 1e12, "T" }, { 1e9, "B" }, { 1e6, "M" }, { 1e3, "K" } }) do
        if n >= u[1] then return string.format(n >= u[1] * 100 and "%.0f %s" or "%.3g %s", n / u[1], u[2]) end
    end
    return string.format("%.0f", n)
end

---An item's name for people: "IronOre" reads "Iron Ore".
local function itemName(id)
    local def = Items:getDefinition(id)
    return def and def.name and (def.name:gsub("(%l)(%u)", "%1 %2")) or "Ore"
end

---What the system's ore fields hold now, by ore: the fields the player knows the ore of (surveyed,
---or every field without discovery), with the ore left in their rocks over the most they hold.
---@return { name: string, fields: integer, ore: number, oreMax: number }[] ores, integer unsurveyed
local function oresOf()
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local byItem, list, unsurveyed = {}, {}, 0
    for index, spec in ipairs(spawner.fields or {}) do
        -- Mapped for every field with discovery off.
        local level = Knowledge:levelOf("field", index)
        if level >= DiscoveryDefs.Level.Surveyed then
            local o = byItem[spec.item]
            if not o then
                o = { name = itemName(spec.item), fields = 0, ore = 0, oreMax = 0, item = spec.item }
                byItem[spec.item] = o
                list[#list + 1] = o
            end
            o.fields = o.fields + 1
        elseif level >= DiscoveryDefs.Level.Located then
            unsurveyed = unsurveyed + 1
        end
    end
    if #list > 0 then
        for _, rock in ipairs(spawner.rocks or {}) do
            local item = Registry:hasEntity(rock) and rock:get(Economy.Item)
            local o = item and byItem[item:getItem()]
            if o then
                local quantity, yield = rock:get(Economy.Quantity), rock:get(Economy.Yield)
                local q = quantity and quantity:getQuantity() or 0
                o.ore = o.ore + q
                o.oreMax = o.oreMax + (yield and yield:getMaxQuantity() or q)
            end
        end
    end
    table.sort(list, function(a, b)
        if a.oreMax ~= b.oreMax then return a.oreMax > b.oreMax end
        return a.item < b.item
    end)
    return list, unsurveyed
end

---The overview's facts, from the map's entries and orbits (and its galaxy, if any).
---@param view MapView
local function gather(view)
    local info = {
        counts = {}, belts = 0, holders = {}, traffic = {}, contacts = 0,
    }
    local holders = {}
    for _, e in ipairs(view.entries or {}) do
        info.counts[e.kind] = (info.counts[e.kind] or 0) + 1
        if e.kind == "star" and not info.star then
            info.star = e
            info.starKind = e.starKind or starKind(e.entity)
        elseif e.kind == "station" then
            -- Stations by who holds them; an unsurveyed one is nobody's the player knows of.
            local name = e.factionName and (e.factionName:gsub("^the ", "")) or "Unknown"
            local h = holders[name]
            if not h then
                h = { name = name, color = e.factionColor or { 0.55, 0.6, 0.68 }, stations = 0 }
                holders[name] = h
                info.holders[#info.holders + 1] = h
            end
            h.stations = h.stations + 1
        elseif e.kind == "ship" then
            local stance = e.stance or "neutral"
            info.traffic[stance] = (info.traffic[stance] or 0) + 1
            info.contacts = info.contacts + 1
        end
    end
    table.sort(info.holders, function(a, b)
        if a.stations ~= b.stations then return a.stations > b.stations end
        return a.name < b.name
    end)
    for _, o in ipairs(view.orbits or {}) do
        if o.kind == "belt" then info.belts = info.belts + 1 end
    end
    -- What a remembered system's fields hold now the player can't know.
    if view.away then
        info.ores, info.unsurveyed, info.fields = {}, 0, info.counts.field or 0
        return info
    end
    info.ores, info.unsurveyed = oresOf()
    info.fields = info.unsurveyed
    for _, o in ipairs(info.ores) do info.fields = info.fields + o.fields end
    return info
end

---The overview's facts, gathered again when the map scans its bodies (each new entries list).
---@param overlay MapOverlay
local function infoOf(overlay)
    local view = overlay.view
    local cache = overlay.systemInfo
    if not cache or cache.entries ~= view.entries then
        cache = { entries = view.entries, info = gather(view) }
        overlay.systemInfo = cache
    end
    return cache.info
end

-- Drawing ------------------------------------------------------------------------------------------

---A line cut to what fits `w` px at `size` (with an ellipsis).
local function fit(text, w, size)
    local per = size * 0.52 * MapStyle.scale
    local most = math.floor(w / per)
    if #text <= most then return text end
    return text:sub(1, math.max(1, most - 3)) .. "..."
end

---A section's head: its name in small capitals over a faint rule. Returns the y under it.
local function section(x, y, w, name)
    local k = MapStyle.scale
    DrawEx.SimpleRect(x, y + 4 * k, w, 1, MapStyle.color(C.Line3))
    MapStyle.text(name, 10, x, y + 6 * k, w, 18 * k, C.Ink3, 1, F.Semibold)
    return y + 24 * k
end

---A label, a bar of `t` (0..1) in `c` and a value at its right.
local function bar(x, y, w, h, label, t, c, value)
    local k = MapStyle.scale
    MapStyle.text(label, 13, x, y, w * 0.4, h, C.Ink2, 1, F.Regular)
    local bx, bw, bh = x + w * 0.4, w * 0.4, math.max(3, math.floor(4 * k))
    local by = y + (h - bh) * 0.5
    DrawEx.SimpleRect(bx, by, bw, bh, MapStyle.color(C.Line3))
    DrawEx.SimpleRect(bx, by, bw * Math.Clamp(t, 0, 1), bh, MapStyle.color(c))
    MapStyle.text(value, 13, x + w * 0.8, y, w * 0.2, h, c, 1, F.Number, 1)
end

---A label and a value with a colour swatch before the label.
local function swatchRow(x, y, w, h, label, value, c)
    local k = MapStyle.scale
    DrawEx.SimpleRect(x, y + h * 0.5 - 3 * k, 6 * k, 6 * k, MapStyle.color(c))
    MapStyle.row(x + 12 * k, y, w - 12 * k, h, label, value, c)
end

---The traffic's bar: a segment for each stance, as wide as its share of the contacts.
local function trafficBar(x, y, w, info)
    local k = MapStyle.scale
    local bh = math.floor(6 * k)
    DrawEx.SimpleRect(x, y, w, bh, MapStyle.color(C.Line3))
    if info.contacts == 0 then return end
    local cx = x
    for _, s in ipairs(STANCES) do
        local n = info.traffic[s[1]] or 0
        if n > 0 then
            local sw = w * n / info.contacts
            DrawEx.SimpleRect(cx, y, math.max(1, sw - 1), bh, MapStyle.color(s[3]))
            cx = cx + sw
        end
    end
end

---The panel's sections, each a list of rows: { kind, ... } with kind "row", "swatch", "bar", "text"
---or "traffic". Built from the facts; the drawing only lays them out.
---@param view MapView
---@param info table
local function sectionsOf(view, info)
    local d = view.data
    -- Of a system the player left, only what they saw and what the galaxy's modes tell of it.
    local here, live = view:localSystem(), not view.away
    local civ = here and d.count > 0 and d:civ(here) or nil
    local galaxy = here and d.count > 0 and d.graph.systems[here] or nil
    local n = info.counts
    local sections = {}

    -- The star and the bodies.
    local bodies = {}
    if info.star then
        bodies[#bodies + 1] = { "swatch", info.star.label, info.starKind, info.star.color or C.Ink }
    end
    bodies[#bodies + 1] = { "row", "Planets · moons", string.format("%d · %d", n.planet or 0, n.moon or 0) }
    local fields = info.fields > 0 and (info.unsurveyed > 0
        and string.format("%d (%d unsurveyed)", info.fields, info.unsurveyed) or tostring(info.fields)) or "0"
    bodies[#bodies + 1] = { "row", "Belts · ore fields", string.format("%d · %s", info.belts, fields) }
    bodies[#bodies + 1] = { "row", "Stations · gates", string.format("%d · %d", n.station or 0, n.gate or 0) }
    sections[#sections + 1] = { "BODIES", bodies }

    -- Who holds it: the history's owner, then the stations by holder.
    local control = {}
    if civ then
        local owner = civ.owner and d:factionName(civ.owner)
        if owner then
            control[#control + 1] = { "swatch", "Owner", owner .. (civ.capital and " · capital" or ""), { d.factionColor(civ.owner) } }
        else
            control[#control + 1] = { "row", "Owner", "No one" }
        end
        if civ.contested then
            local rival = civ.rival and d:factionName(civ.rival)
            control[#control + 1] = { "row", "Contested", rival and ("by " .. rival) or "yes", C.Warn }
        end
    end
    -- A holder the history knows takes the history's colour, as the owner's row and the territories.
    local historyIds = {}
    if d.model then
        for id, f in pairs(d.model.factions or {}) do historyIds[(f.name:gsub("^the ", ""))] = id end
    end
    for i = 1, math.min(#info.holders, MAX_HOLDERS) do
        local h = info.holders[i]
        local id = historyIds[h.name]
        control[#control + 1] = { "swatch", h.name, string.format("%d station%s", h.stations, h.stations == 1 and "" or "s"),
            id and { d.factionColor(id) } or h.color }
    end
    if #info.holders > MAX_HOLDERS then
        local rest = 0
        for i = MAX_HOLDERS + 1, #info.holders do rest = rest + info.holders[i].stations end
        control[#control + 1] = { "row", string.format("%d others", #info.holders - MAX_HOLDERS), string.format("%d stations", rest) }
    end
    if #control == 0 then control[1] = { "text", "No stations known here" } end
    sections[#sections + 1] = { "CONTROL", control }

    -- Its colonies: each one's planet, size and people, in its owner's colour.
    local colonies = {}
    for _, colony in ipairs(live and ColonyInfo.all() or {}) do
        local id = historyIds[(colony.ownerName:gsub("^the ", ""))]
        colonies[#colonies + 1] = { "swatch", colony.planetName,
            string.format("%s · %s", colony.sizeName, ColonyInfo.people(colony.people)),
            id and { d.factionColor(id) } or ColonyInfo.color(colony) or C.Ink }
    end
    if #colonies > 0 then sections[#sections + 1] = { "COLONIES", colonies } end

    -- Economy and security: the galaxy's measures (its economy only with a history).
    if civ then
        local wealth = d.wealth and d.wealth[here] or 0
        sections[#sections + 1] = { "ECONOMY", {
            { "bar", "Wealth", wealth, C.Gold, string.format("%d %%", math.floor(wealth * 100 + 0.5)) },
            { "row", "People", string.format("%.1f M", civ.pop or 0) },
            { "row", "Credits", compact(civ.credits or 0) },
        } }
    end
    if galaxy and d.security then
        local security = d.security[here] or 0
        local danger = (civ and civ.danger) or galaxy.danger or 0
        local sc = security >= 0.66 and C.UpInk or (security >= 0.33 and C.Warn or C.DownInk)
        local rows = {
            { "bar", "Security", security, sc, string.format("%d %%", math.floor(security * 100 + 0.5)) },
            { "row", "Danger", string.format("%d %%", math.floor(danger * 100 + 0.5)) },
        }
        local lawless = d.lawlessness and d.lawlessness[here]
        if lawless then
            rows[#rows + 1] = { "row", "Lawlessness", string.format("%d %%", math.floor(lawless * 100 + 0.5)),
                lawless >= 0.33 and C.DownInk or nil }
        end
        if d.atWar and d.atWar[here] then rows[#rows + 1] = { "row", "War", "On a front", C.DownInk } end
        -- When it was lawless, and who cleared it.
        for _, era in ipairs(d.model and Chronicle.lawlessEras(d.model, here, MAX_ERAS) or {}) do
            rows[#rows + 1] = { "text", Narrator.era(d.model, era) }
        end
        sections[#sections + 1] = { "SECURITY", rows }
    end

    -- What it is rich in: the galaxy's richness, then the ore its fields hold now.
    local resources = {}
    if galaxy and galaxy.resources then
        for _, kind in ipairs(Resources.kinds) do
            local v = galaxy.resources[kind[1]] or 0
            if v > 0.005 then
                resources[#resources + 1] = { "bar", kind[1], v, { kind[2], kind[3], kind[4] }, string.format("%d %%", math.floor(v * 100 + 0.5)) }
            end
        end
    end
    for i = 1, math.min(#info.ores, MAX_ORES) do
        local o = info.ores[i]
        local left = o.oreMax > 0 and o.ore / o.oreMax or 0
        resources[#resources + 1] = { "bar", o.name, left, { 0.86, 0.72, 0.5 },
            string.format("%s left", grouped(o.ore)) }
    end
    if #resources == 0 then
        resources[1] = { "text", not live and "Nothing known of its ore" or info.unsurveyed > 0 and "Survey its ore fields to learn their ore" or "No ore fields known here" }
    end
    sections[#sections + 1] = { "RESOURCES", resources }
    if not live then return sections, civ end

    -- The ships in contact, by stance.
    local traffic = { { "traffic" } }
    local any = false
    for _, s in ipairs(STANCES) do
        local count = info.traffic[s[1]] or 0
        if count > 0 then
            traffic[#traffic + 1] = { "swatch", s[2], tostring(count), s[3] }
            any = true
        end
    end
    if not any then traffic[#traffic + 1] = { "text", "No ships in contact" } end
    sections[#sections + 1] = { "TRAFFIC  ·  IN CONTACT", traffic }

    -- The history's market here (`CivMarketProcess`): the goods furthest from their usual price.
    local goods = d.model and here and d.count > 0 and Market.of(d.model, here)
    if goods then
        table.sort(goods, function(a, b)
            local da, db = math.abs(math.log(a.price / a.base)), math.abs(math.log(b.price / b.base))
            if da ~= db then return da > db end
            return a.name < b.name
        end)
        local market = {}
        for i = 1, math.min(MAX_GOODS, #goods) do
            local g = goods[i]
            local ratio = g.price / g.base
            local word = ratio >= 1.25 and "Scarce" or (ratio <= 0.8 and "Plentiful" or "Steady")
            local c = ratio >= 1.25 and C.DownInk or (ratio <= 0.8 and C.UpInk or nil)
            market[#market + 1] = { "row", g.label, string.format("%s · %d cr", word, math.floor(g.price + 0.5)), c }
        end
        sections[#sections + 1] = { "MARKET", market }
    end
    -- Its chronicle: what the history, and the live game since, recorded here.
    -- Its lawless eras are told under its security.
    local told = d.model and here and d.count > 0
        and Chronicle.events(d.model, here, MAX_CHRONICLE, Chronicle.LAWLESS) or {}
    if #told > 0 then
        local lines = {}
        for _, e in ipairs(told) do
            local text = Narrator.line(d.model, e):gsub("^Year (%d+): ", "%1  ")
            lines[#lines + 1] = { "text", text }
        end
        sections[#sections + 1] = { "CHRONICLE", lines }
    end
    return sections, civ
end

---The panel drawn at `x`, `y`, `w` wide, or with `measure` only its height returned.
---@param overlay MapOverlay
---@param x number
---@param y number
---@param w number
---@param measure boolean|nil
---@return number
function MapSystemInfo.draw(overlay, x, y, w, measure, room)
    local view, k = overlay.view, MapStyle.scale
    if not view.entries or #view.entries == 0 then return 0 end
    local info = infoOf(overlay)
    local sections, civ = sectionsOf(view, info)
    local rowH, sectionH = math.floor(20 * k), 24 * k
    -- Its items in order, each a section's head or a row, with their heights: no taller than its room,
    -- they scroll (`MapScroll`) under the title.
    local items, heights = {}, {}
    for _, s in ipairs(sections) do
        items[#items + 1] = { head = s[1] }
        heights[#heights + 1] = sectionH - 2 * k
        for i, r in ipairs(s[2]) do
            items[#items + 1] = r
            heights[#heights + 1] = (r[1] == "traffic" and 14 * k or rowH) + (i == #s[2] and 2 * k or 0)
        end
    end
    local chrome = 40 * k + 10 * k
    local first, count, itemsH = MapScroll.window("overview", heights, (room or math.huge) - chrome)
    local hgt = chrome + itemsH
    if measure then return hgt end

    local d = view.data
    local shown = view:localSystem()
    local title = (shown and d.count > 0 and d.names[shown]) or (info.star and info.star.label) or "This system"
    local note = civ and civ.capital and "Capital system" or (shown and d.count > 0 and d.graph.systems[shown].region) or "This system"
    MapStyle.panel(x, y, w, hgt, 0.92)
    local ly = MapStyle.head(x, y, w - 14 * k, title, note, C.Cyan)
    local ix, iw = x + 14 * k, w - 28 * k
    MapScroll.bar("overview", x, ly, w, itemsH, first, count, #items)
    for n = first, first + count - 1 do
        local r = items[n]
        local top = ly
        if r.head then
            section(ix, ly - 2 * k, iw, r.head)
        else
            local kind = r[1]
            if kind == "row" then
                MapStyle.row(ix, ly, iw, rowH, r[2], r[3], r[4])
            elseif kind == "swatch" then
                swatchRow(ix, ly, iw, rowH, r[2], r[3], r[4])
            elseif kind == "bar" then
                bar(ix, ly, iw, rowH, r[2], r[3], r[4], r[5])
            elseif kind == "text" then
                MapStyle.text(fit(r[2], iw, 12), 12, ix, ly, iw, rowH, C.Ink3, 1, F.Italic)
            elseif kind == "traffic" then
                trafficBar(ix, ly + 4 * k, iw, info)
            end
        end
        ly = top + heights[n]
    end
    return hgt
end

return MapSystemInfo
