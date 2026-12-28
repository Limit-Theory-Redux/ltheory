-- Design: doc/script/names.md

-- Two names that begin with as many letters alike are taken for one another on a map.
local SAME_START = 5

---Whether two names are easily taken for one another.
local Alike = {}

---Whether one word comes of the other by one letter changed, added or left out.
---@param a string
---@param b string
---@return boolean
local function isOneOff(a, b)
    if #a > #b then a, b = b, a end
    if #b - #a > 1 then return false end
    local i = 1
    while i <= #a and a:byte(i) == b:byte(i) do i = i + 1 end
    if #a == #b then return a:sub(i + 1) == b:sub(i + 1) end
    return a:sub(i) == b:sub(i + 1)
end

---@param a string
---@param b string
---@return boolean
function Alike.names(a, b)
    a, b = a:lower(), b:lower()
    if #a >= SAME_START and a:sub(1, SAME_START) == b:sub(1, SAME_START) then return true end
    return isOneOff(a, b)
end

---@param name string
---@param others string[]
---@return boolean
function Alike.any(name, others)
    for _, other in ipairs(others) do
        if Alike.names(name, other) then return true end
    end
    return false
end

return Alike
