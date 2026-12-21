--[[----------------------------------------------------------------------------
  A heterogeneous array for storing objects of different types. MultiArray
  uses a separate internal array for each type of object added to the structure.
  This allows for efficient, type-predicated iteration.
----------------------------------------------------------------------------]]
--
local Type     = require('Core.CFFI.Type')
local CArray   = require('Core.CFFI.CArray')
local CPointer = require('Core.CFFI.CPointer')
local libphx   = require('libphx').lib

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
    libphx.CArray_Grow(ffi.cast('CArray*', arr), elemSize)
    local pData = ffi.cast('void**', arr.data) --[[@as { [integer]: CFFIObject }]]
    pData[arr.size - 1] = elem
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

    libphx.CArray_Grow(ffi.cast('CArray*', self), nodeSize)
    local arr = self.data[self.size - 1]
    arr.tid = tid
    arr.size = 0
    arr.capacity = 0
    arr.data = nil
    arrayAdd(arr, elem)
end

---@param self MultiArrayInstance
function mt.__index:clear()
    for i = 0, self.size - 1 do
        libphx.CArray_Clear(ffi.cast('CArray*', self.data[i]))
    end
    libphx.CArray_Clear(ffi.cast('CArray*', self))
end

---@param self MultiArrayInstance
function mt.__index:free()
    for i = 0, self.size - 1 do
        libphx.CArray_Free(ffi.cast('CArray*', self.data[i]))
    end
    libphx.CArray_Free(ffi.cast('CArray*', self))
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
