-- The benchmark tour's flights: legs through places heavy to draw or to simulate. A trip takes the
-- player's ship to where a leg starts (`Perf/Tour/Trip`); the leg then holds its velocity along its
-- way (`Fly.glide`). A leg is a table:
--   name, title  its id (LTHEORY_TOUR_LEGS, the report) and heading
--   place        what its trip is to ("asteroid belt"), for a leg that starts somewhere else
--   simS         simulated seconds it flies; it ends after them (nil: it ends itself)
--   limitS       real seconds it may take; cut short after them
--   entry(game)          where it starts: { at, dir, note, ... }, or why it can't run here; the leg
--                        finds it as `s.entry`. With `frame` (an entity), the start moves with it
--   start(game, s)       sets it up; returns why it can't run here, or nil
--   sim(game, s, dt)     each simulation step; returns "done", or "failed" and why, to end it
--   frame(game, s)       each frame, the simulation held or not; returns as `sim` does
--   finish(game, s)      after it ends
--   detail(s)            optional: a few words the progress line shows after the title, or nil
-- `s` is the leg's own state, with `s.simS` (simulated seconds so far) and `s.report` (its notes).
local Registry            = require("Core.ECS.Registry")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CoreComponents      = require("Modules.Core.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidPockets     = require("Modules.CelestialObjects.Systems.AsteroidPockets")
local NebulaCloudSystem   = require("Modules.CelestialObjects.Systems.NebulaCloudSystem")
local WeatherSystem       = require("Modules.Weather.Systems.WeatherSystem")
local SpawnerSystem       = require("Modules.Spawning.Systems.SpawnerSystem")
local DestructionSystem   = require("Modules.Salvage.Systems.DestructionSystem")
local Factions            = require("Modules.Factions.Components")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local DamageEvents        = require("Shared.Helpers.DamageEvents")
local SimRandom           = require("Shared.Helpers.SimRandom")
local Fly                 = require("States.App.Tests.Perf.Tour.Fly")

local Flights = {}

-- Fighters a side in the battle (frigates and bombers come with them), and ships added round the
-- crowded station.
local BATTLE_FIGHTERS = tonumber(os.getenv("LTHEORY_TOUR_SHIPS")) or 40
local CROWD_SHIPS = tonumber(os.getenv("LTHEORY_TOUR_CROWD")) or 300
Flights.battleFighters, Flights.crowdShips = BATTLE_FIGHTERS, CROWD_SHIPS

---@return Position
local function shipPos(game)
    return Fly.body(game.playerShip):getPos()
end

---The player's ship's nose.
---@return table
local function shipForward(game)
    local f = Fly.body(game.playerShip):getRot():getForward()
    return Fly.unit(f.x, f.y, f.z)
end

-- Asteroid belt ---------------------------------------------------------------------------------

-- The belt leg's simulated seconds, and how far along the band it flies before the rubble pocket.
local BELT_S, BAND_M = 40, 9000

---The belt whose band is nearest `p`, with its data.
local function nearestBelt(p)
    local best, bestD, bestCmp = nil, math.huge, nil
    for belt in Registry:view(CelestialComponents.AsteroidBelt) do
        local cmp = belt:get(CelestialComponents.AsteroidBeltData)
        if cmp then
            local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
            local d = math.abs(Fly.distance(p, { x = ox, y = oy, z = oz }) - cmp:getOrbitRadius())
            if d < bestD then best, bestD, bestCmp = belt, d, cmp end
        end
    end
    return best, bestCmp
end

---The rubble pocket nearest `p`: its centre, its radius, its belt and the belt's data.
local function nearestPocket(p)
    local best, bestD = nil, math.huge
    for belt in Registry:view(CelestialComponents.AsteroidBelt) do
        local cmp = belt:get(CelestialComponents.AsteroidBeltData)
        local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
        for _, pk in ipairs(cmp and AsteroidPockets.of(belt) or {}) do
            local c = Position(ox + pk.x, oy + pk.y, oz + pk.z)
            local d = Fly.distance(p, c)
            if d < bestD then best, bestD = { centre = c, radius = pk.radius, belt = belt, cmp = cmp }, d end
        end
    end
    return best
end

---Along the band at `x, y, z` (from the belt's origin): the belt plane's normal crossed with the way
---out, and the point in the plane under it.
local function alongBand(cmp, x, y, z)
    local h, r, nx, ny, nz = AsteroidFieldSystem.bandFrame(cmp, x, y, z)
    local px, py, pz = x - h * nx, y - h * ny, z - h * nz
    return Fly.unit(ny * pz - nz * py, nz * px - nx * pz, nx * py - ny * px), px, py, pz, r, nx, ny, nz
end

---In the band of the belt nearest `p`, at `p`'s angle round it: 70% of the way out in the band, half
---a sigma off the plane, heading along it.
local function bandEntry(p, belt, cmp)
    local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
    local dir, px, py, pz, r, nx, ny, nz = alongBand(cmp, p.x - ox, p.y - oy, p.z - oz)
    local R, w = cmp:getOrbitRadius(), cmp:getWidth()
    local k = (R + 0.35 * w * (r >= R and 1 or -1)) / math.max(r, 1e-6)
    local off = 0.5 * cmp:getSigma()
    return { at = Position(ox + px * k + nx * off, oy + py * k + ny * off, oz + pz * k + nz * off), dir = dir,
        speed = Fly.units(300), note = string.format("a belt %.0f km out, %.0f km wide, along its band at 300 m/s",
            Fly.km(R), Fly.km(w)) }
end

Flights.belt = {
    name = "belt", title = "Asteroid belt", place = "asteroid belt", simS = BELT_S, limitS = 300,
    -- Along the band into the rubble pocket nearest the ship, through its middle; along the band
    -- alone where the belts have no pockets.
    entry = function(game)
        local p = shipPos(game)
        local pocket = nearestPocket(p)
        if not pocket then
            local belt, cmp = nearestBelt(p)
            if not belt then return "no asteroid belt in this system" end
            return bandEntry(p, belt, cmp)
        end
        local ox, oy, oz = AsteroidFieldSystem.originOf(pocket.belt)
        local c, band = pocket.centre, Fly.units(BAND_M)
        local dir = alongBand(pocket.cmp, c.x - ox, c.y - oy, c.z - oz)
        return { at = Fly.along(c, dir, -(band + pocket.radius)), dir = dir,
            speed = (band + 2 * pocket.radius) / BELT_S,
            note = string.format("%.0f km along the band of a belt %.0f km out, then through a rubble pocket"
                .. " %.1f km across", BAND_M / 1000, Fly.km(pocket.cmp:getOrbitRadius()), Fly.km(pocket.radius * 2)) }
    end,
    sim = function(game, s) Fly.glide(game, s.entry.dir, s.entry.speed) end,
}

-- Inside a volume (a nebula cloud, an ion storm) ------------------------------------------------

-- Simulated seconds through a cloud or a storm, and the most speed to cross it with.
local VOLUME_S, VOLUME_MAX_MS = 25, 3000

---Half way into a sphere (`centre`, `radius`) on the side `p` is on, heading through its middle (no
---faster than `VOLUME_MAX_MS`), turning so that the view sweeps round.
local function volumeEntry(p, centre, radius, what)
    local dir = Fly.unit(centre.x - p.x, centre.y - p.y, centre.z - p.z)
    local speed = math.min(Fly.units(VOLUME_MAX_MS), radius / VOLUME_S)
    return { at = Fly.along(centre, dir, -radius * 0.5), dir = dir, speed = speed, spin = 0.12,
        note = string.format("%s %.0f km across, at %.0f m/s", what, Fly.km(radius * 2), Fly.km(speed) * 1000) }
end

---The nearest cloud's densest blob that adds to the haze (its bounding sphere is mostly empty): its
---centre and its smallest radius; or why there is none.
local function densestBlob(p)
    local best, bestD = nil, math.huge
    for _, c in pairs(NebulaCloudSystem.clouds or {}) do
        if c.entity:isValid() then
            local d = Fly.distance(p, Fly.posOf(c.entity))
            if d < bestD then best, bestD = c.entity, d end
        end
    end
    if not best then return nil, "no nebula cloud in this system" end
    local c, blob = Fly.posOf(best), nil
    for _, b in ipairs(best:get(CelestialComponents.NebulaCloud):getBlobs()) do
        if b.density > 0 and (not blob or b.density > blob.density) then blob = b end
    end
    if not blob then return nil, "the nearest nebula cloud only carves the haze" end
    return Position(c.x + blob.offset.x, c.y + blob.offset.y, c.z + blob.offset.z),
        math.min(blob.radii.x, blob.radii.y, blob.radii.z)
end

Flights.cloud = {
    name = "cloud", title = "Nebula cloud", place = "nebula cloud", simS = VOLUME_S, limitS = 240,
    entry = function(game)
        local p = shipPos(game)
        local centre, radius = densestBlob(p)
        if not centre then return radius end
        return volumeEntry(p, centre, radius, "the densest part of a cloud,")
    end,
    sim = function(game, s) Fly.glide(game, s.entry.dir, s.entry.speed, s.entry.spin) end,
}

Flights.storm = {
    name = "storm", title = "Ion storm", place = "ion storm", simS = VOLUME_S, limitS = 240,
    entry = function(game)
        local p, best, bestD = shipPos(game), nil, math.huge
        for _, storm in ipairs(WeatherSystem:getStorms()) do
            local d = Fly.distance(p, storm)
            if d < bestD then best, bestD = storm, d end
        end
        local what = "a storm"
        if not best then
            -- None has formed here yet: one forms ahead of the ship.
            local radius = Fly.units(100e3)
            local c = Fly.along(p, shipForward(game), radius * 3)
            WeatherSystem:formStorm(c.x, c.y, c.z, radius)
            best = WeatherSystem:getStorms()[#WeatherSystem:getStorms()]
            what = "a storm formed for the leg,"
        end
        return volumeEntry(p, best, best.storm.radius, what)
    end,
    sim = function(game, s) Fly.glide(game, s.entry.dir, s.entry.speed, s.entry.spin) end,
}

-- Battle ----------------------------------------------------------------------------------------

-- Both fleets are scattered through a sphere round the battle's middle, each side through its own
-- half; the ship starts this far outside it and flies in, to reach the middle as the last ships
-- blow up.
local BATTLE_RADIUS_M, BATTLE_EDGE_M = 5000, 1500
-- Seconds into the battle before ships are blown up on purpose, and between two of them; then the
-- second all those left go up together (the most explosions at once), with time left to watch them.
local KILLS_FROM_S, KILL_EVERY_S, FINALE_S = 5, 0.5, 25

---A point through the ball of `radius` round `middle`, on the half that `across` (a unit vector)
---times `side` (1 or -1) points to. The draws come from `rng`, the same in every run of a seed.
local function scattered(rng, middle, radius, across, side)
    local x, y, z
    repeat
        x, y, z = rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1)
    until x * x + y * y + z * z <= 1
    -- On the other half: mirrored across the plane between the halves.
    local a = x * across.x + y * across.y + z * across.z
    if a * side < 0 then x, y, z = x - 2 * a * across.x, y - 2 * a * across.y, z - 2 * a * across.z end
    return Position(middle.x + x * radius, middle.y + y * radius, middle.z + z * radius)
end

---A side's fleet (fighters, bombers and frigates) scattered through its half of the battle, on a
---patrol through it.
local function spawnSide(side, rng, middle, across, sign, patrol)
    local kinds = { { "Fighter", BATTLE_FIGHTERS }, { "Bomber", 4 }, { "Frigate", 4 } }
    for _, entry in ipairs(kinds) do
        for _ = 1, entry[2] do
            local position = scattered(rng, middle, Fly.units(BATTLE_RADIUS_M), across, sign)
            local ship = SpawnerSystem:spawnAgent({ kind = entry[1], owner = side.leader, position = position,
                economy = false })
            ship:add(Factions.CombatAgent(Enums.CombatTask.Patrol, patrol))
            side.ships[#side.ships + 1] = ship
        end
    end
end

---Blows up the first of a side's ships still flying (as weapons do when a hull is gone).
---@return boolean
---The ship's health while it still flies: not destroyed and not going up; nil after.
---@return table|nil
local function flying(ship)
    local health = Registry:hasEntity(ship) and ship:get(CoreComponents.Health)
    if health and not health:isDestroyed() and not DestructionSystem:isDying(ship) then return health end
end

---How many of a side's ships still fly.
---@return integer
local function flyingCount(side)
    local n = 0
    for _, ship in ipairs(side.ships) do
        if flying(ship) then n = n + 1 end
    end
    return n
end

local function blowUp(side)
    for _, ship in ipairs(side.ships) do
        local health = flying(ship)
        if health then
            local amount = health:getCurrentHealth()
            health:setCurrentHealth(0)
            DamageEvents:report(ship.id, nil, amount)
            local targetable = ship:get(ConstructComponents.Targetable)
            DestructionSystem:begin(ship, targetable and targetable:getSizeClass() or "small")
            return true
        end
    end
    return false
end

---Whether `p` lies in a nebula cloud's fog: inside one of the blobs that add to its haze.
local function inFog(p)
    for _, c in pairs(NebulaCloudSystem.clouds or {}) do
        if c.entity:isValid() then
            local at = Fly.posOf(c.entity)
            for _, b in ipairs(c.entity:get(CelestialComponents.NebulaCloud):getBlobs()) do
                local dx, dy, dz = p.x - at.x - b.offset.x, p.y - at.y - b.offset.y, p.z - at.z - b.offset.z
                if b.density > 0 and CelestialComponents.NebulaCloud.blobProfile(dx, dy, dz, b.radii) > 0 then
                    return true
                end
            end
        end
    end
    return false
end

---A place out of every cloud's fog: where the game started (`tourHome`), else 20 km above a station;
---nil when all are in fog.
local function openSpace(game)
    local places = { game.tourHome }
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        local body = Fly.body(entry.entity)
        local at = body and body:getPos()
        if at then places[#places + 1] = { x = at.x, y = at.y + Fly.units(20e3), z = at.z } end
    end
    for _, place in ipairs(places) do
        if not inFog(place) then return place end
    end
end

Flights.battle = {
    name = "battle", title = "Battle", place = "battle", simS = 30, limitS = 240,
    -- Out of the clouds' fog, heading on the way the trip there came.
    entry = function(game)
        local p, open = shipPos(game), openSpace(game)
        if not open then
            local f = shipForward(game)
            return { at = Fly.along(p, f, Fly.units(20e3)), dir = f,
                note = "no place out of the nebula clouds: the battle is fought in one" }
        end
        local dir, d = Fly.unit(open.x - p.x, open.y - p.y, open.z - p.z)
        -- Already there (a run of the battle alone starts where the game did): on along the nose.
        if d < Fly.units(1000) then dir = shipForward(game) end
        return { at = Position(open.x, open.y, open.z), dir = dir }
    end,
    start = function(game, s)
        local p, f = shipPos(game), s.entry.dir
        local middle = Fly.along(p, f, Fly.units(BATTLE_RADIUS_M + BATTLE_EDGE_M))
        local across = Fly.unit(f.z, 0, -f.x)
        local seed = game.seed and tonumber(game.seed % 100000) or 1
        local guild, guildLeader = SpawnerSystem:spawnFaction({ type = Enums.FactionType.TradingGuild, seed = seed + 1,
            credits = 0 })
        local raiders, boss = SpawnerSystem:spawnFaction({ type = Enums.FactionType.Marauders, seed = seed + 2,
            credits = 0 })
        FactionManager:setBaseline(guild, raiders, -1)
        FactionManager:setRelation(guild, raiders, -1)
        local rng = SimRandom.get("Perf.Tour.battle")
        local patrol = {}
        for i = 1, 6 do patrol[i] = scattered(rng, middle, Fly.units(BATTLE_RADIUS_M * 0.6), across, i % 2 * 2 - 1) end
        s.sides = { { leader = guildLeader, ships = {} }, { leader = boss, ships = {} } }
        spawnSide(s.sides[1], rng, middle, across, 1, patrol)
        spawnSide(s.sides[2], rng, middle, across, -1, patrol)
        s.speed, s.nextKill, s.kills = Fly.units(BATTLE_RADIUS_M + BATTLE_EDGE_M) / FINALE_S, KILLS_FROM_S, 0
        s.report:note("%d ships a side through a sphere %d km across, %.1f km ahead; one blown up every %g s"
            .. " from %d s on", #s.sides[1].ships, 2 * BATTLE_RADIUS_M / 1000, BATTLE_EDGE_M / 1000, KILL_EVERY_S,
            KILLS_FROM_S)
    end,
    -- The ships each side still has: "48 vs 48", counting down as they blow up; after the finale, that
    -- the tour blew up all that were left.
    detail = function(s)
        if s.finale then return "finale: all blown up" end
        if s.sides then return string.format("%d vs %d", flyingCount(s.sides[1]), flyingCount(s.sides[2])) end
    end,
    sim = function(game, s)
        Fly.glide(game, s.entry.dir, s.speed)
        if s.finale then return end
        if s.simS >= FINALE_S then
            s.finale = true
            local last = 0
            for _, side in ipairs(s.sides) do
                while blowUp(side) do last = last + 1 end
            end
            s.report:note("%d ships blown up one by one, then the %d left all at once", s.kills, last)
        elseif s.simS >= s.nextKill then
            s.nextKill = s.nextKill + KILL_EVERY_S
            if blowUp(s.sides[s.kills % 2 + 1]) then s.kills = s.kills + 1 end
        end
    end,
}

-- Crowded station -------------------------------------------------------------------------------

-- The crowd leg's simulated seconds, where it starts (past where ships go virtual) and where it ends.
local CROWD_S, CROWD_FROM_M, CROWD_TO_M = 35, 45e3, 8e3

---The first station of the first faction with stations that isn't marauders, and its faction.
local function busyStation()
    for _, faction in ipairs(SpawnerSystem:getFactions()) do
        local station = faction.stations[1]
        if faction.entity:get(Factions.Faction):getType() ~= Enums.FactionType.Marauders and station
            and Registry:hasEntity(station) then
            return station, faction
        end
    end
end

Flights.crowd = {
    name = "crowd", title = "Crowded station", place = "crowded station", simS = CROWD_S, limitS = 360,
    -- 60 km out on the side the ship comes from, heading in.
    entry = function(game)
        local station, faction = busyStation()
        if not station then return "no faction station in this system" end
        local c, p = Fly.body(station):getPos(), shipPos(game)
        local out = Fly.unit(p.x - c.x, p.y - c.y, p.z - c.z)
        return { at = Fly.along(c, out, Fly.units(CROWD_FROM_M)), dir = { x = -out.x, y = -out.y, z = -out.z },
            station = station, faction = faction }
    end,
    start = function(_, s)
        local station, faction = s.entry.station, s.entry.faction
        if not Registry:hasEntity(station) then return "the station is gone" end
        local kinds = { "Hauler", "Miner", "Hauler", "Fighter" }
        for i = 1, CROWD_SHIPS do
            local at = SpawnerSystem:besideStation(station, 40 + i)
            at = Position(at.x, at.y + ((i % 30) - 15) * Fly.units(40), at.z)
            SpawnerSystem:spawnAgent({ kind = kinds[(i - 1) % #kinds + 1], owner = faction.leader, position = at })
        end
        s.report:note("%d ships added round a station (%d in the system); flying in from %d km", CROWD_SHIPS,
            #SpawnerSystem:getAgents(), CROWD_FROM_M / 1000)
    end,
    sim = function(game, s) Fly.glide(game, s.entry.dir, Fly.units(CROWD_FROM_M - CROWD_TO_M) / CROWD_S) end,
}

return Flights
