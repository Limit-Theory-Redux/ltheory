local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")

-- Stable keys for the entities a load makes again itself instead of reading them from the save:
-- the world generated from the seed (`markGenerated`: keys "g1", "g2", ... in creation order), and
-- whatever a system rebuilds from its own section (an ore field's rocks from the field's seed). A
-- keyed entity is not saved as an entity, but references to it are written as its key, and its
-- declared components are saved and laid over the rebuilt entity on load. A keyed entity destroyed
-- during play is destroyed again after the rebuild.
--
-- Whoever rebuilds an entity gives it the same key on load as when it was first made.
--
-- Design: doc/script/savegame.md

---@class SaveKeys
local SaveKeys = {
    ---@type table<EntityId, string>
    byId = {},
    ---@type table<string, EntityId>
    byKey = {},
    ---@type table<string, string> The entities' names when they were keyed, to check a rebuild
    names = {},
    -- Entities with a larger id were made since the last `reset`.
    watermark = 0,
    -- Entities with a larger id were made since the generation of the star system began: the last
    -- `reset`, or the last `beginSystem` (a jump to another system).
    generationStart = 0,
    generatedCount = 0,
}

---Forgets every key: a game starts or a load begins. Entities that exist already (anything left
---from before) are never marked as generated.
function SaveKeys.reset()
    SaveKeys.byId, SaveKeys.byKey, SaveKeys.names = {}, {}, {}
    SaveKeys.generatedCount = 0
    SaveKeys.watermark = tonumber(Guid.Create())
    SaveKeys.generationStart = SaveKeys.watermark
end

---Forgets every key, as another star system is generated in a running game (a jump): the keys
---were the old system's. What the game made before (the player, their ship) stays the game's to
---save, and is never marked as the new system's generated world.
function SaveKeys.beginSystem()
    SaveKeys.byId, SaveKeys.byKey, SaveKeys.names = {}, {}, {}
    SaveKeys.generatedCount = 0
    SaveKeys.generationStart = tonumber(Guid.Create())
end

local NameComponent

local function nameOf(id)
    NameComponent = NameComponent or require("Modules.Core.Components.NameComponent")
    local store = Registry.components[NameComponent]
    local name = store and store.sparse[id]
    return name and name:getFirstName() or ""
end

---Gives an entity a key.
---@param entity Entity
---@param key string
function SaveKeys.assign(entity, key)
    local old = SaveKeys.byKey[key]
    if old and old ~= entity.id and Registry.entities[old] then
        Log.Warn("SaveKeys: key %s moves from entity %d to %d", key, old, entity.id)
    end
    SaveKeys.byId[entity.id] = key
    SaveKeys.byKey[key] = entity.id
    SaveKeys.names[key] = nameOf(entity.id)
end

---Keys every entity made since the generation began (`reset`, `beginSystem`) that has none as the
---generated world: "g<n>", in creation order. Call it right after the world is generated from the
---seed, before anything else is made, when a game starts, when one is loaded and after a jump.
function SaveKeys.markGenerated()
    local ids = {}
    for id in pairs(Registry.entities) do
        if id > SaveKeys.generationStart and not SaveKeys.byId[id] then ids[#ids + 1] = id end
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        SaveKeys.generatedCount = SaveKeys.generatedCount + 1
        SaveKeys.assign(Entity(id), "g" .. SaveKeys.generatedCount)
    end
end

---@param key string
---@return EntityId|nil
function SaveKeys.idOf(key)
    return SaveKeys.byKey[key]
end

---@param id EntityId
---@return string|nil
function SaveKeys.keyOf(id)
    return SaveKeys.byId[id]
end

return SaveKeys
