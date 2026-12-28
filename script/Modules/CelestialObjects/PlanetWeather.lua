local ffi           = require("ffi")
local Cache         = require("Render.Cache")
local Pipelines     = require("Render.Pipelines")
local PlanetHeight  = require("Modules.CelestialObjects.PlanetHeight")
local PlanetTerrain = require("Modules.CelestialObjects.PlanetTerrain")
local ScaleConfig   = require("Config.Gen.UniverseScaleConfig")
local PlanetLook    = require("Modules.CelestialObjects.PlanetLook")

-- The drops drawn round the eye at most, the side of the box they fill (metres), and the height over its sea the
-- eye is under for them to be drawn at all (metres: over any world's clouds).
local DROPS = 9000
local BOX_M = 24
local HIGHEST_M = 12000
-- A faster eye than this (metres a second) streaks them no further.
local FASTEST = 400

-- The shared mesh: a quad a drop, its number and salt in its position (vertex/weather_fall).
local dropMesh
local function drops()
    if dropMesh then return dropMesh end
    local mesh = Mesh.Create()
    for k = 0, DROPS - 1 do
        for _, c in ipairs({ { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }) do
            mesh:addVertex((k + 0.5) / DROPS, k % 97, 0, 0, 0, 1, c[1], c[2])
        end
        mesh:addTri(4 * k, 4 * k + 1, 4 * k + 2)
        mesh:addTri(4 * k, 4 * k + 2, 4 * k + 3)
    end
    dropMesh = mesh
    return mesh
end

--- What falls and blows round the eye on a terrain world: rain, snow and dust (vertex/weather_fall), by the weather
--- its ground and sky show there (include/planet_weather). Only seen: it touches nothing.
---Design: doc/script/planets.md
---@class PlanetWeather
---@overload fun(self: PlanetWeather, look: PlanetLookValues): PlanetWeather class internal
---@overload fun(look: PlanetLookValues): PlanetWeather class external
local PlanetWeather = Class("PlanetWeather", function(self, look)
    self.look = look
    -- The eye last frame, in the planet's frame (metres), and its velocity over the ground.
    self.last = nil
    self.vx, self.vy, self.vz = 0, 0, 0
end)

---Whether its world has weather at all: air to carry it.
---@return boolean
function PlanetWeather:any()
    return (self.look.air or 0) > 0
end

---Whether the world has anything to fall or blow: clouds over seas, or dust, under air.
---@return boolean
function PlanetWeather:falls()
    local look = self.look
    return (look.air or 0) > 0 and ((look.clouds or 0) > 0 and PlanetLook.water(look) > 0 or (look.dusty or 0) > 0)
end

---Follows the eye over the ground, once a frame.
---@param terrain PlanetTerrain updated this frame
---@param dt number seconds since the last frame
function PlanetWeather:update(terrain, dt)
    local e = terrain.eyeLocal
    if not e then return end
    local radiusM = terrain.r / ScaleConfig:toGameUnits(1, "planet")
    local x, y, z = e[1] * radiusM, e[2] * radiusM, e[3] * radiusM
    local last = self.last
    if last and dt > 0 then
        local vx, vy, vz = (x - last[1]) / dt, (y - last[2]) / dt, (z - last[3]) / dt
        local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
        local k = speed > FASTEST and FASTEST / speed or 1
        self.vx, self.vy, self.vz = vx * k, vy * k, vz * k
    end
    self.last = { x, y, z }
end

---Draws the drops into the open pass (the scene's transparent one).
---@param terrain PlanetTerrain drawn this frame
---@param time number the drops' time (seconds)
function PlanetWeather:draw(terrain, time)
    local f, e = terrain.drawFrame, terrain.eyeLocal
    if not f or not e or not self:falls() then return end
    local height = math.sqrt(e[1] * e[1] + e[2] * e[2] + e[3] * e[3]) - 1
    if height * f.radiusM > HIGHEST_M then return end
    local mesh = drops()
    mesh:resourceId(Renderer)
    local shader = Cache.Shader('weather_fall', 'effect/weather_fall')
    local DrawBlock = self.drawBlockType or shader:blockType('DrawBlock')
    self.drawBlockType = DrawBlock
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.PreMultAlpha))
    pass:setMaterial(terrain.material.handle)
    local b = pass:alloc(DrawBlock)
    ffi.copy(b.mWorld, f.m, 64)
    ffi.copy(b.mWorldIT, f.it, 64)
    b.drawScale.x = f.r
    local u = b.drawUser
    u[1], u[2], u[3] = f.radiusM, f.r / f.radiusM, terrain.relief * f.radiusM
    u[4], u[5], u[6] = (e[1] * f.radiusM) % BOX_M, (e[2] * f.radiusM) % BOX_M, (e[3] * f.radiusM) % BOX_M
    u[7] = BOX_M
    u[8], u[9], u[10] = self.vx, self.vy, self.vz
    u[11] = time % 600
    u[12], u[13], u[14], u[15] = e[1], e[2], e[3], terrain.pxAngle or 1e-3
    pass:drawMesh(mesh)
end

---The altitude of a collider patch's vertex `index`, the floor's under it.
local function altitudeAt(bytes, index, floorAlt)
    bytes:setCursor(8 * index)
    return (math.max(bytes:readF32(), floorAlt))
end

---The ground's altitude straight under the eye (planet radii above the sphere, the sea's level over the sea): off its
---collider patch where the eye is near enough for one, else the middle of the finest tile's altitudes there.
---@param terrain PlanetTerrain updated this frame
---@return number|nil nil before any tile there has been read back
function PlanetWeather.groundUnderEye(terrain)
    local N, BORDER, TILE = PlanetTerrain.N, PlanetTerrain.BORDER, PlanetTerrain.TILE
    local e = terrain.eyeLocal
    if not e or not terrain.maxLevel then return nil end
    local face, u, v = PlanetHeight.faceOf(e[1], e[2], e[3])
    local floorAlt = terrain:floorAltitude()
    local level = terrain.colliderLevel
    local wide = 2 ^ level
    local ix, iy = math.min(math.floor(u * wide), wide - 1), math.min(math.floor(v * wide), wide - 1)
    local bytes = terrain:colliderTile(PlanetTerrain.keyOf(face, level, ix, iy))
    if bytes then
        local x, y = (u * wide - ix) * N, (v * wide - iy) * N
        local i, j = math.min(math.floor(x), N - 1), math.min(math.floor(y), N - 1)
        local fx, fy, first = x - i, y - j, (j + BORDER) * TILE + i + BORDER
        return (altitudeAt(bytes, first, floorAlt) * (1 - fx) + altitudeAt(bytes, first + 1, floorAlt) * fx) * (1 - fy)
            + (altitudeAt(bytes, first + TILE, floorAlt) * (1 - fx)
                + altitudeAt(bytes, first + TILE + 1, floorAlt) * fx) * fy
    end
    for l = terrain.maxLevel, 0, -1 do
        wide = 2 ^ l
        ix, iy = math.min(math.floor(u * wide), wide - 1), math.min(math.floor(v * wide), wide - 1)
        local lo, hi = terrain:tileRange(PlanetTerrain.keyOf(face, l, ix, iy))
        if lo then return math.max(0.5 * (lo + hi), floorAlt) end
    end
    return nil
end

return PlanetWeather
