-- Worker script of hull generation (`HullJobs`): runs a hull generator (`HullGenerators:generate`), or cuts a hull
-- into the pieces it breaks into (`HullCutter`), or builds an asteroid base's fittings
-- (`AsteroidBaseGenerator:fit`), on a `TaskQueue` worker thread, so a big hull is made while the frames go on. A
-- task is { id, seed, params, path }, { cut, seed, path } (the hull's mesh in `path`) or { fit, seed, path } (the
-- rock's in `path`); what it made comes back packed (`HullTransfer`), its meshes in files named after `path`. The
-- main state reads them back and does what needs the GPU (the occlusion bake) itself.
-- The game's own paths first: a LUA_PATH set for another LuaJIT must not shadow its modules.
package.path = './engine/lib/phx/script/?.lua;./script/?.lua;./script/?/__init__.lua;'
    .. './script/?.ext.lua;./script/?.ffi.lua;' .. package.path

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
local HullCutter = require("Shared.Generation.Hulls.HullCutter")
local HullTransfer = require("Shared.Generation.Hulls.HullTransfer")

---@param request table { id: string, seed: integer, params: table, path: string } | { cut, seed, path }
--- | { fit, seed, path }
---@return table { made }
Run = WorkerFunction.Create(function(request)
    local made
    if request.cut or request.fit then
        local mesh = Mesh.FromBytes(Bytes.Load(request.path))
        os.remove(request.path)
        if request.cut then
            made = HullCutter.cut(mesh, request.cut, request.seed)
        else
            local AsteroidBaseGenerator = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
            made = AsteroidBaseGenerator:fit(HullTransfer.unpack(request.fit), mesh)
        end
    else
        made = HullGenerators:generate(request.id, request.seed, HullTransfer.unpack(request.params))
    end
    local packed = HullTransfer.pack(made, request.path)
    -- A hull leaves tens of megabytes of tables behind: gone before the next, where no frame waits.
    -- (LuaJIT's compiled code keeps the functions it was made from, and with them what they hold: a hull's meshes.)
    made = nil
    jit.flush()
    collectgarbage("collect")
    return { made = packed }
end)
