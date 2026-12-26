local Component = require("Core.ECS.Component")

---An entity's name ("Bropo II", "Ciash Compact"), and the kind it was made as ("PlanetEntity") for one
---nothing has named yet. A `label` stands in for the name wherever a player reads it, without replacing it:
---"You" on the ship the player flies (`PlayerManager`). `getName` gives what a player reads; `getTrueName`
---what is kept or passed on, which is never the label: the player may fly another ship when it is read.
---`getOwnName` is only the name, nil while it has none.
---@class NameComponent: Component
---@field name string|nil its own name
---@field kind string|nil what it was made as
---@field first string|nil what it was called before it was first renamed (`rename`)
---@field label string|nil what a player reads in place of its name; never saved
---@overload fun(self: NameComponent, name: string|nil, kind: string|nil): NameComponent subclass internal
---@overload fun(name: string|nil, kind: string|nil): NameComponent subclass external
local NameComponent = Subclass("NameComponent", Component, function(self, name, kind)
    self:setComponentName("NameComponent")

    self:setName(name)
    self.kind = kind
end)

---Names it.
---@param name string|nil
function NameComponent:setName(name)
    if name == "" then name = nil end
    self.name = name
end

---Gives it another name, and keeps the one it had first (`getFirstName`).
---@param name string
function NameComponent:rename(name)
    self.first = self:getFirstName()
    self:setName(name)
end

---What it was called before anyone renamed it, else its name, else its kind: for what is worked out from
---a name once and stays with the entity (a hull's wear, a save's key). Not for a player to read.
---@return string
function NameComponent:getFirstName()
    return self.first or self.name or self.kind or "Entity"
end

---Has a player read `label` in place of the name; nil for the name again.
---@param label string|nil
function NameComponent:setLabel(label)
    self.label = label
end

local PLAIN = { SpaceshipEntity = "Ship", SpaceStationEntity = "Station" }

---A class name in plain words ("SpaceDustEntity" is "Space dust"); any other text as it is.
---@param text string|nil
---@return string|nil
function NameComponent.plain(text)
    if not text then return nil end
    local word = PLAIN[text]
    if word then return word end
    if not text:find("^%u%a*Entity$") then return text end
    local words = text:sub(1, -7):gsub("(%l)(%u)", "%1 %2")
    word = words:sub(1, 1) .. words:sub(2):lower()
    PLAIN[text] = word
    return word
end

---Its own name, else its kind in plain words.
---@return string
function NameComponent:getTrueName()
    return NameComponent.plain(self.name or self.kind) or "Entity"
end

---What a player reads: the label, else `getTrueName`.
---@return string
function NameComponent:getName()
    return self.label or self:getTrueName()
end

---Its own name, or nil while nothing has named it.
---@return string|nil
function NameComponent:getOwnName()
    return self.name
end

---The kind it was made as ("PlanetEntity"), or nil.
---@return string|nil
function NameComponent:getKind()
    return self.kind
end

return NameComponent
