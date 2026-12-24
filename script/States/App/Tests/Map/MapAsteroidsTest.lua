-- The single rocks of belts and rings on the map, and the autopilot's flight to one (doc/script/map.md,
-- "Asteroids, assets and layers"), in a running game: a planet with a ring that goes round its star, and a
-- belt round the star, with what the player knows at a game's start. Works the map with the mouse and the
-- keys (the test answers the game's `Input` reads for them) and checks that
--   1. no single rock shows while the whole ring does, and closing in on the ring brings them, the view
--      going along with the ring; a rock is hovered, clicked, flown to with F;
--   2. a rock far from the ship is no entity, however near the map's view is; the autopilot (N) flies there,
--      the rock becomes an entity on the way and is the target under the same name, and the ship comes to
--      rest beside it while its planet moves on;
--   3. the target is the rock's data again when its entity goes, and the entity when it comes back;
--   4. a rock mined empty is flown to like any other; a rock cleared from its field ends the flight and the
--      selection;
--   5. the same flight to a rock of the star's belt;
--   6. a wreck and a drifting canister show, are selected and flown to; a signal's site's wreck does not
--      show before the signal is located;
--   7. at every zoom over both fields (100,000 rocks in the belt) the rocks looked at and drawn stay within
--      `MapView.ROCKS_LOOKED`; logs the time it takes.
-- Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/release/ltr Map/MapAsteroidsTest
--   LTHEORY_ASTEROID_SHOTS   a folder: the ring at three zooms, a selected rock (in each view) and the ship beside it

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local Economy = require('Modules.Economy.Components')
local RenderingComponents = require('Modules.Rendering.Components')
local CameraManager = require('Modules.Cameras.Managers.CameraManager')
local Entity = require('Core.ECS.Entity')
local AsteroidFieldSystem = require('Modules.CelestialObjects.Systems.AsteroidFieldSystem')
local AutoPilotSystem = require('Modules.Constructs.Systems.AutoPilotSystem')
local MiningEffectsSystem = require('Modules.Economy.Systems.MiningEffectsSystem')
local MapView = require('Modules.Map.MapView')
local Game = require('States.App.LTheoryRedux')

---@class MapAsteroidsTest: LimitTheoryRedux
local MapAsteroidsTest = Subclass("MapAsteroidsTest", Game)

local SHOTS = os.getenv('LTHEORY_ASTEROID_SHOTS')
local OPEN_FRAMES, SETTLE_FRAMES = 120, 40
-- Frames any one step may take, and seconds a flight may, before they count as failed.
local STEP_LIMIT, FLIGHT_S = 1200, 100
-- How far off a rock the ship starts, game units (10 km each): well past where rocks are entities (5).
local FAR = 60

-- The scenario with its bodies moving, and a belt round the star.
local function copy(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return setmetatable(out, getmetatable(t))
end
local scenario = copy(Scenarios.find("SinglePlanetWithBelt"))
scenario.orbits = true
scenario.knowledge = "home"
scenario.ruleset = copy(scenario.ruleset)
scenario.ruleset.asteroidBelts = copy(scenario.ruleset.asteroidBelts)
scenario.ruleset.asteroidBelts.count = { type = Enums.Gen.Rule.Fixed, value = 1 }
scenario.ruleset.asteroidBelts.aspects = copy(scenario.ruleset.asteroidBelts.aspects)
scenario.ruleset.asteroidBelts.aspects.orbitRadius = { type = Enums.Gen.Rule.Fixed, value = 1.5 }
MapAsteroidsTest.autostartScenario = scenario
MapAsteroidsTest.autostartSeed = 7

-- The test's keys and buttons, down for one frame; the wheel's steps this frame; the cursor.
local tapped, wheel = {}, 0
local cursor = { x = 640, y = 360 }
local RealInput = Input

local function forward(real)
    return setmetatable({}, { __index = function(_, k)
        local v = real[k]
        if type(v) == 'function' or type(v) == 'cdata' then
            return function(_, ...) return v(real, ...) end
        end
        return v
    end })
end

local FakeInput = forward(RealInput)
function FakeInput:getValue(button)
    if button == Button.MouseScrollY then return wheel end
    return tapped[button] and 1 or 0
end
function FakeInput:isDown(button) return tapped[button] or false end
function FakeInput:isPressed(button) return tapped[button] or false end
local FakeMouse = nil
function FakeInput:mouse()
    if not FakeMouse then
        FakeMouse = forward(RealInput:mouse())
        function FakeMouse:position() return cursor end
        function FakeMouse:delta() return { x = 0, y = 0 } end
    end
    return FakeMouse
end

---Runs `fn` with the test's `Input` (the engine's own calls need the real one).
local function withInput(fn, ...)
    Input = FakeInput
    local ok, err = pcall(fn, ...)
    Input = RealInput
    if not ok then error(err, 0) end
end

-- What is under the cursor is picked as the map prepares its frame.
local prepare = MapView.prepare
function MapView:prepare(dt) withInput(prepare, self, dt) end

function MapAsteroidsTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function MapAsteroidsTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("MapAsteroidsTest: saved %s", path)
end

function MapAsteroidsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("MapAsteroidsTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("MapAsteroidsTest: FAILED: " .. what, ...)
    end
    return ok
end

function MapAsteroidsTest:finish()
    Log.Info("MapAsteroidsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

local function bodyOf(entity)
    local rb = entity and entity:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody()
end

local function shotOf(self, name)
    if SHOTS then self.shot = string.format("%s/%s.png", SHOTS, name) end
end

---The ring's field and the star's belt's.
local function fieldsOf()
    local ring, belt
    for field in Registry:view(CelestialComponents.AsteroidBeltData) do
        if AsteroidFieldSystem.carrierOf(field) then ring = field else belt = field end
    end
    return ring, belt
end

---The rock of a field that is nearest `size`, and how far the ship is from the nearest of its rocks.
local function rockOfSize(field, ship, size)
    local best, bestOff, nearest = nil, math.huge, math.huge
    for i, a in ipairs(field:get(CelestialComponents.AsteroidBeltData):getAsteroidData()) do
        local off = math.abs(a.scale - size)
        if off < bestOff and not a.cleared then best, bestOff = i, off end
        nearest = math.min(nearest, AsteroidFieldSystem.rockPosition(field, i):distance(ship))
    end
    return best, nearest
end

---Puts the ship `off` from a rock, along +x, with no speed but what its gravity well carries it with (a
---ring's planet goes round its star at thousands of units a second).
local function putShip(self, field, index, off)
    local p, body = AsteroidFieldSystem.rockPosition(field, index), bodyOf(self.playerShip)
    body:setPos(Position(p.x + off, p.y, p.z))
    local well = self.playerShip:get(PhysicsComponents.GravityWell)
    local vx, vy, vz = 0, 0, 0
    if well then vx, vy, vz = well:getCarriedVelocity() end
    body:setVelocity(Vec3f(vx, vy, vz), Vec3f(0, 0, 0))
end

---Looks at a rock's place from `dist` away (game units), going along with its field, nothing selected.
local function look(map, field, index, dist)
    map:select(nil)
    local p = AsteroidFieldSystem.rockPosition(field, index)
    local x, y, z = map:toMap(p)
    map.camera:set(x, y, z, dist * map.sysScale)
    map:letGo()
    map:followEntry(map:fieldPoint(field, p.x, p.y, p.z))
end

---Where a rock was drawn this frame, or nil.
local function drawn(map, index)
    local r = map.rocks
    for i = 1, r.count do
        if r.index[i] == index then return r.sx[i], r.sy[i], r.alpha[i] end
    end
end

---Whether a mesh is one of a rock's own (at any level of detail).
local function isMeshOf(field, index, mesh)
    for _, m in ipairs(AsteroidFieldSystem.rockShape(field, index) or {}) do
        if m == mesh then return true end
    end
    return false
end

---How far to the front of the scene's camera the middle of a rock's group lies (the cosine; 1 straight
---ahead). Below -0.3 the scene leaves the whole group out, the rock in front of the camera with it (#1147).
local function groupAhead(field, index)
    local data = field:get(CelestialComponents.AsteroidBeltData)
    local rocks, set = data:getAsteroidData(), data:getLodMesh()
    local function groupOf(a) return math.floor((math.atan2(a.pz, a.px) + math.pi) / (math.pi / 16)) end
    local function variantOf(a) return set:pick(a.rotSeed, a.scale, a.ore).index end
    local group, variant = groupOf(rocks[index]), variantOf(rocks[index])
    local n, x, y, z = 0, 0, 0, 0
    for _, a in ipairs(rocks) do
        if not a.cleared and groupOf(a) == group and variantOf(a) == variant then
            n, x, y, z = n + 1, x + a.px, y + a.py, z + a.pz
        end
    end
    local ox, oy, oz = AsteroidFieldSystem.originOf(field)
    local eye, f = CameraManager:getEye(), CameraManager:getForward()
    x, y, z = ox + x / n - eye.x, oy + y / n - eye.y, oz + z / n - eye.z
    return (x * f.x + y * f.y + z * f.z) / math.sqrt(x * x + y * y + z * z)
end

---How many rocks of a field are in view, of all it has, and how many of them the map does not show. (Not
---counting those about as far off the focus as rocks are drawn, where they fade out.)
local function rocksMissing(map, field)
    local shown, cam = {}, map.camera
    for i = 1, map.rocks.count do shown[map.rocks.index[i]] = true end
    local inView, missing = 0, 0
    for i, a in ipairs(field:get(CelestialComponents.AsteroidBeltData):getAsteroidData()) do
        local f, x, y, z = cam.focus, math.huge, math.huge, math.huge
        if not a.cleared then x, y, z = map:toMap(AsteroidFieldSystem.rockPosition(field, i)) end
        if (x - f[1]) ^ 2 + (y - f[2]) ^ 2 + (z - f[3]) ^ 2 < (cam.dist * 1.4) ^ 2 then
            local sx, sy = cam:project(x, y, z)
            if sx and sx > 1 and sx < cam.w - 1 and sy > 1 and sy < cam.h - 1 then
                inView = inView + 1
                if not shown[i] then missing = missing + 1 end
            end
        end
    end
    return inView, missing
end

local steps = {}
local function add(step) steps[#steps + 1] = step end

local function settle()
    local since = 0
    add(function(self, n)
        if n == 1 then since = 0 end
        if self:map().camera:flying() then since = n end
        return n - since >= SETTLE_FRAMES
    end)
end

---Selects the rock `self.index` of `self.field` with a click, from a view close by it.
local function clickRock(what)
    add(function(self)
        local a = AsteroidFieldSystem.rockOf(self.field, self.index)
        look(self:map(), self.field, self.index, math.max(a.scale * 12, 0.5))
        cursor = { x = 5, y = 5 }
        return true
    end)
    settle()
    add(function(self, n)
        local map = self:map()
        if n == 1 then
            local x, y, alpha = drawn(map, self.index)
            if not self:check(x ~= nil and alpha > 0.3, "%s: the rock shows close by", what) then return self:finish() end
            cursor = { x = x, y = y }
        elseif n == 6 then
            local e = map.hovered and map.hovered.entry
            self:check(e ~= nil and e.index == self.index, "%s: it is under the cursor (%s)", what, e and e.label or "nothing")
            tapped[Button.MouseLeft] = true
        elseif n == 12 then
            local e = map.selected and map.selected.entry
            if not self:check(e ~= nil and e.index == self.index and e.field.id == self.field.id,
                    "%s: a click selects it (%s)", what, e and e.label or "nothing") then
                return self:finish()
            end
            self:check(e.label == AsteroidFieldSystem.rockName(self.index) and map.follow == e, "%s: named, and followed", what)
            for _, line in ipairs(map:rockLines(e)) do
                self:check(line[1] ~= "Ore", "%s: its ore, not prospected, is not told", what)
            end
            return true
        end
    end)
end

---Flies to the selected rock with N and waits for the ship to come to rest beside it.
local function flyThere(what, spawnsLater)
    add(function(self, n)
        local map, ship = self:map(), bodyOf(self.playerShip)
        local rock = AsteroidFieldSystem.rockOf(self.field, self.index)
        local entity = AsteroidFieldSystem:rockEntity(self.field, self.index)
        if n == 1 then
            -- Far enough out for the ship, its way and the rock in one view.
            if spawnsLater then map.camera.distTarget = FAR * 2.2 * map.sysScale end
            self.flightLimit = true
            self.flightAt = Engine:getTime()
            self.carrier = AsteroidFieldSystem.carrierOf(self.field)
            self.carrierFrom = self.carrier and bodyOf(self.carrier):getPos()
            if spawnsLater then
                self:check(entity == nil, "%s: the map's view near it makes it no entity", what)
            else
                self:check(entity ~= nil, "%s: it is an entity, the ship is near it", what)
            end
            self:check(map:pilotAction() == "engage", "%s: the autopilot can fly to it", what)
            tapped[Button.KeyboardN] = true
            return
        elseif n == 4 then
            if not self:check(AutoPilotSystem:isActive(self.playerShip), "%s: N engages the autopilot", what) then return self:finish() end
            self:check(AutoPilotSystem:getTargetName(self.playerShip) == AsteroidFieldSystem.rockName(self.index),
                "%s: its target is %s", what, AutoPilotSystem:getTargetName(self.playerShip))
            self:check(map:pilotAction() == "cancel", "%s: N again would cancel", what)
        end
        if n < 4 then return end
        if spawnsLater and self.carrier and n == 60 then shotOf(self, "rock-autopilot") end
        local ap = self.playerShip:get(ConstructComponents.AutoPilot)
        if ap:isActive() then
            local target = ap:getTargetEntity()
            self.sawEntity = self.sawEntity or (target ~= nil and entity ~= nil and target.id == entity.id)
            if (target == nil) ~= (entity == nil) then self.mismatch = true end
            if Engine:getTime() - self.flightAt > FLIGHT_S then
                local p = AsteroidFieldSystem.rockPosition(self.field, self.index)
                self:check(false, "%s: arrives in %d s (%.2f units off)", what, FLIGHT_S, ship:getPos():distance(p))
                return self:finish()
            end
            return
        end
        self.arrivedAt = self.arrivedAt or n
        -- A rock comes into being within a second or so of the ship being near.
        if n < self.arrivedAt + 90 then return end
        self.arrivedAt, self.flightLimit = nil, nil
        local p = AsteroidFieldSystem.rockPosition(self.field, self.index)
        local gap = ship:getPos():distance(p) - rock.scale
        self:check(gap > 0 and gap < rock.scale * 0.6 + 0.05, "%s: the ship is beside it (%.3f units off its surface, radius %.3f, %.0f s)",
            what, gap, rock.scale, Engine:getTime() - self.flightAt)
        if not self:check(entity ~= nil, "%s: the rock is an entity now", what) then return self:finish() end
        local fr = entity:get(CelestialComponents.FieldRock)
        self:check(fr:getIndex() == self.index and fr:getField().id == self.field.id, "%s: that same rock", what)
        local drawnAs = entity:get(RenderingComponents.Render):getMeshes()[1].mesh
        self:check(isMeshOf(self.field, self.index, drawnAs), "%s: with the mesh the map shows", what)
        -- As the sensors and the labels in space list it.
        local listed
        for _, item in ipairs(AsteroidFieldSystem:getSpawnedEntities()) do
            if item.entity.id == entity.id then listed = item end
        end
        self:check(listed ~= nil and listed.label == map.selected.entry.label, "%s: under the name it was picked by (%s)", what,
            listed and listed.label or "none")
        local at, size = bodyOf(entity):getPos(), bodyOf(entity):getScale()
        self:check(at:distance(p) < 0.01, "%s: where the map has it (%.4f units off)", what, at:distance(p))
        -- A rock mined out is drawn a little smaller, whatever its field's data says.
        local yield, left = entity:get(Economy.Yield), entity:get(Economy.Quantity)
        local share = yield and yield:getMaxQuantity() > 0 and left:getQuantity() / yield:getMaxQuantity() or 1
        local least = MiningEffectsSystem.minRockScale
        local expected = rock.scale * (least + (1 - least) * share)
        self:check(math.abs(size - expected) < rock.scale * 0.01, "%s: as large as what is left of it makes it (%.3f of %.3f, with %.2f of its ore left)",
            what, size, rock.scale, share)
        self:check(not self.mismatch, "%s: the target was the entity whenever there was one", what)
        self.mismatch = nil
        self.restFrom, self.letGoAt = nil, Engine:getTime()
        if self.carrier then
            local moved = bodyOf(self.carrier):getPos():distance(self.carrierFrom)
            self:check(moved > 1, "%s: its planet moved %.1f units meanwhile", what, moved)
        end
        return true
    end)
    add(function(self, n)
        -- The ship coasts in once the autopilot has let go: measured over half a second or so at a time.
        if n % 30 ~= 0 then return end
        local r, ship = self.restFrom, bodyOf(self.playerShip):getPos()
        local p = AsteroidFieldSystem.rockPosition(self.field, self.index)
        self.restFrom = { ship = ship, rock = p, at = Engine:getTime() }
        if not r then return end
        local dx, dy, dz = (ship.x - p.x) - (r.ship.x - r.rock.x), (ship.y - p.y) - (r.ship.y - r.rock.y), (ship.z - p.z) - (r.ship.z - r.rock.z)
        local drift = math.sqrt(dx * dx + dy * dy + dz * dz) / (Engine:getTime() - r.at)
        local waited = Engine:getTime() - self.letGoAt
        if drift >= 0.001 and waited < 60 then return end
        local gap = ship:distance(p) - AsteroidFieldSystem.rockOf(self.field, self.index).scale
        self:check(drift < 0.001 and gap > 0, "%s: at rest beside it after %.0f s (%.5f units a second, %.3f units off its surface)", what,
            waited, drift, gap)
        self.letGoAt = nil
        return true
    end)
end

-- 1. The ring at three zooms.
add(function(self, n)
    if n == 1 then
        self:setMapMode(2)
        self.ring, self.belt = fieldsOf()
        if not self:check(self.ring ~= nil and self.belt ~= nil, "the system has a ring and a belt") then return self:finish() end
        self.field = self.ring
        local nearest
        self.index, nearest = rockOfSize(self.ring, bodyOf(self.playerShip):getPos(), 1)
        if not self:check(self.index ~= nil, "a rock of the ring to fly to (the ship starts %.1f units from the nearest)", nearest) then
            return self:finish()
        end
        putShip(self, self.ring, self.index, FAR)
        self.entitiesBefore = #AsteroidFieldSystem:getSpawnedEntities()
        return
    end
    if n < 5 then return end
    local map = self:map()
    self:check(#map.rockFields == 2, "the map knows the ring and the belt (%d)", #map.rockFields)
    self.R = self.ring:get(CelestialComponents.AsteroidBeltData):getOrbitRadius()
    local planet = AsteroidFieldSystem.carrierOf(self.ring)
    for _, e in ipairs(map.entries) do
        if e.entity.id == planet.id then
            map:followEntry(e)
            map.camera.dist, map.camera.distTarget = self.R * 3 * map.sysScale, self.R * 3 * map.sysScale
        end
    end
    return true
end)
settle()
add(function(self)
    self:check(self:map().rocks.count == 0, "no single rock while the whole ring shows (%d)", self:map().rocks.count)
    shotOf(self, "ring-far")
    return true
end)
for i, zoom in ipairs({ { 0.12, "ring-near" }, { 0.02, "ring-close" } }) do
    add(function(self)
        look(self:map(), self.ring, self.index, self.R * zoom[1])
        cursor = { x = 5, y = 5 }
        return true
    end)
    settle()
    add(function(self)
        local map = self:map()
        local r = map.rocks
        self:check(r.count > 50, "zoom %d: %d rocks show, %d looked at", i, r.count, r.looked)
        -- The largest first: none left out is larger than every one shown, in the bucket in the middle.
        local data = self.ring:get(CelestialComponents.AsteroidBeltData):getAsteroidData()
        local sum, all = 0, 0
        for k = 1, r.count do sum = sum + data[r.index[k]].scale end
        for _, a in ipairs(data) do all = all + a.scale end
        self:check(sum / math.max(r.count, 1) >= all / #data * 0.95, "zoom %d: the large ones first (mean radius %.3f, the ring's %.3f)", i,
            sum / math.max(r.count, 1), all / #data)
        if i == 2 then
            local inView, missing = rocksMissing(map, self.ring)
            self:check(inView > 0 and missing == 0, "zoom %d: of %d rocks in view %d are not shown", i, inView, missing)
        end
        shotOf(self, zoom[2])
        return true
    end)
end
-- The wheel over the ring closes on it, and the view goes along with it.
add(function(self, n)
    local map = self:map()
    if n == 1 then
        look(map, self.ring, self.index, self.R * 0.3)
        cursor = { x = map.camera.w * 0.55, y = map.camera.h * 0.45 }
    elseif n > 5 and n <= 45 then
        -- Let go only as the wheel starts: the planet carries the ring on at once.
        if n == 8 then map:letGo() end
        if n % 4 == 0 then wheel = 1 end
    elseif n == 120 then
        self:check(map.follow ~= nil and map.follow.field ~= nil and map.follow.field.id == self.ring.id,
            "the wheel over the ring goes along with it")
        local inView, missing = rocksMissing(map, self.ring)
        self:check(inView > 0 and missing == 0, "and brings its rocks: of %d in view %d are not shown", inView, missing)
        self.held = map:bandUnder(cursor.x, cursor.y)
    elseif n == 180 then
        local x, y = map:worldToScreen(self.held.where())
        local off = x and math.sqrt((x - cursor.x) ^ 2 + (y - cursor.y) ^ 2) or math.huge
        self:check(off < 4, "the ring stays under the cursor as its planet moves (%.2f px)", off)
        self:check(#AsteroidFieldSystem:getSpawnedEntities() <= math.max(self.entitiesBefore, 100),
            "the map made no entities of them")
        return true
    end
end)

-- 2. A rock far from the ship.
clickRock("far rock")
-- Selected, among the ring's other rocks.
add(function(self)
    local map = self:map()
    map.camera.distTarget = 45 * map.sysScale
    return true
end)
settle()
add(function(self)
    shotOf(self, "rock-panel")
    return true
end)
add(function(self, n)
    if n == 2 then tapped[Button.KeyboardF] = true end
    return n > 10 and not self:map().camera:flying()
end)
settle()
add(function(self)
    local map, e = self:map(), self:map().selected.entry
    local x, y, depth = map.camera:project(map:toMap(map.posOf(e)))
    local px = map.camera:pixels(e.radius * map.sysScale, depth)
    self:check(math.abs(x - map.camera.w / 2) < 3 and math.abs(y - map.camera.h / 2) < 3 and px > 40,
        "F brings the rock to the middle, %.0f px in radius", px)
    -- As a hologram it is the very mesh the game draws for it, not a stand-in.
    local mesh = map.mapRenderer.rocks.count > 0 and map.mapRenderer.rocks.list[1].mesh
    self:check(mesh and isMeshOf(self.field, self.index, mesh), "it is drawn as its real mesh")
    shotOf(self, "rock-selected")
    return true
end)
-- The same view over the rendered scene, where the scene draws the rock.
for i, name in ipairs({ "rock-selected-overlay", "rock-selected-rendered" }) do
    add(function(self, n)
        if n == 1 then self:map():setView(i + 1) end
        if n < 60 then return end
        Log.Info("MapAsteroidsTest: %s: the middle of its group is at %.2f of the view's direction (left out below -0.3)",
            name, groupAhead(self.field, self.index))
        shotOf(self, name)
        return true
    end)
end
add(function(self, n)
    if n == 1 then self:map():setView(1) end
    return n > 5
end)
flyThere("far rock", true)
add(function(self)
    self:check(self.sawEntity, "far rock: the real asteroid became the target on the way")
    shotOf(self, "rock-arrived")
    return true
end)

-- 3. The entity goes as the ship is carried off, and comes back; the target stays the same rock.
add(function(self, n)
    local ap = self.playerShip:get(ConstructComponents.AutoPilot)
    if n == 1 then
        putShip(self, self.field, self.index, 4)
        tapped[Button.KeyboardN] = true
    elseif n == 5 then
        self:check(ap:isActive() and ap:getTargetEntity() ~= nil, "near it, the target is the entity")
        putShip(self, self.field, self.index, 40)
    elseif n > 5 and not self.wasGone then
        if not ap:isActive() then
            self:check(false, "the flight goes on without the entity")
            return self:finish()
        end
        self.wasGone = ap:getTargetEntity() == nil
        if self.wasGone then
            self:check(AutoPilotSystem:getTargetPosition(self.playerShip) ~= nil
                and AutoPilotSystem:getTargetName(self.playerShip) == AsteroidFieldSystem.rockName(self.index),
                "the entity gone, the target is still the rock")
            putShip(self, self.field, self.index, 4)
        end
    elseif self.wasGone and (ap:getTargetEntity() ~= nil or not ap:isActive()) then
        self:check(ap:isActive() and ap:getTargetEntity() ~= nil, "back near it, the target is the entity again")
        AutoPilotSystem:disengage(self.playerShip)
        return true
    end
end)

-- 4. A rock near the ship, mined empty; then cleared.
add(function(self)
    putShip(self, self.field, self.index, 3)
    return true
end)
settle()
add(function(self, n)
    local entity = AsteroidFieldSystem:rockEntity(self.field, self.index)
    if not entity then return end
    entity:get(Economy.Quantity):setQuantity(0)
    return true
end)
clickRock("near rock, mined empty")
flyThere("near rock, mined empty", false)
add(function(self, n)
    local map, ap = self:map(), self.playerShip:get(ConstructComponents.AutoPilot)
    if n == 1 then
        putShip(self, self.field, self.index, 40)
        tapped[Button.KeyboardN] = true
    elseif n == 5 then
        self:check(ap:isActive() and map.selected ~= nil, "on the way to a rock to be cleared")
        AsteroidFieldSystem:clearSphere(self.field, AsteroidFieldSystem.rockPosition(self.field, self.index), 1e-4, true)
        self:check(AsteroidFieldSystem.rockOf(self.field, self.index) == nil, "it is cleared from its field")
    elseif n == 12 then
        self:check(not ap:isActive(), "its flight ends")
        self:check(map.selected == nil, "it is no longer selected")
        self:check(map.follow == nil, "nor followed")
        return true
    end
end)

-- 5. The star's belt.
add(function(self)
    self.field, self.sawEntity = self.belt, nil
    local data = self.belt:get(CelestialComponents.AsteroidBeltData)
    self:check(data:getCount() == 100000, "the belt has %d rocks", data:getCount())
    self.index = math.floor(data:getCount() / 3)
    putShip(self, self.field, self.index, FAR)
    return true
end)
settle()
clickRock("belt rock")
flyThere("belt rock", true)

-- 6. A wreck and a canister.
add(function(self, n)
    local map = self:map()
    if n == 1 then
        local WreckSystem = require('Modules.Salvage.Systems.WreckSystem')
        local CanisterSystem = require('Modules.Salvage.Systems.CanisterSystem')
        local Items = require('Shared.Registries.Items')
        local p = bodyOf(self.playerShip):getPos()
        local function wreck(name, dx)
            return WreckSystem:wreck({ kind = "Hauler", seed = 7, name = name, position = Position(p.x + dx, p.y + 5, p.z), velocity = Vec3d(0, 0, 0) })
        end
        self.wreck, self.secret = wreck("Old Bess", 25), wreck("Nobody", 30)
        self.canister = CanisterSystem:place({ position = Position(p.x, p.y + 5, p.z + 10), cargo = { [Items.RawMaterials.IronOre.id] = 5 } })
        -- One that is a piece of a signal's site, the signal not found.
        local Sites = require('Modules.Sites.Components')
        local signal = Entity.Create("Signal")
        self.secret:add(Sites.SitePiece("test:1", 1))
        local sites = require('Modules.Sites.Systems.SiteSystem').sites
        sites["test:1"] = { signal = signal }
        map:scanBodies()
        sites["test:1"] = nil
        local seen = {}
        for _, e in ipairs(map.entries) do seen[e.entity.id] = e end
        self:check(seen[self.wreck.id] ~= nil and seen[self.wreck.id].kind == "wreck", "a wreck near the ship shows")
        self:check(seen[self.canister.id] ~= nil and seen[self.canister.id].kind == "cargo", "and a drifting canister")
        self:check(seen[self.secret.id] == nil, "a wreck of a signal not found does not")
        map:select({ entry = seen[self.canister.id] })
        self:check(map:pilotAction() == "engage" and map:pilotTarget().id == self.canister.id, "the canister can be flown to")
        map:select({ entry = seen[self.wreck.id] })
        map:flyTo(map.selected)
        cursor = { x = map.camera.w / 2, y = map.camera.h / 2 }
        return true
    end
end)
settle()
-- Drawn in the middle, and picked there by the mouse; then with the ship and the canister in view.
add(function(self)
    local map = self:map()
    for _, e in ipairs(map.entries) do
        if e.entity.id == self.wreck.id then
            local x, y = map.camera:project(e.mx, e.my, e.mz)
            local off = x and math.sqrt((x - map.camera.w / 2) ^ 2 + (y - map.camera.h / 2) ^ 2) or math.huge
            self:check(off < 2 and e.shown > 0.5, "the view flies to the wreck, drawn in the middle (%.2f px off)", off)
        end
    end
    local hov = map.hovered and map.hovered.entry
    self:check(hov ~= nil and hov.entity.id == self.wreck.id, "it is under the cursor there (%s)", hov and hov.label or "nothing")
    cursor = { x = 5, y = 5 }
    map.camera.distTarget = 45 * map.sysScale
    return true
end)
settle()
add(function(self, n)
    local map = self:map()
    if n == 1 then
        self:check(map:pilotAction() == "engage", "the wreck can be flown to")
        shotOf(self, "wreck")
        return
    elseif n == 5 then
        tapped[Button.KeyboardN] = true
        self.flightAt, self.flightLimit = Engine:getTime(), true
    elseif n > 10 then
        local active = AutoPilotSystem:isActive(self.playerShip)
        if n == 11 then self:check(active, "N flies to the wreck") end
        if active and Engine:getTime() - self.flightAt < FLIGHT_S then return end
        local at = require('Shared.Query.QueryKinds').positionOf(self.wreck)
        local d = bodyOf(self.playerShip):getPos():distance(at)
        self:check(not active and d < 0.4, "the ship arrives beside the wreck (%.3f units, %.0f s)", d, Engine:getTime() - self.flightAt)
        self.flightLimit = nil
        return true
    end
end)

-- 7. The limit, at every zoom over both fields.
add(function(self, n)
    local map = self:map()
    local zooms = 40
    if n == 1 then
        self.mostLooked, self.mostDrawn, self.slowest, self.sumMs, self.views = 0, 0, 0, 0, 0
        -- What writing the rocks takes, their meshes among them (`MapView:writeRocks`), and drawing those.
        self.mostMeshes, self.writes = 0, { sum = 0, most = 0, count = 0 }
        local ms, w, write, draw = 0, self.writes, map.writeRocks, map.mapRenderer.drawRocks
        map.writeRocks = function(...)
            local at = Engine:getTime()
            write(...)
            ms = (Engine:getTime() - at) * 1000
        end
        map.mapRenderer.drawRocks = function(...)
            local at = Engine:getTime()
            draw(...)
            ms = ms + (Engine:getTime() - at) * 1000
            w.sum, w.most, w.count, ms = w.sum + ms, math.max(w.most, ms), w.count + 1, 0
        end
        cursor = { x = 5, y = 5 }
    end
    -- A few frames at each: its buckets are put in order as they come into view.
    if n % 8 == 1 then
        local i = math.floor(n / 8)
        if i >= zooms * 2 then
            self:check(self.mostLooked <= MapView.ROCKS_LOOKED, "at most %d rocks looked at (limit %d)", self.mostLooked, MapView.ROCKS_LOOKED)
            self:check(self.mostDrawn <= self.mostLooked and self.mostDrawn > 100, "at most %d drawn", self.mostDrawn)
            Log.Info("MapAsteroidsTest: finding the rocks takes %.3f ms on average, %.3f ms at most (%d views)",
                self.sumMs / self.views, self.slowest, self.views)
            self:check(self.mostMeshes > 0 and self.mostMeshes <= 32, "at most %d of them as meshes", self.mostMeshes)
            Log.Info("MapAsteroidsTest: writing them and drawing the meshes takes %.3f ms a frame on average, %.3f ms at most (%d frames)",
                self.writes.sum / self.writes.count, self.writes.most, self.writes.count)
            self:finish()
            return true
        end
        local field = i < zooms and self.ring or self.belt
        local R = field:get(CelestialComponents.AsteroidBeltData):getOrbitRadius()
        look(map, field, 5, R * 2 * 0.75 ^ (i % zooms))
    end
    local at = Engine:getTime()
    map:findRocks(1)
    local ms = (Engine:getTime() - at) * 1000
    self.slowest, self.sumMs, self.views = math.max(self.slowest, ms), self.sumMs + ms, self.views + 1
    self.mostLooked = math.max(self.mostLooked, map.rocks.looked)
    self.mostDrawn = math.max(self.mostDrawn, map.rocks.count)
    self.mostMeshes = math.max(self.mostMeshes, map.mapRenderer.rocks.count)
end)

function MapAsteroidsTest:onInput(data)
    withInput(Game.onInput, self, data)
    tapped, wheel = {}, 0
    if self.done or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames < OPEN_FRAMES then return end
    self.step = self.step or 1
    self.stepFrames = (self.stepFrames or 0) + 1
    if self.stepFrames > STEP_LIMIT and not (self.flightLimit or self.letGoAt) then
        self:check(false, "step %d finished in time", self.step)
        return self:finish()
    end
    local step = steps[self.step]
    if step and step(self, self.stepFrames) then self.step, self.stepFrames = self.step + 1, 0 end
end

return MapAsteroidsTest
