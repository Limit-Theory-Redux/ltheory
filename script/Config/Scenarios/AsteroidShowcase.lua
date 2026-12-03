-- Asteroid Showcase: procedural asteroids (AsteroidProcMesh) next to the legacy
-- ones, to look at and tune. A grid beyond the player's ship: one row per
-- archetype (rubble pile, contact binary, elongated, cratered, shard, metallic)
-- and the legacy row on top, one column per seed, all at the same size. B rolls
-- new seeds; on the numpad, 6 and 4 fly close to the next and previous rock, 5
-- goes back to the grid, Enter toggles a small belt around the grid (procedural,
-- or legacy under LTHEORY_ASTEROIDS=legacy).
--
-- Scripted views (captures): LTHEORY_ASTEROID_VIEW=grid|close|belt,
-- LTHEORY_ASTEROID_FOCUS=<row>,<col> (1-based, row 1 is legacy) for close,
-- LTHEORY_ASTEROID_SEED=<n> the first column's seed, LTHEORY_ASTEROID_LABELS=0 hides labels,
-- LTHEORY_ASTEROID_ORBIT=<yaw>,<pitch> (radians) the orbit camera's angles,
-- LTHEORY_ASTEROID_PROFILE=<name> the belt's field profile (Config.gen.asteroidProfiles),
-- LTHEORY_ASTEROID_GRID=0 leaves the grid out (a belt alone).

local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities = require("Modules.CelestialObjects.Entities")
local RenderComp = require("Modules.Rendering.Components").Render
local Materials = require("Shared.Registries.Materials")
local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidBeltRenderer = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
local AsteroidSpinSystem = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local GenerateLegacyMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidMesh")
local Helpers = require("Config.Scenarios.Helpers")
local Rulesets = require("Config.Gen.Rulesets")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

local DISTANCE = 14.0  -- the grid's centre from the player's ship (game units, 1 = 10 km)
local RADIUS = 0.5     -- every rock's radius in the grid
local SPACING = 1.6    -- between rock centres
local COLUMNS = 6
-- The size class each column's procedural rock is rolled at
local COLUMN_CLASS = { "small", "small", "medium", "medium", "large", "large" }

