local Component = require("Core.ECS.Component")

---How a dust cloud lies, in its own unit (`size` world units): x along its orbit, y across the
---orbit's plane, z toward the body it orbits (doc/script/nebula-clouds.md).
---@class DustCloudShape
---@field kind string "trojan", "wake", "collision" or "trail"
---@field size number world units per unit of the cloud
---@field body Vec3f the body's radii along x, y and z
---@field bow number how far its ends bend toward z (z = bow x^2)
---@field taper number 0 a cigar .. 1 a trail that widens and thins out behind a head at +x
---@field shear number how far the orbit's shear draws its threads out along x (1: not at all)
---@field depth number how much dust it holds, against the config's `thickness`
---@field seed Vec3f where in the noise it lies
---@field normal Vec3f its y axis in the world: the normal of the orbit it lies on
---@field along Vec3f its x axis as it was made (its orbit turns it round `normal`)

---A local dust cloud round the entity's position: what `DustCloudVolumes` bakes and the space fog
---draws.
---@class NebulaCloudComponent: Component
---@overload fun(self: NebulaCloudComponent, shape: DustCloudShape): NebulaCloudComponent subclass internal
---@overload fun(shape: DustCloudShape): NebulaCloudComponent subclass external
local NebulaCloudComponent = Subclass("NebulaCloudComponent", Component, function(self, shape)
    self:setComponentName("CelestialNebulaCloud")

    self.shape = shape
end)

-- Past this many of the body's radii from its middle there is next to no dust (a tenth of the middle's).
local EDGE = 1.45

---How far from its middle a cloud of `shape` reaches, in world units.
---@param shape DustCloudShape
---@return number
function NebulaCloudComponent.reachOf(shape)
    local b = shape.body
    -- A trail runs further behind its head than the body does
    return shape.size * EDGE * math.max(b.x * (1 + 0.4 * shape.taper), b.y, b.z + shape.bow * b.x * b.x)
end

---@return DustCloudShape
function NebulaCloudComponent:getShape() return self.shape end

---@return number world units
function NebulaCloudComponent:getBoundingRadius() return NebulaCloudComponent.reachOf(self.shape) end

---How much dust a cloud holds at (x, y, z) from its middle in the world, 1 in its middle, without its
---threads (the body gen/dust_cloud.glsl fills with them).
---@param shape DustCloudShape
---@param ax Vec3f its x axis in the world
---@param ay Vec3f
---@param az Vec3f
---@param x number
---@param y number
---@param z number
---@return number
function NebulaCloudComponent.coverAt(shape, ax, ay, az, x, y, z)
    local b, size = shape.body, shape.size
    local u = (x * ax.x + y * ax.y + z * ax.z) / size
    local v = (x * ay.x + y * ay.y + z * ay.z) / size
    local w = (x * az.x + y * az.y + z * az.z) / size
    local qx, qy, qz = u / b.x, v / b.y, (w - shape.bow * u * u) / b.z
    return math.exp(-1.1 * (qx * qx + qy * qy + qz * qz))
end

return NebulaCloudComponent
