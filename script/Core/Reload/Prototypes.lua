-- The functions in a script's text that are only made while the game runs: a view's `render`, a callback made in
-- a constructor. The running closures of such a function can't be told to use new code, and running its maker
-- again would make another object. So the reloader makes a closure of the new text's function itself, from the
-- chunk's bytecode, and joins it to the variables the running one has (`Core/Reload/Merge.lua`).
--
-- `string.dump` writes a chunk's functions one after the other, those inside a function before it. A function
-- with those inside it is therefore a piece of the dump, and that piece with the dump's header is a dump of its
-- own, which `loadstring` takes. The format is LuaJIT's (lj_bcdump.h).

local Prototypes = {}

local byte = string.byte

-- Kinds of a function's constants.
local CHILD, TABLE, INT64, UINT64, COMPLEX, STRING = 0, 1, 2, 3, 4, 5
-- The bits of a function's flags that say something of its code; others count its closures and such.
local CODE_FLAGS = 8
-- An upvalue that is a local of the function around it; otherwise it is one of that function's upvalues.
local IS_LOCAL = 0x8000

---@class Prototype
---@field line integer
---@field last integer
---@field params integer
---@field code string Its code and that of the functions inside it, without line numbers and names
---@field own string Its own code alone; not what it only takes from around it for the functions inside it
---@field from integer Where its piece of the dump starts ...
---@field to integer ... and ends
---@field upvalues integer[]
---@field parent Prototype|nil
---@field children Prototype[]

---@class PrototypeTree
---@field root Prototype The chunk itself
---@field all Prototype[]
---@field dump string
---@field header string

---@param s string
---@param at integer
---@return integer value
---@return integer next
local function uleb(s, at)
    local value, scale = 0, 1
    while true do
        local b = byte(s, at)
        at = at + 1
        value = value + (b % 128) * scale
        if b < 128 then return value, at end
        scale = scale * 128
    end
end

local function skip(s, at, n)
    for _ = 1, n do
        local _
        _, at = uleb(s, at)
    end
    return at
end

---Past a constant of a table: nil, false, true; an integer; a number; a string.
local function skipTableConstant(s, at)
    local kind
    kind, at = uleb(s, at)
    if kind >= 5 then return at + kind - 5 end
    if kind == 3 then return skip(s, at, 1) end
    if kind == 4 then return skip(s, at, 2) end
    return at
end

---@param s string
---@return integer at Where the first function starts
---@return boolean stripped
local function readHeader(s)
    assert(s:sub(1, 3) == "\27LJ" and byte(s, 4) == 2, "a bytecode format it doesn't know")
    local flags, at = uleb(s, 5)
    local stripped = flags % 4 >= 2
    if not stripped then
        local length
        length, at = uleb(s, at)
        at = at + length
    end
    return at, stripped
end

