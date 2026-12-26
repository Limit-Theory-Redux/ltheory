local MapMode = require("Modules.Map.MapMode")
local MapLeads = require("Modules.Map.MapLeads")
local Registry = require("Core.ECS.Registry")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- What the past left behind (`CivModel` remnants): ruins of stations a faction lost, wreckage of
-- raids, battlefields of ships lost, as broken rings and a haze as large as what lies there; the
-- cradles of fallen factions ringed; both only where the player knows of them (`MapData:pastKnown`). A
-- system a trail leads to is ringed and pulses, and the link the trail came along runs toward it. Systems
-- with nothing to find stay dim. In the player's system, the sites the history left that the player knows
-- (lasting discovery signals: ruins, wreckage, battlefields, caches, beacons, a cradle, an old capital, a
-- lost fleet), each ringed as far as it spreads, and the wrecks of ships lost lately, fading as they cool.

local KIND = {
    ruins = { 0.92, 0.78, 0.52 },
    wreckage = { 1.0, 0.56, 0.3 },
    battlefield = { 1.0, 0.32, 0.32 },
    haven = { 0.75, 0.45, 0.85 },
}
local CRADLE = { 0.7, 0.62, 1.0 }
local LEAD = { 1.0, 0.86, 0.5 }
-- The sites in a system, by their signal's kind: colour, name, and the dash of their ring (a broken
-- ring for what is broken).
local SITES = {
    ruins = { 0.92, 0.78, 0.52, "Ruins", 22 },
    wreckage = { 1.0, 0.56, 0.3, "Wreckage", 12 },
    battlefield = { 1.0, 0.32, 0.32, "Battlefield", 8 },
    haven = { 0.75, 0.45, 0.85, "Pirate den", 16 },
    cache = { 0.55, 0.95, 0.7, "Cache", 0 },
    beacon = { 0.45, 0.8, 1.0, "Beacon", 0 },
    cradle = { CRADLE[1], CRADLE[2], CRADLE[3], "Cradle", 0 },
    capital = { 1.0, 0.8, 0.4, "Old capital", 22 },
    fleet = { 1.0, 0.5, 0.42, "Lost fleet", 8 },
}
local SITE_ORDER = { "battlefield", "wreckage", "ruins", "capital", "fleet", "haven", "cache", "beacon", "cradle",
    "wreck" }
local WRECK = { 0.8, 0.62, 0.5, "Recent wreck" }
-- A wreck's ring, and how long (simulated seconds) it takes to fade.
local WRECK_RING = ScaleConfig:toGameUnits(3e3, "starSystem")
local WRECK_FADE_S = 3600

-- The system's sites and wrecks, made once a scan: { kind, pos, radius, age }.
local sites = { view = nil, stamp = nil, list = {} }

