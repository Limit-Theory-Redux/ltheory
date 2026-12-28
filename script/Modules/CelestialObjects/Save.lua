local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local Celestial = require("Modules.CelestialObjects.Components")

-- The star system's bodies are generated from the seed (`SaveKeys`): their components are what the
-- generation gives them. Rules: doc/script/savegame.md

-- A belt's or ring's rocks near the player are entities only while it is near (`AsteroidFieldSystem`
-- makes them again after a load); what was mined from them is saved with their field, below.
SaveSchema.transient(Celestial.FieldRock, { entity = true, reason = "made near the player by AsteroidFieldSystem" })
-- A dense field is laid out again from its spec, which the spawner saves (`spawner.denseFields`).
SaveSchema.transient(Celestial.DenseField, { entity = true, reason = "laid out again from its spec" })
SaveSchema.transientAll(Celestial, { reason = "generated from the seed" })

-- A field's key: its seed, the same each time the system is generated.
local function keyOf(field)
    local seed = field:get(CoreComponents.Seed)
    return seed and tostring(seed:getSeed()) or nil
end

-- What was mined from the rocks of the belts and rings, by field: { index, left, leftAt, ... }
-- (`AsteroidFieldSystem:minedOf`).
SaveGame.section {
    id = "celestial.fieldOre",
    version = 1,
    optional = true,
    save = function()
        local Fields = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
        local mined = {}
        for field in Registry:view(Celestial.AsteroidBeltData) do
            local key = keyOf(field)
            local list = key and Fields:minedOf(field)
            if list and #list > 0 then mined[key] = list end
        end
        return { mined = mined }
    end,
    load = function(data)
        local Fields = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
        local mined = data.mined or {}
        for field in Registry:view(Celestial.AsteroidBeltData) do
            local key = keyOf(field)
            Fields:setMined(field, key and mined[key] or {})
        end
    end,
}

return true
