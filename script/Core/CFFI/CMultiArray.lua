--[[----------------------------------------------------------------------------
  A heterogeneous array for storing objects of different types. MultiArray
  uses a separate internal array for each type of object added to the structure.
  This allows for efficient, type-predicated iteration.
----------------------------------------------------------------------------]]
--
local Type     = require('Core.CFFI.Type')
local CArray   = require('Core.CFFI.CArray')
local CPointer = require('Core.CFFI.CPointer')

local T        = Type.Create('MultiArray')
T.niceName     = 'MultiArray'

ffi.cdef [[
  typedef struct MultiArray_Node {
    int32_t size;
    int32_t capacity;
    char*   data;
    int32_t tid;
  } MultiArray_Node;
]]

ffi.cdef [[
  typedef struct MultiArray {
    int32_t size;
    int32_t capacity;
    struct MultiArray_Node* data;
  } MultiArray;
]]

---@class MultiArrayNode
---@field size integer
---@field capacity integer
---@field data ffi.cdata*|nil
---@field tid integer

---@class MultiArrayInstance: CFFIObject
---@field size integer
---@field capacity integer
---@field data { [integer]: MultiArrayNode }

local mt = T:getMetatable()
local elemSize = ffi.sizeof('void*')
local nodeSize = ffi.sizeof('MultiArray_Node')

---@param arr MultiArrayNode
---@param elem CFFIObject
local function arrayAdd(arr, elem)
    if arr.capacity == arr.size then
        arr.capacity = max(arr.capacity * 2, 1)
        arr.data = Memory.Realloc(arr.data --[[@as ffi.cdata*]], arr.capacity * elemSize)
    end
    local pData = ffi.cast('void**', arr.data) --[[@as { [integer]: CFFIObject }]]
    pData[arr.size] = elem
    arr.size = arr.size + 1
end

---@param self MultiArrayInstance
---@param elem CFFIObject
function mt.__index:add(elem)
    local tid = elem:getType().id
    for i = 0, self.size - 1 do
        if self.data[i].tid == tid then
            arrayAdd(self.data[i], elem)
            return
        end
    end

    if self.capacity == self.size then
        self.capacity = max(self.capacity * 2, 1)
        self.data = Memory.Realloc(self.data --[[@as ffi.cdata*]], self.capacity * nodeSize) --[[@as { [integer]: MultiArrayNode }]]
    end
    local arr = self.data[self.size]
    self.size = self.size + 1
    arr.tid = tid
    arr.size = 0
    arr.capacity = 0
    arr.data = nil
    arrayAdd(arr, elem)
end

---@param self MultiArrayInstance
function mt.__index:clear()
    for i = 0, self.size - 1 do
        self.data[i].size = 0
    end
    self.size = 0
end

---@param self MultiArrayInstance
function mt.__index:free()
    for i = 0, self.size - 1 do
        if self.data[i].data ~= nil then
            Memory.Free(self.data[i].data)
            self.data[i].data = nil
        end
        self.data[i].size = 0
        self.data[i].capacity = 0
    end
    Memory.Free(self.data --[[@as ffi.cdata*]])
    self.size = 0
    self.capacity = 0
end

---@param self MultiArrayInstance
---@param index integer
---@return ffi.cdata*
function mt.__index:get(index)
    local arr = self.data[index - 1]
    local ArrayT = CArray(CPointer(Type.GetByID(arr.tid)))
    return ArrayT:cast((self.data --[[@as ffi.cdata*]]) + index - 1)
end

---@param self MultiArrayInstance
---@param index integer
---@return CFFIType
function mt.__index:getType(index)
    local arr = self.data[index - 1]
    return Type.GetByID(arr.tid)
end

---@param self MultiArrayInstance
---@param typeName string
---@return ffi.cdata*|nil
function mt.__index:getByType(typeName)
    local elemT = Type.Get(typeName)
    for i = 1, #self do
        local arr = self.data[i - 1]
        if arr.tid == elemT.id then
            local ArrayT = CArray(CPointer(elemT))
            return ArrayT:cast((self.data --[[@as ffi.cdata*]]) + i - 1)
        end
    end
    return nil
end

---@param self MultiArrayInstance
---@param index integer
---@return CFFIType
function mt.__index:getElemType(index)
    return Type.GetByID(self.data[index - 1].tid)
end

---@param self MultiArrayInstance
---@return integer
function mt.__index:getSize()
    return self.size
end

---@param self MultiArrayInstance
---@return integer
function mt:__len()
    return self.size
end

---@param self MultiArrayInstance
---@return string
function mt:__tostring()
    local lines = { 'MultiArray:' }
    for i = 0, self.size - 1 do
        local arr = self.data[i]
        local tp = Type.GetByID(arr.tid)
        table.insert(lines, format('  %s : %d', tp.niceName, arr.size))
    end
    return table.concat(lines, '\n')
end

return T
