---Reads a mesh's index data.
---
---It copies the indices out through `Mesh:getIndex` rather than `Mesh:lockIndexData`: that one takes
---a C function pointer, and a Lua function run as an FFI callback from C can crash LuaJIT when the
---call into C was made from compiled code (and a Lua callback passed there is never freed).
local ffi = require("ffi")

local MeshIndexData = {}

---Call `fn(indices, count)` with a copy of the mesh's index array (0-based `int*`), valid during the
---call.
---@param mesh Mesh
---@param fn fun(indices: ffi.cdata*, count: integer)
function MeshIndexData.read(mesh, fn)
    local count = mesh:getIndexCount()
    local indices = ffi.new("int[?]", math.max(1, count))
    for i = 0, count - 1 do indices[i] = mesh:getIndex(i) end
    fn(indices, count)
end

return MeshIndexData
