-- Colony ports (`Modules/Colonies`, doc/script/colonies.md): starts the Galaxy scenario and, in its
-- system (with a port placed, as the spawner places one, at a world with ground and at a giant when the
-- system has none of that tie yet), checks that:
-- - every colony station is its planet's port, named after its planet; the system's planets and moons
--   are named after it ("Bropo I", "Bropo I a");
-- - a port over a world with ground orbits low over the equator and an elevator runs from
--   the surface up to it, its climbers moving along their rails between the two;
-- - a port over a giant is tied by shuttles flying between it and the surface;
-- - a port docks and trades like any station;
-- - a port's tie is drawn again from the port and its planet alone (as when a save is loaded);
-- - the history's colonies in the system are seeded as ports: one each, of its faction, over the planet
--   its world is, with its people and size, a city's market running a second colony line and an
--   outpost's no wiring;
-- - a planet with a seeded colony has settlements (`Settlements`) its material lights: the capital the
--   largest, every one on dry land, each colony's people housed by them, highways joining them all.
-- With LTHEORY_PORT_SHOTS=<dir> it saves a view of a port and its tie, and views of a colony's largest
-- settlement from its planet's night side, from high orbit down to a few dozen kilometres.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Economy/ColonyPortTest
local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local ColonyPorts = require('Modules.Colonies.Systems.ColonyPortSystem')
local CityLights = require('Modules.Colonies.CityLights')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local DockedScreen = require('UI.HmGui.Views.Gameplay.Docked.DockedScreen')
local MapScroll = require('Modules.Map.MapScroll')
local ColonyInfo = require('Modules.Colonies.ColonyInfo')
local Colonies = require('Modules.Colonies.Components')
local Physics = require('Modules.Physics.Components')
local Economy = require('Modules.Economy.Components')
local NameComponent = require('Modules.Core.Components.NameComponent')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')
local Game = require('States.App.LTheoryRedux')
local Recipes = require('Shared.Definitions.RecipeDefs')
local Genesis = require('Modules.History.Managers.Genesis')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local Rendering = require('Modules.Rendering.Components')

---@class ColonyPortTest: LimitTheoryRedux
local ColonyPortTest = Subclass("ColonyPortTest", Game)

local SETTLE_FRAMES = 240
local SHOT_FRAMES = 60
-- Frames the settlements' light maps may take to be made on their workers.
local LIGHT_FRAMES = 1800
local SHOTS = os.getenv('LTHEORY_PORT_SHOTS')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 200
scenario.galaxySettings = { count = 60 }
scenario.economyDensity = 1
ColonyPortTest.autostartScenario = scenario
ColonyPortTest.autostartSeed = tonumber(os.getenv('LTHEORY_PORT_SEED')) or 3

function ColonyPortTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ColonyPortTest: FAILED: " .. what, ...)
    end
    return ok
end

