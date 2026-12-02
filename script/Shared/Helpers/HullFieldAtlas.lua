---The hull fields the travel drive's gas is drawn with (light/travel_volume.glsl), side by side in one
---3D texture: `SLOTS_X` by `SLOTS_Y` slots, each the size of the largest field (`HullField.MAX_CELLS`).
---A field is put in a slot when its ship's gas is drawn (`place`), into a free one or the one used
---longest ago; the texture is sent to the GPU again only when a slot has changed (`upload`, once a
---frame at most). One texture for every ship keeps the pass to a single binding, so it can draw as
---many ships as there are slots.
local ffi = require("ffi")
local HullField = require("Shared.Helpers.HullField")

local HullFieldAtlas = {}

local SLOTS_X, SLOTS_Y = 4, 2
HullFieldAtlas.SLOTS = SLOTS_X * SLOTS_Y
local SX, SY, SZ = HullField.MAX_CELLS[1], HullField.MAX_CELLS[2], HullField.MAX_CELLS[3]
local W, H, D = SX * SLOTS_X, SY * SLOTS_Y, SZ

local atlas = {
    tex = nil,       ---@type Tex3D|nil
    cells = nil,     -- the texture's bytes, RGBA, x fastest
    dirty = false,
    slots = {},      -- slot -> { field, used (frame) }
    frame = 0,
}

local function ensure()
    if atlas.tex then return end
    atlas.cells = ffi.new("uint8_t[?]", W * H * D * 4)
    atlas.tex = Tex3D.Create(W, H, D, TexFormat.RGBA8)
    atlas.dirty = true
end

---Copies `field`'s cells into slot `s`; the rest of the slot reads as far from any hull.
local function write(s, field)
    local ox, oy = ((s - 1) % SLOTS_X) * SX, math.floor((s - 1) / SLOTS_X) * SY
    local dst, src = atlas.cells, field.cells
    for k = 0, SZ - 1 do
        for j = 0, SY - 1 do
            local row = ((k * H) + oy + j) * W + ox
            for i = 0, SX - 1 do
                local d = (row + i) * 4
                if i < field.nx and j < field.ny and k < field.nz then
                    local c = ((k * field.ny + j) * field.nx + i) * 4
                    dst[d], dst[d + 1], dst[d + 2], dst[d + 3] = src[c], src[c + 1], src[c + 2], src[c + 3]
                else
                    dst[d], dst[d + 1], dst[d + 2], dst[d + 3] = 128, 128, 128, 255
                end
            end
        end
    end
    atlas.dirty = true
end

---Starts a frame: slots not placed in this frame may be taken by others.
function HullFieldAtlas.beginFrame()
    atlas.frame = atlas.frame + 1
end

---The slot `field` is in this frame (1-based), putting it in one if it isn't; the cell at which its
---slot starts in the texture (x, y).
---@param field table From `HullField.build`
---@return integer slot
---@return integer x
---@return integer y
function HullFieldAtlas.place(field)
    ensure()
    local slots, frame = atlas.slots, atlas.frame
    local free, oldest, oldestUsed
    for s = 1, HullFieldAtlas.SLOTS do
        local slot = slots[s]
        if slot and slot.field == field then
            slot.used = frame
            return s, ((s - 1) % SLOTS_X) * SX, math.floor((s - 1) / SLOTS_X) * SY
        end
        if not slot then
            free = free or s
        elseif slot.used < frame and (not oldestUsed or slot.used < oldestUsed) then
            oldest, oldestUsed = s, slot.used
        end
    end
    local s = free or oldest
    if not s then return nil end
    slots[s] = { field = field, used = frame }
    write(s, field)
    return s, ((s - 1) % SLOTS_X) * SX, math.floor((s - 1) / SLOTS_X) * SY
end

---Sends the texture to the GPU if a slot changed since; the texture.
---@return Tex3D
function HullFieldAtlas.upload()
    ensure()
    if atlas.dirty then
        atlas.tex:setDataBytes(Bytes.FromData(atlas.cells, W * H * D * 4), PixelFormat.RGBA, DataFormat.U8)
        atlas.dirty = false
    end
    return atlas.tex
end

---The texture's size in cells.
---@return integer, integer, integer
function HullFieldAtlas.size() return W, H, D end

return HullFieldAtlas
