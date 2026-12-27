local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local CoreComponents = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local PlanetTypes = require("Config.UI.PlanetTypes")
local StarTypes = require("Config.UI.StarTypes")
local GalaxyGenerator = require("Shared.Galaxy.GalaxyGenerator")

-- The galaxy as it is: systems coloured by the part of the galaxy they lie in, brighter where it is
-- dense, binary and trinary stars marked; links by kind. In the player's system, planets by their kind
-- (`Config/UI/PlanetTypes`), the star's habitable zone (where its light would keep water liquid)
-- as a green band, and each body's year and temperature in its panel.

-- Planets by kind (`Enums.Gen.PlanetTypes`): colour and name, as `Config/UI/PlanetTypes` shows them.
local PLANETS = {}
for _, shown in ipairs(PlanetTypes.order) do
    PLANETS[shown.type] = { shown.color[1], shown.color[2], shown.color[3], shown.name }
end
-- Moons by kind (`Enums.Gen.MoonTypes`), as well.
local MOONS = {}
for _, shown in ipairs(PlanetTypes.moons) do
    MOONS[shown.type] = { shown.color[1], shown.color[2], shown.color[3], shown.name }
end
local HABITABLE = { 0.45, 0.95, 0.55, "Habitable zone" }
local AU = ScaleConfig:toGameUnits(1.496e11, "starSystem")

---A body's kind (its `Type` component's subtype), or nil.
local function subtypeOf(entry)
    local t = entry.entity and entry.entity.get and entry.entity:get(CoreComponents.Type)
    return t and t:getSubtype() or nil
end

---The star's habitable zone, game units (from its luminosity, in suns): inner and outer edge.
local function habitableZone(star)
    local lum = star.entity:get(CelestialComponents.Luminosity)
    local l = lum and lum:getLuminosity() or 1
    if not l or l <= 0 then return nil end
    return math.sqrt(l / 1.1) * AU, math.sqrt(l / 0.53) * AU
end

---A duration in simulated seconds, short: 6.2 h, 41 d, 3.4 y.
local function span(seconds)
    if seconds >= 3.156e7 then return string.format("%.1f y", seconds / 3.156e7) end
    if seconds >= 86400 * 2 then return string.format("%.0f d", seconds / 86400) end
    if seconds >= 3600 then return string.format("%.1f h", seconds / 3600) end
    return string.format("%.0f min", seconds / 60)
end

---A galaxy system's first star's name ("G2 yellow dwarf", `Config/UI/StarTypes`), as the galaxy knows it.
local function starName(data, s)
    local star = s.star or GalaxyGenerator.primaryStar(data.graph, s)
    return star and StarTypes.label(star.type, star.temperature) or "-"
end

