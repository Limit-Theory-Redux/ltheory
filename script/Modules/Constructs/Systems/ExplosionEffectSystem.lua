local Registry = require("Core.ECS.Registry")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local LensFlareSystem = require("Modules.Rendering.Systems.LensFlareSystem")
local VacuumBlast = require("Shared.Helpers.VacuumBlast")
local ExplosionEffectComponent =
    require("Modules.Constructs.Components.ExplosionEffectComponent")

---@class ExplosionEffectSystem
---Advances explosion effect lifetime. Non-looping effects are destroyed when
---their duration elapses; looping effects restart their age each cycle so a
---single persistent entity serves repeating visuals without spawn/destroy
---churn. Also drives the deferred point-light intensity envelope (flash ->
---ember decay) so nearby hulls are lit in sync with the fireball. Frozen
---effects keep their age. drawFlares draws the ignition flash's lens flare
---for the effects that want one.
local ExplosionEffectSystem = Class("ExplosionEffectSystem", function() end)

function ExplosionEffectSystem:update(dt)
    if not dt or dt <= 0 then
        return
    end

    -- Two-phase like PointLightSystem: destroying inside Registry:view
    -- would swap-remove from the dense storage being iterated.
    local expired = {}

    for entity, effect in Registry:view(ExplosionEffectComponent) do
        if entity:isValid() then
            if not effect.frozen then
                effect.age = effect.age + dt
                -- Carried on at the speed of the ship that blew up: nothing slows it.
                local v = effect.velocity
                if v then
                    local transform = entity:get(Physics.Transform)
                    local pos = transform and transform:getPos()
                    if pos then transform:setPos(Position(pos.x + v.x * dt, pos.y + v.y * dt, pos.z + v.z * dt)) end
                end
            end

            local light = entity:get(Rendering.PointLight)
            if light then
                light:setDim(VacuumBlast.light(effect.age / effect.duration))
            end

            if not effect.frozen and effect.age >= effect.duration then
                if effect.loop then
                    effect.age = effect.age % effect.duration
                else
                    expired[#expired + 1] = entity
                end
            end
        end
    end

    for i = 1, #expired do
        if expired[i]:isValid() then
            Registry:destroyEntity(expired[i], Registry.DESTROY_MODE.DESTROY_CHILDREN)
        end
    end
end

---Ends every effect (the scene goes).
function ExplosionEffectSystem:clear()
    local effects = {}
    for entity in Registry:view(ExplosionEffectComponent) do effects[#effects + 1] = entity end
    for _, entity in ipairs(effects) do
        if entity:isValid() then Registry:destroyEntity(entity, Registry.DESTROY_MODE.DESTROY_CHILDREN) end
    end
end

-- The ignition flash's flare (Jack's explosion testbed settings)
local FLARE_FLASH_DECAY = 2.6 -- 1/s
local FLARE_MIN_FLASH = 0.03
local flareOptions = { color = { 1.0, 0.72, 0.42 }, intensity = 1, ghosts = 0.8, halo = 0.7 }

---Lens flares for the effects with `flare` set: the ignition flash, fading
---out within the first second. Call it while drawing the frame, with the
---sun's flare.
function ExplosionEffectSystem:drawFlares()
    for entity, effect in Registry:view(ExplosionEffectComponent) do
        if effect.flare and entity:isValid() then
            local flash = math.exp(-effect.age * FLARE_FLASH_DECAY)
            local transform = entity:get(Physics.Transform)
            if flash > FLARE_MIN_FLASH and transform then
                flareOptions.intensity = 1.4 * flash
                -- What blows up doesn't hide its own flash.
                flareOptions.clear = effect.size
                LensFlareSystem:drawAt(transform:getPos(), flareOptions)
            end
        end
    end
end

return ExplosionEffectSystem
