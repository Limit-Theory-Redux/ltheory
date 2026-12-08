---Strips for specks drawn as streaks along the camera's motion (the space dust,
---SpaceDustEntity; an asteroid field's motes, AsteroidDebrisSystem), paired
---with include/streak.glsl: one strip per speck of `segments` + 1 pairs of
---corners, all at the speck's place in the unit cube. A corner's uv.x is how far
---back along the streak it is (0 where the speck is now, 1 the far end), uv.y its
---side (-1, 1).
local StreakStrips = {}

---@param count integer specks
---@param segments integer pieces per streak
---@param seed integer the specks' places
---@param normalOf fun(i: integer, rng: RNG): number, number, number|nil the speck's
---own values in its corners' normal (after its place is drawn from `rng`); none: zero
---@return Mesh
function StreakStrips.build(count, segments, seed, normalOf)
    local rng = RNG.Create(seed)
    local mesh = Mesh.Create()
    local per = 2 * (segments + 1)
    for i = 0, count - 1 do
        local x, y, z = rng:getUniform(), rng:getUniform(), rng:getUniform()
        local nx, ny, nz = 0, 0, 0
        if normalOf then nx, ny, nz = normalOf(i, rng) end
        for k = 0, segments do
            local t = k / segments
            mesh:addVertex(x, y, z, nx, ny, nz, t, -1)
            mesh:addVertex(x, y, z, nx, ny, nz, t, 1)
        end
        local base = i * per
        for k = 0, segments - 1 do
            local i0 = base + 2 * k
            mesh:addQuad(i0, i0 + 2, i0 + 3, i0 + 1)
        end
    end
    return mesh
end

return StreakStrips
