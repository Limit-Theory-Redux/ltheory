---The cargo a big ship carries, drawn with its hull: containers in its bays, ore in its hoppers, girders in
---its gantries (`FreighterHull.cargoMesh`). It is a mesh of its own beside the hull in the ship's render, the
---way empty mounts are (`TurretLoadoutGenerator:showEmpty`). It is built in five fill buckets (0, 25, 50, 75
---and 100%) the first time a design needs each, and shared by every ship of the design; a ship changes
---bucket by swapping its mesh, never by rebuilding its hull. Nothing is saved: the look follows the fill.
---Design: doc/script/ship-generators.md

local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local HullGenerators = require("Modules.Constructs.Managers.Generators.HullGenerators")

-- How many steps the fill is drawn in, past empty.
local BUCKETS = 4

---@class CargoLook
---@overload fun(): CargoLook
local CargoLook = Class("CargoLook", function(self)
    -- Each design's cargo meshes by bucket, by its hull mesh (weak: they go with the design).
    self.meshes = setmetatable({}, { __mode = "k" })
end)

---The bucket a fill is drawn in: 0 for empty, else 1..BUCKETS (a little cargo shows as the first).
---@param fill number 0..1
---@return integer
function CargoLook.bucketOf(fill)
    if fill <= 0 then return 0 end
    return math.max(1, math.min(BUCKETS, math.floor(fill * BUCKETS + 0.5)))
end

---The cargo mesh of a design's hull in a bucket, built the first time it is asked for (false for none).
---@param hull Mesh the design's hull mesh
---@param generator table its generator record
---@param bucket integer
---@return Mesh|false
function CargoLook:meshOf(hull, generator, bucket)
    local byBucket = self.meshes[hull]
    if not byBucket then
        byBucket = {}
        self.meshes[hull] = byBucket
    end
    local mesh = byBucket[bucket]
    if mesh == nil then
        local maker = HullGenerators:get(generator.id)
        mesh = maker and maker.cargoMesh and maker.cargoMesh(generator, bucket / BUCKETS, generator.seed or 0)
            or false
        if mesh then
            -- Shaded as the hull is: over its reach of the hull's radius, darkened as the hull was.
            GenUtil.ComputeAO(mesh, (generator.aoReach or 0.3) * hull:getRadius())
            HullMaterials.scaleAlbedo(mesh, HullMaterials.albedoOf(hull))
        end
        byBucket[bucket] = mesh
    end
    return mesh
end

---Shows a ship's cargo at `fill` (0..1): its render draws the design's mesh for that bucket beside the hull,
---in the hull's material, and drops the one it drew before. A ship whose generator builds no cargo look is
---left as it is.
---@param ship Entity
---@param fill number
---@return Mesh|nil mesh the cargo mesh it now draws
function CargoLook:show(ship, fill)
    local render = ship:get(Rendering.Render)
    local data = ship:get(Constructs.ShipData)
    local generator = data and data:getGenerationMetadata()
    local meshes = render and render:getMeshes()
    local hull = type(meshes) == "table" and meshes[1]
    if not (generator and generator.cargo and hull and hull.mesh) then return nil end
    local bucket = CargoLook.bucketOf(fill)
    if render.cargoBucket == bucket then return nil end
    render.cargoBucket = bucket
    local mesh = bucket > 0 and self:meshOf(hull.mesh, generator, bucket) or false
    local list = {}
    for _, entry in ipairs(meshes) do
        if not entry.cargoLook then list[#list + 1] = entry end
    end
    -- Detail: not drawn while the hull draws its coarsest level (`RenderComponent:setLods`).
    if mesh then list[#list + 1] = { mesh = mesh, material = hull.material, cargoLook = true, detail = true } end
    render:setMeshes(list)
    return mesh or nil
end

return CargoLook()
