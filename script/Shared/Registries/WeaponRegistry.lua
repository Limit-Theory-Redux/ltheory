---Registry of base and procedural weapon definitions.
---resolveIdentity() maps a numeric enum id or a procedural canonical key to
---its definition (via ProceduralCatalog); also exposes laser profile,
---presentation and DPS lookups used by the loadout and weapon systems.
local ProceduralCatalog = require("Shared.Content.ProceduralCatalog")

---@class (exact) WeaponRegistry
---@field _definitions table<integer, WeaponDefinition>
---@field _order integer[]
local WeaponRegistry = {
    _definitions = {},
    _order = {},
}

---Register a ship weapon definition by its enum ID.
---@param id integer
---@param definition WeaponDefinition
---@return WeaponDefinition
function WeaponRegistry:new(id, definition)
    assert(type(id) == "number" and id > 0, "weapon ID must be a positive number")
    assert(rawtype(definition) == "table", "weapon definition must be a table")

    local existing = self._definitions[id]
    if existing then
        Log.Warn("Ship weapon already registered: %s", tostring(id))
        return existing
    end

    definition.id = id
    self._definitions[id] = definition
    table.insert(self._order, id)
    return definition
end

---@param weaponId integer|nil
---@param weaponRef ProceduralContentRef|nil
---@return WeaponDefinition|nil
function WeaponRegistry:resolveIdentity(weaponId, weaponRef)
    if weaponRef and (weaponRef.kind == Enums.Weapon.IdentityKind.Procedural
            or weaponRef.canonicalKey)
    then
        -- the catalog holds every kind of procedural content; a weapon ref names a weapon
        local weapon = ProceduralCatalog:resolve(weaponRef)
        ---@cast weapon WeaponDefinition|nil
        return weapon
    end
    if weaponId ~= nil then
        return self:get(weaponId)
    end
    return nil
end

---@param id integer
---@return WeaponDefinition|nil
function WeaponRegistry:get(id)
    return self._definitions[id]
end

---@param id integer
---@return boolean
function WeaponRegistry:has(id)
    return self._definitions[id] ~= nil
end

---@return integer[]
function WeaponRegistry:getIds()
    return self._order
end

---@param weapon WeaponDefinition
---@return LaserProfileDefinition|nil
function WeaponRegistry:getLaserProfile(weapon)
    return weapon and weapon.laserProfile or nil
end

---@param weapon WeaponDefinition
---@return WeaponVisual|nil
function WeaponRegistry:getPresentation(weapon)
    local profile = self:getLaserProfile(weapon)
    if profile then
        return profile.presentation
    end
    return weapon and weapon.effect and weapon.effect.visual or nil
end

--- What a beam does each second it is lit: the weapon's own figure (the laser
--- profile's is only for a weapon that sets none). LoadoutRangePolicy.weaponRawDps
--- gives it averaged over the wait between shots.
---@param weapon WeaponDefinition
---@return number
function WeaponRegistry:getDamagePerSecond(weapon)
    if weapon and weapon.damagePerSecond then return weapon.damagePerSecond end
    local profile = self:getLaserProfile(weapon)
    return profile and profile.damagePerSecond or 0
end

setmetatable(WeaponRegistry, {
    ---@param self WeaponRegistry
    ---@param id integer|string
    ---@return WeaponDefinition|nil
    __index = function(self, id)
        local defs = rawget(self, "_definitions") --[[@as table<integer, WeaponDefinition>]]
        local definition = defs[id --[[@as integer]]]
        if definition then
            return definition
        end
        return rawget(WeaponRegistry, id)
    end,
})

return WeaponRegistry