---The functions of a dump, those inside a function before it.
---@param s string
---@return table[]
local function readFunctions(s)
    local list = {}
    local at, stripped = readHeader(s)
    while true do
        local length, start = uleb(s, at)
        if length == 0 then return list end
        local p = { at = at, start = start, stop = start + length - 1, line = 0, last = 0, upvalues = {}, inside = 0 }
        local _, upvalues, constants, instructions, debugSize, lines
        p.params, upvalues = byte(s, start + 1), byte(s, start + 3)
        local i = start + 4
        constants, i = uleb(s, i)
        _, i = uleb(s, i)
        instructions, i = uleb(s, i)
        if not stripped then
            debugSize, i = uleb(s, i)
            if debugSize > 0 then
                p.line, i = uleb(s, i)
                lines, i = uleb(s, i)
                p.last = p.line + lines
            end
        end
        p.instructions = i
        i = i + instructions * 4
        p.upvaluesAt = i
        for n = 1, upvalues do
            p.upvalues[n] = byte(s, i) + byte(s, i + 1) * 256
            i = i + 2
        end
        p.constantsAt = i
        for _ = 1, constants do
            local kind
            kind, i = uleb(s, i)
            if kind >= STRING then
                i = i + kind - STRING
            elseif kind == CHILD then
                p.inside = p.inside + 1
            elseif kind == TABLE then
                local array, hash
                array, i = uleb(s, i)
                hash, i = uleb(s, i)
                -- A number per entry of the array part, two per entry of the hash part.
                for _ = 1, array + hash * 2 do i = skipTableConstant(s, i) end
            elseif kind == INT64 or kind == UINT64 then
                i = skip(s, i, 2)
            elseif kind == COMPLEX then
                i = skip(s, i, 4)
            end
        end
        list[#list + 1] = p
        at = p.stop + 1
    end
end

---A piece of a stripped dump, as code to compare: without what running it has changed.
---@param s string
---@param from integer
---@param to integer
---@param functions table[] Of the dump
---@return string
local function plainCode(s, from, to, functions)
    local parts = {}
    for _, p in ipairs(functions) do
        if p.at >= from and p.stop <= to then
            parts[#parts + 1] = s:sub(p.at, p.start - 1)
            parts[#parts + 1] = string.char(byte(s, p.start) % CODE_FLAGS)
            parts[#parts + 1] = s:sub(p.start + 1, p.stop)
        end
    end
    return table.concat(parts)
end

---@param chunk function A compiled text
---@return PrototypeTree
function Prototypes.read(chunk)
    local dump, bare = string.dump(chunk), string.dump(chunk, true)
    local full, stripped = readFunctions(dump), readFunctions(bare)
    local open, all = {}, {}
    for n, p in ipairs(full) do
        local prototype = {
            line = p.line, last = p.last, params = p.params, upvalues = p.upvalues, children = {},
            from = p.at, to = p.stop,
        }
        local codeFrom = stripped[n].at
        for i = p.inside, 1, -1 do
            local child = table.remove(open)
            child.parent = prototype
            prototype.children[i] = child
            prototype.from, codeFrom = child.from, child.codeFrom
        end
        prototype.codeFrom = codeFrom
        prototype.code = plainCode(bare, codeFrom, stripped[n].stop, stripped)
        local q = stripped[n]
        prototype.own = bare:sub(q.instructions, q.upvaluesAt - 1) .. bare:sub(q.constantsAt, q.stop)
        open[#open + 1], all[n] = prototype, prototype
    end
    return { root = open[1], all = all, dump = dump, header = dump:sub(1, (readHeader(dump)) - 1) }
end

---The code of a function that exists, as `Prototype.code`; nil for the engine's.
---@param f function
---@param known table<string, string>|nil By a function's dump: what was found before
---@return string|nil
function Prototypes.codeOf(f, known)
    local ok, dump = pcall(string.dump, f, true)
    if not ok then return nil end
    local code = known and known[dump]
    if not code then
        code = plainCode(dump, 1, #dump, readFunctions(dump))
        if known then known[dump] = code end
    end
    return code
end

---The function of a tree that a closure was made of.
---@param tree PrototypeTree
---@param f function
---@return Prototype|nil Nil when it can't be told
function Prototypes.find(tree, f)
    local info = debug.getinfo(f, "S")
    if not tree.byCode then
        tree.byCode, tree.dumps = {}, {}
        for _, p in ipairs(tree.all) do
            local list = tree.byCode[p.code] or {}
            tree.byCode[p.code] = list
            list[#list + 1] = p
        end
    end
    local alike = tree.byCode[Prototypes.codeOf(f, tree.dumps)]
    if not alike then return nil end
    if #alike == 1 then return alike[1] end
    -- Several with the same code. A closure left as it was at an earlier edit can have old line numbers.
    local found
    for _, p in ipairs(alike) do
        if p.line == info.linedefined and p.last == info.lastlinedefined then
            if found then return nil end
            found = p
        end
    end
    return found
end

---A closure of a function, with variables of its own that are all nil.
---@param tree PrototypeTree
---@param p Prototype
---@return function
function Prototypes.closure(tree, p)
    return assert(loadstring(tree.header .. tree.dump:sub(p.from, p.to) .. "\0"))
end

---What tells one function from its neighbours when code was changed: its parameters and what it uses from around it.
---@param tree PrototypeTree
---@param p Prototype
---@return string
local function shapeOf(tree, p)
    local names, f = {}, Prototypes.closure(tree, p)
    while true do
        local name = debug.getupvalue(f, #names + 1)
        if not name then break end
        names[#names + 1] = name
    end
    table.sort(names)
    return p.params .. " " .. table.concat(names, " ")
end

---The functions of a list whose shape no other of the list has.
---@return table<string, Prototype>
local function byShape(tree, list)
    local shapes, twice = {}, {}
    for _, p in ipairs(list) do
        local shape = shapeOf(tree, p)
        if shapes[shape] then twice[shape] = true end
        shapes[shape] = p
    end
    for shape in next, twice do shapes[shape] = nil end
    return shapes
end

---Pairs the functions inside a pair: those with the same code first, in order, then those between them, in order
---if they are as many as before and by their shape if not.
---@param trees { old: PrototypeTree, new: PrototypeTree }
---@param old Prototype
---@param new Prototype
---@param pairs_ table<Prototype, Prototype> Filled in
local function align(trees, old, new, pairs_)
    local a, b, taken = {}, {}, {}
    for _, p in ipairs(old.children) do
        if pairs_[p] then taken[pairs_[p]] = true else a[#a + 1] = p end
    end
    for _, p in ipairs(new.children) do
        if not taken[p] then b[#b + 1] = p end
    end
    -- The longest common run of same code.
    local longest = {}
    for i = #a + 1, 1, -1 do
        longest[i] = {}
        for j = #b + 1, 1, -1 do
            if i > #a or j > #b then
                longest[i][j] = 0
            elseif a[i].code == b[j].code then
                longest[i][j] = longest[i + 1][j + 1] + 1
            else
                longest[i][j] = math.max(longest[i + 1][j], longest[i][j + 1])
            end
        end
    end
    local i, j, gapA, gapB = 1, 1, {}, {}
    local function close()
        if #gapA == #gapB then
            for n, p in ipairs(gapA) do
                if p.params == gapB[n].params then pairs_[p] = gapB[n] end
            end
        elseif #gapA > 0 and #gapB > 0 then
            local shapes = byShape(trees.new, gapB)
            for shape, p in next, byShape(trees.old, gapA) do pairs_[p] = shapes[shape] end
        end
        gapA, gapB = {}, {}
    end
    while i <= #a or j <= #b do
        if i <= #a and j <= #b and a[i].code == b[j].code then
            close()
            pairs_[a[i]] = b[j]
            i, j = i + 1, j + 1
        elseif j > #b or (i <= #a and longest[i + 1][j] >= longest[i][j + 1]) then
            gapA[#gapA + 1] = a[i]
            i = i + 1
        else
            gapB[#gapB + 1] = b[j]
            j = j + 1
        end
    end
    close()
    for _, p in ipairs(old.children) do
        if pairs_[p] then align(trees, p, pairs_[p], pairs_) end
    end
end

---Which function of the new text stands for which of the old.
---@param old PrototypeTree
---@param new PrototypeTree
---@param known table<Prototype, Prototype> Pairs known by their names
---@return table<Prototype, Prototype>
function Prototypes.pair(old, new, known)
    local trees = { old = old, new = new }
    align(trees, old.root, new.root, known)
    local named = {}
    for p in next, known do named[#named + 1] = p end
    for _, p in ipairs(named) do align(trees, p, known[p], known) end
    return known
end

---Whether an upvalue is a local of the file itself.
---@param tree PrototypeTree
---@param p Prototype
---@param index integer
---@return boolean
function Prototypes.isFileLocal(tree, p, index)
    while p.parent do
        local upvalue = p.upvalues[index]
        if upvalue >= IS_LOCAL then return p.parent == tree.root end
        index = upvalue + 1
        p = p.parent
    end
    return false
end

return Prototypes
