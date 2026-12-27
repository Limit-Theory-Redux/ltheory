local Registry = require("Core.ECS.Registry")
local SaveKeys = require("Core.Save.SaveKeys")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local Prospecting = require("Modules.Economy.Managers.Prospecting")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local BandOre = require("Modules.Map.Modes.BandOre")

-- Design: doc/script/map.md (Resource areas)

---Where ore lies in the player's system, as sharp as the player knows it (`Stage`): the belts, rings and
---ore fields of the map, what each is thought to hold, and the see-through zones that show it (`MapMode` areas).
---What is only likely comes from `Prospecting.likelyOre`, so it may be wrong, and is the same however
---often it is read.
local ResourceAreas = {}

---@enum ResourceStage
ResourceAreas.Stage = {
    Rocks = 1,  -- there are rocks, their ore unknown
    Likely = 2, -- scanned from afar (the system scan, a pulse there): a likely ore, roughly where
    Known = 3,  -- surveyed: the ore, where its rocks are
}
local Stage = ResourceAreas.Stage

-- Each ore's colour, by its item's name; what isn't known is grey.
local COLORS = {
    ["Silicate Ore"] = { 0.9, 0.78, 0.55 },
    ["Iron Ore"] = { 0.88, 0.42, 0.32 },
    ["Copper Ore"] = { 0.35, 0.85, 0.7 },
    ["Aluminum Ore"] = { 0.72, 0.82, 0.98 },
    ["Beryllium Ore"] = { 0.62, 0.95, 0.45 },
    ["Thorium Ore"] = { 1.0, 0.42, 0.95 },
    ["Water Ice"] = { 0.45, 0.85, 1.0 },
    ["Helium"] = { 0.68, 0.56, 1.0 },
    ["Hydrogen"] = { 1.0, 0.88, 0.2 },
}
local UNKNOWN = { 0.5, 0.55, 0.62 }
ResourceAreas.Unsurveyed = "Unsurveyed"

-- What is only likely is told in parts of a band this many stretches long.
local PART = 3
local PARTS = BandOre.ARCS / PART

---The name an ore's zones, marks and legend entry go by, and its colour.
---@param itemId integer|nil Nil: not known
---@return string name, number[] color
function ResourceAreas.look(itemId)
    if not itemId then return ResourceAreas.Unsurveyed, UNKNOWN end
    local name = require("Modules.Map.Modes.SystemMarks").itemName(itemId)
    return name, COLORS[name] or UNKNOWN
end

---Whether the player surveyed what an entry of the map stands for (all, without discovery).
local function surveyed(entry)
    return (entry.knownLevel or DiscoveryDefs.Level.Mapped) >= DiscoveryDefs.Level.Surveyed
end

---Whether the system scan ran in the live system: it hears what its rocks are likely made of.
local function scanned()
    local here = Atlas:systemOf(Atlas.here)
    return Knowledge.scan ~= nil or (here ~= nil and here.scanned)
end

-- The ores the player's records tell of single rocks: `rocks[field key][rock index] = ore`. Made again when a
-- record changes.
local heard = { version = nil, here = nil, rocks = {} }

---@return table<string, table<integer, integer>>
local function heardRocks()
    if heard.version == RockKnowledge.version and heard.here == Atlas.here then return heard.rocks end
    heard.version, heard.here, heard.rocks = RockKnowledge.version, Atlas.here, {}
    for key, record in pairs(RockKnowledge:all(RockKnowledge.Player)) do
        local field, index = key:match("^(.+):(%d+)$")
        if field and record.itemId then
            local rocks = heard.rocks[field] or {}
            heard.rocks[field] = rocks
            rocks[tonumber(index)] = record.itemId
        end
    end
    return heard.rocks
end

---The ore most of `counts` tell of.
---@param counts table<integer, integer>|nil
---@return integer|nil itemId
local function most(counts)
    local best, n = nil, 0
    for itemId, count in pairs(counts or {}) do
        if count > n or (count == n and itemId < best) then best, n = itemId, count end
    end
    return best
end

-- Zones -----------------------------------------------------------------------------------------------

-- A band is drawn at least this thick, of its width: a ring's rocks lie nearly in a plane.
local THICK = 0.12
-- How much wider than the rocks a zone is while where they are exactly isn't known.
local ROUGH = 1.25
-- A zone's fill: by what is known, and for an ore from the poorest to the richest stretch.
local FILL = { rocks = 0.02, likely = { 0.05, 0.13 }, known = { 0.05, 0.24 } }

-- A surveyed field's: a body alone, mostly outline.
local FIELD_FILL = 0.12

---@param range number[] The least and the most
---@param rich number 0..1
local function fillOf(range, rich)
    return range[1] + (range[2] - range[1]) * rich
