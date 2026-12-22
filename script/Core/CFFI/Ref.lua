--[[----------------------------------------------------------------------------
  Provides a safe mechanism for storing 'pointers' to Lua objects in C structs
  by converting them to integer IDs. These IDs are indices into a global
  reference table, which provides both an index->object mapping, as well as the
  guarantee that the Lua object is still reachable and therefore will not be
  GCd while someone is holding an integer ID.

  Also implements a reference-counting mechanism so that only one ID is assigned
  to a Lua object at any given time.
----------------------------------------------------------------------------]]
--

---@alias RefValue table<unknown, unknown>|function|userdata|thread|string|number|boolean

---@class (exact) RefEntry
---@field refCount integer
---@field id integer

---@type table<RefValue, RefEntry>
local refData = {}
---@type table<integer, RefValue>
local refTable = {}
---@type integer[]
local freeList = {}
local nextID = 1

--- Increment the reference count for a Lua value and return its integer ID.
---@param t RefValue
---@return integer
function IncRef(t)
    local data = refData[t]
    if data then
        data.refCount = data.refCount + 1
        return data.id
    end

    ---@type integer
    local id
    if #freeList > 0 then
        id = freeList[#freeList]
        freeList[#freeList] = nil
    else
        id = nextID
        nextID = nextID + 1
    end
    refTable[id] = t

    refData[t] = {
        refCount = 1,
        id = id
    }
    return id
end

--- Look up the Lua value referenced by an integer ID.
---@param id integer
---@return RefValue|nil
function Deref(id)
    return refTable[id]
end

--- Decrement the reference count for an integer ID, releasing it when it reaches zero.
---@param id integer
function DecRef(id)
    local t = refTable[id]
    local data = refData[t]
    data.refCount = data.refCount - 1
    assert(data.refCount >= 0)
    assert(data.id == id)

    if data.refCount == 0 then
        refTable[id] = nil
        freeList[#freeList + 1] = id
        refData[t] = nil
    end
end