local REGION = {
    Core = { 1.0, 0.82, 0.55 }, Bar = { 1.0, 0.72, 0.48 }, Arms = { 0.62, 0.8, 1.0 }, Disc = { 0.78, 0.84, 0.98 },
    Ring = { 0.66, 0.92, 1.0 }, Clusters = { 0.86, 0.76, 1.0 }, Halo = { 1.0, 0.58, 0.5 },
}
local DEFAULT = { 0.8, 0.86, 1.0 }
local LINKS = {
    tree = { 0.5, 0.68, 0.95, 0.5 },
    extra = { 0.42, 0.55, 0.78, 0.32 },
    stable = { 1.0, 0.38, 0.88, 0.75 },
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
        if l.kind == "stable" then out.width, out.dash, out.flow = 1.4, 16, 10 end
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
        list[#list + 1] = { LINKS.stable[1], LINKS.stable[2], LINKS.stable[3], "Stable wormhole" }
        return list
    end,
    matches = function(data, id, key)
        return data.graph.systems[id].region == key
    end,
    body = function(_, entry, out)
        if entry.kind ~= "planet" and entry.kind ~= "moon" then return end
        local c = (entry.kind == "moon" and MOONS or PLANETS)[subtypeOf(entry)]
        if c then out.r, out.g, out.b = c[1], c[2], c[3] end
    end,
    bodyMatches = function(_, entry, key)
        if key == "habitable" then return entry.kind == "planet" end
        return entry.kind == "planet" and subtypeOf(entry) == key
    end,
    zones = function(view, add)
        local star = view.originEntry
        if not (star and SystemMarks.alive(star.entity)) then return end
        local inner, outer = habitableZone(star)
        if not inner then return end
        local c = HABITABLE
        add({ at = star, radius = inner, minPx = 3, color = { c[1], c[2], c[3], 0.45 }, width = 1.2, key = "habitable" })
        add({ at = star, radius = outer, minPx = 6, color = { c[1], c[2], c[3], 0.45 }, width = 1.2, key = "habitable" })
        add({ at = star, radius = (inner + outer) * 0.5, minPx = 4.5, color = { c[1], c[2], c[3], 0.12 }, width = 14, key = "habitable" })
    end,
    systemLegend = function(view)
        local counts = SystemMarks.count(view, function(e) return e.kind == "planet" and subtypeOf(e) or nil end)
        local list = {}
        for _, shown in ipairs(PlanetTypes.order) do
            local kind = shown.type
            local c = PLANETS[kind]
            if counts[kind] then list[#list + 1] = { c[1], c[2], c[3], c[4], key = kind, count = counts[kind] } end
        end
        if view.originEntry then
            list[#list + 1] = { HABITABLE[1], HABITABLE[2], HABITABLE[3], HABITABLE[4], key = "habitable" }
        end
        return list
    end,
    bodyInfo = function(view, entry)
        if not (entry.entity and entry.entity.get and SystemMarks.alive(entry.entity)) then return nil end
        local lines = {}
        if entry.kind == "planet" or entry.kind == "moon" then
            local kind = subtypeOf(entry)
            local c = (entry.kind == "moon" and MOONS or PLANETS)[kind]
            if kind then lines[#lines + 1] = { "Kind", c and c[4] or (kind:gsub("(%l)(%u)", "%1 %2")), color = SystemMarks.rgb(c) } end
        elseif entry.kind == "star" then
            local temperature = entry.entity:get(CelestialComponents.Temperature)
            local kelvin = temperature and temperature:getTemperature()
            lines[#lines + 1] = { "Kind", StarTypes.label(subtypeOf(entry), kelvin),
                color = SystemMarks.rgb(StarTypes.colorOf(subtypeOf(entry), kelvin)) }
        end
        local temperature = entry.entity:get(CelestialComponents.Temperature)
        local kelvin = temperature and temperature:getTemperature()
        if kelvin then lines[#lines + 1] = { "Temperature", string.format("%d K", math.floor(kelvin + 0.5)) } end
        if entry.kind == "star" then
            local lum = entry.entity:get(CelestialComponents.Luminosity)
            if lum then lines[#lines + 1] = { "Luminosity", string.format("%.2f suns", lum:getLuminosity() or 0) } end
        end
        local orbit = entry.entity:get(SpatialComponents.Orbit)
        local w = orbit and orbit:getAngularSpeed()
        if w and w > 0 then lines[#lines + 1] = { "Year", span(2 * math.pi / w) } end
        if entry.kind == "planet" and view.originEntry and entry.orbitRadius then
            local inner, outer = habitableZone(view.originEntry)
            if inner and entry.orbitRadius >= inner and entry.orbitRadius <= outer then
                lines[#lines + 1] = { "Habitable zone", "inside", color = SystemMarks.rgb(HABITABLE) }
            end
        end
        return lines
    end,
    info = function(data, id)
        local s = data.graph.systems[id]
        return {
            { "Region", s.region or "-" },
            { "Star", starName(data, s) },
            { "Density", string.format("%d %%", math.floor((s.density or 0) * 100 + 0.5)) },
            { "Habitability", string.format("%d %%", math.floor((s.habitability or 0) * 100 + 0.5)) },
        }
    end,
}