end

---A stretch of a band, the whole band's cross section.
---@param data AsteroidBeltDataComponent
---@param from number In stretches (`BandOre.ARCS` round it)
---@param to number
---@param wide number Of the rocks' own spread
local function bandZone(data, from, to, wide)
    local turn, halfWidth = 2 * math.pi / BandOre.ARCS, 0.5 * wide * data:getWidth()
    return { from = from * turn, to = to * turn, radius = data:getOrbitRadius(), tilt = data:getInclination(),
        halfWidth = halfWidth, halfHeight = math.max(2 * wide * data:getSigma(), THICK * halfWidth * 2) }
end

---The zones of a surveyed band: a stretch each, a line where another ore begins, the fuller the richer.
---@param data AsteroidBeltDataComponent
---@param arcs BandArc[]
---@return table[]
local function knownBand(data, arcs)
    local zones, n = {}, #arcs
    for i, arc in ipairs(arcs) do
        if arc.itemId > 0 then
            local before, after = arcs[(i - 2) % n + 1], arcs[i % n + 1]
            local joins, goesOn = before.itemId == arc.itemId, after.itemId == arc.itemId
            local z = bandZone(data, i - 1, i, 1)
            z.key, z.color = ResourceAreas.look(arc.itemId)
            z.fill = { fillOf(FILL.known, joins and 0.5 * (arc.rich + before.rich) or arc.rich),
                fillOf(FILL.known, goesOn and 0.5 * (arc.rich + after.rich) or arc.rich) }
            z.edge, z.ends = 0.32, { joins and 0 or 1, goesOn and 0 or 1 }
            zones[#zones + 1] = z
        end
    end
    return zones
end

---The zones of a band that isn't surveyed: its large parts, soft in their likely ore's colour; only a faint
---outline where nothing is known of the ore.
---@param data AsteroidBeltDataComponent
---@param ores table<integer, { itemId: integer, rich: number }> By part; none for one nothing is known of
---@return table[]
local function roughBand(data, ores)
    local zones = {}
    for part = 0, PARTS - 1 do
        local likely = ores[part]
        local z = bandZone(data, part * PART, (part + 1) * PART, ROUGH)
        z.key, z.color = ResourceAreas.look(likely and likely.itemId)
        local fill = likely and fillOf(FILL.likely, likely.rich) or FILL.rocks
        z.fill, z.edge, z.soft = { fill, fill }, likely and 0 or 0.22, likely and 1 or 0
        zones[#zones + 1] = z
    end
    return zones
end

---The zone of a surveyed ore field: round its rocks, no larger.
---@param entry table The field's entry
---@return table[]
local function knownField(entry)
    local c, low, high = entry.pos, nil, nil
    for _, rock in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").rocks or {}) do
        local transform = Registry:hasEntity(rock) and rock:get(Economy.Quantity) and rock:get(PhysicsComponents.Transform)
        if transform then
            local p = transform:getPos()
            local at = { p.x - c.x, p.y - c.y, p.z - c.z }
            if at[1] ^ 2 + at[2] ^ 2 + at[3] ^ 2 <= entry.reach2 then
                low, high = low or { unpack(at) }, high or { unpack(at) }
                for k = 1, 3 do low[k], high[k] = math.min(low[k], at[k]), math.max(high[k], at[k]) end
            end
        end
    end
    if not low then return {} end
    -- An ellipsoid through a box's corners reaches past its faces; most rocks lie well within them.
    local least = 0.15 * entry.radius
    local function half(k) return 0.5 * (high[k] - low[k]) * 1.25 + least end
    local name, color = ResourceAreas.look(entry.item)
    return { { x = 0.5 * (low[1] + high[1]), y = 0.5 * (low[2] + high[2]), z = 0.5 * (low[3] + high[3]),
        rx = half(1), ry = half(2), rz = half(3), key = name, color = color,
        fill = { FIELD_FILL, FIELD_FILL }, edge = 0.4, round = 1 } }
end

---The zone of a field that isn't surveyed: all of where its rocks may be.
---@param entry table
---@param itemId integer|nil
---@return table[]
local function roughField(entry, itemId)
    local r, name, color = ROUGH * entry.radius, ResourceAreas.look(itemId)
    local fill = itemId and FILL.likely[2] or FILL.rocks
    return { { x = 0, y = 0, z = 0, rx = r, ry = 0.7 * r, rz = r, key = name, color = color, fill = { fill, fill },
        edge = itemId and 0 or 0.26, soft = itemId and 1 or 0 } }
end

-- Areas -----------------------------------------------------------------------------------------------

---@class ResourceArea: { field: Entity|nil, at: Position|nil, reach: number, shape: string, zones: table[], strength: number }
---@field stage ResourceStage
---@field entry table|nil An ore field's entry
---@field ores table<string, ResourcePart> What it holds, by the ores' names: the best of its parts each

---@class ResourcePart
---@field itemId integer|nil
---@field stretches { rock: integer, units: integer|nil }[]|nil A band's stretches of it: the rock to fly to (its
---largest of the ore once known; before that the largest of all, which tells nothing), and what a stretch
---holds once known
---@field units integer|nil What an ore field holds, once known

-- Zones by what they were made from (a band's data, an ore field's index), with a stamp of what was known.
local bandZones = setmetatable({}, { __mode = "k" })
local fieldZones = { here = nil }

---@param store table
---@param of any
---@param stamp string
---@param make fun(): table[]
---@return table[]
local function kept(store, of, stamp, make)
    local have = store[of]
    if not have or have.stamp ~= stamp then
        have = { stamp = stamp, zones = make() }
        store[of] = have
    end
    return have.zones
end

---What each part of a band is likely to hold: the ore most of the player's records there tell of, else,
---once the system was scanned, the likely one of what it holds most of. Only a rough measure of how rich.
---@param field Entity
---@param key string
---@param arcs BandArc[]
---@return table<integer, { itemId: integer, rich: number }> ores
local function likelyOres(field, key, arcs)
    local counts, ores, all = {}, {}, scanned()
    for index, itemId in pairs(heardRocks()["rock:" .. key] or {}) do
        local arc = BandOre.arcOfRock(field, index)
        if arc then
            local part = math.floor((arc - 1) / PART)
            counts[part] = counts[part] or {}
            counts[part][itemId] = (counts[part][itemId] or 0) + 1
        end
    end
    for part = 0, PARTS - 1 do
        local best, rich = nil, 0
        for i = part * PART + 1, (part + 1) * PART do
            if arcs[i].itemId > 0 and (not best or arcs[i].units > best.units) then best = arcs[i] end
            rich = rich + arcs[i].rich / PART
        end
        local itemId = most(counts[part])
            or (all and best and Prospecting.likelyOre(string.format("part:%s:%s:%d", Atlas.here or 0, key, part), best.itemId))
        if itemId then ores[part] = { itemId = itemId, rich = math.floor(rich * 3 + 0.5) / 3 } end
    end
    return ores
end

---@param field Entity A belt or ring
---@param known boolean
---@return ResourceArea|nil
local function bandArea(field, known)
    local arcs = BandOre.arcsOf(field)
    if #arcs == 0 then return nil end
    local data = field:get(CelestialComponents.AsteroidBeltData)
    local area = { field = field, shape = "band", reach = data:getOrbitRadius() + 0.5 * data:getWidth(), strength = 1, ores = {} }
    if known then
        area.stage = Stage.Known
        for _, arc in ipairs(arcs) do
            local name = arc.itemId > 0 and ResourceAreas.look(arc.itemId)
            if name then
                local part = area.ores[name] or { itemId = arc.itemId, stretches = {} }
                area.ores[name] = part
                part.stretches[#part.stretches + 1] = { rock = arc.best, units = arc.units }
            end
        end
        area.zones = kept(bandZones, data, "known", function() return knownBand(data, arcs) end)
        return area
    end
    local key = SaveKeys.keyOf(field.id) or tostring(field.id)
    local ores = likelyOres(field, key, arcs)
    area.stage = next(ores) and Stage.Likely or Stage.Rocks
    local stamp = {}
    for part = 0, PARTS - 1 do
        local likely = ores[part]
        local name = ResourceAreas.look(likely and likely.itemId)
        stamp[#stamp + 1] = likely and string.format("%d/%.1f", likely.itemId, likely.rich) or "-"
        local rock = arcs[part * PART + 2].largest
        if rock then
            local of = area.ores[name] or { itemId = likely and likely.itemId, stretches = {} }
            area.ores[name] = of
            of.stretches[#of.stretches + 1] = { rock = rock }
        end
    end
    area.zones = kept(bandZones, data, table.concat(stamp, " "), function() return roughBand(data, ores) end)
    return area
end

---@param entry table An ore field's entry
---@return ResourceArea
local function fieldArea(entry)
    local area = { at = entry.pos, shape = "body", reach = entry.radius, entry = entry, strength = 1, ores = {} }
    local itemId = entry.item
    if surveyed(entry) then
        area.stage = Stage.Known
        -- As bright as the share of its ore still in its rocks.
        area.strength = entry.oreMax > 0 and 0.3 + 0.7 * entry.ore / entry.oreMax or 0.3
    else
        local counts = {}
        for _, heardId in pairs(heardRocks()["ore:" .. entry.fieldIndex] or {}) do counts[heardId] = (counts[heardId] or 0) + 1 end
        itemId = most(counts)
            or (scanned() and Prospecting.likelyOre(string.format("field:%s:%d", Atlas.here or 0, entry.fieldIndex), entry.item))
            or nil
        area.stage = itemId and Stage.Likely or Stage.Rocks
    end
    local name, color = ResourceAreas.look(itemId)
    -- What the mode draws the field's mark in.
    entry.oreColor = color
    area.ores[name] = { itemId = itemId, units = area.stage == Stage.Known and entry.ore or nil }
    if fieldZones.here ~= Atlas.here then fieldZones = { here = Atlas.here } end
    area.zones = kept(fieldZones, entry.fieldIndex, string.format("%d %s %d", area.stage, itemId or "-",
        area.stage == Stage.Known and entry.rocks or 0), function()
        return area.stage == Stage.Known and knownField(entry) or roughField(entry, itemId)
    end)
    return area
end

---The areas of the belts, rings and ore fields the map shows: a planet's ring is known by its planet, the
---system's belts by its star.
---@param view MapView
---@return ResourceArea[]
function ResourceAreas.of(view)
    if view.resourceAreas and view.resourceStamp == view.scanStamp then return view.resourceAreas end
    local levels, list, star = {}, {}, nil
    for _, e in ipairs(view.entries or {}) do
        levels[e.entity.id] = surveyed(e)
        if e.kind == "star" then star = star or e.entity end
        if e.kind == "field" then list[#list + 1] = fieldArea(e) end
    end
    for _, o in ipairs(view.orbits or {}) do
        if o.kind == "belt" then
            local body = view.bodyAbove(o.entity) or star
            list[#list + 1] = bandArea(o.entity, not body or levels[body.id] ~= false)
        end
    end
    view.resourceAreas, view.resourceStamp = list, view.scanStamp
    return list
end

---What an ore field's entry is known, or thought, to hold.
---@param view MapView
---@param entry table
---@return ResourceArea|nil area, string name, number[] color
function ResourceAreas.ofField(view, entry)
    for _, area in ipairs(ResourceAreas.of(view)) do
        if area.entry == entry then
            for name, part in pairs(area.ores) do
                local _, color = ResourceAreas.look(part.itemId)
                return area, name, color
            end
        end
    end
    return nil, ResourceAreas.Unsurveyed, UNKNOWN
end

---@class ResourcePlace
---@field label string
---@field sure boolean Whether its ore is known, not only likely
---@field value number How good it is, of those as sure
---@field distance number|nil Game units from the player's ship
---@field entry table The map's entry to fly to

---The places of an ore the player knows, or thinks to know, one a belt, ring or field, the best first: the
---known ones by what they hold for how far they are, then the likely ones, the nearest first.
---@param view MapView
---@param name string The ore's (`look`)
---@param count integer At most so many
---@return ResourcePlace[]
function ResourceAreas.places(view, name, count)
    local SystemMarks = require("Modules.Map.Modes.SystemMarks")
    local list, ship = {}, view:playerEntry()
    local near = 0.05 * (view.systemReach or 1)
    local here = ship and SystemMarks.posOf(ship)
    local function distanceTo(p) return here and p and p:distance(here) or 0 end
    -- What a place is worth: what it holds for how far it is; one whose amount isn't known, only that.
    local function worth(units, distance) return (units or 1) / (distance + near) end
    for _, area in ipairs(ResourceAreas.of(view)) do
        local part = area.ores[name]
        local entry, units, distance = part and area.entry, part and part.units, nil
        if entry then
            distance = distanceTo(entry.pos)
        elseif part then
            -- Of a band, its best stretch.
            local best
            for _, stretch in ipairs(part.stretches) do
                local d = distanceTo(AsteroidFieldSystem.rockPosition(area.field, stretch.rock))
                local value = worth(stretch.units, d)
                if not best or value > best.value then best = { value = value, rock = stretch.rock, units = stretch.units, d = d } end
            end
            entry, units, distance = view:rockEntry(area.field, best.rock), best.units, best.d
        end
        if entry then
            local body = area.field and view.bodyAbove(area.field)
            local label = area.entry and area.entry.label or "Asteroid belt"
            for _, e in ipairs(view.entries) do
                if body and e.kind ~= "star" and view.same(e.entity, body) then label = "Ring of " .. e.label end
            end
            list[#list + 1] = { label = label, sure = area.stage == Stage.Known, value = worth(units, distance), entry = entry,
                distance = here and distance or nil }
        end
    end
    table.sort(list, function(a, b)
        if a.sure ~= b.sure then return a.sure end
        if a.value ~= b.value then return a.value > b.value end
        return a.label < b.label
    end)
    for i = #list, count + 1, -1 do list[i] = nil end
    return list
end

return ResourceAreas
