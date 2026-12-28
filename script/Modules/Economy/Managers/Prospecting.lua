local Registry = require("Core.ECS.Registry")
local SaveKeys = require("Core.Save.SaveKeys")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local Economy = require("Modules.Economy.Components")
local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
local Items = require("Shared.Registries.Items")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- Design: doc/script/economy.md (Finding rocks)

---The rules by which a ship finds ore, the same for the player and a captain (`Config.game.mining.prospect`).
---They take what either can do with a ship: send a pulse from where it is, and hold its nose on a rock.
--- - A pulse (`pulse`) hears the rocks with ore within `rangeM`: of each its likely ore, right in
---   `sureOre` of them, and how strong its signal is. The same rock answers the same way each time.
--- - A close scan (`scan`) reads a rock the ship points at from within `scan.rangeM` of its surface,
---   once it has for `scan.holdS`: its ore, units and veins. Held on after that, it keeps the reading
---   up to date.
---What they learn goes to a knower's `RockKnowledge`.
---@class Prospecting
local Prospecting = {}

local Level = RockKnowledge.Level

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

-- The belts' and rings' rocks, whether they are entities at the time or not.
local function bands()
    return require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
end

---@param entity Entity
---@return RigidBody|nil
local function bodyOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    return rbCmp and rbCmp:getRigidBody() or nil
end

---The ore a rock holds; nil for a rock without any.
---@param rock Entity
---@return integer|nil itemId, integer units
local function oreOf(rock)
    local quantity = rock:get(Economy.Yield) and rock:get(Economy.Quantity)
    local units = quantity and quantity:getQuantity() or 0
    local itemId = units > 0 and rock:get(Economy.Item):getItem()
    if not itemId or itemId == 0 then return nil, 0 end
    return itemId, units
end

---How strong a rock's signal is: a bar, and one more for each of `bars` its units reach.
---@param units integer
---@return integer bars 1..3
local function barsOf(units)
    local bars = 1
    for _, from in ipairs(Config.game.mining.prospect.bars) do
        if units >= from then bars = bars + 1 end
    end
    return bars
end

