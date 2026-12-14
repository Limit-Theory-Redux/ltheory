-- Worker script of hull generation (`HullJobs`): runs a hull generator (`HullGenerators:generate`) on a
-- `TaskQueue` worker thread, so a big hull is made while the frames go on. A task is { id, seed,
-- params, path }; the mesh is written to `path` (its bytes, `Mesh:save`), the rest comes back as the
-- result: the generator record, the mouth and the slots as flat x, y, z triples (a payload carries no
-- sequence of tables). The main state reads the mesh back (`Mesh.FromBytes`) and does what needs the
-- GPU (the occlusion bake) itself.
-- The game's own paths first: a LUA_PATH set for another LuaJIT must not shadow its modules.
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;' .. package.path

require('Init')

-- The globals the generators read, loaded as the main state's start (`Main.lua`) loads them: the app's
-- config, the enums, the config files and the types.
dofile('./script/Config/App.lua')
for _, fname in ipairs(io.listdirex(Config.paths.enums)) do dofile(Config.paths.enums .. fname) end
pcall(require, "Shared.Registries.Items")
for _, fpath in ipairs(io.listdir('./script/Config', true)) do
    if fpath ~= "./script/Config/App.lua" and not fpath:find("__init__") and not fpath:find("Rulesets")
        and not fpath:find("Scenarios") then
        pcall(dofile, fpath)
    end
end
for _, fname in ipairs(io.listdirex(Config.paths.types)) do dofile(Config.paths.types .. fname) end

local WorkerFunction = require("Core.Util.WorkerFunction")
local HullGenerators = require("Modules.Constructs.Managers.Generators.HullGenerators")

---@param points table[]|nil Each {x, y, z}
---@return number[]|nil
local function flat(points)
    if not points or #points == 0 then return nil end
    local out = {}
    for _, p in ipairs(points) do
        out[#out + 1], out[#out + 2], out[#out + 3] = p.x, p.y, p.z
    end
    return out
end

---@param request table { id: string, seed: integer, params: table|nil, path: string }
---@return table { vertices, generator, mouth, slots }
Run = WorkerFunction.Create(function(request)
    local result = HullGenerators:generate(request.id, request.seed, request.params)
    result.mesh:save(request.path)
    return {
        vertices = result.mesh:getVertexCount(),
        generator = result.generator,
        mouth = result.mouth,
        slots = flat(result.slots),
    }
end)
