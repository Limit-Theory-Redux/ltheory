local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CoreComponents = require("Modules.Core.Components")
local Celestial = require("Modules.CelestialObjects.Components")
local Colonies = require("Modules.Colonies.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local SimClock = require("Shared.Helpers.SimClock")
local Economy = require("Modules.Economy.Components")
local Recipes = require("Shared.Definitions.RecipeDefs")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
local PlanetLook = require("Modules.CelestialObjects.PlanetLook")
local Settlements = require("Modules.Colonies.Settlements")
local CityLights = require("Modules.Colonies.CityLights")

---The colonies' orbital ports (doc/script/colonies.md): a colony station is its planet's port, the
---station ships dock at for the people below, and it is tied to the surface where it can be seen.
---Over a world with ground the port sits in a low orbit over the equator, inside any ring (a ring's
---inner edge is at least 1.7 planet radii out), and a space elevator runs from it down to an anchor on
---the ground, climbers riding up and down its rails. A giant has no ground to anchor in: there the
---port stays where its station was planned, and shuttles fly lanes between it and the surface.
---
---Everything here is drawn from the port and its planet, never saved: a loaded or revisited system's
---ports are tied again when their stations are there (`onPreSim`).
---@class ColonyPortSystem
---@overload fun(self: ColonyPortSystem): ColonyPortSystem class internal
---@overload fun(): ColonyPortSystem class external
local ColonyPortSystem = Class("ColonyPortSystem", function(self)
    ---Station id -> its tie to the surface
    ---@type table<integer, table>
    self.links = {}
    -- The spawner's station count when the ports were last looked for.
    self.seen = 0
    ---Planet id -> the survey of its land its settlements wait for (`light`)
    ---@type table<integer, table>
    self.surveys = {}
    ---Planet id -> its settlements, as placed (`Settlements.plan`)
    ---@type table<integer, SettlementRecord[]>
    self.settlements = {}
    ---Planet id -> the highways between its settlements (`Settlements.roads`)
    ---@type table<integer, SettlementRoad[]>
    self.roads = {}
    ---Planet id -> its settlements' light maps, made on workers (`CityLights.plan`)
    ---@type table<integer, CityLightsPlan>
    self.lights = {}
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

-- The station kind that is a colony's port.
ColonyPortSystem.PORT_KIND = "Colony"
-- A port with an elevator orbits this many planet radii from the planet's centre; a port further
-- than `ELEVATOR_RADII` is tied by shuttles, and none further than `LINK_RADII` is a planet's.
ColonyPortSystem.PORT_RADII = 1.35
local ELEVATOR_RADII, LINK_RADII = 1.6, 6
-- Planet types without ground to anchor an elevator in.
local GIANTS = { [Enums.Gen.PlanetTypes.GasGiant] = true, [Enums.Gen.PlanetTypes.IceGiant] = true }
-- How well people live on each planet type, 0..1: the order a system's worlds (a history's colonies)
-- take its planets in, the best first. A giant's people live in floating habitats.
local T = Enums.Gen.PlanetTypes
local LIVABLE = { [T.Terran] = 1, [T.Ocean] = 0.85, [T.Rocky] = 0.7, [T.Desert] = 0.55, [T.Icy] = 0.4,
    [T.Barren] = 0.3, [T.Toxic] = 0.25, [T.Lava] = 0.15, [T.IceGiant] = 0.1, [T.GasGiant] = 0.1 }
-- The elevator, in metres: its cable's width, its two rails' and how far out they run, the bands
-- round it every so far, its anchor's half-width, and its climbers' size, number and speed.
local CABLE_M, RAIL_M, RAIL_OUT_M = 90, 30, 140
local BAND_EVERY_M, BAND_M = 25e3, 220
local ANCHOR_M = 1600
local CLIMBER_M, CLIMBERS, CLIMBER_MS = 160, 8, 220
-- The shuttles: their size (half its length), number and speed, and how far round the planet their
-- landing sites spread (a share of its radius).
local SHUTTLE_M, SHUTTLES, SHUTTLE_MS, SPREAD = 40, 6, 1400, 0.25

local cubeMesh

---@return Mesh A box from -1 to 1 on every axis (two vertices along each edge: at one, a face is a point)
local function cube()
    cubeMesh = cubeMesh or Mesh.Box(2)
    return cubeMesh
end

---@param m number Metres
---@return number Game units
local function units(m)
    return ScaleConfig:toGameUnits(m, "starSystem")
end

---A box of half-extents `hx`, `hy`, `hz` centred on `x`, `y`, `z`, added to `mesh`.
local function addBox(mesh, hx, hy, hz, x, y, z)
    -- A copy (`Mesh:clone` would share the cube's data, and scale it for every box).
    local box = Mesh.Create()
    box:addMesh(cube())
    box:scale(hx, hy, hz)
    box:translate(x, y, z)
    mesh:addMesh(box)
end

---Sets the occlusion the hull shader reads (the first texture coordinate, `uvx`; `HullMaterials`) of
---every vertex: a box's own texture coordinates would shade it in patches.
---@param mesh Mesh
---@param value number 0..1
local function shade(mesh, value)
    for i = 0, mesh:getVertexCount() - 1 do
        mesh:getVertex(i).uvx = value
    end
end

---@param entity Entity
---@return Position|nil, number|nil centre, radius
local function bodyOf(entity)
    local rbc = entity and entity:get(Physics.RigidBody)
    local rb = rbc and rbc:getRigidBody()
    if rb then return rb:getPos(), rb:getBoundingRadius() end
    local t = entity and entity:get(Physics.Transform)
    if t then return t:getPos(), t:getScale() end
    return nil, nil
end

---Whether a colony port over `planet` is tied to it by an elevator: a world with ground.
---@param planet Entity
---@return boolean
function ColonyPortSystem.elevatorFor(planet)
    local t = planet and planet:get(CoreComponents.Type)
    local kind = t and t:getSubtype()
    return planet ~= nil and not GIANTS[kind]
end

---Where a colony's port is placed (a layout place, `EconomyPlanner`): over a planet it can have an
---elevator on, in a low orbit over the equator at the planned angle, unless its colony is an outpost
---(too small for an elevator: shuttles serve it); elsewhere as planned.
---@param place LayoutStation
---@param planet Entity|nil
---@return LayoutStation
function ColonyPortSystem.portPlace(place, planet)
    if not ColonyPortSystem.elevatorFor(planet) then return place end
    if place.colony and place.colony.size == "outpost" then return place end
    local out = {}
    for k, v in pairs(place) do out[k] = v end
    out.radii, out.heightRadii = ColonyPortSystem.PORT_RADII, 0
    return out
end

---The planet a colony on the system's `world` lives on: the planets ranked by how well people live on
---their type, the best first (ties by orbit), the worlds past the planets' count round again.
---@param planets Entity[] By orbit, nearest the star first
---@param world integer 1 the most habitable
---@return integer index In `planets`
function ColonyPortSystem.planetForWorld(planets, world)
    local ranked = {}
    for i, planet in ipairs(planets) do
        local t = planet:get(CoreComponents.Type)
        ranked[i] = { i, LIVABLE[t and t:getSubtype()] or 0.2 }
    end
    table.sort(ranked, function(a, b)
        if a[2] ~= b[2] then return a[2] > b[2] end
        return a[1] < b[1]
    end)
    local pick = ranked[(world - 1) % math.max(#ranked, 1) + 1]
    return pick and pick[1] or 1
end

---Gives a port its colony (`LayoutColony`), and its market what the colony asks for: a city's port
---runs a second colony line (twice the steel and energy, and the income), an outpost's none of the
---colony's sidelines (no wiring).
---@param station Entity
---@param colony LayoutColony
function ColonyPortSystem:settle(station, colony)
    if not station or not colony then return end
    station:add(Colonies.Colony(colony.world, colony.people, colony.size, colony.founded))
    local link = self.links[station.id]
    if link then self:light(link.planet) end
    local production = station:get(Economy.Production)
    if not production then return end
    if colony.size == "city" then
        production:addRecipe(Recipes.Colony)
    elseif colony.size == "outpost" then
        for i = #production.lines, 1, -1 do
            if production.lines[i].recipe == Recipes.ColonyWiring then table.remove(production.lines, i) end
        end
    end
end

local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII" }

---A port's name after its planet: the planet's own name, else the system's with the planet's number
---by its orbit ("Zyzound II Highport"); a second port at a planet "... Highport B". Nil when neither
---the planet nor the system has a name.
---@param planet Entity|nil
---@param index integer|nil The planet's number by its orbit, nearest the star first
---@return string|nil
function ColonyPortSystem:portName(planet, index)
    local c = planet and planet:get(NameComponent)
    local name = c and c:getName()
    if not name or name == "" or name:find("Entity$") or name == "Planet" then
        local last = require("Modules.History.Managers.Genesis").last
        local system = last and last.taken and last.taken.system
        if not system or not system.name or not index then return nil end
        name = string.format("%s %s", system.name, ROMAN[index] or tostring(index))
    end
    local count = 0
    for _, link in pairs(self.links) do
        if link.planet == planet then count = count + 1 end
    end
    return string.format("%s Highport%s", name, count > 0 and (" " .. string.char(65 + count)) or "")
end

---A part of a port's tie: a mesh drawn at a body of its own, out of the physics world.
---@param name string
---@param mesh Mesh
---@param material Material|nil
---@param pos Position
---@param rot Quat
---@return Entity
local function part(name, mesh, material, pos, rot)
    local rb = RigidBody.CreateBoxFromMesh(cube())
    rb:setPos(pos)
    rb:setRot(rot)
    return Entity.Create(name, NameComponent(name), Physics.RigidBody(rb),
        Rendering.Render({ { mesh = mesh, material = material } }))
end

---@param entity Entity
---@return Material|nil Its hull's material
local function materialOf(entity)
    local render = entity:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    return meshes and meshes[1] and meshes[1].material
end

---The point `t` (0..1) along a quadratic curve through `a`, `b`, `c`.
local function curve(a, b, c, t)
    local u = 1 - t
    return u * u * a + 2 * u * t * b + t * t * c
end

---Builds the elevator from the planet's surface up to the port.
function ColonyPortSystem:buildElevator(link, centre, radius, top, material)
    local up = Vec3f(top.x - centre.x, top.y - centre.y, top.z - centre.z):normalize()
    local base = Position(centre.x + up.x * radius * 0.998, centre.y + up.y * radius * 0.998,
        centre.z + up.z * radius * 0.998)
    local length = Vec3f(top.x - base.x, top.y - base.y, top.z - base.z):length()
    local rot = Quat.FromRotateTo(Vec3f(0, 1, 0), up)

    local mesh = Mesh.Create()
    local cable, rail, out = units(CABLE_M) / 2, units(RAIL_M) / 2, units(RAIL_OUT_M)
    addBox(mesh, cable, length / 2, cable, 0, length / 2, 0)
    addBox(mesh, rail, length / 2, rail, out, length / 2, 0)
    addBox(mesh, rail, length / 2, rail, -out, length / 2, 0)
    local band = units(BAND_M) / 2
    local every = units(BAND_EVERY_M)
    local y = every
    while y < length - every / 2 do
        addBox(mesh, out + band, band * 0.25, band, 0, y, 0)
        y = y + every
    end
    -- The anchor on the ground, and its tower.
    local anchor = units(ANCHOR_M)
    addBox(mesh, anchor, anchor * 0.12, anchor, 0, 0, 0)
    addBox(mesh, anchor * 0.3, anchor * 0.6, anchor * 0.3, 0, anchor * 0.6, 0)
    shade(mesh, 0.8)
    link.parts[#link.parts + 1] = part("Space elevator", mesh, material, base, rot)

    -- Climbers, half riding up one rail and half down the other, spread along the cable.
    local climber = Mesh.Create()
    local c = units(CLIMBER_M) / 2
    addBox(climber, c, c * 0.6, c, 0, 0, 0)
    addBox(climber, c * 0.4, c * 1.1, c * 0.4, 0, 0, 0)
    shade(climber, 0.9)
    local right = rot:getRight()
    for i = 1, CLIMBERS do
        local side = (i % 2 == 0) and 1 or -1
        local entity = part("Climber", climber, material, base, rot)
        link.parts[#link.parts + 1] = entity
        link.movers[#link.movers + 1] = { entity = entity, kind = "climber", phase = (i - 1) / CLIMBERS,
            up = side > 0, base = base, dir = up, length = length,
            offset = Vec3f(right.x * out * side, right.y * out * side, right.z * out * side),
            period = length / units(CLIMBER_MS) }
    end
end

---Builds the shuttles' lanes between the port and sites on the surface round the point under it.
function ColonyPortSystem:buildShuttles(link, centre, radius, top, rng, material)
    local up = Vec3f(top.x - centre.x, top.y - centre.y, top.z - centre.z)
    local height = up:length()
    up = up:normalize()
    local rot = Quat.FromRotateTo(Vec3f(0, 1, 0), up)
    local right, forward = rot:getRight(), rot:getForward()
    local shuttle = Mesh.Create()
    local s = units(SHUTTLE_M)
    addBox(shuttle, s * 0.3, s * 0.22, s, 0, 0, 0)
    addBox(shuttle, s * 0.75, s * 0.05, s * 0.35, 0, 0, -s * 0.3)
    shade(shuttle, 0.9)
    local start = Vec3f(top.x - centre.x, top.y - centre.y, top.z - centre.z)
    for i = 1, SHUTTLES do
        local angle = (i - 1) / SHUTTLES * math.pi * 2 + rng:getUniformRange(-0.3, 0.3)
        local spread = SPREAD * rng:getUniformRange(0.4, 1)
        local site = Vec3f(up.x + (right.x * math.cos(angle) + forward.x * math.sin(angle)) * spread,
            up.y + (right.y * math.cos(angle) + forward.y * math.sin(angle)) * spread,
            up.z + (right.z * math.cos(angle) + forward.z * math.sin(angle)) * spread):normalize()
        local ground = site * (radius * 1.01)
        -- Bowed out over the site, so the lane rises steeply from the ground and levels to the port.
        local bow = site * (radius + (height - radius) * 0.75)
        local length = (start - bow):length() + (bow - ground):length()
        local entity = part("Shuttle", shuttle, material, top, rot)
        link.parts[#link.parts + 1] = entity
        link.movers[#link.movers + 1] = { entity = entity, kind = "shuttle", phase = rng:getUniform(),
            centre = centre, from = start, via = bow, to = ground, up = up,
            period = 2 * length / units(SHUTTLE_MS) }
    end
end

---Ties `station`, a colony's port, to `planet` (once), and marks it a port (`ColonyPort`).
---@param station Entity
---@param planet Entity
---@return table|nil link
function ColonyPortSystem:link(station, planet)
    if not station or not planet or self.links[station.id] then return self.links[station and station.id] end
    local top, size = bodyOf(station)
    local centre, radius = bodyOf(planet)
    if not top or not centre then return nil end
    local distance = Vec3f(top.x - centre.x, top.y - centre.y, top.z - centre.z):length()
    local kind = (distance <= radius * ELEVATOR_RADII and ColonyPortSystem.elevatorFor(planet)) and "elevator"
        or "shuttles"
    local link = { station = station, planet = planet, kind = kind, parts = {}, movers = {} }
    self.links[station.id] = link
    local material = materialOf(station)
    -- The elevator meets the port under its hull.
    local under = Position(top.x - (top.x - centre.x) / distance * size * 0.5,
        top.y - (top.y - centre.y) / distance * size * 0.5, top.z - (top.z - centre.z) / distance * size * 0.5)
    if kind == "elevator" then
        self:buildElevator(link, centre, radius, under, material)
    else
        self:buildShuttles(link, centre, radius, under, RNG.Create(station.id * 7919 + 17), material)
    end
    station:add(Colonies.ColonyPort(planet.id, kind))
    self:move(link, SimClock:now())
    if station:get(Colonies.Colony) then self:light(planet) end
    return link
end

-- Texels a side of each face of a world's cube its land is surveyed by, for its settlements.
local SURVEY_TEXELS = 32

---A body's look, as it was generated (nil: none, or no terrain to live on).
local function terrainLook(planet)
    local gen = planet:get(Celestial.Gen.Planet) or planet:get(Celestial.Gen.Moon)
    local look = gen and gen:getLook()
    return look and look.style == PlanetLook.Styles.Terrain and look or nil
end

---The surveyed height (0..1, the sea's level 0.5) at the unit direction `d`, nearest texel, and at
---the texels round it (`near`, filled with up to four).
local function heightAt(faces, n, d, near)
    local best, face = -math.huge, 1
    for i, f in ipairs(PlanetHeight.FACES) do
        local t = d.x * f.look.x + d.y * f.look.y + d.z * f.look.z
        if t > best then best, face = t, i end
    end
    local f = PlanetHeight.FACES[face]
    local right = f.up:cross(f.look):normalize()
    local x = (d.x * right.x + d.y * right.y + d.z * right.z) / best
    local y = -(d.x * f.up.x + d.y * f.up.y + d.z * f.up.z) / best
    local i = math.max(0, math.min(n - 1, math.floor((x + 1) * 0.5 * n)))
    local j = math.max(0, math.min(n - 1, math.floor((y + 1) * 0.5 * n)))
    local heights = faces[face].heights
    if near then
        near[1] = heights[j * n + math.max(0, i - 1) + 1]
        near[2] = heights[j * n + math.min(n - 1, i + 1) + 1]
        near[3] = heights[math.max(0, j - 1) * n + i + 1]
        near[4] = heights[math.min(n - 1, j + 1) * n + i + 1]
    end
    return heights[j * n + i + 1]
end

---How good a place for people the unit direction `d` on a world is (`Settlements.plan`): low ground
---best, by the sea better; none under its sea or its polar ice.
local function landTest(look, faces)
    local near = {}
    return function(d)
        if (look.ice or 0) > 0 and math.abs(d.y) > 1 - look.ice - 0.05 then return nil end
        if not faces then return 0.5 end
        local h = heightAt(faces, SURVEY_TEXELS, d, near)
        local sea = (look.ocean or 0) > 0
        if sea and h <= 0.5 then return nil end
        local low = 1 - math.max(0, math.min(1, (h - 0.5) * 4))
        local coast = 0
        if sea then
            for k = 1, 4 do
                if near[k] and near[k] <= 0.5 then coast = 0.5 end
            end
        end
        return 0.5 * low + coast
    end
end

---Lights the planet's night side by the people of the colonies its ports serve (`Colony`): their
---settlements (`Settlements`), placed on its land once that has been surveyed (a few frames: `survey`).
---@param planet Entity
function ColonyPortSystem:light(planet)
    if not planet or not materialOf(planet) then return end
    self.surveys[planet.id] = self.surveys[planet.id] or { planet = planet }
    self:survey(planet.id)
end

---Goes on with a planet's settlements: surveys its land (its heights read back from the GPU, a face at
---a time), then places them and hands them to its material.
---@param id integer the planet's id
function ColonyPortSystem:survey(id)
    local survey = self.surveys[id]
    local planet = survey.planet
    local material = Registry:hasEntity(planet) and materialOf(planet)
    local look = material and terrainLook(planet)
    if not look then
        if material then PlanetMaterials.settlements(material, {}) end
        CityLights.drop(self.lights[id])
        self.surveys[id], self.settlements[id], self.roads[id], self.lights[id] = nil, nil, nil, nil
        return
    end
    local faces
    if (look.ocean or 0) > 0 then
        survey.requests = survey.requests or {}
        faces = {}
        for face = 1, 6 do
            survey.requests[face] = survey.requests[face] or PlanetHeight.request(look, face,
                { x = 0, y = 0, w = 1, h = 1 }, SURVEY_TEXELS, 2 / SURVEY_TEXELS)
            local got = PlanetHeight.poll(survey.requests[face])
            if got == nil then return end
            faces[face] = got or nil
            if not got then faces = nil break end
        end
    end
    local colonies = {}
    local seed = math.floor(math.abs(look.seed or 0) * 1000) % 1000003
    for _, link in pairs(self.links) do
        local colony = link.planet == planet and link.station:get(Colonies.Colony)
        if colony then
            colonies[#colonies + 1] = {
                people = colony:getPeople(), outpost = colony:getSize() ~= "city",
                seed = seed * 7919 + colony:getWorld() * 131 + colony:getFounded(),
            }
        end
    end
    local _, radius = bodyOf(planet)
    local radiusKm = radius / ScaleConfig:toGameUnits(1000, "planet")
    local records = Settlements.plan(colonies, radiusKm, landTest(look, faces))
    local roads = Settlements.roads(records, radiusKm,
        function(d) return faces and heightAt(faces, SURVEY_TEXELS, d) or nil end, (look.ocean or 0) > 0)
    PlanetMaterials.settlements(material, records, roads)
    CityLights.drop(self.lights[id])
    local lights = CityLights.plan(records, roads, radiusKm, look)
    lights.planet = planet
    self.surveys[id], self.settlements[id], self.roads[id], self.lights[id] = nil, records, roads, lights
end

---The planet a port belongs to: the nearest within `LINK_RADII` of their radii.
---@param station Entity
---@return Entity|nil
local function planetOf(station)
    local pos = bodyOf(station)
    if not pos then return nil end
    local best, bestScore
    for planet in Registry:view(Celestial.Planet) do
        local centre, radius = bodyOf(planet)
        if centre and radius and radius > 0 then
            local d = Vec3f(pos.x - centre.x, pos.y - centre.y, pos.z - centre.z):length() / radius
            if d <= LINK_RADII and (not best or d < bestScore) then best, bestScore = planet, d end
        end
    end
    return best
end

---Ties every colony station of the spawner's that is not yet tied (a loaded or revisited system's).
function ColonyPortSystem:linkAll()
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    for _, entry in ipairs(spawner.stations or {}) do
        local station = entry.entity
        if entry.kind == ColonyPortSystem.PORT_KIND and station and Registry:hasEntity(station)
            and not self.links[station.id] then
            local planet = planetOf(station)
            if planet then self:link(station, planet) end
        end
    end
end

---Moves the climbers and shuttles of `link` to where they are at `now`.
function ColonyPortSystem:move(link, now)
    for _, m in ipairs(link.movers) do
        local rbc = m.entity:get(Physics.RigidBody)
        local rb = rbc and rbc:getRigidBody()
        if rb then
            local t = (now / m.period + m.phase) % 1
            if m.kind == "climber" then
                local s = (m.up and t or 1 - t) * m.length
                rb:setPos(Position(m.base.x + m.dir.x * s + m.offset.x, m.base.y + m.dir.y * s + m.offset.y,
                    m.base.z + m.dir.z * s + m.offset.z))
            else
                -- Down to the surface and back, slowing at either end.
                local down = t < 0.5
                local s = down and t * 2 or (1 - t) * 2
                s = s * s * (3 - 2 * s)
                local p = curve(m.from, m.via, m.to, s)
                local ahead = curve(m.from, m.via, m.to, math.min(1, s + 0.01)) - curve(m.from, m.via, m.to,
                    math.max(0, s - 0.01))
                if not down then ahead = -ahead end
                rb:setPos(Position(m.centre.x + p.x, m.centre.y + p.y, m.centre.z + p.z))
                if ahead:length() > 0 then rb:setRot(Quat.FromLookUp(ahead:normalize(), m.up)) end
            end
        end
    end
end

---@param data EventData
function ColonyPortSystem:onPreSim(data)
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    local count = spawner.stations and #spawner.stations or 0
    if count ~= self.seen then
        self.seen = count
        self:linkAll()
    end
    for id in pairs(self.surveys) do self:survey(id) end
    for _, plan in ipairs(CityLights.collect()) do
        local planet = plan.planet
        local material = Registry:hasEntity(planet) and materialOf(planet)
        if material and self.lights[planet.id] == plan then
            PlanetMaterials.settlements(material, plan.records, self.roads[planet.id], plan.texture)
        end
    end
    if next(self.links) == nil then return end
    local now = SimClock:now()
    for id, link in pairs(self.links) do
        if Registry:hasEntity(link.station) then
            self:move(link, now)
        else
            self:unlink(id)
        end
    end
end

---Takes a port's tie away.
---@param id integer The station's id
function ColonyPortSystem:unlink(id)
    local link = self.links[id]
    if not link then return end
    for _, entity in ipairs(link.parts) do
        if Registry:hasEntity(entity) then Registry:destroyEntity(entity) end
    end
    self.links[id] = nil
end

---Takes every port's tie away (the spawner's scene is cleared).
function ColonyPortSystem:clear()
    local ids = {}
    for id in pairs(self.links) do ids[#ids + 1] = id end
    for _, id in ipairs(ids) do self:unlink(id) end
    for _, plan in pairs(self.lights) do CityLights.drop(plan) end
    self.surveys, self.settlements, self.roads, self.lights = {}, {}, {}, {}
    self.seen = 0
end

---@return integer The ports tied
function ColonyPortSystem:count()
    local n = 0
    for _ in pairs(self.links) do n = n + 1 end
    return n
end

return ColonyPortSystem()
