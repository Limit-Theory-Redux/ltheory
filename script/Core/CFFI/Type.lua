--[[----------------------------------------------------------------------------
  Provides a global type registration and lookup service to enable polymorphic
  behaviors and virtual dispatch mechanisms, as well as to aid in cleaning up
  and unifying the CTypes API. As always, powertools like this should be used
  only where required, not as a kludge.
----------------------------------------------------------------------------]]
--
---@class (exact) CFFIField
---@field T CFFIType
---@field name string

---@alias CFFIPairsIter fun(data: CFFIObject): string?, unknown?
---@alias CFFIIPairsIter fun(data: CFFIObject, i: integer): integer?, unknown?
---@alias CFFIMethod fun(...): ...
---@alias CFFIMetaValue CFFIMethod|CFFIType|number|string|boolean|table<string, unknown>

---@class CFFIMetatable
---@field __index table<string, CFFIMetaValue>
---@field __pairs? fun(t: CFFIObject): CFFIPairsIter, CFFIObject, nil
---@field __ipairs? fun(t: CFFIObject): CFFIIPairsIter, CFFIObject, integer
---@field __gc? fun(self: CFFIObject)
---@field __len? fun(self: CFFIObject): integer
---@field __tostring? fun(self: CFFIObject): string
---@field [string] CFFIMetaValue

---@class CFFIType
---@field name string
---@field niceName string
---@field ptrName string
---@field primitive boolean
---@field id integer
---@field children CFFIType[]
---@field fields CFFIField[]
---@field fieldTable table<string, CFFIField>
---@field parent? CFFIType
---@field defined? boolean
---@field managed? boolean
---@field methods table<string, CFFIMethod>
---@field metatable? CFFIMetatable
---@field metatype? ffi.ctype*
---@field pool? MemPool
---@field initializer? fun(instance: ffi.cdata*, ...: unknown)
---@field onConstruct fun(instance: ffi.cdata*)[]
---@field onDestruct fun(instance: ffi.cdata*)[]
---@field onSubclass fun(parent: CFFIType, sub: CFFIType)[]
---@field __newindex? fun(t: CFFIType, k: string, v: unknown)
---@field add? fun(self: CFFIType, T: CFFIType, name: string): CFFIType
---@field define? fun(self: CFFIType): CFFIType
---@field delete? fun(self: CFFIType, p: unknown)
---@field getSize fun(self: CFFIType): integer
---@field cast fun(self: CFFIType, p: unknown): ffi.cdata*
---@field getIndexTable fun(self: CFFIType): table<string, CFFIMetaValue>
---@field getMetatable fun(self: CFFIType): CFFIMetatable
---@field addOnDestruct fun(self: CFFIType, fn: fun(...))
---@field setInitializer fun(self: CFFIType, fn: fun(...))
---@field __index? CFFIType
---@field [string] CFFIMetaValue
local TypeT   = {}
TypeT.__index = TypeT

---@class (exact) CFFIObject
---@field getType fun(self: CFFIObject): CFFIType
---@field refCount? integer

local Type    = {}
---@type table<string, CFFIType>
local byName  = {}
---@type table<integer, CFFIType>
local byID    = {}
local nextID  = 1

---@param name string
---@param fn CFFIMethod
function TypeT:addMethod(name, fn)
    assert(not self.defined, "Attempting to add method to already-defined type")
    self.methods[name] = fn
end

---@param name string
---@param fn CFFIMethod
function TypeT:appendMethod(name, fn)
    assert(not self.defined, "Attempting to wrap method in already-defined type")
    local prev = self.methods[name]
    if prev then
        self.methods[name] = function(...)
            prev(...)
            fn(...)
        end
    else
        self.methods[name] = fn
    end
end

