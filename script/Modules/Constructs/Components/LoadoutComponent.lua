local Component = require("Core.ECS.Component")
local Fittings = require("Shared.Registries.Fittings")

--- What a ship is fitted with: a weapon in each of its mounts and a module in
--- each of its slots, by fitting id (`Shared/Registries/Fittings.lua`).
---
--- The component is only the record. Taking the goods out of a hangar, seeing
--- that a weapon fits the mount, and working the stats out of the fit are
--- `Modules/Constructs/Systems/ShipFittingSystem.lua`.
---@class (exact) LoadoutComponent: Component
---@field weapons table<string, integer> mount id -> fitting id
---@field modules table<integer, integer> slot -> fitting id
---@field moduleSlots integer
---@field auxiliaries table<integer, integer> auxiliary slot -> fitting id
---@field auxiliarySlots integer
---@field keystones table<integer, integer> keystone slot -> fitting id
---@field keystoneSlots integer
---@field trait FittingDefinition|nil what the hull itself does (Hulls `traits`)
---@field stats table<string, number>
---@field base table<string, number>|nil
---@field baseCargoMass number|nil
---@field hullClass string|nil
---@field flownByPlayer boolean|nil the player's own ship: their faction's hull refit reaches it
---@field revision integer runtime-only monotonic counter incremented on loadout mutations
local LoadoutComponent = Subclass("LoadoutComponent", Component, function(self, moduleSlots, auxiliarySlots, keystoneSlots)
    self:setComponentName("ConstructLoadout")
    --- mount id -> fitting id
    self.weapons = {}
    --- slot number (1..moduleSlots) -> fitting id
    self.modules = {}
    self.moduleSlots = moduleSlots or 0
    --- slot number (1..auxiliarySlots) -> fitting id
    self.auxiliaries = {}
    self.auxiliarySlots = auxiliarySlots or 0
    --- slot number (1..keystoneSlots) -> fitting id (Capital-only)
    self.keystones = {}
    self.keystoneSlots = keystoneSlots or 0
    --- The stats the fit comes to, worked out by ShipFittingSystem:apply.
    self.stats = {}
    --- Runtime-only revision counter bumped on every loadout mutation.
    self.revision = 1
end)

---@class (exact) LoadoutComponent
---@overload fun(self: LoadoutComponent, moduleSlots: integer|nil, auxiliarySlots: integer|nil, keystoneSlots: integer|nil): LoadoutComponent subclass internal
---@overload fun(moduleSlots: integer|nil, auxiliarySlots: integer|nil, keystoneSlots: integer|nil): LoadoutComponent subclass external

--- Bump the revision counter after direct mutations to loadout tables.
function LoadoutComponent:markDirty()
    self.revision = (self.revision or 0) + 1
end

---@param count integer how many module slots the hull has
function LoadoutComponent:setModuleSlots(count)
    self.moduleSlots = math.max(0, math.floor(count or 0))
    for slot in pairs(self.modules) do
        if slot > self.moduleSlots then self.modules[slot] = nil end
    end
    self:markDirty()
end

---@return integer
function LoadoutComponent:getModuleSlots()
    return self.moduleSlots
end

---@param count integer how many Auxiliary (A) slots the hull has
function LoadoutComponent:setAuxiliarySlots(count)
    self.auxiliarySlots = math.max(0, math.floor(count or 0))
    for slot in pairs(self.auxiliaries) do
        if slot > self.auxiliarySlots then self.auxiliaries[slot] = nil end
    end
    self:markDirty()
end

---@return integer
function LoadoutComponent:getAuxiliarySlots()
    return self.auxiliarySlots
end

---@param count integer how many Keystone (K) slots the hull has (Capital-only)
function LoadoutComponent:setKeystoneSlots(count)
    self.keystoneSlots = math.max(0, math.floor(count or 0))
    for slot in pairs(self.keystones) do
        if slot > self.keystoneSlots then self.keystones[slot] = nil end
    end
    self:markDirty()
end

---@return integer
function LoadoutComponent:getKeystoneSlots()
    return self.keystoneSlots
end

--- The fitting in a module slot.
---@param slot integer
---@return FittingDefinition|nil
function LoadoutComponent:getModule(slot)
    local id = self.modules[slot]
    return id and Fittings:get(id) or nil
end

---@param slot integer
---@param def FittingDefinition|nil nil to empty the slot
function LoadoutComponent:setModule(slot, def)
    if slot < 1 or slot > self.moduleSlots then return end
    self.modules[slot] = def and def.id or nil
    self:markDirty()
end

--- The fitting in an Auxiliary (A) slot.
---@param slot integer
---@return FittingDefinition|nil
function LoadoutComponent:getAuxiliary(slot)
    local id = self.auxiliaries[slot]
    return id and Fittings:get(id) or nil
end

