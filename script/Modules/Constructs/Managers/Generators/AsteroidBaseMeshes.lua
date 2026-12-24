-- What an asteroid base (`AsteroidBaseGenerator`) is drawn with: its rock and its kit in their materials.
local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

local AsteroidBaseMeshes = {}

---A station generation's hull material grimed by `grime` (0..1): its paint and accent darker, fewer of
---its windows lit, weathered at least as much; the generation itself when there is nothing to grime.
local function grimed(generation, grime)
    if not (generation and generation.material) or not grime or grime <= 0 then return generation end
    local g = {}
    for k, v in pairs(generation) do g[k] = v end
    local material = {}
    for k, v in pairs(generation.material) do material[k] = { v[1], v[2], v[3], v[4] } end
    local dim = 1 - grime
    for _, key in ipairs({ "hullColor", "accentColor" }) do
        local c = material[key]
        if c then c[1], c[2], c[3] = c[1] * dim, c[2] * dim, c[3] * dim end
    end
    if material.windows then material.windows[2] = material.windows[2] * dim end
    if material.features then material.features[3] = math.max(material.features[3], grime) end
    g.material = material
    return g
end

---The meshes a base is drawn with: its rock (`rockMesh`) in the asteroid material and its ore, its kit in its
---style's hull material grimed as its look has it (occlusion and albedo set once), and its moving parts' meshes,
---each with its part; and the wear its kit is drawn with (`HullMaterials.setWear` on the entity that draws it).
---In a task, it yields between its meshes.
---@param base AsteroidBase
---@param rockMesh Mesh|nil
---@return table { host = MeshWithMaterial, kit = MeshWithMaterial|nil, parts = { {mesh, material, part} },
---wear = {age, upkeep}|nil }
function AsteroidBaseMeshes.of(base, rockMesh)
    local Materials = require("Shared.Registries.Materials")
    local AsteroidOre = require("Modules.CelestialObjects.Systems.AsteroidOre")
    local HullMaterials = require("Shared.Helpers.HullMaterials")
    local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
    local out = { parts = {}, wear = base.look and base.look.wear }
    local host = base.host
    if not host then return out end
    local rock = Materials.AsteroidProc:instance()
    AsteroidProcMesh.writeSurface(rock:params(), host.spec)
    local ore, richness = AsteroidOre.forComposition(host.seed, host.spec.composition)
    AsteroidOre.writeMaterial(rock, ore, richness, AsteroidOre.veinsFor(host.spec, host.xform))
    rock:commit()
    FrameScheduler:checkpoint()
    out.host = { mesh = rockMesh, material = rock }
    local kit = base.kit
    if kit and kit.mesh then
        if not kit.prepared then
            -- Occlusion over about a module's girth: a longer reach would darken a module by its neighbours.
            local reach = base.kitUnitM / base.hostRadiusM * 1.5
            -- A grimed kit is darker all over, its paint and its bare metal.
            local albedo = 0.15 * (1 - 0.85 * (base.look and base.look.grime or 0))
            for _, mesh in ipairs({ kit.mesh, kit.shape }) do
                GenUtil.ComputeAO(mesh, reach)
                HullMaterials.scaleAlbedo(mesh, albedo)
                FrameScheduler:checkpoint()
            end
            for _, part in ipairs(kit.parts) do
                GenUtil.ComputeAO(part.mesh, reach)
                HullMaterials.scaleAlbedo(part.mesh, albedo)
                FrameScheduler:checkpoint()
            end
            kit.prepared = true
        end
        local material = HullMaterials.of(base.seed, grimed(kit.generation, base.look and base.look.grime))
            or Materials.Metal:instance()
        out.kit = { mesh = kit.mesh, material = material }
        out.shape = kit.shape
        for _, part in ipairs(kit.parts) do out.parts[#out.parts + 1] = { mesh = part.mesh, material = material,
            part = part } end
    end
    return out
end

return AsteroidBaseMeshes