local function envNumbers(name)
    local v = os.getenv(name)
    if not v then return nil end
    local out = {}
    for n in v:gmatch("[-%d%.]+") do out[#out + 1] = tonumber(n) end
    return out
end

local function clear(game)
    local data = game.scenarioData
    for _, e in ipairs(data.entities or {}) do
        if e:isValid() then game:removeSceneEntity(e) end
    end
    data.entities = {}
    data.rocks = {}
    data.belt = nil
end

-- One rock of the grid: a scene entity with its mesh and material
local function addRock(game, pos, rot, lodMesh, material, label, info)
    local data = game.scenarioData
    local entity = CelestialEntities.Asteroid(info.seed or 1)
    local t = entity:get(PhysicsComponents.Transform)
    t:setPos(pos)
    t:setRot(rot)
    t:setScale(RADIUS)
    entity:remove(RenderComp)
    entity:add(RenderComp({ { mesh = lodMesh:get(0), material = material } }))
    -- The renderer places a mesh by its rigid body: a kinematic sphere
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setPos(pos)
    rb:setRot(rot)
    rb:setScale(RADIUS)
    entity:add(PhysicsComponents.RigidBody()):setRigidBody(rb)
    -- Turning on an axis of its own (AsteroidSpinSystem); LTHEORY_ASTEROID_SPIN=0 holds it still
    if os.getenv("LTHEORY_ASTEROID_SPIN") ~= "0" then
        local x, y, z, rate = AsteroidSpinSystem.spinOf(info.seed or 1, 2.0)
        entity:add(CelestialComponents.Spin(rot, Vec3f(x, y, z), rate))
    end
    game:addSceneEntity(entity, { label = data.labels and label or nil, addBody = true })
    data.entities[#data.entities + 1] = entity
    info.entity = entity
    data.rocks[#data.rocks + 1] = info
    return entity
end

local function buildGrid(game)
    local data = game.scenarioData
    local center = data.anchor:get(PhysicsComponents.Transform):getPos()
    -- The grid faces the camera's start direction (see viewAngles)
    local cy, sy = math.cos(data.yaw), math.sin(data.yaw)
    local cp, sp = math.cos(data.pitch), math.sin(data.pitch)
    local nx, ny, nz = cp * sy, sp, cp * cy
    local rl = math.sqrt(nz * nz + nx * nx)
    local rx, rz = nz / rl, -nx / rl                    -- right = up x n
    local ux, uy, uz = ny * rz, nz * rx - nx * rz, -ny * rx -- up = n x right
    local rows = { "legacy" }
    for _, a in ipairs(AsteroidProcMesh.ARCHETYPES) do rows[#rows + 1] = a end
    local width = (COLUMNS - 1) * SPACING
    local height = (#rows - 1) * SPACING
    local totalMs, legacyMs, procCount = 0, 0, 0

    for r, kind in ipairs(rows) do
        for col = 1, COLUMNS do
            local seed = data.seed + col * 7919 + r * 104729
            local gx = -width * 0.5 + (col - 1) * SPACING
            local gy = height * 0.5 - (r - 1) * SPACING
            local pos = Position(center.x + rx * gx + ux * gy, center.y + uy * gy, center.z + rz * gx + uz * gy)
            -- The same tilt for a column, so the shapes compare at one angle
            local rot = Quat.FromAxisAngle(Vec3f(0.3, 1, 0.2):normalize(), col * 0.9)
            if kind == "legacy" then
                local lodMesh
                if data.benchLegacy and col == 1 then
                    local t0 = TimeStamp.Now()
                    lodMesh = GenerateLegacyMesh(seed)
                    legacyMs = t0:getElapsedMs()
                else
                    lodMesh = AsteroidMeshPool:get(col)
                end
                addRock(game, pos, rot, lodMesh, Materials.Asteroid:instance(),
                    string.format("legacy #%d", col), { seed = seed, row = r, col = col })
            else
                local spec = AsteroidProcMesh.roll(seed, { archetype = kind, sizeClass = COLUMN_CLASS[col] })
                local ok, lodMesh, stats = pcall(AsteroidProcMesh.generate, spec)
                local material
                if ok then
                    totalMs = totalMs + stats.ms
                    procCount = procCount + 1
                    material = Materials.AsteroidProc:instance()
                    AsteroidProcMesh.writeSurface(material:params(), spec)
                    material:commit()
                    Log.Info("AsteroidShowcase: [%d,%d] seed %d %s, %d verts, %.0f ms", r, col, seed,
                        AsteroidProcMesh.describe(spec), stats.verts, stats.ms)
                else
                    Log.Warn("AsteroidShowcase: [%d,%d] generation failed (%s), showing legacy", r, col, tostring(lodMesh))
                    lodMesh = AsteroidMeshPool:getFromSeed(seed)
                    material = Materials.Asteroid:instance()
                end
                addRock(game, pos, rot, lodMesh, material,
                    string.format("%s %s %s", kind, spec.composition, spec.sizeClass:sub(1, 1)),
                    { seed = seed, row = r, col = col, spec = spec })
            end
        end
    end
    Log.Info("AsteroidShowcase: %d procedural rocks, %.0f ms (%.0f ms each)%s", procCount, totalMs,
        procCount > 0 and totalMs / procCount or 0,
        data.benchLegacy and string.format("; one legacy rock %.0f ms", legacyMs) or "")
    data.gridSize = math.max(width, height) + 2 * RADIUS
end

-- A small belt through the grid's plane: the procedural pool (or the legacy mesh)
-- drawn by the belt renderer, as in a system's belt
local function buildBelt(game)
    local data = game.scenarioData
    local center = data.anchor:get(PhysicsComponents.Transform):getPos()
    local orbitRadius, width = 60.0, 14.0
    local beltEntity = CelestialEntities.AsteroidBelt(data.seed + 99)
    -- The belt's ring passes through the grid's centre
    beltEntity:get(PhysicsComponents.Transform):setPos(Position(center.x - orbitRadius, center.y, center.z))
    -- LTHEORY_ASTEROID_PROFILE names a field profile (Config.gen.asteroidProfiles)
    local profile = AsteroidMeshPool.profile(os.getenv("LTHEORY_ASTEROID_PROFILE"))
    local style = AsteroidMeshPool.styleFor("belt")
    local meshes = style == "procedural" and AsteroidMeshPool:beltSet(profile, data.seed)
        or AsteroidMeshPool:getFromSeed(data.seed)
    local asteroids = AsteroidBeltRenderer.generateBeltAsteroids({
        orbitRadius = orbitRadius, width = width, count = 6000, inclination = 0,
        seed = data.seed, minScale = 0.03, maxScale = 1.2, sizePower = profile.sizes.power,
    })
    -- Keep the grid itself clear
    for _, a in ipairs(asteroids) do
        local dx, dz = a.px - orbitRadius, a.pz
        if dx * dx + dz * dz < (data.gridSize * 0.7) ^ 2 and math.abs(a.py) < data.gridSize then
            a.py = a.py + (a.py >= 0 and 1 or -1) * data.gridSize
        end
    end
    -- Ore along it, from the profile's mix or the default one
    require("Modules.CelestialObjects.Systems.AsteroidOre").assignBelt(asteroids, nil, data.seed, profile.ore)
    beltEntity:add(CelestialComponents.AsteroidBeltData(asteroids, orbitRadius, width, meshes))
    local renderCmp = beltEntity:get(RenderComp)
    if not renderCmp then
        renderCmp = RenderComp()
        beltEntity:add(renderCmp)
    end
    renderCmp:setRenderFn(AsteroidBeltRenderer.createRenderFn(asteroids, meshes))
    renderCmp:setVisible(true)
    game:addSceneEntity(beltEntity)
    data.entities[#data.entities + 1] = beltEntity
    data.belt = beltEntity
    Log.Info("AsteroidShowcase: belt of %d rocks (%s, profile %s)", #asteroids, style, profile.name or "?")
end

local function applyOrbit(game)
    local o = envNumbers("LTHEORY_ASTEROID_ORBIT")
    if o and #o >= 2 then game.player:setOrbitAngles(o[1], o[2]) end
end

local function focusGrid(game)
    local data = game.scenarioData
    data.focus = 0
    game:setOrbitFocus(data.anchor, {
        distance = data.gridSize * 1.05, minDistance = RADIUS * 2, maxDistance = data.gridSize * 8, zoomRatio = 0.15,
    })
    game.player:setOrbitAngles(data.yaw, data.pitch)
    applyOrbit(game)
end

local function focusRock(game, index)
    local data = game.scenarioData
    local rock = data.rocks[index]
    if not rock then return end
    data.focus = index
    game:setOrbitFocus(rock.entity, {
        distance = RADIUS * 2.6, minDistance = RADIUS * 1.1, maxDistance = RADIUS * 40, zoomRatio = 0.15,
    })
    -- Close up the light grazes the rock a little more, so its relief shows
    game.player:setOrbitAngles(data.yaw + 0.7, data.pitch)
    applyOrbit(game)
end

local function build(game)
    local data = game.scenarioData
    clear(game)
    if os.getenv("LTHEORY_ASTEROID_GRID") == "0" then
        data.gridSize = 6
    else
        buildGrid(game)
    end
    local view = os.getenv("LTHEORY_ASTEROID_VIEW") or "grid"
    if view == "belt" or data.showBelt then
        data.showBelt = true
        buildBelt(game)
    end
    local f = envNumbers("LTHEORY_ASTEROID_FOCUS")
    if view == "close" and f and #f >= 2 then
        focusRock(game, (f[1] - 1) * COLUMNS + f[2])
    else
        focusGrid(game)
    end
end

return {
    name = "Asteroid Showcase",
    description = "Procedural asteroids by archetype next to the legacy ones; B rolls new seeds.",
    -- One star and a planet (with a ring a third of the time): clear space to
    -- look at the rocks in, and a ring to see the pool in use
    ruleset = Rulesets.PlanetShowcase,
    stations = false,

    setup = function(game)
        local data = game.scenarioData
        -- The view the grid faces: from the lit side, as setOrbitFocus starts it
        local sun = CameraManager:getStarDir()
        data.yaw, data.pitch = math.atan2(sun.x, sun.z) + 0.5, 0.25
        data.seed = tonumber(os.getenv("LTHEORY_ASTEROID_SEED")) or 1
        data.labels = os.getenv("LTHEORY_ASTEROID_LABELS") ~= "0"
        data.benchLegacy = os.getenv("LTHEORY_ASTEROID_BENCH") == "1"
        data.entities, data.rocks = {}, {}

        local anchor = Registry:createEntity()
        Registry:add(anchor, PhysicsComponents.Transform())
        anchor:get(PhysicsComponents.Transform):setPos(Helpers.outward(game, DISTANCE))
        game:addSceneEntity(anchor)
        data.anchor = anchor

        AsteroidMeshPool:init(8, 42)
        build(game)
    end,

    regenerate = function(game)
        local data = game.scenarioData
        data.seed = data.seed + 1
        build(game)
    end,

    onInput = function(game, dt)
        local data = game.scenarioData
        if Input:isPressed(Button.KeyboardNumpad6) then
            focusRock(game, (data.focus or 0) % #data.rocks + 1)
        elseif Input:isPressed(Button.KeyboardNumpad4) then
            focusRock(game, ((data.focus or 1) - 2) % #data.rocks + 1)
        elseif Input:isPressed(Button.KeyboardNumpad5) then
            focusGrid(game)
        elseif Input:isPressed(Button.KeyboardNumpadEnter) then
            data.showBelt = not data.showBelt
            if data.showBelt then
                buildBelt(game)
            elseif data.belt then
                game:removeSceneEntity(data.belt)
                data.belt = nil
            end
        end
    end,

    controls = {
        { keys = "B", action = "New seeds" },
        { keys = "Numpad 6 4", action = "Fly close to the next / previous rock" },
        { keys = "Numpad 5", action = "Back to the grid" },
        { keys = "Numpad Enter", action = "Belt on / off" },
    },

    overlayLines = function(game)
        local data = game.scenarioData
        local rock = data.focus and data.focus > 0 and data.rocks[data.focus]
        local line
        if rock and rock.spec then
            line = string.format("seed %d: %s", rock.seed, AsteroidProcMesh.describe(rock.spec))
        elseif rock then
            line = string.format("seed %d: legacy", rock.seed)
        else
            line = string.format("seeds from %d   rows: legacy, %s", data.seed, table.concat(AsteroidProcMesh.ARCHETYPES, ", "))
        end
        return {
            "Asteroid Showcase",
            line,
            "B: new seeds    Numpad: 6 4 next / previous rock    5 grid    Enter belt    Wheel: zoom",
        }
    end,

    teardown = function(game)
        clear(game)
    end,
}