local function sitesOf(view)
    if sites.view == view and sites.stamp == view.scanStamp then return sites.list end
    local list = {}
    local Discovery = require("Modules.Discovery.Components")
    local known = not Knowledge:enabled()
    for entity, sig in Registry:view(Discovery.Signal) do
        if SITES[sig.kind] and (known or Knowledge:entityLevel(entity) >= DiscoveryDefs.Level.Located) then
            list[#list + 1] = { kind = sig.kind, pos = Position(sig.x, sig.y, sig.z), radius = sig.radius or 0, year = sig.year }
        end
    end
    local Salvage = require("Modules.Salvage.Components")
    local SimClock = require("Shared.Helpers.SimClock")
    local now = SimClock:now()
    for entity, wreck in Registry:view(Salvage.Wreck) do
        local pos = SystemMarks.where(entity)
        local lost = wreck.getLostAt and wreck:getLostAt()
        if pos and lost then
            list[#list + 1] = { kind = "wreck", pos = pos, radius = WRECK_RING, age = now - lost }
        end
    end
    sites.view, sites.stamp, sites.list = view, view.scanStamp, list
    return list
end

---The largest kind of remnant in a system, and the total.
local function largest(r)
    local best, amount, total = nil, 0, 0
    for kind in pairs(KIND) do
        local v = r[kind] or 0
        total = total + v
        if v > amount or (v == amount and best and kind < best) then best, amount = kind, v end
    end
    return best, total
end

---The faction that rose in a system and fell, where the player knows of it; nil otherwise. The fallen
---factions' cradles are listed once.
local function fallenOf(data, id)
    if data.fallenCradles then
        return data.fallenCradles[id] and data:pastKnown(id) and data.fallenCradles[id] or nil
    end
    local set = {}
    for _, f in pairs(data.model and data.model.factions or {}) do
        if not f.alive and f.cradle then set[f.cradle] = f.id end
    end
    data.fallenCradles = set
    return fallenOf(data, id)
end

return MapMode {
    name = "History",
    hint = "Ruins, wreckage and battlefields the past left; fallen factions' cradles",
    system = function(data, id, out)
        local r = data:remnantsOf(id)
        if not r then
            out.r, out.g, out.b, out.a, out.size = 0.4, 0.44, 0.55, 0.3, 0.7
        else
            local kind, total = largest(r)
            local c = KIND[kind] or KIND.ruins
            local k = math.min(1, math.sqrt(total) / 4)
            out.r, out.g, out.b = c[1], c[2], c[3]
            out.a = 0.6 + 0.6 * k
            out.size = 0.8 + 0.6 * k
            out.haze = 0.15 + 0.4 * k
            -- The broken ring: ruins, what is left of stations, the remnant to go and find.
            if kind == "ruins" then out.marker = MapMode.Marker.Ruins end
        end
        if MapLeads.at(data, id) then
            out.rr, out.rg, out.rb, out.ra = LEAD[1], LEAD[2], LEAD[3], 0.9
            out.pulse = 0.5
        elseif fallenOf(data, id) then
            out.rr, out.rg, out.rb, out.ra = CRADLE[1], CRADLE[2], CRADLE[3], 0.5
        end
    end,
    link = function(data, index, out)
        if MapLeads.along(data, index) then
            out.r, out.g, out.b, out.a, out.width = LEAD[1], LEAD[2], LEAD[3], 0.7, 2
        else
            out.r, out.g, out.b, out.a = 0.32, 0.38, 0.52, 0.18
        end
    end,
    body = function(data, entry, out)
        if entry.kind ~= "star" then out.a = out.a * 0.5 end
    end,
    zones = function(view, add)
        for _, site in ipairs(sitesOf(view)) do
            if site.kind == "wreck" then
                local fresh = math.max(0, 1 - (site.age or 0) / WRECK_FADE_S)
                add({ at = site.pos, radius = site.radius, minPx = 6, color = { WRECK[1], WRECK[2], WRECK[3], 0.3 + 0.6 * fresh },
                    width = 1.2, dash = 6, pulse = fresh * 0.6, key = "wreck" })
            else
                local c = SITES[site.kind]
                add({ at = site.pos, radius = math.max(site.radius, WRECK_RING), minPx = 10, color = { c[1], c[2], c[3], 0.8 },
                    width = 1.8, dash = c[5], key = site.kind })
                add({ at = site.pos, radius = math.max(site.radius, WRECK_RING) * 0.4, color = { c[1], c[2], c[3], 0.3 },
                    width = 1, key = site.kind })
            end
        end
    end,
    systemLegend = function(view)
        local counts = {}
        for _, site in ipairs(sitesOf(view)) do counts[site.kind] = (counts[site.kind] or 0) + 1 end
        local list = {}
        for _, kind in ipairs(SITE_ORDER) do
            local c = SITES[kind] or WRECK
            if counts[kind] then list[#list + 1] = { c[1], c[2], c[3], c[4], key = kind, count = counts[kind] } end
        end
        return list
    end,
    legend = function()
        return {
            { KIND.ruins[1], KIND.ruins[2], KIND.ruins[3], "Ruins", key = "ruins" },
            { KIND.wreckage[1], KIND.wreckage[2], KIND.wreckage[3], "Wreckage", key = "wreckage" },
            { KIND.battlefield[1], KIND.battlefield[2], KIND.battlefield[3], "Battlefield", key = "battlefield" },
            { KIND.haven[1], KIND.haven[2], KIND.haven[3], "Pirate den", key = "haven" },
            { CRADLE[1], CRADLE[2], CRADLE[3], "Cradle of a fallen faction", key = "cradle" },
            { LEAD[1], LEAD[2], LEAD[3], "Told of", key = "lead" },
        }
    end,
    matches = function(data, id, key)
        if key == "cradle" then return fallenOf(data, id) ~= nil end
        if key == "lead" then return MapLeads.at(data, id) end
        local r = data:remnantsOf(id)
        return r ~= nil and (r[key] or 0) > 0
    end,
    info = function(data, id)
        local r = data:remnantsOf(id)
        local lines = {}
        if r then
            for _, kind in ipairs({ "ruins", "wreckage", "battlefield", "haven" }) do
                if (r[kind] or 0) > 0 then
                    local c = KIND[kind]
                    lines[#lines + 1] = { kind:gsub("^%l", string.upper), string.format("%.1f", r[kind]), color = c }
                end
            end
            if r.oldest < math.huge then lines[#lines + 1] = { "Since year", tostring(math.floor(r.oldest)) } end
        else
            lines[#lines + 1] = { "Remnants", "none known" }
        end
        for _, title in ipairs(MapLeads.titles(data, id)) do
            lines[#lines + 1] = { "Told of", title, color = LEAD }
        end
        local fallen = fallenOf(data, id)
        if fallen then lines[#lines + 1] = { "Cradle of", data:factionName(fallen) or "?" } end
        return lines
    end,
}
