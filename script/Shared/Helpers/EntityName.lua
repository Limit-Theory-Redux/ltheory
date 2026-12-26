local Registry = require("Core.ECS.Registry")
local NameComponent = require("Modules.Core.Components.NameComponent")

---What an entity is called: its `NameComponent`'s name.
---@class EntityName
local EntityName = {}

---The name of an entity (a handle or its id), or `fallback` when it is gone or has no name.
---@param entityOrId Entity|EntityId|nil
---@param fallback string
---@return string
function EntityName.of(entityOrId, fallback)
    local entity = Registry:alive(entityOrId)
    local name = entity and entity:get(NameComponent)
    return name and name:getName() or fallback
end

---The same inside a sentence: "you" for the ship labelled as the player's own.
---@param entityOrId Entity|EntityId|nil
---@param fallback string|nil
---@return string|nil
function EntityName.within(entityOrId, fallback)
    local entity = Registry:alive(entityOrId)
    local name = entity and entity:get(NameComponent)
    if not name then return fallback end
    if name.label then return "you" end
    return name:getName()
end

---What a record or a saved line keeps of it: its own name or its kind, never a label.
---@param entityOrId Entity|EntityId|nil
---@param fallback string|nil
---@return string|nil
function EntityName.kept(entityOrId, fallback)
    local entity = Registry:alive(entityOrId)
    local name = entity and entity:get(NameComponent)
    if not name then return fallback end
    return name:getTrueName()
end

-- A UTF-8 character: its first byte and the bytes that continue it.
local CHARACTER = "[%z\1-\127\194-\244][\128-\191]*"

---A name as typed, made fit to keep: control characters and runs of spaces become one space, none at
---the ends, and what goes past `most` characters is cut. Nil when nothing is left.
---@param text string
---@param most integer
---@return string|nil
function EntityName.clean(text, most)
    local characters = {}
    for character in text:gsub("[%s%c]+", " "):gsub("^ ", ""):gmatch(CHARACTER) do
        if #characters == most then break end
        characters[#characters + 1] = character
    end
    local name = table.concat(characters):gsub(" $", "")
    return name ~= "" and name or nil
end

return EntityName
