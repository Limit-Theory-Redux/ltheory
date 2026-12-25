local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local BandOre = require("Modules.Map.Modes.BandOre")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")

-- What the systems are rich in (the galaxy's resource fields): each system in its richest resource's
-- colour, as large and bright as it is rich. In the player's system, its ore fields in their ore's
-- colour, a ring inside each as large as the share of its ore still in its rocks, and the ores with
-- what is left of them in the legend; a field not yet surveyed is grey. Its belts and rings are drawn in
-- stretches (`BandOre`), each in the colour of the ore it holds most of, the wider and brighter the richer
-- it is; grey while the body they go round isn't surveyed.

-- Each ore's colour, by its item's name.
local ORES = {
    ["Silicate Ore"] = { 0.9, 0.78, 0.55 },
    ["Iron Ore"] = { 0.88, 0.42, 0.32 },
    ["Copper Ore"] = { 0.35, 0.85, 0.7 },
    ["Aluminum Ore"] = { 0.72, 0.82, 0.98 },
    ["Beryllium Ore"] = { 0.62, 0.95, 0.45 },
    ["Thorium Ore"] = { 1.0, 0.42, 0.95 },
    ["Water Ice"] = { 0.45, 0.85, 1.0 },
}
local UNKNOWN = { 0.5, 0.55, 0.62 }

-- Whether the player knows what a field holds.
local function surveyed(entry)
    return (entry.knownLevel or DiscoveryDefs.Level.Mapped) >= DiscoveryDefs.Level.Surveyed
end

-- A field's ore (its item's name, "Iron Ore") and colour; unknown until surveyed.
local function oreOf(entry)
    if not surveyed(entry) then return "Unsurveyed", UNKNOWN end
    -- `itemName` splits a definition's name; the definitions name their ores with a space already.
    local name = entry.itemName or "Ore"
    return name, ORES[name] or UNKNOWN
end