local ores
---The ores rocks hold, by id, in a fixed order.
---@return integer[]
function Prospecting.ores()
    if ores then return ores end
    ores = {}
    for name in pairs(Config.gen.asteroids.ore.looks) do
        for id = 1, Items:getItemCount() do
            if Items:getDefinition(id).name == name then ores[#ores + 1] = id end
        end
    end
    table.sort(ores)
    return ores
end

---The ore a pulse takes a rock for: its own in `sureOre` of the rocks, else another. By the rock's key
---alone, so that pulsing again doesn't tell more.
---@param key string
---@param itemId integer Its ore
---@return integer itemId
function Prospecting.likelyOre(key, itemId)
    local rng = RNG.FromStr(key)
    if rng:getUniform() < Config.game.mining.prospect.sureOre then return itemId end
    local others = {}
    for _, id in ipairs(Prospecting.ores()) do
        if id ~= itemId then others[#others + 1] = id end
    end
    return others[1 + rng:get31() % #others] or itemId
end

---What a close look at a deposit reads now, mined out or not.
---@param rock Entity
---@param itemId integer
---@param units integer
---@return RockRecord|nil
local function read(rock, itemId, units)
    local rb = bodyOf(rock)
    if not rb then return nil end
    return { level = Level.Scanned, itemId = itemId, bars = barsOf(units), units = units,
        veins = #rock:get(Economy.Yield):getSpots(), at = now(),
        radiusM = ScaleConfig:toRealMeters(rb:getBoundingRadius(), "starSystem") }
end

---What a close scan of a rock reads now; nil when it holds no ore.
---@param rock Entity
---@return RockRecord|nil
function Prospecting.reading(rock)
    local itemId, units = oreOf(rock)
    return itemId and read(rock, itemId, units) or nil
end

---What a close scan of a belt's or ring's rock would read now, whether it is an entity or not (its veins aside);
---nil when it holds no ore.
---@param site RockSite
---@return RockRecord|nil
local function bandReading(site)
    local rock = bands():rockEntity(site.field, site.index)
    if rock then return Prospecting.reading(rock) end
    local a = bands().rockOf(site.field, site.index)
    local units = bands().leftOf(a, now())
    if units <= 0 then return nil end
    return { level = Level.Scanned, itemId = a.ore, bars = barsOf(units), units = units, at = now(),
        radiusM = ScaleConfig:toRealMeters(a.scale, "starSystem") }
end

---A ship at a rock it knows sees what is left in it, nothing included, and has `knower` learn it.
---@param knower RockKnower
---@param rock Entity
function Prospecting.look(knower, rock)
    local item, quantity = rock:get(Economy.Item), rock:get(Economy.Yield) and rock:get(Economy.Quantity)
    local reading = item and quantity and read(rock, item:getItem(), quantity:getQuantity())
    if reading then RockKnowledge:learn(knower, RockKnowledge.keyOf(rock), reading) end
end

---@class RockSite A rock of the live system, by its key: one of an ore field, or of a belt or ring, which is
---an entity only while the player is near or a ship works it
---@field id integer Its number to a captain: its entity's, or below 0 for a belt's or ring's (`RockKnowledge:idOf`)
---@field rock Entity|nil Its entity, for a rock of an ore field
---@field field Entity|nil Its belt or ring
---@field index integer|nil Its index in that
---@field most integer What it holds when full
---@field regrow number Units it grows back a simulated second

---The rock a key names; nil when it is gone, or holds no ore.
---@param key string
---@return RockSite|nil
function Prospecting.siteOf(key)
    local field, index = RockKnowledge.fieldRockOf(key)
    if field then
        local ore = Config.gen.asteroids.ore
        local a = ore.mineableBelts and bands().rockOf(field, index)
        if not a or not a.ore then return nil end
        local most = bands().fullOf(a)
        return { id = RockKnowledge:idOf(key), field = field, index = index, most = most, regrow = most / ore.regrowSeconds }
    end
    local rock = Registry:alive(SaveKeys.idOf(key) or tonumber(key:match("^id:(%d+)$")))
    local yield = rock and rock:get(Economy.Yield)
    if not yield then return nil end
    return { id = rock.id, rock = rock, most = yield:getMaxQuantity(), regrow = yield:getRegrowRate() }
end

---The units a knower reckons with in a rock now: what it held when scanned and what has grown back since,
---or the least its signal stands for.
---@param record RockRecord
---@param site RockSite
---@return integer units
function Prospecting.expectedUnits(record, site)
    if record.level < Level.Scanned then
        return record.bars > 1 and Config.game.mining.prospect.bars[record.bars - 1] or 1
    end
    local grown = math.max(0, now() - record.at) * site.regrow
    return (math.floor(math.min(math.max(record.units, site.most), record.units + grown)))
end

---What a pulse hears of a rock that holds ore.
---@param key string
---@param itemId integer Its ore
---@param units integer
---@param radius number Game units
---@return RockRecord
local function signalOf(key, itemId, units, radius)
    return { level = Level.Signal, itemId = Prospecting.likelyOre(key, itemId), bars = barsOf(units), at = now(),
        radiusM = ScaleConfig:toRealMeters(radius, "starSystem") }
end

---What a pulse hears of a rock; nil when it holds no ore.
---@param rock Entity
---@param key string
---@return RockRecord|nil
function Prospecting.signal(rock, key)
    local itemId, units = oreOf(rock)
    local rb = itemId and bodyOf(rock)
    return rb and signalOf(key, itemId, units, rb:getBoundingRadius()) or nil
end

---Who a ship finds ore for: the player for the player's ships, its faction, or the ships of no faction.
---@param ship Entity
---@return RockKnower
function Prospecting.knowerOf(ship)
    local player = require("Modules.Player.Managers.PlayerManager"):getPlayer()
    if player and require("Modules.Projects.Managers.ProjectMethods").ownerIdOf(ship) == player.id then
        return RockKnowledge.Player
    end
    local faction = require("Modules.Factions.Managers.FactionManager"):factionOf(ship)
    return faction and faction.id or RockKnowledge.Independents
end

---The rocks of the ore fields: they stay in the system, while a belt's or ring's come and go with the
---player.
---@param each fun(rock: Entity, body: RigidBody)
local function eachFieldRock(each)
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local rb = not rock:get(CelestialComponents.FieldRock) and oreOf(rock) and bodyOf(rock)
        if rb then each(rock, rb) end
    end
end

---What living in the system has taught a faction of its ore fields: a scan of the rocks nearest its
---stations, `startRocks` of each ore. Ships of no faction know the rocks round every station.
---@param knower RockKnower
local function start(knower)
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local homes = {}
    for _, station in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        local rb = Registry:hasEntity(station.entity) and bodyOf(station.entity)
        local faction = rb and FactionManager:factionOf(station.entity)
        if rb and (knower == RockKnowledge.Independents or (faction and faction.id == knower)) then
            homes[#homes + 1] = rb:getPos()
        end
    end
    if #homes == 0 then return end
    local rocks = {}
    eachFieldRock(function(rock, rb)
        local distance = math.huge
        for _, home in ipairs(homes) do distance = math.min(distance, home:distance(rb:getPos())) end
        rocks[#rocks + 1] = { key = RockKnowledge.keyOf(rock), rock = rock, distance = distance }
    end)
    table.sort(rocks, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.key < b.key
    end)
    local known = {}
    for _, entry in ipairs(rocks) do
        local itemId = oreOf(entry.rock)
        known[itemId] = (known[itemId] or 0) + 1
        if known[itemId] <= Config.game.mining.prospect.startRocks then
            RockKnowledge:learn(knower, entry.key, Prospecting.reading(entry.rock))
        end
    end
end

---What a knower knows of the live system's rocks, by their keys: not to be changed. A faction asked for
---the first time gets what living here taught it (`start`); one that knows rocks already (a loaded
---game's) is left as it is. With discovery off the player knows every ore field, and what each belt's or ring's
---rock holds that their ships have heard.
---@param knower RockKnower
---@return table<string, RockRecord>
function Prospecting.knownTo(knower)
    if knower == RockKnowledge.Player then
        if require("Modules.Discovery.Managers.Knowledge"):enabled() then return RockKnowledge:all(knower) end
        local all = {}
        eachFieldRock(function(rock) all[RockKnowledge.keyOf(rock)] = Prospecting.reading(rock) end)
        for key in pairs(RockKnowledge:all(knower)) do
            local site = RockKnowledge.fieldRockOf(key) and Prospecting.siteOf(key)
            if site then all[key] = bandReading(site) end
        end
        return all
    end
    if not RockKnowledge.started[knower] then
        RockKnowledge.started[knower] = true
        if next(RockKnowledge:all(knower)) == nil then start(knower) end
    end
    return RockKnowledge:all(knower)
end

---Whether a record of a rock tells more of it than another: a scan over a signal, then the later one. Two that
---tell as much are told apart by their units, so that it doesn't matter which is met first.
---@param a RockRecord
---@param b RockRecord
---@return boolean
local function tellsMore(a, b)
    if a.level ~= b.level then return a.level > b.level end
    if a.at ~= b.at then return a.at > b.at end
    return (a.units or a.bars) > (b.units or b.bars)
end

---The belts' and rings' rocks the factions and the ships of none have found, each ore a rock is taken for
---once, by the record that tells most of it. The player's finds are the player's.
---@return { site: RockSite, itemId: integer, units: integer }[]
function Prospecting.foundInBands()
    local best = {}
    for _, records in pairs(RockKnowledge.factions) do
        for key, record in pairs(records) do
            if RockKnowledge.fieldRockOf(key) then
                local byOre = best[key] or {}
                best[key] = byOre
                local other = byOre[record.itemId]
                if not other or tellsMore(record, other) then byOre[record.itemId] = record end
            end
        end
    end
    local list = {}
    for key, byOre in pairs(best) do
        local site = Prospecting.siteOf(key)
        for itemId, record in pairs(site and byOre or {}) do
            list[#list + 1] = { site = site, itemId = itemId, units = Prospecting.expectedUnits(record, site) }
        end
    end
    table.sort(list, function(a, b)
        if a.site.id ~= b.site.id then return a.site.id > b.site.id end
        return a.itemId < b.itemId
    end)
    return list
end

---@class SearchPlace A place a captain looks for ore from
---@field id integer Below 0: it is no entity
---@field itemId integer The ore its surroundings hold most of
---@field pos Position|nil Over an ore field
---@field site RockSite|nil A belt's or ring's rock to look from

---The places over the system's ore fields to look for ore from: four over each, so that pulses from all of
---them reach nearly the whole field. Captains know where the fields are and of what ore, the player's too:
---they live here. The player's own map shows a field once they have found it.
---@return SearchPlace[]
local function fieldPlaces()
    local places = {}
    for index, field in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").fields) do
        local c, half = field.centre, field.halfExtent
        for quarter = 0, 3 do
            local sx, sz = quarter % 2 == 0 and -0.5 or 0.5, quarter < 2 and -0.5 or 0.5
            places[#places + 1] = { id = -(index * 4 + quarter), itemId = field.item,
                pos = Position(c[1] + sx * half, c[2] + 0.35 * half, c[3] + sz * half) }
        end
    end
    return places
end

---The rocks of each stretch of a belt or ring that are worth a look, the largest first: how large a rock is
---can be seen from afar, what it holds can't. By the field's angular index, which is made anew when rocks go.
---@type table<table, table<integer, integer[]>>
local largestIn = setmetatable({}, { __mode = "k" })

---`largestOf` a stretch, read from the field.
local function readLargest(data, index, arc, arcs)
    local rocks, list = data:getAsteroidData(), {}
    -- The stretches count from +x on, the index's buckets from -x.
    local per = index.count / arcs
    for b = math.floor((arc - 1) * per), math.ceil(arc * per) - 1 do
        for _, i in ipairs(index.buckets[(b + math.floor(index.count / 2)) % index.count + 1]) do list[#list + 1] = i end
    end
    table.sort(list, function(a, b)
        if rocks[a].scale ~= rocks[b].scale then return rocks[a].scale > rocks[b].scale end
        return a < b
    end)
    -- More than a faction keeps in mind it never needs.
    for i = #list, Config.game.mining.prospect.factionRocks + 1, -1 do list[i] = nil end
    return list
end

---@param data AsteroidBeltDataComponent
---@param arc integer A stretch (`BandOre`)
---@param arcs integer How many the field has
---@return integer[] indices
local function largestOf(data, arc, arcs)
    local index = data:angularIndex()
    local byArc = largestIn[index]
    if not byArc then
        byArc = {}
        largestIn[index] = byArc
    end
    local list = byArc[arc]
    if not list then
        list = readLargest(data, index, arc, arcs)
        byArc[arc] = list
    end
    return list
end

---@class BandStretch
---@field field Entity
---@field arc integer
---@field arcs integer
---@field itemId integer
---@field distance number To the nearest station

---The stretches of the belts and rings nearest a station, `bandStretches` for each ore: which ore a stretch
---holds most of is on every map (`BandOre`). A task may yield between the fields: the first look at one goes
---through all its rocks.
---@return BandStretch[]
local function bandStretches()
    if not Config.gen.asteroids.ore.mineableBelts then return {} end
    local BandOre = require("Modules.Map.Modes.BandOre")
    local homes = {}
    for _, station in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        local rb = Registry:hasEntity(station.entity) and bodyOf(station.entity)
        if rb then homes[#homes + 1] = rb:getPos() end
    end
    local byOre, fields = {}, {}
    for field in Registry:view(CelestialComponents.AsteroidBeltData) do fields[#fields + 1] = field end
    for _, field in ipairs(fields) do
        FrameScheduler:checkpoint()
        local data = Registry:hasEntity(field) and field:get(CelestialComponents.AsteroidBeltData)
        local arcs = data and BandOre.arcsOf(field) or {}
        for arc, held in ipairs(arcs) do
            if held.itemId ~= 0 then
                local x, y, z = bands().originOf(field)
                local r = data:getOrbitRadius()
                local sinI, cosI = math.sin(data:getInclination()), math.cos(data:getInclination())
                local angle = (arc - 0.5) / #arcs * 2 * math.pi
                local along = r * math.sin(angle)
                local at = Position(x + r * math.cos(angle), y - along * sinI, z + along * cosI)
                local distance = math.huge
                for _, home in ipairs(homes) do distance = math.min(distance, home:distance(at)) end
                byOre[held.itemId] = byOre[held.itemId] or {}
                table.insert(byOre[held.itemId], { field = field, arc = arc, arcs = #arcs, itemId = held.itemId,
                    distance = distance })
            end
        end
    end
    local list = {}
    for _, itemId in ipairs(Prospecting.ores()) do
        local stretches = {}
        for _, stretch in ipairs(byOre[itemId] or {}) do
            if Registry:hasEntity(stretch.field) then stretches[#stretches + 1] = stretch end
        end
        table.sort(stretches, function(a, b)
            if a.distance ~= b.distance then return a.distance < b.distance end
            if a.field.id ~= b.field.id then return a.field.id < b.field.id end
            return a.arc < b.arc
        end)
        for i = 1, math.min(#stretches, Config.game.mining.prospect.bandStretches) do list[#list + 1] = stretches[i] end
    end
    return list
end

---Where each knower's captains could look for more ore now: from over the ore fields, and at the largest
---rocks they know nothing of, `bandRocks` in each of the belts' and rings' stretches near a station.
---@generic K
---@param knowers table<K, RockKnower>
---@return table<K, SearchPlace[]>
function Prospecting.searchPlaces(knowers)
    local fields, stretches, out = fieldPlaces(), bandStretches(), {}
    for code, knower in pairs(knowers) do
        local places = {}
        for _, place in ipairs(fields) do
            if Prospecting.worthSearching(knower, place.id) then places[#places + 1] = place end
        end
        for _, s in ipairs(stretches) do
            local found = 0
            for _, index in ipairs(largestOf(s.field:get(CelestialComponents.AsteroidBeltData), s.arc, s.arcs)) do
                if found >= Config.game.mining.prospect.bandRocks then break end
                local key = RockKnowledge.fieldRockKey(s.field, index)
                if RockKnowledge:levelOf(knower, key) == Level.Unknown
                    and Prospecting.worthSearching(knower, RockKnowledge:idOf(key)) then
                    local site = Prospecting.siteOf(key)
                    if site then
                        found = found + 1
                        places[#places + 1] = { id = site.id, itemId = s.itemId, site = site }
                    end
                end
            end
        end
        out[code] = places
    end
    return out
end

---The rock a captain's number for one names (`RockSite.id`), when it is a belt's or ring's.
---@param id integer
---@return RockSite|nil
function Prospecting.bandSite(id)
    local key = RockKnowledge:keyOfId(id)
    return key and Prospecting.siteOf(key) or nil
end

---The place over an ore field of an id; nil for a belt's or ring's rock (`bandSite`).
---@param id integer
---@return SearchPlace|nil
function Prospecting.fieldPlace(id)
    for _, place in ipairs(fieldPlaces()) do
        if place.id == id then return place end
    end
    return nil
end

---Notes that `knower` has looked for ore from a search place now.
---@param knower RockKnower
---@param id integer
function Prospecting.markSearched(knower, id)
    local searched = RockKnowledge.searched
    searched[knower] = searched[knower] or {}
    searched[knower][id] = now()
end

---Whether looking from a search place again may tell a knower something new.
---@param knower RockKnower
---@param id integer
---@return boolean
function Prospecting.worthSearching(knower, id)
    local at = RockKnowledge.searched[knower] and RockKnowledge.searched[knower][id]
    return not at or now() - at >= Config.game.mining.prospect.searchAgainS
end

---@class ProspectFind
---@field rock Entity|nil Nil for a belt's or ring's rock that is no entity
---@field key string
---@field distance number Game units from where the pulse went out to its surface, at the time

---Hears the rocks with ore within `rangeM` of a place, and has `knower` learn of them.
---@param from Position
---@param knower RockKnower
---@return ProspectFind[] finds The nearest first
function Prospecting.pulse(from, knower)
    local reach = ScaleConfig:toGameUnits(Config.game.mining.prospect.rangeM, "starSystem")
    local finds = {}
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local rb = oreOf(rock) and bodyOf(rock)
        local d = rb and from:distance(rb:getPos()) - rb:getBoundingRadius()
        if d and d <= reach then
            local key = RockKnowledge.keyOf(rock)
            RockKnowledge:learn(knower, key, Prospecting.signal(rock, key))
            finds[#finds + 1] = { rock = rock, key = key, distance = math.max(0, d) }
        end
    end
    -- The belts' and rings' rocks that are no entities now.
    if Config.gen.asteroids.ore.mineableBelts then
        for field in Registry:view(CelestialComponents.AsteroidBeltData) do
            bands().eachWithin(field, from, reach, function(index, a, gap)
                if not a.ore or a.cleared or bands():rockEntity(field, index) then return end
                local units = bands().leftOf(a, now())
                if units <= 0 then return end
                local key = RockKnowledge.fieldRockKey(field, index)
                RockKnowledge:learn(knower, key, signalOf(key, a.ore, units, a.scale))
                finds[#finds + 1] = { key = key, distance = gap }
            end)
        end
    end
    table.sort(finds, function(a, b)
        if a.distance ~= b.distance then return a.distance < b.distance end
        return a.key < b.key
    end)
    return finds
end

---The rock with ore nearest a ship that its nose points at, within a distance from hull to surface: into the
---rock's radius, or, for a rock that looks small from there, within a cone round it.
---@param ship Entity
---@param reach number Game units
---@param coneCos number The cone's half angle's cosine
---@param only Entity|nil Looks for this rock alone, whatever else is nearer
---@return Entity|nil
function Prospecting.rockAhead(ship, reach, coneCos, only)
    local rb = bodyOf(ship)
    if not rb then return nil end
    local p, fwd, hull = rb:getPos(), rb:getRot():getForward(), rb:getBoundingRadius()
    local best, bestGap
    for rock in Registry:view(CelestialComponents.Asteroid) do
        local rockRb = (not only or rock.id == only.id) and oreOf(rock) and bodyOf(rock)
        if rockRb then
            local c = rockRb:getPos()
            local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local radius = rockRb:getBoundingRadius()
            local gap, along = d - radius - hull, dx * fwd.x + dy * fwd.y + dz * fwd.z
            if gap <= reach and d > 0 and along > 0
                and (along >= coneCos * d or d * d - along * along <= radius * radius)
                and (not bestGap or gap < bestGap) then
                best, bestGap = rock, gap
            end
        end
    end
    return best
end

---A ship's close scan, kept by who flies it from one step to the next.
---@class RockScan
---@field rock Entity|nil The rock it is on
---@field key string|nil
---@field held number Seconds it has been on it
---@field lookIn number Seconds until it looks for the rock ahead again
---@field done boolean The rock has been read

---@return RockScan
function Prospecting.newScan()
    return { held = 0, lookIn = 0, done = false }
end

---Steps a ship's close scan: the rock ahead within reach is read once the ship's nose has been on it for
---`holdS`, and its reading kept up to date while it stays there.
---@param scan RockScan
---@param ship Entity
---@param knower RockKnower
---@param dt number Simulated seconds
---@param only Entity|nil The rock it means to scan, whatever else is nearer
---@return boolean read A rock was read that the knower hadn't scanned before
function Prospecting.scan(scan, ship, knower, dt, only)
    local cfg = Config.game.mining.prospect.scan
    scan.held, scan.lookIn = scan.held + dt, scan.lookIn - dt
    if scan.lookIn > 0 then return false end
    scan.lookIn = cfg.lookS
    local rock = Prospecting.rockAhead(ship, ScaleConfig:toGameUnits(cfg.rangeM, "starSystem"),
        math.cos(math.rad(cfg.coneDeg)), only)
    local key = rock and RockKnowledge.keyOf(rock) or nil
    if key ~= scan.key then
        scan.rock, scan.key, scan.held = rock, key, 0
        -- One scanned before is read again at once.
        scan.done = key ~= nil and RockKnowledge:levelOf(knower, key) >= Level.Scanned
    end
    if not rock or not (scan.done or scan.held >= cfg.holdS) then return false end
    scan.done = true
    return RockKnowledge:learn(knower, key, Prospecting.reading(rock))
end

---How far a ship's close scan has come, 0..1; nil with no rock ahead, or once it has been read.
---@param scan RockScan
---@return number|nil
function Prospecting.scanProgress(scan)
    if not scan.key or scan.done then return nil end
    return (math.min(1, scan.held / Config.game.mining.prospect.scan.holdS))
end

return Prospecting
