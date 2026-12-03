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

---The cloud's density at a point relative to its centre (0 outside): the sum
---of its additive blobs' soft profiles, times what its carving blobs leave.
---@param rel Vec3f point minus the cloud's centre
---@return number
function NebulaCloudComponent:densityAt(rel)
    local add, keep = 0, 1
    for _, b in ipairs(self.blobs) do
        local dx = (rel.x - b.offset.x) / b.radii.x
        local dy = (rel.y - b.offset.y) / b.radii.y
        local dz = (rel.z - b.offset.z) / b.radii.z
        local q = dx * dx + dy * dy + dz * dz
        if q < 1 then
            local f = (1 - q) * (1 - q) -- soft: full at the centre, 0 at the shell
            if b.density > 0 then
                add = add + b.density * f
            else
                keep = keep * (1 - math.min(1, -b.density) * f)
            end
        end
    end
    return self.density * add * keep
end

return NebulaCloudComponent