---@param slot integer
---@param def FittingDefinition|nil nil to empty the slot
function LoadoutComponent:setAuxiliary(slot, def)
    if slot < 1 or slot > self.auxiliarySlots then return end
    self.auxiliaries[slot] = def and def.id or nil
    self:markDirty()
end

--- The fitting in a Keystone (K) slot.
---@param slot integer
---@return FittingDefinition|nil
function LoadoutComponent:getKeystone(slot)
    local id = self.keystones[slot]
    return id and Fittings:get(id) or nil
end

---@param slot integer
---@param def FittingDefinition|nil nil to empty the slot
function LoadoutComponent:setKeystone(slot, def)
    if slot < 1 or slot > self.keystoneSlots then return end
    self.keystones[slot] = def and def.id or nil
    self:markDirty()
end

--- The weapon in a mount.
---@param mountId string
---@return FittingDefinition|nil
function LoadoutComponent:getWeapon(mountId)
    local id = self.weapons[mountId]
    return id and Fittings:get(id) or nil
end

---@param mountId string
---@param def FittingDefinition|nil nil to strip the mount
function LoadoutComponent:setWeapon(mountId, def)
    self.weapons[mountId] = def and def.id or nil
    self:markDirty()
end

--- A fitted module and the slot it is in.
---@class (exact) FittedModule
---@field slot integer
---@field fitting FittingDefinition

--- Every module fitted, slot order.
---@return FittedModule[]
function LoadoutComponent:listModules()
    ---@type FittedModule[]
    local rows = {}
    for slot = 1, self.moduleSlots do
        local def = self:getModule(slot)
        if def then rows[#rows + 1] = { slot = slot, fitting = def } end
    end
    return rows
end

--- Every Auxiliary (A) module fitted, slot order.
---@return FittedModule[]
function LoadoutComponent:listAuxiliaries()
    ---@type FittedModule[]
    local rows = {}
    for slot = 1, self.auxiliarySlots do
        local def = self:getAuxiliary(slot)
        if def then rows[#rows + 1] = { slot = slot, fitting = def } end
    end
    return rows
end

--- Every Keystone (K) core fitted, slot order.
---@return FittedModule[]
function LoadoutComponent:listKeystones()
    ---@type FittedModule[]
    local rows = {}
    for slot = 1, self.keystoneSlots do
        local def = self:getKeystone(slot)
        if def then rows[#rows + 1] = { slot = slot, fitting = def } end
    end
    return rows
end

--- Every fitting on the ship (weapons, modules, auxiliaries, keystones):
--- what would go back to the hangar if the ship were stripped.
---@return FittingDefinition[]
function LoadoutComponent:listAll()
    ---@type FittingDefinition[]
    local all = {}
    -- By mount, so two guns of a size always come in the same order: a Vow
    -- Engine speaks through the first of the largest
    ---@type string[]
    local mounts = {}
    for mountId in pairs(self.weapons) do mounts[#mounts + 1] = mountId end
    table.sort(mounts)
    for _, mountId in ipairs(mounts) do
        local def = Fittings:get(self.weapons[mountId])
        if def then all[#all + 1] = def end
    end
    for _, row in ipairs(self:listModules()) do all[#all + 1] = row.fitting end
    for _, row in ipairs(self:listAuxiliaries()) do all[#all + 1] = row.fitting end
    for _, row in ipairs(self:listKeystones()) do all[#all + 1] = row.fitting end
    return all
end

--- The modules, auxiliaries, and keystones that do something on command, then
--- the hull itself.
---@return FittedModule[]
function LoadoutComponent:listAbilities()
    ---@type FittedModule[]
    local rows = {}
    for _, row in ipairs(self:listModules()) do
        if row.fitting:isActive() then rows[#rows + 1] = row end
    end
    for _, row in ipairs(self:listAuxiliaries()) do
        if row.fitting:isActive() then rows[#rows + 1] = row end
    end
    for _, row in ipairs(self:listKeystones()) do
        if row.fitting:isActive() then rows[#rows + 1] = row end
    end
    if self.trait and self.trait:isActive() then rows[#rows + 1] = { slot = 1, fitting = self.trait } end
    return rows
end

--- Whether a module of this kind is fitted (one mining laser is enough).
---@param abilityKey string
---@return FittingDefinition|nil
---@return integer|nil slot
function LoadoutComponent:findAbility(abilityKey)
    for _, row in ipairs(self:listAbilities()) do
        if row.fitting.ability.key == abilityKey then return row.fitting, row.slot end
    end
    return nil
end

--- A stat the fit came to, after `ShipFittingSystem:apply`.
---@param stat string
---@param fallback number|nil
---@return number
function LoadoutComponent:getStat(stat, fallback)
    local value = self.stats[stat]
    if value == nil then return fallback or 0 end
    return value
end

---@param stats table<string, number>
function LoadoutComponent:setStats(stats)
    self.stats = stats or {}
end

return LoadoutComponent
