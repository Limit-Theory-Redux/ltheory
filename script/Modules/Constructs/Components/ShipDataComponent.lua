local Component = require("Core.ECS.Component")

---@class (exact) ShipMountSocket
---@field id? string
---@field socketId? string
---@field mountId? string
---@field position? Position|Vec3f
---@field localPosition? Position|Vec3f
---@field normal? Vec3f
---@field surfaceNormal? Vec3f
---@field direction? Vec3f
---@field facing? Vec3f
---@field localRotation? Quat
---@field sizeClass? string
---@field mountSizeClass? string
---@field allowedSizeClasses? string[]
---@field role? string
---@field mountRole? string
---@field arc? number degrees it turns to either side of dead ahead (all the way round if not given)
---@field zone? string
---@field side? string
---@field surfaceBand? string
---@field pairId? string
---@field footprintRadius? number
---@field forwardClearance? number

---@class (exact) ShipGenerationMetadata
---@field id? string
---@field version? integer
---@field seed? GameSeed
---@field archetype? string
---@field dimensions? { length?: number, beam?: number, height?: number }
---@field socketCount? integer

---@class (exact) ShipDataComponent: Component
---@field _shipType ShipType
---@field _hull integer|nil hull variant the mesh was made from
---@field _variant string|nil
---@field _class string|nil
---@field _generatedMesh Mesh|nil
---@field _generatedMountSockets ShipMountSocket[]
---@field _generatedEngines HullEnginePoint[]
---@field _generatedLamps HullLampPoint[]
---@field _generationMetadata ShipGenerationMetadata|nil
---@overload fun(self: ShipDataComponent, shipType: ShipType, hull: integer|nil): ShipDataComponent subclass internal
---@overload fun(shipType: ShipType, hull: integer|nil): ShipDataComponent subclass external
local ShipDataComponent = Subclass("ShipDataComponent", Component, function(
    self,
    shipType,
    hull
)
    self:setComponentName("ShipDataComponent")

    self._shipType = shipType -- Fighter, Capital, Basic, etc.
    self._hull = hull         -- Hull data used for generation
    self._variant = nil       -- Optional subtype (Surreal, Standard)
    self._class = nil         -- Ship class (e.g., "Interceptor")
    self._generatedMesh = nil -- Generated hull geometry in local coordinates
    self._generatedMountSockets = {}
    -- The engines' nozzles, in the hull's own space: { x, y, z, radius }
    -- (fore is +z, they fire toward -z). Empty when the generator gave none.
    self._generatedEngines = {}
    -- Where its glowing parts light the hull, in the engines' space:
    -- { x, y, z, size, r, g, b } (ShipModels.lampsOf)
    self._generatedLamps = {}
    self._generationMetadata = nil
end)

-- GETTERS
function ShipDataComponent:getShipType() return self._shipType end
function ShipDataComponent:getHull() return self._hull end
function ShipDataComponent:getVariant() return self._variant end
function ShipDataComponent:getClass() return self._class end
function ShipDataComponent:getGeneratedMesh() return self._generatedMesh end
function ShipDataComponent:getGeneratedMountSockets() return self._generatedMountSockets end
function ShipDataComponent:getGenerationMetadata() return self._generationMetadata end
function ShipDataComponent:getGeneratedEngines() return self._generatedEngines end
function ShipDataComponent:getGeneratedLamps() return self._generatedLamps end

-- SETTERS
---@param v ShipType
function ShipDataComponent:setShipType(v) self._shipType = v end
---@param v integer|nil
function ShipDataComponent:setHull(v) self._hull = v end
---@param v string|nil
function ShipDataComponent:setVariant(v) self._variant = v end
---@param v string|nil
function ShipDataComponent:setClass(v) self._class = v end
---@param v Mesh|nil
function ShipDataComponent:setGeneratedMesh(v) self._generatedMesh = v end
---@param v ShipMountSocket[]|nil
function ShipDataComponent:setGeneratedMountSockets(v) self._generatedMountSockets = v or {} end
---@param v ShipGenerationMetadata|nil
function ShipDataComponent:setGenerationMetadata(v) self._generationMetadata = v end
---@param v HullEnginePoint[]|nil
function ShipDataComponent:setGeneratedEngines(v) self._generatedEngines = v or {} end
---@param v HullLampPoint[]|nil
function ShipDataComponent:setGeneratedLamps(v) self._generatedLamps = v or {} end

return ShipDataComponent
