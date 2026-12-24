local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local ResourceAreas = require("Modules.Map.Modes.ResourceAreas")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- What the systems are rich in (the galaxy's resource fields): each system in its richest resource's
-- colour, as large and bright as it is rich. In the player's system, its belts, rings and ore fields as
-- soft clouds in their ore's colour, as sharp as the player knows them (`ResourceAreas`); picking an ore
-- in the legend lists the best places known for it, and who buys it.

-- The places a picked ore lists.
local PLACES = 5

local UNKNOWN = { 0.5, 0.55, 0.62 }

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
            local c = entry.oreColor or UNKNOWN
            out.r, out.g, out.b, out.a = c[1], c[2], c[3], 1.1
        elseif entry.kind ~= "star" and entry.kind ~= "planet" then
            out.a = out.a * 0.45
        end
    end,
    bodyMatches = function(_, entry, key, view)
        if entry.kind ~= "field" then return false end
        local _, name = ResourceAreas.ofField(view, entry)
        return name == key
    end,
    areas = function(view, add)
        for _, area in ipairs(ResourceAreas.of(view)) do add(area) end
    end,
    zones = function(view, add)
        -- A surveyed field's exact extent.
        for _, area in ipairs(ResourceAreas.of(view)) do
            if area.entry and area.stage == ResourceAreas.Stage.Known then
                local _, name, c = ResourceAreas.ofField(view, area.entry)
                add({ at = area.entry, radius = area.reach, minPx = 10, color = { c[1], c[2], c[3], 0.6 }, width = 1.4, key = name })
            end
        end
    end,
    systemLegend = function(view)
        local list, byName = {}, {}
        for _, area in ipairs(ResourceAreas.of(view)) do
            for name, part in pairs(area.ores) do
                local item = byName[name]
                if not item then
                    local _, c = ResourceAreas.look(part.itemId)
                    item = { c[1], c[2], c[3], name, key = name, places = 0, sure = 0, known = part.itemId ~= nil }
                    byName[name] = item
                    list[#list + 1] = item
                end
                item.places = item.places + 1
                if area.stage == ResourceAreas.Stage.Known then item.sure = item.sure + 1 end
            end
        end
        for _, item in ipairs(list) do
            item.count = string.format("%d %s", item.places, item.places == 1 and "place" or "places")
                .. ((item.known and item.sure == 0) and ", likely" or "")
        end
        -- The ores by how many places are sure, then all; what isn't known last.
        table.sort(list, function(a, b)
            if a.known ~= b.known then return a.known end
            if a.sure ~= b.sure then return a.sure > b.sure end
            if a.places ~= b.places then return a.places > b.places end
            return a[4] < b[4]
        end)
        return list
    end,
    systemKeyInfo = function(view, key)
        local places = ResourceAreas.places(view, key, PLACES)
        if #places == 0 then return nil end
        local known, lines = key ~= ResourceAreas.Unsurveyed, {}
        if known then
            local itemId
            for _, area in ipairs(ResourceAreas.of(view)) do itemId = itemId or (area.ores[key] and area.ores[key].itemId) end
            local buyer = require("Modules.Player.Managers.MiningGuide").bestBuyer(itemId)
            local name = buyer and buyer.station:get(require("Modules.Core.Components").Name)
            lines[1] = { "Best buyer", buyer and string.format("%s · %d", name and name:getName() or "Station", buyer.price) or "None known" }
        end
        for _, place in ipairs(places) do
            local away = place.distance and ScaleConfig:formatDistance(place.distance) or ""
            lines[#lines + 1] = { place.label, (known and not place.sure) and ("likely · " .. away) or away, go = function(map)
                map:select({ entry = place.entry })
                map:flyTo(map.selected)
                if map:pilotAction() == "engage" then map:runPilotAction() end
            end }
        end
        return { title = known and key or "Ore unknown", lines = lines,
            note = known and "Click a place to fly there" or "Fly there to survey it" }
    end,
    bodyInfo = function(view, entry)
        if entry.kind ~= "field" then return nil end
        local area, name = ResourceAreas.ofField(view, entry)
        if not area or area.stage == ResourceAreas.Stage.Rocks then return nil end
        if area.stage == ResourceAreas.Stage.Likely then return { { "Ore", "likely " .. name } } end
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
