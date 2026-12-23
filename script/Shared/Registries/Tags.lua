---@class (exact) TagDefinition
---@field id integer
---@field name string
---@field group string

---@class (exact) Tags
---@field _tagToId table<string, integer>
---@field _idToTag table<integer, TagDefinition>
---@field _count integer
---@field _groupMasks table<string, ffi.cdata*>
local Tags = {
    _tagToId = {},   -- [tagName] = id
    _idToTag = {},   -- [id] = TagDefinition
    _count = 0,      -- total tags
    _groupMasks = {} -- [groupName] = ffi.new("uint64_t[?]")
}

--- Register a group of tags
---@param groupName string
---@param tags string[]
function Tags:new(groupName, tags)
    if type(groupName) ~= "string" or groupName:match("^%s*$") then
        Log.Warn("[Tags] Invalid group name")
        return
    end

    groupName = groupName:gsub(" ", "")

    if type(tags) ~= "table" or #tags == 0 then
        Log.Warn("[Tags] Empty or invalid tag list for group:", groupName)
        return
    end

    for i = 1, #tags do
        local name = tags[i]
        if type(name) ~= "string" then
            Log.Warn("[Tags] Tag name is not a string:", tostring(name))
            goto continue
        end
        name = name:gsub(" ", "")
        if name == "" then
            Log.Warn("[Tags] Ignoring empty tag name in group:", groupName)
            goto continue
        end

        if not self._tagToId[name] then
            self._count = self._count + 1
            local def = { id = self._count, name = name, group = groupName }
            self._tagToId[name] = self._count
            self._idToTag[self._count] = def
        else
            Log.Warn("[Tags] Duplicate tag name ignored:", name)
        end
        ::continue::
    end

    -- Rebuild group mask using Rust-backed Bit module
    local nWords = math.ceil(self._count / 64)
    local mask = ffi.new("uint64_t[?]", nWords)
    local maskArr = mask --[[@as table<integer, uint64|integer>]]
    for i = 0, nWords - 1 do maskArr[i] = 0ULL end

    for id, def in pairs(self._idToTag) do
        if def.group == groupName then
            local word = math.floor((id - 1) / 64)
            local bitPos = (id - 1) % 64
            maskArr[word] = Bit.Or64(maskArr[word] --[[@as uint64]], Bit.Bitmask64(bitPos))
        end
    end
    self._groupMasks[groupName] = mask
end

--- Get tag ID by name
---@param name string
---@return integer|nil
function Tags:getId(name)
    return self._tagToId[name]
end

--- Get tag definition by ID
---@param id integer
---@return TagDefinition|nil
function Tags:getDefinition(id)
    return self._idToTag[id]
end

--- Get the precomputed group mask (ffi array)
---@param groupName string
---@return ffi.cdata*|nil
function Tags:getGroupMask(groupName)
    return self._groupMasks[groupName]
end

return Tags
