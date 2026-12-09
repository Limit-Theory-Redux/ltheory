-- Minimum spanning tree (Kruskal) over weighted edges, with the union-find it uses. Plain Lua.

---@class UnionFind
---@field parent integer[]
---@field size integer[]
local UnionFind = Class("UnionFind", function(self, n)
    self.parent, self.size = {}, {}
    for i = 1, n do self.parent[i], self.size[i] = i, 1 end
    self.sets = n
end)

---@param i integer
---@return integer
function UnionFind:find(i)
    local parent = self.parent
    local root = i
    while parent[root] ~= root do root = parent[root] end
    while parent[i] ~= root do parent[i], i = root, parent[i] end
    return root
end

---Joins the sets of `a` and `b`; false when they were one already.
---@param a integer
---@param b integer
---@return boolean
function UnionFind:union(a, b)
    a, b = self:find(a), self:find(b)
    if a == b then return false end
    if self.size[a] < self.size[b] then a, b = b, a end
    self.parent[b] = a
    self.size[a] = self.size[a] + self.size[b]
    self.sets = self.sets - 1
    return true
end

local SpanningTree = { UnionFind = UnionFind }

---The minimum spanning forest of `n` vertices over edges `a[i]`-`b[i]` of length `w[i]`.
---@param n integer
---@param a integer[]
---@param b integer[]
---@param w number[]
---@return boolean[] inTree Per edge
---@return integer sets Connected parts left (1 when the edges reach everything)
function SpanningTree.kruskal(n, a, b, w)
    local order = {}
    for i = 1, #a do order[i] = i end
    table.sort(order, function(i, j)
        if w[i] ~= w[j] then return w[i] < w[j] end
        return i < j
    end)
    local uf = UnionFind(n)
    local inTree = {}
    for _, e in ipairs(order) do
        if uf:union(a[e], b[e]) then inTree[e] = true end
        if uf.sets == 1 then break end
    end
    return inTree, uf.sets
end

return SpanningTree
