---A value that moves through keys over time, smoothly: it runs through every key at its time without
---stopping there, never goes past a key and back (between two keys it stays between their values), and
---starts and ends at rest. Before the first key and after the last it holds their values.
---@class SmoothTrack
---@overload fun(self: SmoothTrack, keys: number[]): SmoothTrack class internal
---@overload fun(keys: number[]): SmoothTrack class external
local SmoothTrack = Class("SmoothTrack", function(self, keys)
    -- `keys`: time, value, time, value..., the times rising.
    local n = #keys / 2
    local t, v, m = {}, {}, {}
    for i = 1, n do t[i], v[i] = keys[2 * i - 1], keys[2 * i] end
    for i = 1, n do
        local before = i > 1 and (v[i] - v[i - 1]) / (t[i] - t[i - 1]) or 0
        local after = i < n and (v[i + 1] - v[i]) / (t[i + 1] - t[i]) or 0
        -- The harmonic mean of the slopes on either side: 0 where the value turns round or rests.
        m[i] = before * after > 0 and 2 * before * after / (before + after) or 0
    end
    self.n, self.t, self.v, self.m = n, t, v, m
end)

---@param at number
---@return number
function SmoothTrack:at(at)
    local t, v, m, n = self.t, self.v, self.m, self.n
    if at <= t[1] then return v[1] end
    if at >= t[n] then return v[n] end
    local i = 1
    while at >= t[i + 1] do i = i + 1 end
    local span = t[i + 1] - t[i]
    local u = (at - t[i]) / span
    local w = 1 - u
    return v[i] * (1 + 2 * u) * w * w + v[i + 1] * (3 - 2 * u) * u * u
        + span * (m[i] * u * w * w - m[i + 1] * u * u * w)
end

return SmoothTrack
