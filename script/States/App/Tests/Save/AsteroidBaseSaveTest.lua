-- Spawns asteroid bases in a running game, saves it and loads it back through the game's own path, and
-- checks the bases (doc/script/asteroid-bases.md, doc/script/savegame.md):
--   * a den and a mining outpost are built into rocks of the start system's ring (`spawnStation{ base }`);
--     no ring rock is left within either's clearance, and none is again after the load;
--   * the load keeps the den's type, its rock's fingerprint and seed, its ports and its place;
--   * the outpost's recipe is turned into a version 1 recipe (no `base`) before the load: it loads as a
--     station that is no base, where it was;
--   * a ship in the den's cave when the game was saved loads outside the rock, at its holding ring;
--   * the den is located only within its stealth's share of a station's locating range, and a station
--     that is no base at that distance is;
--   * the trimesh's contact cost: ships of the size of `Save/SaveRoundTripTest`'s world (2000) pressed
--     against the rock in a physics world of their own, its collision at the 64^3 and 43^3 levels and
--     none (`LTHEORY_BASE_CONTACT_SHIPS`);
--   * with traffic round the den (`LTHEORY_BASE_SHIPS` ships, some docking in its cave), the bases' work a
--     frame (`AsteroidBaseSystem.frameMs`) and the frame time, as p50, p99 and the most; the rock's level
--     of detail is coarser far off than near;
--   * destroyed, the den dies as a station does on its kit (its explosions' sites are its kit's), burns
--     out and stays a dark hulk: its rock, its body, its lights out;
--   * three dens and three outposts built in a task, as the game builds them: no stretch of a build
--     between two of its checkpoints runs past a 60 Hz frame (`SLICE_FAIL_MS`), and each past
--     `SLICE_WARN_MS` is warned of with where it ran. The rock's meshing is held to it too. Engine calls are
--     logged on their own: looks at its kit's occlusion job, and its trimeshes (the rays' and the body's,
--     one call each). Each frame's most and the whole build are logged. Its timings are taken
--     on whatever machine runs it, often loaded by other work: a stretch of a few milliseconds there can
--     be far shorter on an idle one.
-- Every base is built from a fixed seed, so a run builds the same rocks as the last.
-- `LTHEORY_BASE_SHOTS=<dir>` saves pictures of the den near, from far and as a hulk.
--
--   LTHEORY_BACKGROUND=1 ltr Save/AsteroidBaseSaveTest
local Registry              = require('Core.ECS.Registry')
local Scenarios             = require('Config.Scenarios')
local ScaleConfig           = require('Config.Gen.UniverseScaleConfig')
local SpawnerSystem         = require('Modules.Spawning.Systems.SpawnerSystem')
local PhysicsComponents     = require('Modules.Physics.Components')
local CoreComponents        = require('Modules.Core.Components')
local Constructs            = require('Modules.Constructs.Components')
local Rendering             = require('Modules.Rendering.Components')
local Docking               = require('Modules.Docking.Components')
local Salvage               = require('Modules.Salvage.Components')
local Celestial             = require('Modules.CelestialObjects.Components')
local Factions              = require('Modules.Factions.Components')
local AsteroidFieldSystem   = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local AsteroidBaseSystem    = require('Modules.Constructs.Systems.AsteroidBaseSystem')
local AsteroidBaseGenerator = require('Modules.Constructs.Managers.Generators.AsteroidBaseGenerator')
local Economy               = require('Modules.Economy.Components')
local AgentCommands         = require('Modules.Economy.Managers.AgentCommands')
local PeopleManager         = require('Modules.People.Managers.PeopleManager')
local DockingSystem         = require('Modules.Docking.Systems.DockingSystem')
local DiscoverySystem       = require('Modules.Discovery.Systems.DiscoverySystem')
local DiscoveryThings       = require('Modules.Discovery.Managers.DiscoveryThings')
local Knowledge             = require('Modules.Discovery.Managers.Knowledge')
local DiscoveryDefs         = require('Shared.Definitions.DiscoveryDefs')
local SimClock              = require('Shared.Helpers.SimClock')
local FrameScheduler        = require('Shared.Tools.FrameScheduler')
local GameSave              = require('States.GameSave')
local Game                  = require('States.App.LTheoryRedux')

---@class AsteroidBaseSaveTest: LimitTheoryRedux
local AsteroidBaseSaveTest = Subclass("AsteroidBaseSaveTest", Game)

local SLOT = "test-asteroid-base"
local SHOTS = os.getenv('LTHEORY_BASE_SHOTS')
local TRAFFIC = tonumber(os.getenv('LTHEORY_BASE_SHIPS')) or 300
local CONTACT_SHIPS = tonumber(os.getenv('LTHEORY_BASE_CONTACT_SHIPS')) or 2000
-- Frames the traffic runs while it is measured, and the physics steps each contact case is timed over.
local PERF_FRAMES = 600
local CONTACT_STEPS = 120
-- How far from the player's start (metres) the den's rock is looked for, and the outpost's from the den.
local AWAY_M = 60e3
-- The frames a step may take before the test gives up on it.
local STEP_FRAMES = 1500
-- The seeds of the den and the outpost saved and loaded: the same rocks every run.
local DEN_SEED, OUTPOST_SEED = 120568, 217378
-- The bases built in a task (as New Game, a jump and a load build them), three rocks of each type; the
-- longest stretch (ms) of one between two checkpoints (but for engine calls) may run, and the one past
-- which a stretch is warned of.
local TASK_BASES = {
    { type = "den", kind = "Den", seed = 31101 }, { type = "den", kind = "Den", seed = 31102 },
    { type = "den", kind = "Den", seed = 31103 },
    { type = "miningOutpost", kind = "Outpost", seed = 31201 },
    { type = "miningOutpost", kind = "Outpost", seed = 31202 },
    { type = "miningOutpost", kind = "Outpost", seed = 31203 },
}
local SLICE_FAIL_MS, SLICE_WARN_MS = 1000 / 60, 4

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
AsteroidBaseSaveTest.autostartScenario = scenario
AsteroidBaseSaveTest.autostartSeed = 1

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

function AsteroidBaseSaveTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("AsteroidBaseSaveTest: FAILED: " .. what, ...)
    end
    return ok
end

function AsteroidBaseSaveTest:finish()
    Log.Info("AsteroidBaseSaveTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function AsteroidBaseSaveTest:onInit()
    Game.onInit(self)
    -- Pictures are saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOTS then
        Directory.Create(SHOTS)
        self.captureMode = true
    end
end

function AsteroidBaseSaveTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("AsteroidBaseSaveTest: saved %s", path)
end

---@param name string
function AsteroidBaseSaveTest:shoot(name)
    if SHOTS then self.shot = string.format("%s/%s.png", SHOTS, name) end
end

---@param step string
function AsteroidBaseSaveTest:go(step)
    Log.Info("AsteroidBaseSaveTest: step %s", step)
    self.step, self.stepFrames = step, 0
end

-- Helpers ------------------------------------------------------------------------------------------------

local function bodyOf(entity)
    local rbc = entity and Registry:hasEntity(entity) and entity:get(PhysicsComponents.RigidBody)
    return rbc and rbc:getRigidBody()
end

local function stationNamed(name)
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if entry.name == name then return entry end
    end
    return nil
end

local function agentNamed(name)
    for _, entry in ipairs(SpawnerSystem:getAgents()) do
        if entry.name == name then return entry end
    end
    return nil
end

---Where a point given in station radii along a station's axes is in the world.
local function radiiToWorld(body, r)
    local pos, rot, radius = body:getPos(), body:getRot(), body:getBoundingRadius()
    local right, up, forward = rot:getRight(), rot:getUp(), rot:getForward()
    local a, b, c = r.right * radius, r.up * radius, r.forward * radius
    return Position(pos.x + right.x * a + up.x * b + forward.x * c, pos.y + right.y * a + up.y * b + forward.y * c,
        pos.z + right.z * a + up.z * b + forward.z * c)
end

---Every rock of the scene's belts and rings not cleared: { pos, radius, field, index }.
local function fieldRocks()
    local out = {}
    for field in Registry:view(Celestial.AsteroidBeltData) do
        local ox, oy, oz = AsteroidFieldSystem.originOf(field)
        for i, a in ipairs(field:get(Celestial.AsteroidBeltData):getAsteroidData()) do
            if not a.cleared then
                out[#out + 1] = { pos = Position(ox + a.px, oy + a.py, oz + a.pz), radius = a.scale or 0, field = field,
                    index = i }
            end
        end
    end
    return out
end

---The rock nearest `from` that is at least `away` from every point of `avoid`.
local function rockAway(rocks, from, avoid, away)
    local best, bestD = nil, math.huge
    for _, rock in ipairs(rocks) do
        local ok = true
        for _, p in ipairs(avoid) do
            if rock.pos:distance(p) < away then ok = false break end
        end
        local d = rock.pos:distance(from)
        if ok and d < bestD then best, bestD = rock, d end
    end
    return best
end

---The rocks within a base's clearance (their surface inside it).
local function rocksWithin(station)
    local base = station:get(Constructs.AsteroidBase)
    local body = bodyOf(station)
    local pos, inside = body:getPos(), {}
    for _, rock in ipairs(fieldRocks()) do
        if rock.pos:distance(pos) - rock.radius < base.clearanceRadius then inside[#inside + 1] = rock end
    end
    return inside
end

local function quantile(values, q)
    if #values == 0 then return 0 end
    local sorted = {}
    for i, v in ipairs(values) do sorted[i] = v end
    table.sort(sorted)
    return sorted[math.max(1, math.min(#sorted, math.ceil(q * #sorted)))]
end

local function leaderOf(factionType, other)
    for _, f in ipairs(SpawnerSystem:getFactions()) do
        local t = f.entity:get(Factions.Faction):getType()
        if (other and t ~= factionType) or (not other and t == factionType) then return f.leader end
    end
    return nil
end

---What the test compares of a base before and after the load.
local function snapshotOf(station)
    local base = station:get(Constructs.AsteroidBase)
    local body = bodyOf(station)
    local p, q = body:getPos(), body:getRot()
    local ports = {}
    for i, port in ipairs(station:get(Docking.DockingPorts):getPorts()) do
        local o = port.offsetRadii
        ports[i] = { o.right, o.up, o.forward, port.maxShipRadiusM or 0 }
    end
    return { type = base and base.type, fingerprint = base and base.fingerprint, hostSeed = base and base.hostSeed,
        pos = { p.x, p.y, p.z }, rot = { q.x, q.y, q.z, q.w }, ports = ports, scale = body:getScale() }
end

local function near(a, b, tolerance)
    return math.abs(a - b) <= tolerance * math.max(1, math.abs(a), math.abs(b))
end

-- Steps ----------------------------------------------------------------------------------------------------

---With `skipUnfit`, a hardpoint too small for its turret or off the hull, or a pair with such a half,
---is left out and the others are mounted; without it, discovery is an error.
function AsteroidBaseSaveTest:checkUnfitSockets()
    local Weapon = Enums.Weapon
    local function socket(id, side, x, y, footprint, pairId)
        return { socketId = id, pairId = pairId, side = side, zone = Weapon.MountZone.Mid,
            surfaceBand = Weapon.MountSurfaceBand.Top, mountSizeClass = Weapon.MountSizeClass.M,
            mountRole = Weapon.MountRole.Line, localPosition = Position(x, y, 0), surfaceNormal = Vec3f(0, 1, 0),
            footprintRadius = footprint, forwardClearance = 1 }
    end
    local port, starboard = Weapon.MountSide.Port, Weapon.MountSide.Starboard
    -- On a cube's top face, its side at y = 1.
    local options = { mirrorX = 0, enforceZoneSide = false, requireStructuralSockets = true, skipUnfit = true,
        mirrorTolerance = 0.003, socketTolerance = 0.003, minimumFootprintRadius = 0.1,
        structuralSockets = { socket("good", starboard, 0.5, 1, 0.2), socket("small", starboard, 0.2, 1, 0.01),
            socket("off", port, -0.2, 1.4, 0.2), socket("wing_" .. port, port, -0.7, 1, 0.2, "wing"),
            socket("wing_" .. starboard, starboard, 0.7, 1.4, 0.2, "wing"),
            socket("last", port, -0.5, 1, 0.2) } }
    local discovery = require('Modules.Constructs.Managers.Generators.HullMountDiscovery')
    local mesh = Mesh.Box(2)
    local ok, mounts = pcall(discovery.discover, discovery, mesh, 1, nil, options)
    local ids = {}
    for i, mount in ipairs(ok and mounts or {}) do ids[i] = mount.mountId end
    self:check(table.concat(ids, " ") == "good last", "unfit hardpoints are left out: %s",
        ok and table.concat(ids, " ") or tostring(mounts))
    options.skipUnfit = false
    self:check(not pcall(discovery.discover, discovery, mesh, 1, nil, options), "and are an error without skipUnfit")
end

---Spawns the den and the outpost in the ring, a ship in the den's cave, and checks the clearance.
function AsteroidBaseSaveTest:spawnBases()
    self:checkUnfitSockets()
    local start = bodyOf(self.playerShip):getPos()
    local rocks = fieldRocks()
    self:check(#rocks > 0, "the start system has field rocks (%d)", #rocks)
    if #rocks == 0 then return self:finish() end
    local denRock = rockAway(rocks, start, { start }, metres(AWAY_M))
    local outpostRock = denRock and rockAway(rocks, denRock.pos, { start, denRock.pos }, metres(AWAY_M))
    if not self:check(denRock and outpostRock, "rocks to build on far from the start") then return self:finish() end

    local marauders = leaderOf(Enums.FactionType.Marauders)
    local owner = leaderOf(Enums.FactionType.Marauders, true)
    local clock = TimeStamp.Now()
    self.den = SpawnerSystem:spawnStation({ kind = "Den", name = "Test Den", position = denRock.pos,
        owner = marauders or owner, seed = DEN_SEED, base = { type = "den" } })
    local denMs = clock:getElapsed() * 1000
    clock = TimeStamp.Now()
    self.outpost = SpawnerSystem:spawnStation({ kind = "Outpost", name = "Test Outpost", position = outpostRock.pos,
        owner = owner, seed = OUTPOST_SEED, base = { type = "miningOutpost" } })
    local outpostMs = clock:getElapsed() * 1000
    for _, s in ipairs({ { self.den, "den", denMs }, { self.outpost, "miningOutpost", outpostMs } }) do
        local base = s[1]:get(Constructs.AsteroidBase)
        if self:check(base ~= nil, "the %s is an asteroid base", s[2]) then
            local b = base.base
            Log.Info("AsteroidBaseSaveTest: %s built in %.0f ms (one frame, outside a task): %s rock %s (%.0f m), "
                .. "cave %s, %d ports, %d sockets, clearance %.0f m, stealth %.2f, fallbacks %s", s[2], s[3],
                b.host and b.host.archetype,
                tostring(base.fingerprint), b.hostRadiusM, tostring(b.fallbacks.cave), #b.ports, #b.sockets,
                base.clearanceRadius / metres(1), base.stealth, tostring(b.fallbacks.error or "none"))
            local entry = stationNamed(s[2] == "den" and "Test Den" or "Test Outpost")
            local battery = entry and entry.battery
            local turrets = battery and battery.mountCount or 0
            self:check(not SpawnerSystem.stationTurrets or turrets > 0, "the %s mounts turrets on its sockets (%d)",
                s[2], turrets)
            self:check(base.type == s[2], "its type is %s (%s)", s[2], tostring(base.type))
            self:check(#b.ports > 0, "the %s has ports (%d)", s[2], #b.ports)
            local inside = rocksWithin(s[1])
            self:check(#inside == 0, "no field rock within the %s's clearance (%d)", s[2], #inside)
            -- Its kit is drawn first, its rock second, worn as its look has it.
            local meshes = s[1]:get(Rendering.Render):getMeshes()
            self:check(b.kit.mesh == nil or meshes[1].mesh == b.kit.mesh, "the %s's kit is its first mesh", s[2])
            self:check(meshes[#meshes] == base.hostEntry, "and its rock its last")
            local wear = b.look and b.look.wear
            local state = s[1]:get(Rendering.Render).materialState
            self:check(not wear or (state and near(state[1], wear[1], 1e-9) and near(state[2], wear[2], 1e-9)),
                "the %s's kit is worn as its look has it (%s)", s[2],
                wear and string.format("%.2f, %.2f", wear[1], wear[2]) or "-")
            local shadowLods = s[1]:get(Rendering.Render):getShadowLods() or {}
            self:check(#shadowLods == #base.lods, "the %s casts its shadow by level", s[2])
        end
    end
    -- A ship that stays in the den's first berth in the cave, as one docked there would.
    local denBody = bodyOf(self.den)
    local berth
    for _, port in ipairs(self.den:get(Docking.DockingPorts):getPorts()) do
        if port.pathRadii and #port.pathRadii > 1 and not berth then berth = port end
    end
    berth = berth or self.den:get(Docking.DockingPorts):getPorts()[1]
    local at = radiiToWorld(denBody, berth.offsetRadii)
    self.trapped = SpawnerSystem:spawnAgent({ kind = "Hauler", name = "Test Trapped Hauler", position = at,
        economy = false, owner = owner })
    self.trappedInside = at:distance(denBody:getPos()) < self.den:get(Constructs.AsteroidBase).scale
    Log.Info("AsteroidBaseSaveTest: a hauler in the den's berth, %.0f m from its middle (rock %.0f m)",
        at:distance(denBody:getPos()) / metres(1), self.den:get(Constructs.AsteroidBase).scale / metres(1))
end

---The save's outpost turned into a version 1 recipe: no `base`, and the archetype's version 1.
function AsteroidBaseSaveTest:restoreSave(save)
    local entities = save.sections["ecs.entities"]
    local data = entities and entities.data
    local turned = false
    if data then
        for i, name in pairs(data.archetypes or {}) do
            local recipe = data.recipes[i]
            if name == "spawner.station" and recipe and recipe.base and recipe.base.type == "miningOutpost" then
                recipe.base, turned = nil, true
            end
        end
        data.archetypeVersions["spawner.station"] = 1
    end
    self:check(turned, "the outpost's recipe is made a version 1 recipe")
    Game.restoreSave(self, save)
    self.loaded = true
end

---Right after the load: the den is the saved one, the outpost a station that is no base.
function AsteroidBaseSaveTest:checkLoaded()
    local migrated = false
    for _, line in ipairs(self.lastLoad:reportLines()) do
        Log.Info("AsteroidBaseSaveTest: load: %s", line)
        if line:find("archetype.spawner.station v1 -> v2", 1, true) then migrated = true end
    end
    self:check(migrated, "the stations' version 1 recipes were migrated")
    local den, outpost = stationNamed("Test Den"), stationNamed("Test Outpost")
    if not self:check(den and outpost, "the den and the outpost loaded") then return self:finish() end
    self.den, self.outpost = den.entity, outpost.entity
    local before, after = self.saved.den, snapshotOf(self.den)
    self:check(after.type == before.type, "the den keeps its type (%s)", tostring(after.type))
    self:check(after.fingerprint == before.fingerprint and after.hostSeed == before.hostSeed,
        "and its rock (%s, seed %s)", tostring(after.fingerprint), tostring(after.hostSeed))
    local samePorts = #after.ports == #before.ports
    for i, p in ipairs(before.ports) do
        local q = after.ports[i]
        for k = 1, 4 do samePorts = samePorts and q ~= nil and near(p[k], q[k], 1e-6) end
    end
    self:check(samePorts, "and its %d ports (%d)", #before.ports, #after.ports)
    local samePlace = near(after.scale, before.scale, 1e-6)
    for k = 1, 3 do samePlace = samePlace and near(after.pos[k], before.pos[k], 1e-9) end
    for k = 1, 4 do samePlace = samePlace and math.abs(after.rot[k] - before.rot[k]) < 1e-5 end
    self:check(samePlace, "and its place, turn and size")
    self:check(#rocksWithin(self.den) == 0, "no field rock within the den's clearance after the load")
    self:check(self.outpost:get(Constructs.AsteroidBase) == nil, "the outpost of a version 1 recipe is no base")
    self:check(outpost.kind == "Outpost", "it is still an outpost (%s)", tostring(outpost.kind))
    local p = bodyOf(self.outpost):getPos()
    local q = self.saved.outpost.pos
    self:check(near(p.x, q[1], 1e-9) and near(p.y, q[2], 1e-9) and near(p.z, q[3], 1e-9), "where it was")
end

---A frame later: the ship in the den's cave loaded outside its rock.
function AsteroidBaseSaveTest:checkTrapped()
    local entry = agentNamed("Test Trapped Hauler")
    if not self:check(entry ~= nil, "the hauler in the den's cave loaded") then return end
    local base = self.den:get(Constructs.AsteroidBase)
    local dormant = entry.entity:get(require('Modules.Presence.Components').Dormant)
    local at = dormant and dormant.position or bodyOf(entry.entity):getPos()
    local d = at:distance(bodyOf(self.den):getPos())
    self:check(self.trappedInside, "the hauler was inside the den's rock when saved")
    self:check(d > base.scale, "it loaded outside the rock (%.0f m from its middle, rock %.0f m)", d / metres(1),
        base.scale / metres(1))
end

---The den is located only within its stealth's share of a station's range.
function AsteroidBaseSaveTest:checkDiscovery()
    Knowledge:begin("home", nil)
    DiscoverySystem:refresh()
    local den, outpost
    for _, thing in ipairs(DiscoverySystem.things) do
        if thing.entity and thing.entity.id == self.den.id then den = thing end
        if thing.entity and thing.entity.id == self.outpost.id then outpost = thing end
    end
    if not self:check(den and outpost, "the den and the outpost are things to discover") then return end
    local stealth = self.den:get(Constructs.AsteroidBase):getStealth()
    self:check(math.abs(den.size - stealth) < 1e-9 and outpost.size == 1,
        "the den's size is its stealth (%.2f), the outpost's 1", den.size)
    local _, locateDen = DiscoverySystem:rangesOf(den)
    local _, locateStation = DiscoverySystem:rangesOf(outpost)
    self:check(near(locateDen, locateStation * stealth, 1e-9), "the den is located %.2f as far as a station", stealth)
    local ship = bodyOf(self.playerShip)
    local Level = DiscoveryDefs.Level
    local function standOff(thing, d)
        local p = DiscoveryThings.positionOf(thing)
        ship:setPos(Position(p.x + d, p.y, p.z))
        DiscoverySystem:tick(self.playerShip, 0.1)
        return Knowledge:levelOf(thing.space, thing.key)
    end
    local between = (locateDen + locateStation) * 0.5
    self:check(standOff(den, between) < Level.Located, "the den is not located %.0f km off", between / metres(1000))
    self:check(standOff(outpost, between) >= Level.Located, "a station that is no base is, as far off")
    self:check(standOff(den, locateDen * 0.8) >= Level.Located, "the den is located %.0f km off",
        locateDen * 0.8 / metres(1000))
    Log.Info("AsteroidBaseSaveTest: locating ranges: den %.0f km, station %.0f km", locateDen / metres(1000),
        locateStation / metres(1000))
end

---A physics world of its own: `CONTACT_SHIPS` ship-sized spheres pressed against the den's rock, its
---collision at levels 2 (64^3) and 3 (43^3) and none; the mean, p99 and most of a step, in milliseconds.
function AsteroidBaseSaveTest:measureContacts()
    local base = self.den:get(Constructs.AsteroidBase)
    local b = base.base
    local tuning = Config.game.physics
    local scale = base.scale
    local function run(lod)
        local world = Physics.Create()
        world:setLengthUnit(tuning.lengthUnit)
        world:setContactNaturalFrequency(tuning.contactNaturalFrequency)
        if lod then
            local whole = Mesh.Create()
            whole:addMesh(AsteroidBaseGenerator:hostLods(b)[lod])
            if b.kit and b.kit.mesh then whole:addMesh(b.kit.mesh) end
            local rb = RigidBody.CreateTrimeshFromMesh(whole)
            rb:setKinematic(true)
            rb:setPos(Position(0, 0, 0))
            rb:setScale(scale)
            world:addRigidBody(rb)
        end
        local rng = RNG.Create(4242)
        local speed = metres(120)
        for _ = 1, CONTACT_SHIPS do
            local x, y, z = rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1)
            local l = math.max(1e-3, math.sqrt(x * x + y * y + z * z))
            x, y, z = x / l, y / l, z / l
            local r = scale * rng:getUniformRange(0.85, 1.25)
            local ship = RigidBody.CreateSphere()
            ship:setScale(metres(rng:getUniformRange(15, 60)))
            ship:setPos(Position(x * r, y * r, z * r))
            ship:setVelocity(Vec3f(-x * speed, -y * speed, -z * speed), Vec3f(0, 0, 0))
            world:addRigidBody(ship)
        end
        local times = {}
        for i = 1, CONTACT_STEPS do
            local clock = TimeStamp.Now()
            world:update(1 / 60)
            times[i] = clock:getElapsed() * 1000
        end
        local sum = 0
        for _, t in ipairs(times) do sum = sum + t end
        return sum / #times, quantile(times, 0.99), quantile(times, 1)
    end
    local results = {}
    for _, case in ipairs({ { nil, "no base" }, { 2, "64^3" }, { 3, "43^3" } }) do
        local mean, p99, most = run(case[1])
        results[case[2]] = mean
        Log.Info("AsteroidBaseSaveTest: contacts: %d ships, %s: a step mean %.2f ms, p99 %.2f ms, most %.2f ms",
            CONTACT_SHIPS, case[2], mean, p99, most)
    end
    self.contacts = results
end

---The player near the den with no traffic: the frame time to measure the traffic's against.
function AsteroidBaseSaveTest:measureQuiet()
    local frames = self.stepFrames
    if frames == 1 then
        self:place(1.5)
        self.quietMs = {}
    elseif frames > 30 then
        self.quietMs[#self.quietMs + 1] = self.lastFrameMs or 0
    end
    if frames >= 150 then
        local f = self.quietMs
        Log.Info("AsteroidBaseSaveTest: perf: no traffic, the player by the den, %d frames: frame p50 %.1f ms, "
            .. "p99 %.1f ms, most %.1f ms", #f, quantile(f, 0.5), quantile(f, 0.99), quantile(f, 1))
        self:startTraffic()
        self:go("traffic")
    end
end

---Traffic round the den: ships about it, some docking in its cave; the player near it.
function AsteroidBaseSaveTest:startTraffic()
    local body = bodyOf(self.den)
    local pos = body:getPos()
    local base = self.den:get(Constructs.AsteroidBase)
    local owner = leaderOf(Enums.FactionType.Marauders, true)
    local rng = RNG.Create(99)
    local kinds = { "Hauler", "Fighter", "Hauler", "Miner" }
    self.traffic = {}
    for i = 1, TRAFFIC do
        local x, y, z = rng:getUniformRange(-1, 1), rng:getUniformRange(-0.4, 0.4), rng:getUniformRange(-1, 1)
        local l = math.max(1e-3, math.sqrt(x * x + y * y + z * z))
        local r = base.clearanceRadius * rng:getUniformRange(1.1, 2.5)
        local ship = SpawnerSystem:spawnAgent({ kind = kinds[(i - 1) % #kinds + 1], owner = owner,
            position = Position(pos.x + x / l * r, pos.y + y / l * r, pos.z + z / l * r) })
        self.traffic[#self.traffic + 1] = ship
    end
    self:place(1.5)
    self.baseMs, self.frameMsList, self.docking = {}, {}, 0
end

---Puts the player's ship `away` of the den's rock radii from its middle, out along its mouth, facing it.
function AsteroidBaseSaveTest:place(away)
    local base = self.den:get(Constructs.AsteroidBase)
    local body = bodyOf(self.den)
    local pos, rot = body:getPos(), body:getRot()
    local axis = base.base.front and base.base.front.axis or { 0, 0, 1 }
    local a = rot:mulV(Vec3f(axis[1] + 0.35, axis[2] + 0.25, axis[3]))
    a = a:normalize()
    local d = base.scale * away
    local ship = bodyOf(self.playerShip)
    ship:setPos(Position(pos.x + a.x * d, pos.y + a.y * d, pos.z + a.z * d))
    ship:setRot(Quat.FromLookUp(Vec3f(-a.x, -a.y, -a.z), Vec3f(0, 1, 0)))
    ship:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

function AsteroidBaseSaveTest:measureTraffic()
    local frames = self.stepFrames
    if frames == 30 then
        -- Ships ask to dock in the den's cave: its lane, glides and clamps run. Each drops its captain's work
        -- first, as for a player's order: a captain goes on with its work while its ship docks.
        for _, ship in ipairs(self.traffic) do
            if self.docking < 6 and Registry:hasEntity(ship) and not ship:get(Docking.Docking) then
                local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
                if agent then AgentCommands:stopWork(ship, agent) end
                if DockingSystem:requestDock(ship, self.den) then self.docking = self.docking + 1 end
            end
        end
        Log.Info("AsteroidBaseSaveTest: %d ships asked to dock at the den", self.docking)
    end
    if frames > 60 then
        self.baseMs[#self.baseMs + 1] = AsteroidBaseSystem.frameMs
        self.frameMsList[#self.frameMsList + 1] = self.lastFrameMs or 0
    end
    if frames == 200 then
        self.nearLod = self.den:get(Constructs.AsteroidBase).lod
        self:shoot("den-near")
    elseif frames == 400 then
        self:place(30)
    elseif frames == 460 then
        self.farLod = self.den:get(Constructs.AsteroidBase).lod
        self:shoot("den-far")
    elseif frames == 470 then
        self:place(2.2)
    elseif frames >= PERF_FRAMES then
        local b, f = self.baseMs, self.frameMsList
        Log.Info("AsteroidBaseSaveTest: perf: %d ships about the den, %d asking to dock, %d frames: the bases' work "
            .. "p50 %.3f ms, p99 %.3f ms, most %.3f ms; frame p50 %.1f ms, p99 %.1f ms, most %.1f ms", #self.traffic,
            self.docking, #b,
            quantile(b, 0.5), quantile(b, 0.99), quantile(b, 1), quantile(f, 0.5), quantile(f, 0.99), quantile(f, 1))
        self:check(quantile(b, 1) < 1.0, "no frame has 1 ms of the bases' work (most %.3f ms)", quantile(b, 1))
        self:check(self.nearLod and self.farLod and self.farLod > self.nearLod,
            "the den's rock is coarser far off (%s) than near (%s)",
            tostring(self.farLod), tostring(self.nearLod))
        self:go("destroy")
    end
end

---The den destroyed: it dies on its kit, and its hulk stays, dark.
function AsteroidBaseSaveTest:destroyDen()
    local frames = self.stepFrames
    local base = self.den:get(Constructs.AsteroidBase)
    if frames == 1 then
        self.den:get(CoreComponents.Health):setCurrentHealth(0)
    elseif frames > 1 and not self.dyingSeen then
        local dying = self.den:get(Salvage.Dying)
        if dying then
            self.dyingSeen = true
            local kit = base.base.kit.mesh
            local meshes = self.den:get(Rendering.Render):getMeshes()
            self:check(kit and meshes[1].mesh == kit and dying.sites and #dying.sites > 0,
                "the den dies on its kit's plates (%d sites)", dying.sites and #dying.sites or 0)
            -- Its last seconds are the station's; the test goes on to its final blast.
            dying.blastAt = SimClock:now()
        end
    elseif self.dyingSeen and not self.burntAt and self.den:get(Salvage.Burnt) then
        self.burntAt = frames
    elseif self.burntAt and frames == self.burntAt + 5 then
        self:check(Registry:hasEntity(self.den) and bodyOf(self.den) ~= nil, "the den's hulk stays, its body with it")
        local meshes = self.den:get(Rendering.Render):getMeshes()
        self:check(meshes[#meshes] == base.hostEntry, "its rock is still drawn")
        self:check(base.dark, "its lights are out")
        local lit = 0
        for _, light in ipairs(base.lights) do
            local point = Registry:hasEntity(light) and light:get(Rendering.PointLight)
            if point and point:isEnabled() then lit = lit + 1 end
        end
        self:check(lit == 0, "none of its own lights is lit (%d of %d)", lit, #base.lights)
        self:check(self.den:get(Docking.DockingPorts) == nil, "nothing docks at it")
        self:place(2.2)
    elseif self.burntAt and frames == self.burntAt + 90 then
        self:shoot("den-hulk")
    elseif self.burntAt and frames == self.burntAt + 95 then
        self:go("slices")
    end
end

---Watches the scheduler while a task builds a base: the base's own time each frame, and the longest
---stretches of it between two checkpoints (or the task's start and a checkpoint, or the last one and its end),
---with where each began and ended. Other tasks' checkpoints are not counted.
function AsteroidBaseSaveTest:watchScheduler()
    local probe = {}
    local checkpoint, nextFrame, run = FrameScheduler.checkpoint, FrameScheduler.nextFrame, FrameScheduler.run
    -- Where the build stood: the line calling the checkpoint, or its caller's when that is a helper
    -- that only checkpoints (`AsteroidBaseGenerator`'s `pause`, `HullBuilder`'s `checkpoint`); and the
    -- function it stood in.
    local function where(level)
        local info = debug.getinfo(level, "Sln")
        if info and (info.name == "pause" or info.name == "checkpoint") then
            level = level + 1
            info = debug.getinfo(level, "Sln")
        end
        if not info then return "?" end
        return string.format("%s:%d", info.short_src:match("[^/]*$"), info.currentline), info.name
    end
    -- Keeps `list` the `n` longest { ms, from, to }, longest first.
    local function keep(list, n, entry)
        if #list < n or entry[1] > list[#list][1] then
            list[#list + 1] = entry
            table.sort(list, function(a, b) return a[1] > b[1] end)
            list[n + 1] = nil
        end
    end
    local function stretch(to, fn)
        if not probe.since then return end
        local ms = probe.since:getElapsed() * 1000
        probe.frameMs = probe.frameMs + ms
        -- A stretch ending in the rock's meshing (`AsteroidProcMesh`): some slices of a volume or a band of an
        -- occlusion sent to the GPU, or a look at what is on its way.
        if to:find("AsteroidProcMesh", 1, true) then
            probe.rock = math.max(probe.rock, ms)
            -- Its stretches in all, and those past a 60 Hz frame (each a frame drawn that late).
            probe.rockSum = probe.rockSum + ms
            if ms > 1000 / 60 then probe.rockLong = probe.rockLong + 1 end
        elseif to:find("GenUtil", 1, true) then
            -- A look at an occlusion job (`GenUtil.ComputeAO`): its threads bake, the frame only stores.
            probe.ao = math.max(probe.ao, ms)
        elseif fn == "trimeshOf" then
            -- A trimesh (the rays' in `AsteroidBaseGenerator`, the body's in `AsteroidBaseConstruct`): one
            -- engine call.
            probe.body = math.max(probe.body, ms)
        else
            probe.longest = math.max(probe.longest, ms)
            keep(probe.rest, 5, { ms, probe.at, to })
            if ms > SLICE_WARN_MS then probe.over[#probe.over + 1] = { ms, probe.at, to } end
        end
        keep(probe.top, 3, { ms, probe.at, to })
        probe.since = nil
    end
    probe.start = function()
        probe.since, probe.at = TimeStamp.Now(), "start"
    end
    probe.stop = function()
        stretch("end")
    end
    -- A checkpoint, or a wait for the next frame (an occlusion job's steps), ends a stretch.
    local function watched(yield)
        return function(fs)
            if not probe.task or coroutine.running() ~= probe.task.co then return yield(fs) end
            local here, fn = where(3)
            stretch(here, fn)
            yield(fs)
            probe.since, probe.at = TimeStamp.Now(), here
        end
    end
    FrameScheduler.checkpoint, FrameScheduler.nextFrame = watched(checkpoint), watched(nextFrame)
    FrameScheduler.run = function(fs)
        probe.frameMs = 0
        run(fs)
        if probe.frameMs > 0 then
            probe.frames, probe.sum = probe.frames + 1, probe.sum + probe.frameMs
            probe.frameMax = math.max(probe.frameMax, probe.frameMs)
        end
    end
    self.probe = probe
end

function AsteroidBaseSaveTest:unwatchScheduler()
    FrameScheduler.checkpoint, FrameScheduler.nextFrame, FrameScheduler.run = nil, nil, nil
    self.probe = nil
end

---Builds `TASK_BASES` one after another, each in a task of its own, and checks no stretch of one runs
---longer than `SLICE_FAIL_MS`; warns of each longer than `SLICE_WARN_MS`.
function AsteroidBaseSaveTest:measureSlices()
    if self.stepFrames == 1 then
        self:watchScheduler()
        self.sliceIndex, self.sliceWorst, self.rockWorst, self.aoWorst, self.bodyWorst = 0, 0, 0, 0, 0
    end
    local probe = self.probe
    if probe.task and not probe.task:isDone() then return end
    if probe.task then
        local spec = TASK_BASES[self.sliceIndex]
        local station = probe.task:getResult()
        local base = station and Registry:hasEntity(station) and station:get(Constructs.AsteroidBase)
        self:check(base ~= nil and base.type == spec.type, "a %s built in a task (seed %d): %s", spec.type, spec.seed,
            tostring(probe.task:getError() or "built"))
        local longest = {}
        for _, t in ipairs(probe.top) do longest[#longest + 1] = string.format("%.1f ms %s -> %s", t[1], t[2], t[3]) end
        for _, t in ipairs(probe.rest) do
            longest[#longest + 1] = string.format("rest %.1f ms %s -> %s", t[1], t[2], t[3])
        end
        Log.Info("AsteroidBaseSaveTest: slices: %s seed %d (%s rock, %s cave): %d frames, %.0f ms in all over %.0f ms; "
            .. "most a frame %.1f ms; the rock's meshing %.0f ms, %d of its stretches past a 60 Hz frame; "
            .. "longest stretch of the rock's meshing %.1f ms, of an occlusion step %.1f ms, "
            .. "of a trimesh %.1f ms, of the rest %.1f ms; longest: %s",
            spec.type, spec.seed, base and base.base.host and base.base.host.archetype or "?", base and base.base.cave
            and base.base.cave.mode or "?", probe.frames, probe.sum, probe.wall:getElapsed() * 1000, probe.frameMax,
            probe.rockSum, probe.rockLong, probe.rock, probe.ao, probe.body, probe.longest, table.concat(longest, "; "))
        for _, t in ipairs(probe.over) do
            Log.Warn("AsteroidBaseSaveTest: slices: %s seed %d: a stretch of %.1f ms (past %d ms), %s -> %s",
                spec.type, spec.seed, t[1], SLICE_WARN_MS, t[2], t[3])
        end
        self.sliceWorst = math.max(self.sliceWorst, probe.longest)
        self.rockWorst = math.max(self.rockWorst, probe.rock)
        self.aoWorst = math.max(self.aoWorst, probe.ao)
        self.bodyWorst = math.max(self.bodyWorst, probe.body)
    end
    self.sliceIndex = self.sliceIndex + 1
    local spec = TASK_BASES[self.sliceIndex]
    if not spec then
        self:unwatchScheduler()
        self:check(self.sliceWorst <= SLICE_FAIL_MS,
            "no stretch of a base's build but its engine calls runs past a 60 Hz frame (longest %.1f ms)",
            self.sliceWorst)
        self:check(self.rockWorst <= SLICE_FAIL_MS, "nor does one of its rock's meshing (longest %.1f ms)",
            self.rockWorst)
        Log.Info("AsteroidBaseSaveTest: slices: the longest stretch of an occlusion step %.1f ms, of a trimesh %.1f ms "
            .. "(engine calls)", self.aoWorst, self.bodyWorst)
        return self:finish()
    end
    local start = bodyOf(self.playerShip):getPos()
    local at = Position(start.x + metres(400e3) * self.sliceIndex, start.y + metres(300e3), start.z)
    local owner = leaderOf(Enums.FactionType.Marauders) or leaderOf(Enums.FactionType.Marauders, true)
    probe.frames, probe.sum, probe.frameMax, probe.longest, probe.rock, probe.top, probe.rest = 0, 0, 0, 0, 0, {}, {}
    probe.ao, probe.body, probe.rockSum, probe.rockLong, probe.over = 0, 0, 0, 0, {}
    probe.frameMs, probe.wall = 0, TimeStamp.Now()
    probe.task = FrameScheduler:spawn("asteroid base", function()
        probe.start()
        local station = SpawnerSystem:spawnStation({ kind = spec.kind, position = at, owner = owner, seed = spec.seed,
            base = { type = spec.type } })
        probe.stop()
        return station
    end)
end

-- The frame loop -------------------------------------------------------------------------------------------

function AsteroidBaseSaveTest:onPostSim(data)
    Game.onPostSim(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    self.stepFrames = (self.stepFrames or 0) + 1
    -- Six bases built a slice a frame take longer than any other step.
    if self.stepFrames > (self.step == "slices" and STEP_FRAMES * 8 or STEP_FRAMES) then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "start"
    if step == "start" then
        if self.stepFrames < 3 then return end
        self:spawnBases()
        if not self.done then self:go("settle") end
    elseif step == "settle" then
        -- The bases' clearances and the hauler in the cave settle into the scene before the save.
        if self.stepFrames >= 30 then
            self.saved = { den = snapshotOf(self.den), outpost = snapshotOf(self.outpost) }
            self:go("save")
        end
    elseif step == "loaded" then
        if self.stepFrames == 1 then self:checkLoaded()
        elseif self.stepFrames == 3 then self:checkTrapped()
        elseif self.stepFrames == 5 then
            self:checkDiscovery()
            self:measureContacts()
            self:go("quiet")
        end
    elseif step == "quiet" then
        self:measureQuiet()
    elseif step == "traffic" then
        self:measureTraffic()
    elseif step == "destroy" then
        self:destroyDen()
    elseif step == "slices" then
        self:measureSlices()
    end
end

---Saves and loads the way the menus do, through the frame loop.
function AsteroidBaseSaveTest:onInput(data)
    local now = Engine:getTime()
    self.lastFrameMs = self.lastFrame and (now - self.lastFrame) * 1000 or 0
    self.lastFrame = now
    Game.onInput(self, data)
    if self.done then return end
    if self.step == "save" and not self.saving then
        self.saving = true
        self:check(self:saveGame(SLOT, { name = "AsteroidBaseSaveTest" }), "the game starts saving")
    elseif self.step == "save" and self.saving and not self.saveJob and not self.loading then
        self.loading = true
        self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    elseif self.step == "save" and self.loading and not self.loadJob then
        if not self:check(self.loaded == true, "the save loaded: %s", tostring(self.loadError)) then
            return self:finish()
        end
        self:go("loaded")
    end
end

return AsteroidBaseSaveTest
