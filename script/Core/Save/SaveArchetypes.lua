local CoreComponents = require("Modules.Core.Components")

-- Archetypes rebuild the engine side of an entity on load: what a save does not store because it
-- is regenerated from a few inputs (a ship's hull mesh, rigid body, render and turrets from its
-- seed, hull and generation). The archetype's `save` writes those inputs (the recipe, plain data);
-- its `build` makes the entity from them; the saved components are then set on it, and its
-- `finish` runs once every entity and component is in place (put the body into the physics world,
-- restore its velocity).
--
-- Keep recipes to the inputs of the build: everything the game changes during play belongs in the
-- components' saved fields, which overlay whatever the build made. Recipes are versioned and
-- migrated like everything else (kind id "archetype.<name>").
--
--   SaveArchetypes.define("ship", {
--       version = 1,
--       save = function(entity, ctx) return { seed = ..., hull = ... } end,
--       build = function(recipe, ctx) return constructs:createShip(...).root end,
--       finish = function(entity, recipe, ctx) ... end,
--   })
--   SaveArchetypes.mark(entity, "ship")
--
-- Design: doc/script/savegame.md

---@class SaveArchetype
---@field name string
---@field version integer
---@field save fun(entity: Entity, ctx: SaveContext): table
---@field build fun(recipe: table, ctx: SaveContext): Entity|nil
---@field finish fun(entity: Entity, recipe: table, ctx: SaveContext)|nil

---@class SaveArchetypes
local SaveArchetypes = {
    ---@type table<string, SaveArchetype>
    byName = {},
}

---@param name string
---@param spec table
function SaveArchetypes.define(name, spec)
    assert(spec.version and spec.save and spec.build, "SaveArchetypes: " .. name .. " needs version, save and build")
    SaveArchetypes.byName[name] = {
        name = name,
        version = spec.version,
        save = spec.save,
        build = spec.build,
        finish = spec.finish,
    }
end

---Marks an entity as rebuilt by an archetype when a save loads.
---@param entity Entity
---@param name string
function SaveArchetypes.mark(entity, name)
    local cmp = entity:get(CoreComponents.Archetype)
    if cmp then
        cmp.name = name
    else
        entity:add(CoreComponents.Archetype(name))
    end
end

---@param entity Entity
---@return string|nil
function SaveArchetypes.of(entity)
    local cmp = entity:get(CoreComponents.Archetype)
    return cmp and cmp.name or nil
end

---The kind id of an archetype's recipes (`SaveMigrations`).
---@param name string
---@return string
function SaveArchetypes.kind(name)
    return "archetype." .. name
end

return SaveArchetypes
