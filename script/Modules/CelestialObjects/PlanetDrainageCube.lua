--- A terrain world's drainage map (`PlanetDrainage`) as the cube its height readers sample: one texel a cell, its
--- valley depth (`h`), at the cell's place on its face (as `PlanetHeight`'s texels). The bake (gen/planet), the
--- terrain's patches (gen/terrain_patch) and the readback (gen/planet_height) bind it and carve the ground alike
--- (include/planet_height's `planetCarved`); a world without a map binds a cube of zeros and carves nothing.
--- Maps are kept by look, in memory only: a load solves its worlds again.
--- Design: doc/script/planets.md (Drainage)
local PlanetDrainageCube = {}

local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")

local byLook = setmetatable({}, { __mode = "k" })

---The cube of a map's valley depths.
---@param map PlanetDrainageMap
---@return TexCube
function PlanetDrainageCube.build(map)
    local n, depth = map.n, map.depth
    local cube = TexCube.Create(n, TexFormat.R16F)
    for face = 0, 5 do
        local bytes = Bytes.Create(n * n * 4)
        local first = face * n * n
        for k = first, first + n * n - 1 do bytes:writeF32(depth[k]) end
        bytes:rewind()
        cube:setDataBytes(bytes, CubeFace.Get(face), 0, TexFormat.R32F, DataFormat.Float)
    end
    return cube
end

---Keeps a world's solved map for its look's readers.
---@param look PlanetLookValues
---@param map PlanetDrainageMap
function PlanetDrainageCube.set(look, map)
    byLook[look] = { map = map, cube = PlanetDrainageCube.build(map) }
end

---The cube a look's readers bind, and whether they carve: the world's map, or zeros and 0.
---@param look PlanetLookValues
---@return TexCube cube
---@return number carve 1 or 0
function PlanetDrainageCube.of(look)
    local kept = byLook[look]
    if kept then return kept.cube, 1 end
    return GenUtil.zeroCube(), 0
end

---A look's solved map, if it has one.
---@param look PlanetLookValues
---@return PlanetDrainageMap|nil
function PlanetDrainageCube.map(look)
    local kept = byLook[look]
    return kept and kept.map
end

---Forgets a look's map (a test's world, solved again).
---@param look PlanetLookValues
function PlanetDrainageCube.clear(look)
    byLook[look] = nil
end

return PlanetDrainageCube
