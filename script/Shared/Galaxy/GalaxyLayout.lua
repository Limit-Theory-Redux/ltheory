-- Layouts of a galaxy for maps: the topological one places systems so that links have about the same
-- length and systems keep apart (a force-directed layout, from their real positions seen from above),
-- so that the map shows how systems are linked rather than how far apart they are. Plain Lua.

local sqrt, floor, max, min = math.sqrt, math.floor, math.max, math.min

---@class GalaxyLayout
---@field graph GalaxyGraph
---@field x number[] Per system
---@field y number[]
---@field step integer Iterations done
---@field steps integer Iterations to do
local GalaxyLayout = Class("GalaxyLayout", function(self, graph, steps)
    self.graph = graph
    self.x, self.y = {}, {}
    for i, s in ipairs(graph.systems) do self.x[i], self.y[i] = s.x, s.y end
    self.step = 0
    self.steps = steps or 300
    self.length = graph.medianLink > 0 and graph.medianLink or 1
end)

---@return boolean done
function GalaxyLayout:done()
    return self.step >= self.steps
end

---Runs up to `count` more iterations.
---@param count integer
function GalaxyLayout:run(count)
    local graph, xs, ys = self.graph, self.x, self.y
    local n = #graph.systems
    local L = self.length
    local cutoff = 2.5 * L
    local cell = cutoff
    local G = 1048576
    for _ = 1, count do
        if self.step >= self.steps then return end
        self.step = self.step + 1
        -- Cooling: moves shrink from a link's length to a small share of it.
        local t = L * (1 - self.step / self.steps) + 0.02 * L
        local dx, dy = {}, {}
        for i = 1, n do dx[i], dy[i] = 0, 0 end
        -- Systems close together push apart.
        local grid = {}
        for i = 1, n do
            local key = floor(xs[i] / cell) * G + floor(ys[i] / cell)
            local bucket = grid[key]
            if not bucket then
                bucket = {}
                grid[key] = bucket
            end
            bucket[#bucket + 1] = i
        end
        for i = 1, n do
            local gx, gy = floor(xs[i] / cell), floor(ys[i] / cell)
            for ox = -1, 1 do
                for oy = -1, 1 do
                    local bucket = grid[(gx + ox) * G + (gy + oy)]
                    if bucket then
                        for _, j in ipairs(bucket) do
                            if j > i then
                                local ex, ey = xs[i] - xs[j], ys[i] - ys[j]
                                local d2 = ex * ex + ey * ey
                                if d2 < cutoff * cutoff then
                                    if d2 < 1e-9 then ex, ey, d2 = 1e-3 * (i - j), 1e-3, 1e-6 end
                                    local f = L * L / d2
                                    dx[i], dy[i] = dx[i] + ex * f, dy[i] + ey * f
                                    dx[j], dy[j] = dx[j] - ex * f, dy[j] - ey * f
                                end
                            end
                        end
                    end
                end
            end
        end
        -- Links pull their ends together.
        for _, link in ipairs(graph.links) do
            local a, b = link.a, link.b
            local ex, ey = xs[a] - xs[b], ys[a] - ys[b]
            local d = sqrt(ex * ex + ey * ey)
            if d > 0 then
                local f = d / L
                dx[a], dy[a] = dx[a] - ex * f, dy[a] - ey * f
                dx[b], dy[b] = dx[b] + ex * f, dy[b] + ey * f
            end
        end
        for i = 1, n do
            local d = sqrt(dx[i] * dx[i] + dy[i] * dy[i])
            if d > 0 then
                local m = min(d, t) / d
                xs[i], ys[i] = xs[i] + dx[i] * m, ys[i] + dy[i] * m
            end
        end
    end
end

---The layout's bounds.
---@return number minX, number minY, number maxX, number maxY
function GalaxyLayout:bounds()
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for i = 1, #self.x do
        x0, y0, x1, y1 = min(x0, self.x[i]), min(y0, self.y[i]), max(x1, self.x[i]), max(y1, self.y[i])
    end
    return x0, y0, x1, y1
end

return GalaxyLayout