---@param fn fun(instance: ffi.cdata*)
function TypeT:addOnConstruct(fn)
    self.onConstruct[#self.onConstruct + 1] = fn
end

---@param fn fun(instance: ffi.cdata*)
function TypeT:addOnDestruct(fn)
    self.onDestruct[#self.onDestruct + 1] = fn
end

---@param fn fun(parent: CFFIType, sub: CFFIType)
function TypeT:addOnSubclass(fn)
    self.onSubclass[#self.onSubclass + 1] = fn
end

---@param x ffi.cdata*|table<unknown, unknown>|nil
---@return ffi.cdata*
function TypeT:cast(x)
    return ffi.cast(self.ptrName, x)
end

function TypeT:ensureMeta()
    if not self.metatype then
        self.metatable = {
            __index = {
                getType = function() return self end,
                ---@param _e CFFIObject
                ---@param name string
                ---@return boolean
                hasField = function(_e, name) return self.fieldTable[name] ~= nil end,
                ---@param _e CFFIObject
                ---@param name string
                ---@return boolean
                hasMethod = function(_e, name) return self.methods[name] ~= nil end,
            },
        }

        ---@param table CFFIObject
        ---@return CFFIPairsIter, CFFIObject, nil
        self.metatable.__pairs = function(table)
            local i = 0
            ---@param data CFFIObject
            ---@return string?, unknown?
            local function iterator(data)
                i = i + 1
                local fields = data:getType().fields
                if i <= #fields then
                    local name = fields[i].name
                    return name, data[name]
                end
            end
            return iterator, table, nil
        end

        ---@param table CFFIObject
        ---@return CFFIIPairsIter, CFFIObject, integer
        self.metatable.__ipairs = function(table)
            ---@param data CFFIObject
            ---@param i integer
            ---@return integer?, unknown?
            local function iterator(data, i)
                i = i + 1
                local fields = data:getType().fields
                if i <= #fields then
                    local name = fields[i].name
                    return i, data[name]
                end
            end
            return iterator, table, 0
        end

        self.metatype = ffi.metatype(self.name, self.metatable)
    end
end

function TypeT:getAlign()
    return ffi.alignof(self.name)
end

---@param name string
---@return CFFIField?
function TypeT:getField(name)
    return self.fieldTable[name]
end

function TypeT:getIndexTable()
    self:ensureMeta()
    return self.metatable.__index
end

function TypeT:getMetatable()
    self:ensureMeta()
    return self.metatable
end

function TypeT:getMetatype()
    self:ensureMeta()
    return self.metatype
end

---@param name string
---@return CFFIMethod?
function TypeT:getMethod(name)
    return self.methods[name]
end

---@return integer
function TypeT:getSize()
    return ffi.sizeof(self.name) --[[@as integer]]
end

---@param name string
---@return boolean
function TypeT:hasField(name)
    return self.fieldTable[name] ~= nil
end

---@param name string
---@return boolean
function TypeT:hasMethod(name)
    return self.methods[name] ~= nil
end

-- Stub new function, will replace the given type's new with a real allocator
-- function after creating a memory pool. Having a stub allows lazy creation
-- of memory pools (i.e., we don't create pools for types that are never
-- instantiated directly)
---@return ffi.cdata*
function TypeT:new()
    -- Block size is chosen such that each block is one page of memory
    local size = assert(self:getSize(), 'unknown CFFI size for ' .. tostring(self.name))
    local blockSize = max(1, floor(0x1000 / size))
    self.pool = MemPool.Create(size, blockSize)
    self.new = function()
        local instance = ffi.cast(self.ptrName, MemPool.Alloc(self.pool))
        for i = 1, #self.onConstruct do self.onConstruct[i](instance) end
        return instance
    end
    ---@param instance ffi.cdata*
    self.delete = function(instance)
        for i = 1, #self.onDestruct do self.onDestruct[i](instance) end
        MemPool.Dealloc(self.pool, instance)
    end
    return self:new()
end

function TypeT:delete()
    Log.Error('Attempting to delete instance of un-instantiated type <%s>', self.niceName)
end

---@param fn fun(instance: ffi.cdata*, ...: unknown)
function TypeT:setInitializer(fn)
    if self.initializer then
        Log.Error('Attempting to set initializer on type <%s>, which already has one')
    else
        self.initializer = fn
    end
end

---@param ... unknown
---@return ffi.cdata*
function TypeT:__call(...)
    if self.managed then
        return self.metatype(...)
    else
        local instance = self:new()
        if self.initializer then
            self.initializer(instance, ...)
        end
        return instance
    end
end

-- TODO : This is awful and should die ASAP.
-- By conditionally forwarding __newindex back to the type table itself, we
-- allow the type table to hook the metamethod.
---@param t CFFIType
---@param k string
---@param v CFFIMetaValue
function TypeT.__newindex(t, k, v)
    if rawget(t, '__newindex') then
        rawget(t, '__newindex')(t, k, v)
    else
        rawset(t, k, v)
    end
end

function TypeT:__tostring()
    return string.format('[CType %s]', self.niceName)
end

--------------------------------------------------------------------------------

---@param oldName string
---@param newName string
function Type.Alias(oldName, newName)
    if not byName[oldName] then Log.Error('Attempting to alias non-existent type <%s>', oldName) end
    if byName[newName] then Log.Error('Attempting to use an existing type name <%s> as alias', newName) end
    byName[newName] = byName[oldName]
end

---@param name string
---@param primitive? boolean
---@return CFFIType
function Type.Create(name, primitive)
    local existing = byName[name]
    if existing then Log.Error('Type <%s> already exists!', name) end

    ---@type CFFIType
    local self = setmetatable({
        children    = {},
        defined     = true,
        fields      = {},
        fieldTable  = {},
        id          = nextID,
        initializer = nil,
        managed     = true,
        methods     = {},
        name        = name,
        niceName    = name,
        onConstruct = {},
        onDestruct  = {},
        onSubclass  = {},
        parent      = nil,
        ptrName     = '_ptr_' .. name,
        primitive   = primitive or false,
    }, TypeT)

    -- Create unified alias for pointer type (_ptr_<T>)
    if self.primitive then
        ffi.cdef(string.format('typedef %s* %s;', self.name, self.ptrName))
    else
        ffi.cdef(string.format('typedef struct %s* %s;', self.name, self.ptrName))
    end

    nextID = nextID + 1
    byName[name] = self
    byID[self.id] = self
    return self
end

---@param name string
---@return CFFIType
function Type.Get(name)
    return byName[name]
end

---@param id integer
---@return CFFIType
function Type.GetByID(id)
    return byID[id]
end

---@return integer
function Type.GetCount()
    return nextID - 1
end

return Type
