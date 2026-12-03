local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local CoreComponents = require("Modules.Core.Components")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Salvage = require("Modules.Salvage.Components")
local FireSystem = require("Modules.Salvage.Systems.FireSystem")

---Shows the damage a hull has taken. A hull that is hit (`DamageEvents`) gets a `HullDamageComponent`:
---its share of health lost and when it was last hit, which the hull material draws as scorch, then
---breaches with glowing rims, flaring at each hit. As the damage passes `VENT_AT`'s steps, breaches
---start venting atmosphere and sparks (`FireSystem` vents); a repaired hull closes them again. Only hit
---hulls are looked at: the hits update them at once, and every `checkS` the damaged ones are checked
---for repairs (or a hull gone). Vents are drawn for hulls within `ventRange` of the camera only, at
---most `maxVents` in all.
---@class HullDamageSystem
---@overload fun(self: HullDamageSystem): HullDamageSystem class internal
---@overload fun(): HullDamageSystem class external
local HullDamageSystem = Class("HullDamageSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- The damage at which each further vent opens (one per step passed).
local VENT_AT = { 0.45, 0.7, 0.88 }
-- How long a vent lasts before it is checked again (it is opened anew while the damage stays).
local VENT_S = 30

function HullDamageSystem:registerVars()
    self.profiler = QuickProfiler("HullDamageSystem", false, false)
    self.rng = RNG.Create(6271)
    self.checkS = 1.0
    self.untilCheck = 0
    self.maxVents = 96
    self.ventRange = require("Config.Gen.UniverseScaleConfig"):toGameUnits(12e3, "starSystem")
    self.ventCount = 0
    ---@type table<integer, Entity> Entity id -> the damaged hulls
    self.damaged = {}
end

function HullDamageSystem:registerEvents()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    DamageEvents:subscribe(function(victim) self:onHit(victim) end)
end

---@param hull Entity
---@return HealthComponent|nil, RigidBody|nil
local function healthAndBody(hull)
    if not Registry:hasEntity(hull) then return nil, nil end
    local health = hull:get(CoreComponents.Health)
    local rbc = hull:get(Physics.RigidBody)
    return health, rbc and rbc:getRigidBody()
end

---A hit: the hull's damage now, and its moment of the hit.
---@param hull Entity
function HullDamageSystem:onHit(hull)
    local health, body = healthAndBody(hull)
    if not health or not body or not hull:get(Rendering.Render) or hull:get(Salvage.Burnt) then return end
    local data = hull:get(Salvage.HullDamage)
    if not data then
        data = Salvage.HullDamage(health:getMaxHealth(), self.rng:getUniformRange(0, 100))
        hull:add(data)
        self.damaged[hull.id] = hull
    end
    data.lastHitAt = Engine:getTime()
    self:refresh(hull, data, health, body)
end

---Its damage from its health, and its vents opened or closed to match.
---@param hull Entity
---@param data HullDamageComponent
---@param health HealthComponent
---@param body RigidBody
function HullDamageSystem:refresh(hull, data, health, body)
    local max = health:getMaxHealth()
    local current = health:getCurrentHealth()
    data.damage = max > 0 and math.max(0, math.min(1, 1 - current / max)) or 0
    data.lastHealth = current

    local want = 0
    for _, at in ipairs(VENT_AT) do
        if data.damage >= at then want = want + 1 end
    end
    if want > 0 and not self:near(body) then want = 0 end

    -- Closed: the vents gone out, and the extra ones of a repaired hull.
    local open = {}
    for _, vent in ipairs(data.vents) do
        local fire = Registry:hasEntity(vent) and vent:get(Salvage.Fire)
        if fire and Engine:getTime() < fire.untilTime then
            if #open < want then
                open[#open + 1] = vent
            else
                fire.untilTime = Engine:getTime() -- `FireSystem` takes it down
            end
        end
    end
    self.ventCount = self.ventCount - (#data.vents - #open)
    while #open < want and self.ventCount < self.maxVents do
        local vent = FireSystem:ignite(hull, Engine:getTime() + VENT_S + self.rng:getUniformRange(0, 10),
            { count = 1, style = FireSystem.Style.Vent, size = 0.6 })[1]
        if not vent then break end
        open[#open + 1] = vent
        self.ventCount = self.ventCount + 1
    end
    data.vents = open
end

---@param body RigidBody
---@return boolean Whether it is within `ventRange` of the camera
function HullDamageSystem:near(body)
    local eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
    if not eye then return false end
    local p = body:getPos()
    local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
    return dx * dx + dy * dy + dz * dz <= self.ventRange * self.ventRange
end

---@param e EventData
function HullDamageSystem:onPostSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    self.profiler:start()
    local gone = {}
    for id, hull in pairs(self.damaged) do
        local health, body = healthAndBody(hull)
        local data = health and hull:get(Salvage.HullDamage)
        if not data or not body or hull:get(Salvage.Burnt) then
            gone[#gone + 1] = id
        else
            self:refresh(hull, data, health, body)
            -- Repaired whole: it looks as new again.
            if data.damage <= 0 and #data.vents == 0 then
                hull:remove(Salvage.HullDamage)
                gone[#gone + 1] = id
            end
        end
    end
    for _, id in ipairs(gone) do self.damaged[id] = nil end
    -- A hull gone takes its vents with it: count the open ones again.
    if #gone > 0 then
        local count = 0
        for _, hull in pairs(self.damaged) do
            local data = hull:get(Salvage.HullDamage)
            count = count + (data and #data.vents or 0)
        end
        self.ventCount = count
    end
    self.profiler:stop()
end

---Forgets every damaged hull (a new scene).
function HullDamageSystem:clear()
    self.damaged = {}
    self.ventCount = 0
end

return HullDamageSystem()
