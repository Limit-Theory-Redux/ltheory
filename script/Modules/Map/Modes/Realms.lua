local MapMode = require("Modules.Map.MapMode")
local Registry = require("Core.ECS.Registry")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")

-- Realms (doc/script/factions.md, the history's allegiance): a liege with the factions sworn to it,
-- theirs in turn, as one power. Each realm's space a territory in its head's colour; a liege's own
-- systems lit full, a sworn faction's a step dimmer. A system a sworn faction owns, or holds stations
-- in, is ringed in that faction's colour, the ring as strong as its loyalty (a wavering one pulses).
-- Links inside a realm in its colour, between realms faint. In the player's system: who governs it and each planet (a
-- ring round the planet in its governor's colour), the governors in the legend, a planet's governor
-- and levy in its panel.

-- Light, as the Factions mode's.
local LIGHT = { 0.86, 0.9, 0.96 }
local NONE = { 0.42, 0.46, 0.55 }
-- A loyalty below this wavers: the ring pulses.
local WAVERING = 0.35

---The head of the realm a history faction is in: its liege's liege, and so on (a ring stops at the
---faction met twice).
---@param model CivModel
---@param id integer
---@return integer
local function headOf(model, id)
    local seen, f = {}, model.factions[id]
    while f and f.liege and not seen[f.id] do
        seen[f.id] = true
        local liege = model.factions[f.liege]
        if not (liege and liege.alive) then break end
        f = liege
    end
    return f and f.id or id
end

-- The realm head of each faction, made once a map's data.
local heads = { data = nil, of = {} }

local function realmOf(data, id)
    if not id or not data.model then return nil end
    if heads.data ~= data then heads.data, heads.of = data, {} end
    local head = heads.of[id]
    if not head then
        head = headOf(data.model, id)
        heads.of[id] = head
    end
    return head
end

---A share as a whole percentage.
local function percent(value)
    return string.format("%d%%", math.floor(value * 100 + 0.5))
end

---A live faction's colour on the map: its history faction's (by name), else its own.
local function liveColor(view, faction)
    local name = faction:get(Factions.Faction):getName()
    local colors = view:historyFactionColors()
    if colors[name] then return colors[name] end
    local c = faction:get(Factions.Faction):getColor()
    return c and { c.r, c.g, c.b } or NONE
end

