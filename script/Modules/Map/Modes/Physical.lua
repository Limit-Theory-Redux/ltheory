local MapMode = require("Modules.Map.MapMode")

-- The galaxy as it is: systems coloured by the part of the galaxy they lie in, brighter where it is
-- dense, binary and trinary stars marked; links by kind. Bodies in their own colours.

local REGION = {
    Core = { 1.0, 0.82, 0.55 }, Bar = { 1.0, 0.72, 0.48 }, Arms = { 0.62, 0.8, 1.0 }, Disc = { 0.78, 0.84, 0.98 },
    Ring = { 0.66, 0.92, 1.0 }, Clusters = { 0.86, 0.76, 1.0 }, Halo = { 1.0, 0.58, 0.5 },
}
local DEFAULT = { 0.8, 0.86, 1.0 }
local LINKS = {
    tree = { 0.5, 0.68, 0.95, 0.5 },
    extra = { 0.42, 0.55, 0.78, 0.32 },
    wild = { 1.0, 0.38, 0.88, 0.75 },
}

return MapMode {
    name = "Physical",
    hint = "Stars by region and density; links by kind",
    system = function(data, id, out)
        local s = data.graph.systems[id]
        local c = REGION[s.region] or DEFAULT
        local density = s.density or 0.5
        out.r, out.g, out.b = c[1], c[2], c[3]
        out.a = 0.65 + 0.55 * density
        out.size = 0.85 + 0.45 * density
        out.haze = 0.18 + 0.3 * density
        local ruleset = s.ruleset or ""
        if ruleset:find("Trinary") then
            out.marker = MapMode.Marker.Trinary
        elseif ruleset:find("Binary") then
            out.marker = MapMode.Marker.Binary
        end
    end,
    link = function(data, index, out)
        local l = data.graph.links[index]
        local c = LINKS[l.kind] or LINKS.extra
        out.r, out.g, out.b, out.a = c[1], c[2], c[3], c[4]
        out.gradient = 0.35
        if l.kind == "wild" then out.width, out.dash, out.flow = 1.4, 16, 10 end
    end,
    legend = function(data)
        local seen, list = {}, {}
        for _, s in ipairs(data.graph.systems) do
            if s.region and not seen[s.region] then
                seen[s.region] = true
                local c = REGION[s.region] or DEFAULT
                list[#list + 1] = { c[1], c[2], c[3], s.region, key = s.region }
            end
        end
        table.sort(list, function(a, b) return a[4] < b[4] end)
        list[#list + 1] = { LINKS.tree[1], LINKS.tree[2], LINKS.tree[3], "Link" }
        list[#list + 1] = { LINKS.wild[1], LINKS.wild[2], LINKS.wild[3], "Wild link" }
        return list
    end,
    matches = function(data, id, key)
        return data.graph.systems[id].region == key
    end,
    info = function(data, id)
        local s = data.graph.systems[id]
        return {
            { "Region", s.region or "-" },
            { "Star", ((s.ruleset or "-"):gsub("Standard", ""):gsub("SolarSystem", " star")) },
            { "Density", string.format("%d %%", math.floor((s.density or 0) * 100 + 0.5)) },
            { "Habitability", string.format("%d %%", math.floor((s.habitability or 0) * 100 + 0.5)) },
        }
    end,
}
