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
---ore fields of the map, what each is thought to hold, and the soft clouds that show it (`MapMode` areas).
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
}
local UNKNOWN = { 0.5, 0.55, 0.62 }
ResourceAreas.Unsurveyed = "Unsurveyed"

-- What is only likely is told in parts of a band this many stretches long.
local PART = 3
local PARTS = BandOre.ARCS / PART
-- The most puffs of a part of a band, and the puffs of an ore field that isn't surveyed.
local PART_PUFFS, FIELD_PUFFS = 7, 7
-- The rocks of a surveyed field that show, at most.
local FIELD_ROCKS = 40

---The name an ore's puffs, marks and legend entry go by, and its colour.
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

-- Puffs -----------------------------------------------------------------------------------------------

---A number of 0..1 that is always the same for `n`.
local function dice(n)
    return math.abs(math.sin(n * 12.9898) * 43758.5453) % 1
end

---The clouds of a surveyed band: its stretches' best rocks, where they are.
---@param data AsteroidBeltDataComponent
---@param arcs BandArc[]
---@return table[]
local function knownBand(data, arcs)
    local rocks, puffs = data:getAsteroidData(), {}
    local arc = 2 * math.pi * data:getOrbitRadius() / BandOre.ARCS
    local r = math.max(0.3 * data:getWidth(), 0.22 * arc)
    for _, stretch in ipairs(arcs) do
        local name, color = ResourceAreas.look(stretch.itemId)
        for _, index in ipairs(stretch.rocks) do
            local a = rocks[index]
            puffs[#puffs + 1] = { x = a.px, y = a.py, z = a.pz, r = r, color = color, key = name, detail = 0.75, px = 4,
                strength = 0.15 + 0.85 * stretch.rich * stretch.rich }
        end
    end
    return puffs
end

---The clouds of a band that isn't surveyed: wide and even, each part in its likely ore's colour.
---@param data AsteroidBeltDataComponent
---@param ores table<integer, { itemId: integer, rich: number }> By part; none for one nothing is known of
---@return table[]
local function roughBand(data, ores)
    local puffs = {}
    local length = 2 * math.pi * data:getOrbitRadius() / PARTS
    local n = math.max(2, math.min(PART_PUFFS, math.ceil(length / (0.8 * data:getWidth()))))
    local r = math.max(0.75 * data:getWidth(), 0.9 * length / n)
    for part = 0, PARTS - 1 do
        local likely = ores[part]
        local name, color = ResourceAreas.look(likely and likely.itemId)
        for i = 1, n do
            local seed = part * n + i
            local x, y, z = BandOre.pointAt(data, (part + (i - 0.5) / n) * PART, (dice(seed) - 0.5) * 0.7, 0)
            puffs[#puffs + 1] = { x = x, y = y, z = z, r = r, color = color, key = name, detail = 0.15, px = 6,
                strength = likely and 0.18 + 0.25 * likely.rich or 0.15 }
        end
    end
    return puffs
end

---The clouds of a surveyed ore field: its rocks, where they are.
---@param entry table The field's entry
---@return table[]
local function knownField(entry)
    local puffs, c = {}, entry.pos
    local name, color = ResourceAreas.look(entry.item)
    for _, rock in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").rocks or {}) do
        local transform = #puffs < FIELD_ROCKS and Registry:hasEntity(rock) and rock:get(Economy.Quantity)
            and rock:get(PhysicsComponents.Transform)
        if transform then
            local p = transform:getPos()
            local x, y, z = p.x - c.x, p.y - c.y, p.z - c.z
            if x * x + y * y + z * z <= entry.reach2 then
                puffs[#puffs + 1] = { x = x, y = y, z = z, r = 0.45 * entry.radius, color = color, key = name, detail = 0.75,
                    strength = 0.6 }
            end
        end
    end
    return puffs
end

---The clouds of a field that isn't surveyed: one wide blur of its likely ore.
---@param entry table
---@param itemId integer|nil
---@return table[]
local function roughField(entry, itemId)
    local puffs, name, color = {}, ResourceAreas.look(itemId)
    for i = 1, FIELD_PUFFS do
        local angle, off = i / FIELD_PUFFS * 2 * math.pi, 0.35 * entry.radius
        puffs[i] = { x = off * math.cos(angle), y = (dice(i) - 0.5) * off, z = off * math.sin(angle), r = 1.3 * entry.radius,
            color = color, key = name, detail = 0.15, strength = itemId and 0.14 or 0.1 }
    end
    return puffs
end

-- Areas -----------------------------------------------------------------------------------------------

---@class ResourceArea: { field: Entity|nil, at: Position|nil, reach: number, puffs: table[], strength: number }
---@field stage ResourceStage
---@field entry table|nil An ore field's entry
---@field ores table<string, ResourcePart> What it holds, by the ores' names: the best of its parts each

---@class ResourcePart
---@field itemId integer|nil
---@field stretches { rock: integer, units: integer|nil }[]|nil A band's stretches of it: the rock to fly to, and
---what a stretch holds once known
---@field units integer|nil What an ore field holds, once known

-- Puffs by what they were made from (a band's data, an ore field's index), with a stamp of what was known.
local bandPuffs = setmetatable({}, { __mode = "k" })
local fieldPuffs = { here = nil }

---@param store table
---@param of any
---@param stamp string
---@param make fun(): table[]
---@return table[]
local function kept(store, of, stamp, make)
    local have = store[of]
    if not have or have.stamp ~= stamp then
        have = { stamp = stamp, puffs = make() }
        store[of] = have
    end
    return have.puffs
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
    local area = { field = field, reach = data:getOrbitRadius() + 0.5 * data:getWidth(), strength = 1, ores = {} }
    if known then
        area.stage = Stage.Known
        for _, arc in ipairs(arcs) do
            local name = arc.itemId > 0 and ResourceAreas.look(arc.itemId)
            if name then
                local part = area.ores[name] or { itemId = arc.itemId, stretches = {} }
                area.ores[name] = part
                part.stretches[#part.stretches + 1] = { rock = arc.largest, units = arc.units }
            end
        end
        area.puffs = kept(bandPuffs, data, "known", function() return knownBand(data, arcs) end)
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
    area.puffs = kept(bandPuffs, data, table.concat(stamp, " "), function() return roughBand(data, ores) end)
    return area
end

---@param entry table An ore field's entry
---@return ResourceArea
local function fieldArea(entry)
    local area = { at = entry.pos, reach = entry.radius, entry = entry, strength = 1, ores = {} }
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
    if fieldPuffs.here ~= Atlas.here then fieldPuffs = { here = Atlas.here } end
    area.puffs = kept(fieldPuffs, entry.fieldIndex, string.format("%d %s %d", area.stage, itemId or "-",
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