---The planets of the player's system with a governor of their own, and the system's: { entry, governor }.
local function governed(view)
    local list = {}
    for _, e in ipairs(view.entries or {}) do
        if e.kind == "planet" and e.entity then
            local id = TerritoryManager.planets[e.entity.id]
            local governor = id and Registry:getEntityById(id)
            if governor then list[#list + 1] = { entry = e, governor = governor } end
        end
    end
    return list
end

---The living factions sworn into each realm (not its head), by the head's id.
---@return table<integer, integer[]>
local function swornBy(data)
    local by = {}
    for id, f in pairs(data.model and data.model.factions or {}) do
        if f.alive and f.liege then
            local head = realmOf(data, id)
            if head ~= id then
                by[head] = by[head] or {}
                table.insert(by[head], id)
            end
        end
    end
    for _, list in pairs(by) do table.sort(list) end
    return by
end

---The sworn faction of the system's realm that stands out in it: the owner when sworn, else the one
---of the owner's realm holding the most stations there; nil when none.
---@return integer|nil
local function swornIn(data, c)
    if not (c and c.owner) then return nil end
    local head = realmOf(data, c.owner)
    if c.owner ~= head then return c.owner end
    local best, most = nil, 0
    for _, h in ipairs(c.holdings or {}) do
        if h.faction ~= head and (h.stations or 0) > most and realmOf(data, h.faction) == head then
            best, most = h.faction, h.stations
        end
    end
    return best
end

---The sizes of each realm: { id (its head), systems, members (sworn factions) }, the largest first.
local function realmsBySize(data)
    local systems = {}
    for i = 1, data.count do
        local c = data:civ(i)
        if c and c.owner then
            local head = realmOf(data, c.owner)
            systems[head] = (systems[head] or 0) + 1
        end
    end
    local sworn = swornBy(data)
    local list = {}
    for head, n in pairs(systems) do
        list[#list + 1] = { id = head, systems = n, members = #(sworn[head] or {}) }
    end
    table.sort(list, function(a, b)
        if a.systems ~= b.systems then return a.systems > b.systems end
        return a.id < b.id
    end)
    return list
end

return MapMode {
    name = "Realms",
    hint = "Lieges and the factions sworn to them, as one power. Click a realm or its space",
    system = function(data, id, out)
        local c = data:civ(id)
        if not c or not c.owner then
            out.r, out.g, out.b, out.a = NONE[1], NONE[2], NONE[3], 0.45
            out.size = 0.65
            return
        end
        local head = realmOf(data, c.owner)
        local r, g, b = data.factionColor(head)
        local sworn = head ~= c.owner
        local mix = sworn and 0.45 or 0.3
        local keep = 1 - mix
        out.r, out.g, out.b = LIGHT[1] * keep + r * mix, LIGHT[2] * keep + g * mix, LIGHT[3] * keep + b * mix
        out.a = sworn and 0.65 or 0.9
        out.size = 0.75 + math.min(c.stations or 0, 30) / 30 * 0.5
        if c.capital and not sworn then out.marker = MapMode.Marker.Capital end
        local vassal = swornIn(data, c)
        if vassal then
            local f = data.model.factions[vassal]
            local loyalty = f and f.loyalty or 1
            out.rr, out.rg, out.rb = data.factionColor(vassal)
            out.ra = 0.35 + 0.5 * loyalty
            if loyalty < WAVERING then out.pulse = 0.6 end
        end
    end,
    territory = function(data, id, out)
        local c = data:civ(id)
        out.claims = true
        if c and c.owner then
            out.tr, out.tg, out.tb = data.factionColor(realmOf(data, c.owner))
        else
            out.tr, out.tg, out.tb = 0, 0, 0
        end
    end,
    link = function(data, index, out)
        local link = data.graph and data.graph.links[index]
        local ca, cb = link and data:civ(link.a), link and data:civ(link.b)
        local ha = ca and ca.owner and realmOf(data, ca.owner)
        local hb = cb and cb.owner and realmOf(data, cb.owner)
        if ha and ha == hb then
            local r, g, b = data.factionColor(ha)
            out.r, out.g, out.b, out.a = r, g, b, 0.55
            out.width = 1.4
        else
            out.r, out.g, out.b, out.a = LIGHT[1], LIGHT[2], LIGHT[3], 0.15
            out.width = 1.0
        end
    end,
    body = function(data, entry, out)
        if entry.factionColor then
            out.r, out.g, out.b = entry.factionColor[1], entry.factionColor[2], entry.factionColor[3]
        elseif entry.kind == "station" or entry.kind == "ship" then
            out.r, out.g, out.b, out.a = NONE[1], NONE[2], NONE[3], 0.7
        elseif entry.kind ~= "planet" then
            out.a = out.a * 0.6
        end
    end,
    legend = function(data)
        local list = {}
        for _, realm in ipairs(realmsBySize(data)) do
            local r, g, b = data.factionColor(realm.id)
            local label = data:factionName(realm.id) or "?"
            if realm.members > 0 then label = string.format("%s +%d sworn", label, realm.members) end
            list[#list + 1] = { r, g, b, label, key = realm.id, count = realm.systems, emblem = realm.id }
        end
        list[#list + 1] = { NONE[1], NONE[2], NONE[3], "Unclaimed", key = 0 }
        return list
    end,
    -- A realm (its head's id) or the unclaimed (0).
    matches = function(data, id, key)
        local c = data:civ(id)
        if key == 0 then return not (c and c.owner) end
        return c ~= nil and c.owner ~= nil and realmOf(data, c.owner) == key
    end,
    bodyMatches = function(data, entry, key)
        return entry.factionId ~= nil and realmOf(data, entry.factionId) == key
    end,
    zones = function(view, add)
        for _, g in ipairs(governed(view)) do
            local c = liveColor(view, g.governor)
            add({ at = g.entry, px = 14, color = { c[1], c[2], c[3], 0.85 }, width = 2 })
        end
    end,
    systemLegend = function(view)
        local list, seen = {}, {}
        local function addGovernor(faction, what)
            if not faction or seen[faction.id] then return end
            seen[faction.id] = true
            local c = liveColor(view, faction)
            local name = faction:get(Factions.Faction):getName():gsub("^the ", "")
            list[#list + 1] = { c[1], c[2], c[3], string.format("%s · %s", name, what) }
        end
        addGovernor(TerritoryManager:systemGovernor(), "governs the system")
        for _, g in ipairs(governed(view)) do addGovernor(g.governor, "governs a planet") end
        return list
    end,
    bodyInfo = function(view, entry)
        if entry.kind ~= "planet" and entry.kind ~= "station" then return nil end
        local governor = entry.entity and TerritoryManager:governorOf(entry.entity)
        if not governor then return { { "Governed by", "no one" } } end
        local name = governor:get(Factions.Faction):getName():gsub("^the ", "")
        local lines = {
            { "Governed by", name, color = liveColor(view, governor) },
            { "Levy", percent(TerritoryManager:levyOf(governor)) },
        }
        local liege = FactionManager:liegeOf(governor)
        if liege then
            lines[#lines + 1] = { "Sworn to", (liege:get(Factions.Faction):getName():gsub("^the ", "")) }
        end
        return lines
    end,
    regions = function(data)
        local byHead, list = {}, {}
        for i = 1, data.count do
            local c = data:civ(i)
            if c and c.owner then
                local head = realmOf(data, c.owner)
                local r = byHead[head]
                if not r then
                    r = { key = head, label = data:factionName(head) or "?", ids = {}, emblem = head }
                    byHead[head] = r
                    list[#list + 1] = r
                end
                r.ids[#r.ids + 1] = i
            end
        end
        table.sort(list, function(a, b) return a.key < b.key end)
        return list
    end,
    keyInfo = function(data, key)
        if type(key) ~= "number" or key == 0 or not data.model then return nil end
        if not data.model.factions[key] then return nil end
        local systems, own, held = 0, 0, {}
        for i = 1, data.count do
            local c = data:civ(i)
            if c and c.owner and realmOf(data, c.owner) == key then
                systems = systems + 1
                if c.owner == key then own = own + 1 end
            end
            for _, h in ipairs(c and c.holdings or {}) do
                held[h.faction] = (held[h.faction] or 0) + (h.stations or 0)
            end
        end
        local lines = { { "Systems", tostring(systems) }, { "Its own", tostring(own) } }
        local sworn = swornBy(data)[key] or {}
        if #sworn == 0 then lines[#lines + 1] = { "Sworn to it", "no one" } end
        for i = 1, math.min(#sworn, 6) do
            local id = sworn[i]
            local f = data.model.factions[id]
            lines[#lines + 1] = { i == 1 and "Sworn to it" or "", string.format("%s · %.0f st · loyalty %s",
                data:factionName(id) or "?", held[id] or 0, percent(f and f.loyalty or 0)),
                color = { data.factionColor(id) } }
        end
        if #sworn > 6 then lines[#lines + 1] = { "", string.format("+%d more", #sworn - 6) } end
        local f = data.model.factions[key]
        return { title = data:factionName(key), note = "Realm", lines = lines,
            realm = f.alive and not f.player and key or nil }
    end,
    info = function(data, id)
        local c = data:civ(id)
        if not c or not c.owner then return { { "Realm", "none" } } end
        local head = realmOf(data, c.owner)
        local lines = {
            { "Realm", data:factionName(head) or "?", color = { data.factionColor(head) } },
            { "Holder", data:factionName(c.owner) or "?", color = { data.factionColor(c.owner) } },
        }
        local vassal = swornIn(data, c)
        if vassal then
            local f = data.model.factions[vassal]
            if vassal ~= c.owner then
                lines[#lines + 1] = { "Sworn here", data:factionName(vassal) or "?",
                    color = { data.factionColor(vassal) } }
            end
            lines[#lines + 1] = { "Sworn to", data:factionName(f.liege) or "?" }
            lines[#lines + 1] = { "Loyalty", percent(f.loyalty or 0) }
        end
        return lines
    end,
}
