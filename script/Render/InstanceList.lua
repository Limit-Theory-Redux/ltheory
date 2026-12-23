--- A growing list of instances for one instanced draw (`pass:drawMeshInstanced`), refilled every
--- frame without garbage. What an instance's matrix and colour carry is the shader's business: a
--- transform (`include/instanced.glsl`) or packed values of its own.
---
---     local list = InstanceList()
---     list:reset()
---     local m, color = list:add()   -- float[16], float[4], to fill in at once
---     list:draw(pass, mesh)
local ffi = require('ffi')

---@class InstanceList
---@field count integer
---@overload fun(): InstanceList
local InstanceList = Class("InstanceList", function(self)
    self.capacity = 64
    self.count = 0
    self.instances = ffi.new('InstanceData[?]', self.capacity)
end)

--- Empties it (its memory stays).
function InstanceList:reset()
    self.count = 0
end

--- One more instance; its fields hold what they held before, so set every one the shader reads.
---@return ffi.cdata* matrix `float[16]`
---@return ffi.cdata* color `float[4]`
function InstanceList:add()
    local n = self.count
    if n == self.capacity then
        local grown = ffi.new('InstanceData[?]', n * 2)
        ffi.copy(grown, self.instances, n * ffi.sizeof('InstanceData'))
        self.instances, self.capacity = grown, n * 2
    end
    self.count = n + 1
    local instance = self.instances[n]
    return instance.model_matrix, instance.color
end

--- Draws them all with the pipeline that is set.
---@param pass RenderPass
---@param mesh Mesh
function InstanceList:draw(pass, mesh)
    if self.count > 0 then pass:drawMeshInstanced(mesh, self.instances, self.count) end
end

return InstanceList
