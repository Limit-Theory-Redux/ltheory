-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) DataFormat: integer
---@field I8 DataFormat
---@field U8 DataFormat
---@field I16 DataFormat
---@field U16 DataFormat
---@field I32 DataFormat
---@field U32 DataFormat
---@field Float DataFormat
---@field GetSize fun(this: DataFormat): integer
DataFormat = {
    I8 = 0,
    U8 = 1,
    I16 = 2,
    U16 = 3,
    I32 = 4,
    U32 = 5,
    Float = 6,
}

-- Size in bytes of single element
---@param this DataFormat
---@return integer
function DataFormat.GetSize(this) end
