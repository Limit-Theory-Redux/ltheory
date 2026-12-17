--- A terrain world's channels (`PlanetDrainage`'s map) as the texture its height readers fetch from: one texel a
--- cell, the faces' `n` x `n` cells stacked (face 1's rows first, as the cells are numbered), each texel its
--- channel's bed (`h`) at its centre, the bed at the cell it runs to, its valley's half-width (radians; 0 where no
--- valley is cut) and that cell's number (-1 for none). The bake (gen/planet), the terrain's patches
--- (gen/terrain_patch) and the readback (gen/planet_height) bind it and carve the ground alike
--- (include/planet_channels); a world without a map binds one empty texel and carves nothing.
--- Maps are kept by look, in memory only: a load solves its worlds again.
--- Design: doc/script/planets.md (Drainage)
local PlanetChannelMap = {}

local byLook = setmetatable({}, { __mode = "k" })
local empty

---The texture of a map's channels.
---@param map PlanetDrainageMap
---@return Tex2D
function PlanetChannelMap.build(map)
    local n, count = map.n, map.count
    local bed, halfWidth, to = map.bed, map.halfWidth, map.channelTo
    local tex = Tex2D.Create(n, 6 * n, TexFormat.RGBA32F)
    local bytes = Bytes.Create(count * 16)
    for c = 0, count - 1 do
        local r = to[c]
        bytes:writeF32(bed[c])
        bytes:writeF32(r >= 0 and bed[r] or bed[c])
        bytes:writeF32(r >= 0 and halfWidth[c] or 0)
        bytes:writeF32(r)
    end
    bytes:rewind()
    tex:setDataBytes(bytes, PixelFormat.RGBA, DataFormat.Float)
    return tex
end

---The texture a world without a map binds: one texel, no channel.
---@return Tex2D
function PlanetChannelMap.empty()
    if not empty then
        empty = Tex2D.Create(1, 1, TexFormat.RGBA32F)
        local bytes = Bytes.Create(16)
        for _, v in ipairs({ 0, 0, 0, -1 }) do bytes:writeF32(v) end
        bytes:rewind()
        empty:setDataBytes(bytes, PixelFormat.RGBA, DataFormat.Float)
    end
    return empty
end

---Keeps a world's solved map for its look's readers.
---@param look PlanetLookValues
---@param map PlanetDrainageMap
function PlanetChannelMap.set(look, map)
    byLook[look] = { map = map, tex = PlanetChannelMap.build(map) }
end

---The texture a look's readers bind, and whether they carve: the world's map, or the empty texel and 0.
---@param look PlanetLookValues
---@return Tex2D tex
---@return number carve 1 or 0
function PlanetChannelMap.of(look)
    local kept = byLook[look]
    if kept then return kept.tex, 1 end
    return PlanetChannelMap.empty(), 0
end

---A look's solved map, if it has one.
---@param look PlanetLookValues
---@return PlanetDrainageMap|nil
function PlanetChannelMap.map(look)
    local kept = byLook[look]
    return kept and kept.map
end

---Forgets a look's map (a test's world, solved again).
---@param look PlanetLookValues
function PlanetChannelMap.clear(look)
    byLook[look] = nil
end

return PlanetChannelMap