---The belts and rings the map shows, and whether the player knows what each holds: a planet's ring by the
---planet, the system's belts by its star.
---@param view MapView
---@return { entity: Entity, surveyed: boolean }[]
local function bandsOf(view)
    local levels, list, star = {}, {}, nil
    for _, e in ipairs(view.entries or {}) do
        levels[e.entity.id] = surveyed(e)
        if e.kind == "star" then star = star or e.entity end
    end
    for _, o in ipairs(view.orbits or {}) do
        if o.kind == "belt" then
            local body = view.bodyAbove(o.entity) or star
            list[#list + 1] = { entity = o.entity, surveyed = not body or levels[body.id] ~= false }
        end
    end
    return list
end

local KINDS = {
    { "Metals", 0.78, 0.84, 0.95 },
    { "Silicates", 0.92, 0.68, 0.4 },
    { "Ices", 0.45, 0.85, 1.0 },
    { "Gases", 0.55, 1.0, 0.6 },
    { "Rare", 1.0, 0.42, 0.95 },
}

---The richest resource of a system: its entry in KINDS and how rich, or nil.
local function richest(s)
    local best, amount = nil, 0
    for _, k in ipairs(KINDS) do
        local v = s.resources and s.resources[k[1]] or 0
        if v > amount then best, amount = k, v end
    end
    return best, amount
end

local mode = MapMode {
    name = "Resources",
    hint = "Each system's richest resource, by how rich",
    system = function(data, id, out)
        local k, amount = richest(data.graph.systems[id])
        if not k then
            out.r, out.g, out.b, out.a, out.size = 0.35, 0.4, 0.5, 0.35, 0.7
            return
        end
        out.r, out.g, out.b = k[2], k[3], k[4]
        out.a = 0.35 + 0.8 * amount
        out.size = 0.7 + 0.8 * amount
        out.haze = amount * amount * 0.9
    end,
    link = function(_, _, out)
        out.r, out.g, out.b, out.a = 0.35, 0.45, 0.6, 0.2
    end,
    body = function(data, entry, out)
        if entry.kind == "field" then
            local _, c = oreOf(entry)
            out.r, out.g, out.b, out.a = c[1], c[2], c[3], 1.1
        elseif entry.kind ~= "star" and entry.kind ~= "planet" then
            out.a = out.a * 0.45
        end
    end,
    bodyMatches = function(data, entry, key)
        return entry.kind == "field" and (oreOf(entry)) == key
    end,
    zones = function(view, add)
        for _, e in ipairs(view.entries or {}) do
            if e.kind == "field" then
                local name, c = oreOf(e)
                local left = (surveyed(e) and e.oreMax > 0) and e.ore / e.oreMax or 0
                -- Its extent, bright, over the dashed orbit ring the map draws for every field.
                add({ at = e, radius = e.radius, minPx = 10, color = { c[1], c[2], c[3], 0.75 }, width = 2, key = name })
                if left > 0 then
                    add({ at = e, radius = e.radius * math.max(left, 0.05), color = { c[1], c[2], c[3], 0.45 },
                        width = 1.2, dash = 6, flow = 4, key = name })
                end
            end
        end
    end,
    lanes = function(view, add)
        for _, band in ipairs(bandsOf(view)) do
            local arcs = BandOre.arcsOf(band.entity)
            for i, arc in ipairs(arcs) do
                local name = band.surveyed and SystemMarks.itemName(arc.itemId) or "Unsurveyed"
                local c = ORES[name] or UNKNOWN
                -- Even a poor stretch shows, thin and dim.
                local rich = band.surveyed and arc.rich * arc.rich or 0
                add({ from = BandOre.pointAt(band.entity, i), to = BandOre.pointAt(band.entity, i % #arcs + 1),
                    color = { c[1], c[2], c[3], 0.25 + 0.65 * rich }, width = 1.2 + 4 * rich, key = name })
            end
        end
    end,
    systemLegend = function(view)
        local list, byName = {}, {}
        local function itemOf(name, c)
            local item = byName[name]
            if not item then
                item = { c[1], c[2], c[3], name, key = name, ore = 0, fields = 0, bands = 0 }
                byName[name] = item
                list[#list + 1] = item
            end
            return item
        end
        for _, e in ipairs(view.entries or {}) do
            if e.kind == "field" then
                local item = itemOf(oreOf(e))
                item.fields = item.fields + 1
                item.ore = item.ore + (surveyed(e) and e.ore or 0)
            end
        end
        for _, band in ipairs(bandsOf(view)) do
            local counted = {}
            for _, arc in ipairs(BandOre.arcsOf(band.entity)) do
                local name = band.surveyed and SystemMarks.itemName(arc.itemId) or "Unsurveyed"
                if not counted[name] then
                    counted[name] = true
                    local item = itemOf(name, ORES[name] or UNKNOWN)
                    item.bands = item.bands + 1
                end
            end
        end
        for _, item in ipairs(list) do
            item.count = item.fields == 0 and string.format("%d %s", item.bands, item.bands == 1 and "belt" or "belts")
                or item.ore > 0 and (SystemMarks.units(item.ore) .. " u")
                or string.format("%d %s", item.fields, item.fields == 1 and "field" or "fields")
        end
        table.sort(list, function(a, b)
            if a.ore ~= b.ore then return a.ore > b.ore end
            return a[4] < b[4]
        end)
        return list
    end,
    bodyInfo = function(view, entry)
        if entry.kind ~= "field" or not surveyed(entry) then return nil end
        return { { "Ore in rocks", SystemMarks.units(entry.ore) .. " units" } }
    end,
    legend = function()
        local list = {}
        for _, k in ipairs(KINDS) do list[#list + 1] = { k[2], k[3], k[4], k[1], key = k[1] } end
        return list
    end,
    matches = function(data, id, key)
        local k = richest(data.graph.systems[id])
        return k ~= nil and k[1] == key
    end,
    info = function(data, id)
        local s = data.graph.systems[id]
        local lines = {}
        for _, k in ipairs(KINDS) do
            local v = s.resources and s.resources[k[1]] or 0
            lines[#lines + 1] = { k[1], string.format("%d %%", math.floor(v * 100 + 0.5)), color = { k[2], k[3], k[4] } }
        end
        return lines
    end,
}

-- The kinds of richness, in order, with their colours: { name, r, g, b }.
mode.kinds = KINDS

return mode
