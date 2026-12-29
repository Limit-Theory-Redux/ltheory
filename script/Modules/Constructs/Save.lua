local SaveMigrations = require("Core.Save.SaveMigrations")
local SaveSchema = require("Core.Save.SaveSchema")
local Constructs = require("Modules.Constructs.Components")

-- What the Constructs module saves. A ship's or station's hull (its mesh, body, render, turrets,
-- weapons and flight profile) is rebuilt by its archetype (`SaveArchetypes`) from its seed and
-- design; what play changes on it is saved here and laid over the rebuilt hull.
-- Rules: doc/script/savegame.md

SaveSchema.component(Constructs.Defense, {
    version = 5,
    fields = {
        _maxHealth = "number", _currentHealth = "number", _maxShield = "number", _currentShield = "number",
        _maxArmor = "number", _currentArmor = "number", _shieldRegen = "number",
    },
})
-- v1 -> v2: `_armor`, one number no hit wore down, became a pool, whole. A ship saved without armor
-- keeps what its rebuilt hull has.
SaveMigrations.register("DefenseComponent", 1, function(rec)
    local armor = rec._armor
    rec._armor = nil
    if armor and armor > 0 then rec._maxArmor, rec._currentArmor = armor, armor end
    return rec
end)

-- v2 -> v3 and v3 -> v4: traders got shields, and a load lost them. A ship saved without a shield keeps what
-- its rebuilt hull has, full.
local function unshielded(rec)
    if (rec._maxShield or 0) <= 0 then rec._maxShield, rec._currentShield, rec._shieldRegen = nil, nil, nil end
    return rec
end
SaveMigrations.register("DefenseComponent", 2, unshielded)
SaveMigrations.register("DefenseComponent", 3, unshielded)

-- v4 -> v5: plates began to give armor. A ship saved without any has what its modules give, whole.
SaveMigrations.register("DefenseComponent", 4, function(rec)
    if (rec._maxArmor or 0) <= 0 then rec._maxArmor, rec._currentArmor = nil, nil end
    return rec
end)

SaveSchema.component(Constructs.Engines, {
    version = 1,
    fields = { _currentFuel = "number" },
    incidental = true,
})

-- A jump under way is not kept: the ship loads with its drive idle.
SaveSchema.component(Constructs.TravelDrive, {
    version = 1,
    fields = {},
    incidental = true,
})

SaveSchema.component(Constructs.Targetable, {
    version = 1,
    fields = { enabled = "boolean", team = "team", sizeClass = "string" },
    incidental = true,
})

SaveSchema.component(Constructs.SpaceStation, {
    version = 1,
    fields = { noGuards = "boolean", raidedAt = "number" },
    incidental = true,
})

-- Parts of a hull its archetype builds again: turrets are entities of their own (children of the
-- ship), not saved.
SaveSchema.transient(Constructs.Turret, { entity = true, reason = "a hull's turret, rebuilt with the hull" })
SaveSchema.transient(Constructs.StationDrone, { entity = true, reason = "a station's drone, drawn near the camera" })
SaveSchema.transient(Constructs.StationPart,
    { entity = true, reason = "a station's moving part, rebuilt with the station" })
-- An asteroid base's rock and kit: rebuilt from its station's recipe (`spawner.station`'s `base`).
SaveSchema.transient(Constructs.AsteroidBase, { reason = "rebuilt from its station's recipe" })

-- What is in flight or burning: gone by the time a save loads.
SaveSchema.transient(Constructs.Beam, { entity = true, reason = "a beam firing" })
SaveSchema.transient(require("Modules.Constructs.Components.DebrisComponent"),
    { entity = true, reason = "debris drifting off" })
SaveSchema.transient(require("Modules.Constructs.Components.ExplosionEffectComponent"),
    { entity = true, reason = "an explosion" })

-- Built with the hull by its archetype, or set each frame by the controls.
SaveSchema.transientAll(Constructs, { reason = "rebuilt with the hull, or set each frame" })

return true
