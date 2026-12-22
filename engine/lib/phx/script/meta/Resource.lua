-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) Resource
---@field Exists fun(ty: ResourceType, name: string): boolean
---@field GetPath fun(ty: ResourceType, name: string): string
---@field LoadBytes fun(ty: ResourceType, name: string): Bytes
---@field LoadString fun(ty: ResourceType, name: string): string
Resource = {}

---@param ty ResourceType
---@param name string
---@return boolean
function Resource.Exists(ty, name) end

---@param ty ResourceType
---@param name string
---@return string
function Resource.GetPath(ty, name) end

---@param ty ResourceType
---@param name string
---@return Bytes
function Resource.LoadBytes(ty, name) end

---@param ty ResourceType
---@param name string
---@return string
function Resource.LoadString(ty, name) end
