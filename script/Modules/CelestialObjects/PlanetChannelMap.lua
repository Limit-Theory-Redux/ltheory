--- A terrain world's channels (`PlanetDrainage`'s map) as the texture its height readers fetch from: one texel a
--- cell, the faces' `n` x `n` cells stacked (face 1's rows first, as the cells are numbered), each texel its
--- channel's bed (`h`) at its centre, the bed at the cell it runs to, its valley's half-width (radians; 0 where no
--- valley is cut) and that cell's number (-1 for none), its fraction how flat the land lies there (the map's `flat`).
--- As many rows again hold the cells' water: the level (`h`)
--- of the cell's lake (-1 for none, -2 for a cell of the sea) and the level its floor reaches where it dries (below
--- 0 for a cell that has dried: its ground over the water), its river's half-width (radians) and the half-width of
--- the bed its floods sweep. The bake (gen/planet), the terrain's patches (gen/terrain_patch) and the readback
--- (gen/planet_height) bind it and carve the ground alike (include/planet_channels); a world without a map binds
--- one empty texel and carves nothing.
--- The textures are kept by look, in memory only: a load solves its worlds again. A map itself (tens of
--- megabytes of arrays) lives only as long as somebody holds it.
--- Design: doc/script/planets.md (Drainage)
local ffi = require('ffi')

local PlanetChannelMap = {}

-- A river's half-width (radians) a square root of the runoff through it (m a year sr): 7.2 m a square root of a cubic
-- metre a second across (Andreadis et al. 2013's bankfull width), whatever its world's radius.
local RIVER_HALF = 0.5 * 7.2 / math.sqrt(365.25 * 86400)
-- Its bed is as wide as this runoff (m a year) over its drainage area would fill, or its own: a desert's floods
-- sweep far wider beds than its rivers run in.
local BED_RUNOFF = 0.4
-- The mean runoff (m a year) below which a river dries out, and from which it runs all year.
local DRY_RUNOFF, WET_RUNOFF = 0.02, 0.1
-- The most of its valley's half-width a river and its bed take (its floor is even over a tenth of it).
local RIVER_SHARE, BED_SHARE = 0.1, 0.16
-- Lava is far thicker than water and runs slower: its rivers are this many times wider, and take up to this share of
-- their valleys.
local LAVA_WIDER, LAVA_SHARE = 5, 0.2
-- A lava stream of less than this flow (m a year sr) skins over and runs on out of sight, under its own crust.
local LAVA_SKINS = 4e-4

---The half-widths (radians) of each cell's river and of its bed: 0 without a channel. A river runs on into dry
---country with the water it brings: how far it fills its width goes down it with its flow, so a dry valley that joins
---it (much ground, no water) does not dry it up.
---@param map PlanetDrainageMap
---@return ffi.cdata* river by cell
---@return ffi.cdata* bed by cell
function PlanetChannelMap.widths(map)
    local wider, most = map.molten and LAVA_WIDER or 1, map.molten and LAVA_SHARE or RIVER_SHARE
    local river, bed = ffi.new("float[?]", map.count), ffi.new("float[?]", map.count)
    local brought = ffi.new("double[?]", map.count)  -- the flow from upstream, each part by how wet it runs
    for o = map.ordered - 1, 0, -1 do
        local c = map.order[o]
        local flow, drained, valley, to = map.flow[c], map.area[c], map.halfWidth[c], map.receiver[c]
        if flow > 0 then
            local own = (flow / drained - DRY_RUNOFF) / (WET_RUNOFF - DRY_RUNOFF)
            local wet = Math.Saturate(math.max(own, brought[c] / flow))
            if to >= 0 then brought[to] = brought[to] + flow * wet end
            if map.channelTo[c] >= 0 then
                local seen = map.molten and math.max(0, flow - LAVA_SKINS) or flow
                river[c] = math.min(wider * RIVER_HALF * math.sqrt(seen) * wet, most * valley)
            end
        end
        if map.channelTo[c] >= 0 then
            local floods = RIVER_HALF * math.sqrt(math.max(1.4 * flow, BED_RUNOFF * drained))
            bed[c] = math.max(math.min(floods, BED_SHARE * valley), river[c])
        end
    end
    return river, bed
end

-- The least (`h`) the bed of a river's last stretch stands: just over its sea's level, so its even floor never dips
-- under the sea.
local MOUTH_BED = 0.5 + 1e-5

local byLook = setmetatable({}, { __mode = "k" })
local WEAK = { __mode = "v" }
local empty

---The texture of a map's channels.
---@param map PlanetDrainageMap
---@return Tex2D
function PlanetChannelMap.build(map)
    local n, count = map.n, map.count
    local bed, halfWidth, to = map.bed, map.halfWidth, map.channelTo
    local tex = Tex2D.Create(n, 12 * n, TexFormat.RGBA32F)
    local bytes = Bytes.Create(count * 32)
    local river, sweep = PlanetChannelMap.widths(map)
    for c = 0, count - 1 do
        local r = to[c]
        bytes:writeF32(bed[c])
        local ends = r >= 0 and bed[r] or bed[c]
        bytes:writeF32(r >= 0 and map.terminal[r] == 1 and math.max(ends, MOUTH_BED) or ends)
        bytes:writeF32(r >= 0 and halfWidth[c] or 0)
        bytes:writeF32(r >= 0 and r + map.flat[c] or -1)
    end
    for c = 0, count - 1 do
        local lake = map.lakes[map.lake[c]]
        bytes:writeF32(lake and lake.level or map.terminal[c] == 1 and -2 or -1)
        local floor = lake and (lake.floor or lake.level) or 1
        bytes:writeF32(lake and map.h[c] <= lake.level and floor or -floor)
        bytes:writeF32(river[c])
        bytes:writeF32(sweep[c])
    end
    bytes:rewind()
    tex:setDataBytes(bytes, PixelFormat.RGBA, DataFormat.Float)
    return tex
end

---The texture a world without a map binds: one cell, no channel.
---@return Tex2D
function PlanetChannelMap.empty()
    if not empty then
        empty = Tex2D.Create(1, 2, TexFormat.RGBA32F)
        local bytes = Bytes.Create(32)
        for _, v in ipairs({ 0, 0, 0, -1, -1, -1, 0, 0 }) do bytes:writeF32(v) end
        bytes:rewind()
        empty:setDataBytes(bytes, PixelFormat.RGBA, DataFormat.Float)
    end
    return empty
end

---Makes the texture of a world's solved map for its look's readers.
---@param look PlanetLookValues
---@param map PlanetDrainageMap
function PlanetChannelMap.set(look, map)
    byLook[look] = { solved = setmetatable({ map = map }, WEAK), tex = PlanetChannelMap.build(map) }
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

---Whether a look's readers have their texture.
---@param look PlanetLookValues
---@return boolean
function PlanetChannelMap.has(look)
    return byLook[look] ~= nil
end

---A look's solved map, if it has one that somebody still holds.
---@param look PlanetLookValues
---@return PlanetDrainageMap|nil
function PlanetChannelMap.map(look)
    local kept = byLook[look]
    return kept and kept.solved.map
end

---Forgets a look's map (a test's world, solved again).
---@param look PlanetLookValues
function PlanetChannelMap.clear(look)
    byLook[look] = nil
end

return PlanetChannelMap
