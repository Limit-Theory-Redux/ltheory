local Component = require("Core.ECS.Component")

---One soft ellipsoid of a nebula cloud: where it sits in the cloud, its radii
---(axis-aligned in world space), how dense it is (negative: it carves the
---cloud's other blobs) and the tint of the light it scatters.
---@class NebulaBlob
---@field offset Vec3f from the cloud's centre, world units
---@field radii Vec3f world units
---@field density number relative to the cloud's density; < 0 carves
---@field color Vec3f the gas's glow where it lies shielded from the star (deep)
---@field glow Vec3f|nil its glow where the star's light falls on it hard (hot; `color` without one)

---A local nebula or dust cloud: a handful of soft ellipsoids that add to the
---space haze's density, or carve it out, round the entity's position. The
---space fog's froxel grid holds them (light/fog_fill); NebulaCloudSystem gives the
---renderer the nearest ones and answers whether a point or a body is inside.
---@class NebulaCloudComponent: Component
---@overload fun(self: NebulaCloudComponent, blobs: NebulaBlob[], density: number): NebulaCloudComponent subclass internal
---@overload fun(blobs: NebulaBlob[], density: number): NebulaCloudComponent subclass external
local NebulaCloudComponent = Subclass("NebulaCloudComponent", Component, function(self, blobs, density)
    self:setComponentName("CelestialNebulaCloud")

    self.blobs = blobs or {}
    self.density = density or 1.0

    -- The radius of a sphere round the centre holding every blob (for culling
    -- and the cloud's trigger)
    local r = 0
    for _, b in ipairs(self.blobs) do
        if b.density > 0 then
            local extent = b.offset:length() + math.max(b.radii.x, b.radii.y, b.radii.z)
            r = math.max(r, extent)
        end
    end
    self.boundingRadius = r
end)

---@return NebulaBlob[]
function NebulaCloudComponent:getBlobs() return self.blobs end

---@return number
function NebulaCloudComponent:getDensity() return self.density end

---@return number world units
function NebulaCloudComponent:getBoundingRadius() return self.boundingRadius end

---A blob's soft profile at a point (its offset from the blob's centre, `dx`, `dy`, `dz`), in the
---blob's radii `radii`: full at its centre, 0 at its shell and beyond.
---@param dx number
---@param dy number
---@param dz number
---@param radii Vec3f
---@return number
function NebulaCloudComponent.blobProfile(dx, dy, dz, radii)
    dx, dy, dz = dx / radii.x, dy / radii.y, dz / radii.z
    local q = dx * dx + dy * dy + dz * dz
    if q >= 1 then return 0 end
    return (1 - q) * (1 - q)
end

return NebulaCloudComponent
