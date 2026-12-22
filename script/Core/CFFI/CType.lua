local CPointer = require('Core.CFFI.CPointer')
local CStruct  = require('Core.CFFI.CStruct')

---@class CTypeModule
---@field [string] CFFIType
local CType    = {}

---@param T CFFIType
---@return CFFIType
function CType.Pointer(T)
    return CPointer(T)
end

---@param name string
---@return CFFIType
function CType.Struct(name)
    local self = CStruct(name)
    CType[name] = self
    return self
end

return CType
