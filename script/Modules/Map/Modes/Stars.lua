local MapMode = require("Modules.Map.MapMode")
local StarTypes = require("Config.UI.StarTypes")
local GalaxyGenerator = require("Shared.Galaxy.GalaxyGenerator")
local CoreComponents = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")

-- The galaxy's stars: each system in its first star's colour (its black body's, by its temperature;
-- a black hole's and a magnetar's their own), larger for giants, smaller for dwarfs; the rare and
-- special ones ringed, a pulsar pulsing. Its legend lists the types of the systems the player knows,
-- capitalised; a type filters the map. In the player's system, its stars in their colours and the rest
-- dim, its legend the system's stars by type.
-- What the map knows of a system's star before it is built (`GalaxyGenerator.primaryStar`).

local T = Enums.Gen.StarTypes
-- How large a type's system shows (1 the usual).
local SIZE = {
    [T.M] = 0.8, [T.K] = 0.9, [T.G] = 1, [T.F] = 1.05, [T.A] = 1.1, [T.B] = 1.2, [T.O] = 1.3,
    [T.RedGiant] = 1.35, [T.BlueGiant] = 1.4, [T.Supergiant] = 1.55, [T.WhiteDwarf] = 0.65,
    [T.BrownDwarf] = 0.6, [T.Protostar] = 1.0, [T.WolfRayet] = 1.4, [T.Pulsar] = 0.9, [T.Magnetar] = 0.9,
    [T.BlackHole] = 1.2,
}
local DIM = { 0.42, 0.5, 0.66, 0.25 }

---A star type's legend name, capitalised ("Yellow dwarf").
local function nameOf(shown)
    return shown.name:sub(1, 1):upper() .. shown.name:sub(2)
end

---A body entry's star type and temperature (nil when the entry is no star).
local function bodyStar(entry)
    if entry.kind ~= "star" or not (entry.entity and entry.entity.get) then return nil end
    local t = entry.entity:get(CoreComponents.Type)
    local temp = entry.entity:get(CelestialComponents.Temperature)
    return t and t:getSubtype(), temp and temp:getTemperature() or 5772
end

---A system's first star: { type, temperature, age }, or nil.
local function starOf(data, id)
    local s = data.graph.systems[id]
    return s and (s.star or GalaxyGenerator.primaryStar(data.graph, s))
end

return MapMode {
    name = "Stars",
    hint = "Each system's star: its colour, its size by class; rare and special stars ringed",
    system = function(data, id, out)
        local star = starOf(data, id)
        if not star then return end
        local c = StarTypes.colorOf(star.type, star.temperature) or { 1, 1, 1 }
        out.r, out.g, out.b = c[1], c[2], c[3]
        out.a = 1.0
        out.size = SIZE[star.type] or 1
        out.haze = 0.25
        local shown = StarTypes[star.type]
        if shown and shown.special then
            out.rr, out.rg, out.rb, out.ra = c[1], c[2], c[3], 0.85
            if star.type == T.Pulsar or star.type == T.Magnetar then out.pulse = 1 end
        end
    end,
    link = function(_, _, out)
        out.r, out.g, out.b, out.a = DIM[1], DIM[2], DIM[3], DIM[4]
    end,
    legend = function(data)
        local counts = {}
        for id = 1, #data.graph.systems do
            local star = data:known(id) and starOf(data, id)
            if star then counts[star.type] = (counts[star.type] or 0) + 1 end
        end
        local list = {}
        for _, shown in ipairs(StarTypes.order) do
            local n = counts[shown.type]
            if n then
                local c = shown.color or StarTypes.color(shown.hot and (shown.hot + shown.cool) / 2
                    or (shown.type == T.RedGiant or shown.type == T.Supergiant) and 3800
                    or shown.type == T.BrownDwarf and 1500 or shown.type == T.BlueGiant and 20000
                    or shown.type == T.Protostar and 4200 or 12000)
                list[#list + 1] = { c[1], c[2], c[3], nameOf(shown), key = shown.type, count = n }
            end
        end
        return list
    end,
    matches = function(data, id, key)
        local star = data:known(id) and starOf(data, id)
        return star ~= nil and star.type == key
    end,
    body = function(_, entry, out)
        local starType, kelvin = bodyStar(entry)
        if starType then
            local c = StarTypes.colorOf(starType, kelvin)
            out.r, out.g, out.b = c[1], c[2], c[3]
        else
            out.r, out.g, out.b, out.a = DIM[1], DIM[2], DIM[3], 0.5
        end
    end,
    bodyMatches = function(_, entry, key)
        return bodyStar(entry) == key
    end,
    systemLegend = function(view)
        local counts, colours = {}, {}
        for _, e in ipairs(view.entries or {}) do
            local starType, kelvin = bodyStar(e)
            if starType then
                counts[starType] = (counts[starType] or 0) + 1
                colours[starType] = colours[starType] or StarTypes.colorOf(starType, kelvin)
            end
        end
        local list = {}
        for _, shown in ipairs(StarTypes.order) do
            local c = colours[shown.type]
            if c then
                list[#list + 1] = { c[1], c[2], c[3], nameOf(shown), key = shown.type, count = counts[shown.type] }
            end
        end
        return list
    end,
    info = function(data, id)
        local star = starOf(data, id)
        if not star then return {} end
        return {
            { "Star", StarTypes.label(star.type, star.temperature) },
            { "Temperature", string.format("%d K", math.floor(star.temperature + 0.5)) },
            { "Age", string.format("%.1f billion years", star.age / 1e9) },
        }
    end,
}
