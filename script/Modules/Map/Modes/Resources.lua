local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")

-- What the systems are rich in (the galaxy's resource fields): each system in its richest resource's
-- colour, as large and bright as it is rich. In the player's system, its ore fields in their ore's
-- colour, a ring inside each as large as the share of its ore still in its rocks, and the ores with
-- what is left of them in the legend; a field not yet surveyed is grey.

-- Each ore's colour, by its item's name.
local ORES = {
    ["Silicate Ore"] = { 0.9, 0.78, 0.55 },
    ["Iron Ore"] = { 0.88, 0.42, 0.32 },
    ["Copper Ore"] = { 0.35, 0.85, 0.7 },
    ["Aluminum Ore"] = { 0.72, 0.82, 0.98 },
    ["Beryllium Ore"] = { 0.62, 0.95, 0.45 },
    ["Thorium Ore"] = { 1.0, 0.42, 0.95 },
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
    systemLegend = function(view)
        local list, byName = {}, {}
        for _, e in ipairs(view.entries or {}) do
            if e.kind == "field" then
                local name, c = oreOf(e)
                local item = byName[name]
                if not item then
                    item = { c[1], c[2], c[3], name, key = name, ore = 0, fields = 0 }
                    byName[name] = item
                    list[#list + 1] = item
                end
                item.fields = item.fields + 1
                item.ore = item.ore + (surveyed(e) and e.ore or 0)
            end
        end
        for _, item in ipairs(list) do
            item.count = item.ore > 0 and (SystemMarks.units(item.ore) .. " u")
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
