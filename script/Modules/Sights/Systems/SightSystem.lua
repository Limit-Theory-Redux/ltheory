local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveKeys = require("Core.Save.SaveKeys")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Physics = require("Modules.Physics.Components")
local Celestial = require("Modules.CelestialObjects.Components")
local Orbit = require("Modules.Spatial.Components").Orbit
local Rendering = require("Modules.Rendering.Components")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local Sight = require("Modules.Sights.Components").Sight
local SightPlan = require("Modules.Sights.Managers.SightPlan")
local CometMaker = require("Modules.Sights.Managers.CometMaker")
local CometRenderer = require("Modules.Sights.Systems.CometRenderer")

-- Design: doc/script/big-sights.md

---The live star system's big sight (`SightPlan`), if it has one: made when the system is, taken away with it. The
---same system makes the same one again, so a save holds only what was mined of it, under a key of its own.
---@class SightSystem
local SightSystem = {
    ---@type Entity|nil
    entity = nil,
}

-- By what a sight is: how its solid middle is made and what draws the rest of it.
local MAKERS, RENDERERS = { comet = CometMaker }, { comet = CometRenderer }

---Has the sights' pipelines made ahead.
function SightSystem.prewarm()
    for _, renderer in pairs(RENDERERS) do renderer.prewarm() end
end

---The orbits' radii of the system's planets.
---@return number[]
local function planetOrbits()
    local orbits = {}
    for entity in Registry:view(Celestial.Planet) do
        local orbit = entity:get(Orbit)
        local r = orbit and orbit:getOrbitRadius() or 0
        if r > 0 then orbits[#orbits + 1] = r end
    end
    return orbits
end

---Makes the big sight of the star system that was just generated. Call it after the generated world got its keys
---(`SaveGame.markGenerated`): those of a game saved before count the entities in the order they were made.
---@param seed integer The system's
---@param world Physics|nil
function SightSystem:enter(seed, world)
    self:clear()
    local star
    for entity in Registry:view(Celestial.Star) do
        star = entity
        break
    end
    if not star then return end
    local spec = SightPlan.of(seed, EntityPosition.Get(star), planetOrbits())
    if spec then self:make(spec, world) end
end

---@param spec SightSpec
---@param world Physics|nil
---@return Entity
function SightSystem:make(spec, world)
    local entity = MAKERS[spec.kind].make(spec, world)
    entity:add(Sight(spec))
    local name = entity:get(NameComponent)
    if name then name:setName(spec.name) else entity:add(NameComponent(spec.name)) end
    SaveKeys.assign(entity, "sight:" .. spec.kind)
    self.entity, self.world = entity, world
    self.drawer = Entity.Create("BigSight", Rendering.Render(function(_, blendMode)
        if blendMode == BlendMode.Disabled then RENDERERS[spec.kind].draw(spec) end
    end, { BlendMode.Disabled }))
    SaveKeys.assign(self.drawer, "sight:drawer")
    Log.Info("SightSystem: %s at %.4g %.4g %.4g, tail %.4g", spec.name, spec.x, spec.y, spec.z,
        spec.comet and spec.comet.length or 0)
    return entity
end

---Takes the sight away: the system or the game ended.
function SightSystem:clear()
    local entity = self.entity
    if entity and Registry:hasEntity(entity) then
        local body = entity:get(Physics.RigidBody)
        body = body and body:getRigidBody()
        if body and self.world then self.world:removeRigidBody(body) end
        Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
    end
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    for _, renderer in pairs(RENDERERS) do renderer.clear() end
    self.entity, self.drawer, self.world = nil, nil, nil
end

return SightSystem