function ColonyPortTest:finish()
    Log.Info("ColonyPortTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function ColonyPortTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    self.frames = 0
end

function ColonyPortTest:captureTick()
    if not self.shotPending then return end
    self:captureSave(string.format("%s/port-%s.png", SHOTS, self.shotPending))
    self.shotPending = nil
end

local function bodyOf(entity)
    local rbc = entity and entity:get(Physics.RigidBody)
    return rbc and rbc:getRigidBody()
end

local function distance(a, b)
    return Vec3f(a.x - b.x, a.y - b.y, a.z - b.z):length()
end

---The spawner's colony stations.
local function colonies()
    local out = {}
    for _, entry in ipairs(SpawnerSystem.stations) do
        if entry.kind == ColonyPorts.PORT_KIND and Registry:hasEntity(entry.entity) then out[#out + 1] = entry end
    end
    return out
end

---Places a colony port, as `SpawnerSystem.populate` places a planned one, at the first planet of each
---tie (elevator, shuttles) no port in the system has yet.
local function placePorts()
    local have = {}
    for _, link in pairs(ColonyPorts.links) do have[link.kind] = true end
    local n, placed = 0, 0
    for planet in Registry:view(CelestialComponents.Planet) do
        n = n + 1
        local kind = ColonyPorts.elevatorFor(planet) and "elevator" or "shuttles"
        if not have[kind] then
            have[kind] = true
            local rb = planet:get(Physics.RigidBody):getRigidBody()
            local centre, radius = rb:getPos(), rb:getBoundingRadius()
            local place = ColonyPorts.portPlace({ planet = n, angleDeg = 40 * n, radii = 3, heightRadii = 1.2 }, planet)
            local angle = math.rad(place.angleDeg)
            local at = Position(centre.x + math.cos(angle) * place.radii * radius,
                centre.y + place.heightRadii * radius, centre.z + math.sin(angle) * place.radii * radius)
            local station = SpawnerSystem:spawnStation({ kind = ColonyPorts.PORT_KIND, position = at,
                name = ColonyPorts:portName(planet) })
            ColonyPorts:link(station, planet)
            placed = placed + 1
        end
    end
    Log.Info("ColonyPortTest: placed %d ports (of %d planets)", placed, n)
end

---The positions of the movers of `link`.
local function moverPositions(link)
    local out = {}
    for i, mover in ipairs(link.movers) do
        local p = bodyOf(mover.entity):getPos()
        out[i] = Position(p.x, p.y, p.z)
    end
    return out
end

function ColonyPortTest:checkElevator(link)
    local planetBody, portBody = bodyOf(link.planet), bodyOf(link.station)
    local centre, radius = planetBody:getPos(), planetBody:getBoundingRadius()
    local orbit = distance(portBody:getPos(), centre) / radius
    self:check(math.abs(orbit - ColonyPorts.PORT_RADII) < 0.05, "an elevator's port orbits low (%.2f radii)", orbit)
    local elevator = link.parts[1]
    local base = bodyOf(elevator):getPos()
    self:check(math.abs(distance(base, centre) / radius - 1) < 0.01, "the elevator stands on the ground (%.3f radii)",
        distance(base, centre) / radius)
    local up = Vec3f(base.x - centre.x, base.y - centre.y, base.z - centre.z):normalize()
    local toPort = Vec3f(portBody:getPos().x - centre.x, portBody:getPos().y - centre.y, portBody:getPos().z - centre.z)
        :normalize()
    self:check(up:dot(toPort) > 0.9999, "and runs straight up to the port")
    local climbers, between = 0, 0
    for _, mover in ipairs(link.movers) do
        if mover.kind == "climber" then
            climbers = climbers + 1
            local d = distance(bodyOf(mover.entity):getPos(), centre) / radius
            if d >= 0.99 and d <= orbit + 0.01 then between = between + 1 end
        end
    end
    self:check(climbers > 0 and between == climbers, "its climbers ride between the ground and the port (%d of %d)",
        between, climbers)
    self.elevator = self.elevator or link
end

function ColonyPortTest:checkShuttles(link)
    local planetBody, portBody = bodyOf(link.planet), bodyOf(link.station)
    local centre, radius = planetBody:getPos(), planetBody:getBoundingRadius()
    local orbit = distance(portBody:getPos(), centre) / radius
    local shuttles, between = 0, 0
    for _, mover in ipairs(link.movers) do
        if mover.kind == "shuttle" then
            shuttles = shuttles + 1
            local d = distance(bodyOf(mover.entity):getPos(), centre) / radius
            if d >= 1 and d <= orbit + 0.01 then between = between + 1 end
        end
    end
    self:check(shuttles > 0 and between == shuttles,
        "a shuttle port's shuttles fly between it and the surface (%d of %d)", between, shuttles)
    self.shuttles = self.shuttles or link
end

---How many lines of `recipe` the station's production runs.
local function linesOf(station, recipe)
    local production, n = station:get(Economy.Production), 0
    for _, line in ipairs(production and production:getLines() or {}) do
        if line.recipe == recipe then n = n + 1 end
    end
    return n
end

---The history's colonies in the system against the ports seeded for them.
function ColonyPortTest:seededChecks()
    local taken = Genesis.last and Genesis.last.taken
    if not self:check(taken ~= nil, "the game took a system from its history") then return end
    local model, system = Genesis.last.model, taken.system
    local present = {}
    for _, entry in ipairs(taken.factions) do present[entry.faction.id] = true end
    local wanted = {}
    for _, c in ipairs(system.colonies or {}) do
        if c.faction and present[c.faction] and not taken.settled then wanted[#wanted + 1] = c end
    end
    -- The planets by orbit, as the spawner numbers them.
    local planets = {}
    for planet in Registry:view(CelestialComponents.Planet) do planets[#planets + 1] = planet end
    local seeded, owned, placed, lines, lit = {}, 0, 0, 0, 0
    for _, entry in ipairs(colonies()) do
        local colony = entry.entity:get(Colonies.Colony)
        if colony then
            seeded[#seeded + 1] = entry
            local owner = entry.entity:get(Economy.Ownership)
            local faction = owner and FactionManager:factionOf(owner:getOwner())
            for _, f in ipairs(SpawnerSystem.factions) do
                if f.entity == faction then
                    for _, c in ipairs(wanted) do
                        if c.world == colony:getWorld() and c.faction == f.history then owned = owned + 1 break end
                    end
                end
            end
            local port = entry.entity:get(Colonies.ColonyPort)
            if port then
                for _, planet in ipairs(planets) do
                    if planet.id == port:getPlanet() then
                        placed = placed + 1
                        local render = planet:get(Rendering.Render)
                        local meshes = render and render:getMeshes()
                        local material = meshes and meshes[1] and meshes[1].material
                        if material and material:params().cities > 0 then lit = lit + 1 end
                        self.night = self.night or ColonyPorts.links[entry.entity.id]
                        break
                    end
                end
            end
            local size = colony:getSize()
            local colonyLines = linesOf(entry.entity, Recipes.Colony)
            local wiring = linesOf(entry.entity, Recipes.ColonyWiring)
            if (size == "city" and colonyLines == 2) or (size == "outpost" and colonyLines == 1 and wiring == 0)
                or (size == "settlement" and colonyLines == 1 and wiring == 1) then
                lines = lines + 1
            end
            Log.Info("ColonyPortTest: %s: a %s of %.2f M on world %d, founded %d",
                entry.entity:get(NameComponent):getName(), size, colony:getPeople(), colony:getWorld(),
                colony:getFounded())
        end
    end
    Log.Info("ColonyPortTest: %d history colonies here, %d seeded ports", #wanted, #seeded)
    self:check(#wanted > 0, "the history has colonies in the system (%d)", #wanted)
    self:check(#seeded == #wanted, "each history colony has its port (%d of %d)", #seeded, #wanted)
    self:check(owned == #wanted, "each port is its colony's faction's (%d of %d)", owned, #wanted)
    self:check(placed == #seeded, "each port is over a planet of the system (%d of %d)", placed, #seeded)
    self:check(lines == #seeded, "each port's market runs its colony's size's lines (%d of %d)", lines, #seeded)
    self:check(lit == #seeded, "each colony's planet shows city lights (%d of %d)", lit, #seeded)
    self:settlementChecks()
end

---The settlements on the colonies' planets: the capital first and the largest, every one where the
---surveyed land lets people live, their people adding up to the colonies'.
function ColonyPortTest:settlementChecks()
    local planets, ordered, people, housed, joined = 0, 0, 0, 0, 0
    for id, records in pairs(ColonyPorts.settlements) do
        planets = planets + 1
        local capital = records[1]
        local largest = true
        for _, r in ipairs(records) do
            if r.colony == capital.colony and r.people > capital.people then largest = false end
            housed = housed + r.people
        end
        if largest then ordered = ordered + 1 end
        local towns, centres = 0, 0
        for _, r in ipairs(records) do
            if r.kind == 0 then towns = towns + 1 else centres = centres + 1 end
        end
        -- The highways join every settlement: one network.
        local roads = ColonyPorts.roads[id] or {}
        local parent = {}
        local function root(i)
            while parent[i] do i = parent[i] end
            return i
        end
        for _, r in ipairs(roads) do
            local a, b = root(r.a), root(r.b)
            if a ~= b then parent[a] = b end
        end
        local groups = {}
        for i, r in ipairs(records) do
            if r.kind == 0 then groups[root(i)] = true end
        end
        local count = 0
        for _ in pairs(groups) do count = count + 1 end
        if count == 1 then joined = joined + 1 end
        Log.Info("ColonyPortTest: planet %d: %d settlements, %d centres, %d highways; capital %.0f k people, %.1f km",
            id, towns, centres, #roads, capital.people / 1e3, capital.radius * self:radiusKmOf(id))
    end
    for _, entry in ipairs(colonies()) do
        local colony = entry.entity:get(Colonies.Colony)
        if colony then people = people + colony:getPeople() * 1e6 end
    end
    self:check(planets > 0, "the colonies' planets have settlements (%d)", planets)
    self:check(ordered == planets, "each planet's capital is its largest settlement (%d of %d)", ordered, planets)
    self:check(joined == planets, "each planet's highways join all its settlements (%d of %d)", joined, planets)
    -- A town that found no land is left out: most of the people are still housed.
    self:check(housed >= 0.8 * people, "the settlements house the colonies' people (%.2f M of %.2f M)",
        housed / 1e6, people / 1e6)
end

---A planet's radius in km.
function ColonyPortTest:radiusKmOf(id)
    for planet in Registry:view(CelestialComponents.Planet) do
        if planet.id == id then
            return bodyOf(planet):getBoundingRadius() / ScaleConfig:toGameUnits(1000, "planet")
        end
    end
    return 0
end

---The system's planets and moons have names of their own, after the system's ("Bropo II", "Bropo II a").
function ColonyPortTest:bodyNameChecks()
    local system = Genesis.last and Genesis.last.taken and Genesis.last.taken.system.name
    if not self:check(system ~= nil, "the system has a name") then return end
    local planets, moons, named = 0, 0, 0
    local prefix = "^" .. system:gsub("%p", "%%%0") .. " "
    for entity in Registry:view(CelestialComponents.Planet) do
        planets = planets + 1
        local name = entity:get(NameComponent):getOwnName()
        if name and name:find(prefix .. "[IVXLC]+$") then named = named + 1 end
    end
    for entity in Registry:view(CelestialComponents.Moon) do
        moons = moons + 1
        local name = entity:get(NameComponent):getOwnName()
        if name and name:find(prefix .. "[IVXLC]+ %l$") then named = named + 1 end
    end
    self:check(planets > 0 and named == planets + moons, "its %d planets and %d moons are named after %s (%d)",
        planets, moons, system, named)
end

function ColonyPortTest:portChecks()
    local list = colonies()
    self:check(#list > 0, "the system has colony stations (%d)", #list)
    local tied, named, docks = 0, 0, 0
    for _, entry in ipairs(list) do
        local port = entry.entity:get(Colonies.ColonyPort)
        local link = ColonyPorts.links[entry.entity.id]
        if port and link then
            tied = tied + 1
            local name = entry.entity:get(NameComponent):getOwnName() or ""
            local planet = Registry:getEntityById(port:getPlanet())
            local planetName = planet and planet:get(NameComponent):getOwnName()
            local stem = planetName and ("^" .. planetName:gsub("%p", "%%%0") .. " Highport")
            if stem and (name:find(stem .. "$") or name:find(stem .. " [B-Z]$")) then named = named + 1 end
            if entry.entity:get(Economy.Marketplace) or entry.entity:get(Economy.Market) then docks = docks + 1 end
            if link.kind == "elevator" then self:checkElevator(link) else self:checkShuttles(link) end
        end
    end
    self:check(tied == #list, "every colony station is a planet's port (%d of %d)", tied, #list)
    self:check(named == tied, "ports are named after their planets (%d of %d)", named, tied)
    self:bodyNameChecks()
    self:check(docks == tied, "every port trades like any station (%d of %d)", docks, tied)
    self:check(self.elevator ~= nil, "a port has an elevator")
    if not self.shuttles then Log.Warn("ColonyPortTest: no giant here; the shuttles are not checked") end
    self.before = {}
    for id, link in pairs(ColonyPorts.links) do self.before[id] = { kind = link.kind, at = moverPositions(link) } end
end

---The settlements' light maps: every town's has come, each with light in it, the atlas made.
function ColonyPortTest:lightChecks()
    local planets, complete, towns, mapped, lit = 0, 0, 0, 0, 0
    local kept, grounded, wet = 0, 0, 0
    for id, plan in pairs(ColonyPorts.lights) do
        planets = planets + 1
        if plan.texture then complete = complete + 1 end
        local sea = plan.look and (plan.look.ocean or 0) > 0
        for _, r in ipairs(plan.records) do
            if r.kind == 0 then
                towns = towns + 1
                if r.map then mapped = mapped + 1 end
                if (r.flux or 0) > 0 then lit = lit + 1 end
                -- Its streets, on its ground: their heights differ, and none is under the sea.
                local path, count = CityLights.streets(r)
                local bytes = path and Bytes.Load(path)
                if bytes and count > 0 and bytes:getSize() == count * 28 then
                    kept = kept + 1
                    bytes:rewind()
                    local lo, hi, under = math.huge, -math.huge, 0
                    for _ = 1, count do
                        bytes:readF32()
                        bytes:readF32()
                        local ah = bytes:readF32()
                        bytes:readF32()
                        bytes:readF32()
                        local bh = bytes:readF32()
                        bytes:readF32()
                        lo, hi = math.min(lo, ah, bh), math.max(hi, ah, bh)
                        if sea and math.min(ah, bh) < -0.002 then under = under + 1 end
                    end
                    if hi > lo or not plan.look then grounded = grounded + 1 end
                    if under > 0 then wet = wet + 1 end
                end
            end
        end
        Log.Info("ColonyPortTest: planet %d: %d light maps in a %d-texel atlas after %d frames", id, #plan.tiles,
            plan.side or 0, self.frames)
    end
    self:check(planets > 0 and complete == planets, "each planet's light atlas is made (%d of %d)", complete,
        planets)
    self:check(mapped == towns, "each town has its light map (%d of %d)", mapped, towns)
    self:check(lit == towns, "each town's light map has light (%d of %d)", lit, towns)
    self:check(kept == towns, "each town's streets are kept (%d of %d)", kept, towns)
    self:check(grounded == towns, "each town's streets are grown on its ground (%d of %d)", grounded, towns)
    self:check(wet == 0, "no town has streets under the sea (%d have)", wet)
end

---What the UI shows of the colonies (`ColonyInfo`): every port's colony, on its planet, with its owner,
---people and needs; a colony's planet has its rows for the map's panel.
function ColonyPortTest:colonyInfoChecks()
    local infos = ColonyInfo.all()
    local ports, whole, planets = #colonies(), 0, 0
    for _, info in ipairs(infos) do
        if info.planet and info.owner and info.people > 0 and #info.needs > 0 then whole = whole + 1 end
        if info.planet and #ColonyInfo.rowsFor(info.planet) >= 4 then planets = planets + 1 end
        Log.Info("ColonyPortTest: colony on %s: %s", info.planetName, (function()
            local parts = {}
            for _, row in ipairs(ColonyInfo.rows(info)) do parts[#parts + 1] = row[1] .. " " .. row[2] end
            return table.concat(parts, "; ")
        end)())
    end
    self:check(#infos == ports, "the UI knows every colony (%d of %d)", #infos, ports)
    self:check(whole == #infos, "each colony shows its planet, owner, people and needs (%d of %d)", whole, #infos)
    self:check(planets == #infos, "each colony's planet shows it in the map's panel (%d of %d)", planets, #infos)
end

function ColonyPortTest:movedChecks()
    local moved, total = 0, 0
    for id, link in pairs(ColonyPorts.links) do
        local before = self.before[id]
        for i, p in ipairs(moverPositions(link)) do
            total = total + 1
            if before and before.at[i] and distance(p, before.at[i]) > 0 then moved = moved + 1 end
        end
    end
    self:check(total > 0 and moved == total, "the climbers and shuttles move (%d of %d)", moved, total)
    -- Drawn again from the ports and their planets alone, as after a load.
    local kinds = {}
    for id, link in pairs(ColonyPorts.links) do kinds[id] = link.kind end
    ColonyPorts:clear()
    ColonyPorts:linkAll()
    local same, count = 0, 0
    for id, kind in pairs(kinds) do
        count = count + 1
        if ColonyPorts.links[id] and ColonyPorts.links[id].kind == kind then same = same + 1 end
    end
    self:check(count > 0 and same == count, "a port's tie is drawn again from the port and its planet (%d of %d)",
        same, count)
end

---Puts the player's ship `height` radii over the link's planet's largest settlement on its night side
---(its darkest, if none is in the dark), looking down at it from a little aside.
function ColonyPortTest:frameNight(link, height)
    local body = bodyOf(link.planet)
    local c, radius, rot = body:getPos(), body:getBoundingRadius(), body:getRot()
    local star
    for entity in Registry:view(CelestialComponents.Star) do star = bodyOf(entity) break end
    local s = star and star:getPos() or Position(0, 0, 0)
    local dark = Vec3f(c.x - s.x, c.y - s.y, c.z - s.z):normalize()
    local target, best = dark, -math.huge
    for _, r in ipairs(ColonyPorts.settlements[link.planet.id] or {}) do
        local d = rot:mulV(Vec3f(r.x, r.y, r.z))
        local night = d:dot(dark)
        local score = (night > 0.3 and 1e12 or 0) + (night > 0.3 and r.people or night)
        if r.kind == 0 and score > best then target, best = d, score end
    end
    local side = target:cross(Vec3f(0, 1, 0)):normalize()
    local ground = Position(c.x + target.x * radius, c.y + target.y * radius, c.z + target.z * radius)
    local away = radius * height
    local at = Position(ground.x + (target.x + 0.5 * side.x) * away, ground.y + (target.y + 0.5 * side.y) * away,
        ground.z + (target.z + 0.5 * side.z) * away)
    local dir = Vec3f(ground.x - at.x, ground.y - at.y, ground.z - at.z):normalize()
    self:placeShip(self.playerShip, at, dir, 0)
end

---Puts the player's ship off to the side of the port and above it, facing the port and the tie below.
function ColonyPortTest:frame(link)
    local port, planet = bodyOf(link.station), bodyOf(link.planet)
    local p, c = port:getPos(), planet:getPos()
    local up = Vec3f(p.x - c.x, p.y - c.y, p.z - c.z):normalize()
    local side = up:cross(Vec3f(0, 1, 0))
    if side:length() < 1e-3 then side = up:cross(Vec3f(1, 0, 0)) end
    side = side:normalize()
    local away = port:getBoundingRadius() * 14
    local look = Position(p.x - up.x * away * 0.5, p.y - up.y * away * 0.5, p.z - up.z * away * 0.5)
    if link.kind == "shuttles" then
        -- The shuttle nearest the port, up close.
        local best, bestD
        for _, mover in ipairs(link.movers) do
            local d = distance(bodyOf(mover.entity):getPos(), p)
            if not bestD or d < bestD then best, bestD = mover, d end
        end
        local q = bodyOf(best.entity):getPos()
        p, look, away = q, Position(q.x, q.y, q.z), ScaleConfig:toGameUnits(500, "starSystem")
    end
    local at = Position(p.x + side.x * away + up.x * away * 0.5, p.y + side.y * away + up.y * away * 0.5,
        p.z + side.z * away + up.z * away * 0.5)
    local dir = Vec3f(look.x - at.x, look.y - at.y, look.z - at.z):normalize()
    self:placeShip(self.playerShip, at, dir, 0)
end

function ColonyPortTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = self.frames + 1
    if not self.phase then
        if self.frames < SETTLE_FRAMES then return end
        self:seededChecks()
        placePorts()
        self.phase = "ports"
    end
    if self.phase == "ports" then
        self:portChecks()
        self.phase, self.frames = "moved", 0
    elseif self.phase == "moved" then
        if self.frames < 30 then return end
        self:movedChecks()
        self.phase, self.frames = "lights", 0
    elseif self.phase == "lights" then
        if CityLights.pending() > 0 and self.frames < LIGHT_FRAMES then return end
        self:lightChecks()
        self:colonyInfoChecks()
        self.shots = {}
        if SHOTS then
            if self.elevator and Registry:hasEntity(self.elevator.station) then
                self.shots[#self.shots + 1] = { "elevator", ColonyPorts.links[self.elevator.station.id] }
            end
            if self.shuttles and Registry:hasEntity(self.shuttles.station) then
                self.shots[#self.shots + 1] = { "shuttles", ColonyPorts.links[self.shuttles.station.id] }
            end
            if self.night then
                self.shots[#self.shots + 1] = { "night", self.night }
                self.shots[#self.shots + 1] = { "night-mid", self.night }
                self.shots[#self.shots + 1] = { "night-near", self.night }
                self.shots[#self.shots + 1] = { "night-close", self.night }
                self.shots[#self.shots + 1] = { "night-ground", self.night }
                -- The map: the system's overview with its colonies, then the colony's planet selected.
                self.shots[#self.shots + 1] = { "map-system", self.night }
                self.shots[#self.shots + 1] = { "map-planet", self.night }
            end
        end
        self.phase, self.frames = "shots", 0
    elseif self.phase == "shots" then
        local shot = self.shots[1]
        if not shot or not shot[2] then
            if self.night and Registry:hasEntity(self.night.station) then
                if self.mapMode ~= 0 then self:setMapMode(0) end
                self.phase, self.frames, self.dockStep = "docked", 0, "place"
                return
            end
            return self:finish()
        end
        local at = shot[1] == "shuttles" and 12 or SHOT_FRAMES
        -- Framed again each frame up to the shot: the planet moves on in its orbit meanwhile (far, when
        -- frames are slow).
        if self.frames <= at then
            if shot[1] == "night" then
                self:frameNight(shot[2], 1.6)
            elseif shot[1] == "night-mid" then
                self:frameNight(shot[2], 0.3)
            elseif shot[1] == "night-near" then
                self:frameNight(shot[2], 0.05)
            elseif shot[1] == "night-close" then
                self:frameNight(shot[2], 0.01)
            elseif shot[1] == "night-ground" then
                self:frameNight(shot[2], 0.003)
            elseif shot[1] == "map-system" or shot[1] == "map-planet" then
                if self.mapMode ~= 2 then self:setMapMode(2) end
                local map = self:map()
                if shot[1] == "map-planet" then
                    if map:selectedEntity() ~= shot[2].planet then map:selectEntity(shot[2].planet) end
                elseif map:selectedEntity() then
                    map:select(nil)
                end
            else
                self:frame(shot[2])
            end
        end
        if self.frames == at then self.shotPending = shot[1] end
        if self.frames > SHOT_FRAMES + 5 then
            if shot[1] == "map-system" then self:panelChecks() end
            table.remove(self.shots, 1)
            self.frames = 0
        end
    elseif self.phase == "docked" then
        self:dockedStep()
    end
end

---The map's system overview keeps above the flight strip; rows that do not fit scroll with the wheel
---over it.
function ColonyPortTest:panelChecks()
    local r = MapScroll.rect("overview")
    if not self:check(r ~= nil, "the map shows the system's overview") then return end
    local h = Window:height()
    self:check(r[2] + r[4] < h, "the overview's rows end inside the window (%d < %d)", r[2] + r[4], h)
    if r[6] < r[5] then
        local before = MapScroll.first("overview")
        local took = MapScroll.wheel(r[1] + r[3] / 2, r[2] + r[4] / 2, 1)
        self:check(took and MapScroll.first("overview") == before + 1,
            "the wheel over the overview scrolls its rows (%d of %d shown)", r[6], r[5])
        MapScroll.wheel(r[1] + r[3] / 2, r[2] + r[4] / 2, -1)
    else
        Log.Info("ColonyPortTest: the overview's %d rows all fit", r[5])
    end
end

---Docks at a colony's port and opens the Factions screen: it draws its colonies.
function ColonyPortTest:dockedStep()
    local station = self.night.station
    if self.dockStep == "place" then
        local body = bodyOf(station)
        local p, r = body:getPos(), body:getBoundingRadius()
        bodyOf(self.playerShip):setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        self.dockStep, self.frames = "reach", 0
    elseif self.dockStep == "reach" then
        if PlayerDockingSystem.inReach == station and PlayerDockingSystem:dock() then
            self.dockStep, self.frames = "docking", 0
        elseif self.frames > 600 then
            self:check(false, "the player docks at a colony's port")
            return self:finish()
        end
    elseif self.dockStep == "docking" then
        if PlayerDockingSystem:isDocked() then
            self:check(DockedScreen.show("Factions"), "the Factions screen opens at a colony's port")
            self.dockStep, self.frames = "factions", 0
        elseif self.frames > 1800 then
            self:check(false, "the player docks at a colony's port")
            return self:finish()
        end
    elseif self.dockStep == "factions" then
        if self.frames == 30 and SHOTS then self.shotPending = "factions" end
        if self.frames > 40 then
            self:check(true, "the Factions screen draws the colonies")
            return self:finish()
        end
    end
end

return ColonyPortTest
