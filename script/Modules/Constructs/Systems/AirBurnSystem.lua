local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Constructs = require("Modules.Constructs.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local Presence = require("Modules.Presence.Components")
local ShipFlightSystem = require("Modules.Constructs.Systems.ShipFlightSystem")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---How hot ships burn as they fly fast through a planet's air (Config.render.airBurn). Looks only: nothing slows
---or harms them.
---
---The heat at a blunt nose goes with the square root of (the air's density / the nose's radius) times the cube of
---the speed (Sutton and Graves, https://ntrs.nasa.gov/citations/19720003329), and the nose grows hot until it
---shines as much away. So it begins by itself high up, grows as the air thickens, and there is none without air or
---speed. The speed is the ship's against the body whose gravity carries it (`ShipFlightSystem:getRelativeVelocity`):
---a ship at rest over a planet flies through no air, however fast the planet moves.
---
---Without the drive the air strikes the hull, which heats up and cools slowly. Under the drive the front of its gas
---catches the air: the hull stays cool.
---
---Every `lookS` it looks which ships are in some body's air; only those are worked on each frame.
---@class AirBurnSystem
---@field burning table<integer, AirBurn> By ship id: those with something to show
---@overload fun(self: AirBurnSystem): AirBurnSystem class internal
---@overload fun(): AirBurnSystem class external
local AirBurnSystem = Class("AirBurnSystem", function(self)
    self:clear()
end)

---@class AirBurn
---@field ship Entity
---@field body Entity|nil The body whose air it is in; nil once it has left it
---@field kelvin number How hot the air is it strikes (0: none)
---@field hull number How hot its hull is (K)
---@field x number The way it moves through the air (unit)
---@field y number
---@field z number
---@field speed number How fast (m/s), as the heat counts it

-- Sutton and Graves' constant for air (SI units).
local HEAT = 1.7415e-4
-- What a hot hull shines away, per K^4: the Stefan-Boltzmann constant times a hull's emissivity.
local SHINES = 5.67e-8 * 0.85
-- Scale heights from a body's ground to the top of its air (`PlanetLook.setAir`).
local AIR_HEIGHTS = 12
-- A hull no hotter than this shows nothing (K).
local COOL = 700

function AirBurnSystem:clear()
    self.burning, self.inAir, self.sinceLook = {}, {}, math.huge
end

---@param body Entity|nil
---@return PlanetLookValues|nil # Its look, when it has air
local function airOf(body)
    if not body or not Registry:hasEntity(body) then return nil end
    local gen = body:get(CelestialComponents.Gen.Planet) or body:get(CelestialComponents.Gen.Moon)
    local look = gen and gen:getLook()
    return look and (look.air or 0) > 0 and look or nil
end

---The density of a body's air (kg/m3) at `radii` of its radius from its middle: thinner by e every scale height.
---@param look PlanetLookValues
---@param radii number
---@return number
function AirBurnSystem.density(look, radii)
    if radii >= look.atmoScale then return 0 end
    local up = math.max(radii - 1, 0) / math.max(look.atmoScale - 1, 1e-6)
    return Config.render.airBurn.seaLevel * look.air * math.exp(-AIR_HEIGHTS * up)
end

---How hot the nose of a ship gets (K) at `speed` (m/s) through air of `density` (kg/m3).
---@param density number
---@param speed number
---@param radius number The ship's (m)
---@return number
function AirBurnSystem.noseHeat(density, speed, radius)
    local flux = HEAT * math.sqrt(density / math.max(radius * Config.render.airBurn.nose, 0.1)) * speed ^ 3
    return (flux / SHINES) ^ 0.25
end

---Finds the ships that are in some body's air now.
function AirBurnSystem:look()
    local inAir = {}
    for ship, well in Registry:iterEntities(Physics.GravityWell) do
        local body = well:getBodyEntity()
        local look = airOf(body)
        local rbc = look and ship:get(Physics.RigidBody)
        local rb = rbc and rbc:getRigidBody()
        if body and look and rb and not ship:get(Presence.Dormant) then
            local at = body:get(Physics.Transform)
            local p, c, top = rb:getPos(), at:getPos(), at:getScale() * look.atmoScale
            if (p.x - c.x) ^ 2 + (p.y - c.y) ^ 2 + (p.z - c.z) ^ 2 < top * top then inAir[ship.id] = { ship, body } end
        end
    end
    self.inAir = inAir
end

---What a ship meets now: how hot the air is it strikes, how hot that makes its hull, and its speed.
---@param ship Entity
---@param body Entity
---@param burn AirBurn Gets its way
---@return number kelvin
---@return number hull
---@return number speed m/s, as the heat counts it
local function met(ship, body, burn)
    local cfg, look, rbc = Config.render.airBurn, airOf(body), ship:get(Physics.RigidBody)
    local rb = rbc and rbc:getRigidBody()
    if not look or not rb then return 0, 0, 0 end
    local vx, vy, vz = ShipFlightSystem:getRelativeVelocity(ship)
    local v = math.sqrt(vx * vx + vy * vy + vz * vz)
    if v < 1e-9 then return 0, 0, 0 end
    local at = body:get(Physics.Transform)
    local p, c = rb:getPos(), at:getPos()
    local radii = math.sqrt((p.x - c.x) ^ 2 + (p.y - c.y) ^ 2 + (p.z - c.z) ^ 2) / at:getScale()
    burn.x, burn.y, burn.z = vx / v, vy / v, vz / v
    local drive = ship:get(Constructs.TravelDrive)
    local driven = drive ~= nil and drive:isActive()
    local speed = ScaleConfig:toRealMeters(v, "starSystem") * (driven and 1 or cfg.flightSpeed)
    local radius = ScaleConfig:toRealMeters(rbc:getRadius(), "starSystem")
    local nose = AirBurnSystem.noseHeat(AirBurnSystem.density(look, radii), speed, radius)
    return math.min(nose * (driven and cfg.airOverField or cfg.airOverHull), cfg.hottest),
        driven and 0 or math.min(nose, cfg.hottest), speed
end

---Works out how hot each ship burns now. Call each frame.
---@param dt number Seconds
function AirBurnSystem:update(dt)
    local cfg = Config.render.airBurn
    if not cfg.enabled then
        if next(self.burning) then self:clear() end
        return
    end
    self.sinceLook = self.sinceLook + dt
    if self.sinceLook >= cfg.lookS then
        self.sinceLook = 0
        self:look()
    end
    for id, at in pairs(self.inAir) do
        if not self.burning[id] and Registry:hasEntity(at[1]) then
            local burn = { ship = at[1], kelvin = 0, hull = 0, x = 0, y = 0, z = 1, speed = 0 }
            if met(at[1], at[2], burn) >= cfg.least then self.burning[id] = burn end
        end
    end
    local follow = 1 - math.exp(-dt / cfg.followS)
    for id, burn in pairs(self.burning) do
        if not Registry:hasEntity(burn.ship) then
            self.burning[id] = nil
        else
            local at = self.inAir[id]
            local kelvin, hull, speed = 0, 0, 0
            if at and Registry:hasEntity(at[2]) then kelvin, hull, speed = met(burn.ship, at[2], burn) end
            burn.kelvin = burn.kelvin + (kelvin - burn.kelvin) * follow
            burn.speed = burn.speed + (speed - burn.speed) * follow
            burn.hull = burn.hull + (hull - burn.hull) * (1 - math.exp(-dt / (hull > burn.hull and cfg.heatS or cfg.coolS)))
            if kelvin < cfg.least and burn.kelvin < cfg.least and burn.hull < COOL then self.burning[id] = nil end
        end
    end
end

---How far the glowing air stands off a hull, closer the faster it goes, and how far its wake reaches (its radii).
---@param burn AirBurn
---@return number standoff
---@return number reach
function AirBurnSystem.shape(burn)
    return 0.09 + 0.12 / (1 + burn.speed / 1500), 2.5 + math.min(5, burn.speed / 900)
end

return AirBurnSystem()
