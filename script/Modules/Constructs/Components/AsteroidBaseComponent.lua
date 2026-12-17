local Component = require("Core.ECS.Component")

--- A station built into a carved rock (doc/script/asteroid-bases.md): what it was built from, which a
--- save keeps (`type`, the rock's `hostSeed` and `archetype`; the rest is rebuilt from the station's seed),
--- and what drawing it needs. `AsteroidBaseSystem` swaps its rock's level of detail (`hostEntry.mesh`,
--- one of `lods`) by its size on screen and puts its lights out when it dies.
---@class AsteroidBaseComponent: Component
---@field type string Its base type (`Rulesets.Bases.Standard.types`)
---@field hostSeed integer Its rock's seed
---@field archetype string Its rock's archetype
---@field fingerprint any Its rock's fingerprint (`AsteroidProcMesh.fingerprint`)
---@field stealth number How large a thing its signal is (a station's is 1)
---@field clearanceRadius number How far round its middle no field rock stands (game units)
---@field scale number Game units per rock unit (its rock's radius)
---@field hostEntry table Its render list's entry for the rock ({ mesh, material })
---@field lods Mesh[] Its rock by level of detail, finest first
---@field lod integer The level drawn
---@field lights Entity[] Its own lights (the chamber's)
---@field dark boolean Whether its lights were put out (it died)
---@field base AsteroidBase The generator's result
---@overload fun(self: AsteroidBaseComponent, spec: table): AsteroidBaseComponent subclass internal
---@overload fun(spec: table): AsteroidBaseComponent subclass external
local AsteroidBaseComponent = Subclass("AsteroidBaseComponent", Component, function(self, spec)
    self:setComponentName("AsteroidBase")
    spec = spec or {}
    self.type = spec.type
    self.hostSeed = spec.hostSeed
    self.archetype = spec.archetype
    self.fingerprint = spec.fingerprint
    self.stealth = spec.stealth or 1
    self.clearanceRadius = spec.clearanceRadius or 0
    self.scale = spec.scale or 1
    self.hostEntry = spec.hostEntry
    self.lods = spec.lods or {}
    self.lod = spec.lod or 1
    self.lights = spec.lights or {}
    self.dark = false
    self.base = spec.base
end)

---@return string
function AsteroidBaseComponent:getType() return self.type end

---@return number
function AsteroidBaseComponent:getStealth() return self.stealth end

---@return number
function AsteroidBaseComponent:getClearanceRadius() return self.clearanceRadius end

return AsteroidBaseComponent
