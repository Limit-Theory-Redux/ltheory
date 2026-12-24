local Cache          = require("Render.Cache")
local Pipelines      = require("Render.Pipelines")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

--- The ion storms the space fog draws, baked: one volume of their gas and the cords in it (gen/storm,
--- its coarser levels: gen/dust_cloud_mip) with a slab per storm, SLABS of them one behind the other
--- along z. The storms that look largest from the eye have a slab; one is baked over a few frames as it
--- gets it (SLICES_PER_FRAME slices each) and faded in. A storm's shape doesn't change, it turns as a
--- whole, so it is baked once.
---@class StormVolumes
local StormVolumes = {
    slabs = {}, ---@type StormSlab[]
    drawn = {}, ---@type { storm: StormNear, slab: StormSlab }[]
    groups = {}, ---@type table<string, { texture: Tex3D, group: BindGroup }>
}

---@class StormNear a storm as it is this frame
---@field shape StormShape
---@field x number its middle (world)
---@field y number
---@field z number
---@field radius number
---@field age number seconds it has turned for
---@field strength number 0..1, how much of its gas there is
---@field strike StormStrikeLight|nil the discharge that flashes in it now

---@class StormStrikeLight
---@field path number[] its channel's 6 points, x y z after each other, in the storm's unit and axes (`StormShape`)
---@field light number[] how bright each point is now
---@field reach number how far it lights the gas, in the storm's unit

---@class StormSlab
---@field index integer its place along the volume's z (0 first)
---@field shape StormShape|nil the storm it holds
---@field baked boolean
---@field shown number 0..1, how far it has faded in

-- The volume's layout: as include/storm's STORM_SLABS and STORM_CELLS.
local SLABS = 4
local CELLS = { 144, 144, 96 }
local LEVELS = 4
local SLICES_PER_FRAME = 8
-- How bright a storm's own light is: seen against the dark, well under what a sunlit planet sends.
local SHINE = 3.5
-- Seconds a storm takes to fade in once baked.
local FADE_S = 1.5

local FullscreenState = { vertex = VertexLayout.Fullscreen }

local blockTypes = {}

---@param pass RenderPass
---@param shader Shader
---@param name string
---@return ffi.cdata*
local function allocParams(pass, shader, name)
    local T = blockTypes[name]
    if not T then
        T = shader:blockType("Params")
        blockTypes[name] = T
    end
    return pass:alloc(T)
end

---@param v ffi.cdata* a vec4 of a block
local function set(v, x, y, z, w) v.x, v.y, v.z, v.w = x, y, z, w end

---@param array ffi.cdata* a vec4 array of a block, as floats
---@param i integer 0 first
local function setAt(array, i, x, y, z, w)
    local k = i * 4
    array[k], array[k + 1], array[k + 2], array[k + 3] = x, y, z, w
end

---@param texture Tex3D
---@param level integer
---@param slice integer
---@param shader Shader
---@return RenderPass
local function beginSlice(texture, level, slice, shader)
    local desc = RenderPassDesc.Create("Fog.storm")
    desc:color(0, texture:layerMipView(slice, level), LoadOp.Clear, 0, 0, 0, 0)
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    return pass
end

--- Bakes a storm's gas and its coarser levels into its slab.
---@param slab StormSlab
function StormVolumes:_bake(slab)
    local s, done = slab.shape, 0
    local function step()
        done = done + 1
        if done % SLICES_PER_FRAME == 0 then coroutine.yield() end
    end
    local shader = Cache.Shader("fullscreen_ndc", "gen/storm")
    for z = 0, CELLS[3] - 1 do
        local pass = beginSlice(self.gas, 0, slab.index * CELLS[3] + z, shader)
        local p = allocParams(pass, shader, "storm")
        set(p.cells, CELLS[1], CELLS[2], CELLS[3], z)
        set(p.half_, s.half.x, s.half.y, s.half.z, s.form == "rope" and 1 or 0)
        set(p.seed, s.seed.x, s.seed.y, s.seed.z, s.edge)
        set(p.body, s.radius, s.height, s.wind, s.twist)
        set(p.arms, s.arms, s.contrast, s.hollow, s.lean)
        set(p.amount, s.fronts, s.haze, s.cords, s.lumps)
        pass:drawFullscreen()
        pass:finish()
        step()
    end
    shader = Cache.Shader("fullscreen_ndc", "gen/dust_cloud_mip")
    for level = 1, LEVELS - 1 do
        local div = 2 ^ level
        local below = self.gas:view({ baseMip = level - 1, mipCount = 1 })
        for z = 0, CELLS[3] / div - 1 do
            local slice = slab.index * CELLS[3] / div + z
            local pass = beginSlice(self.gas, level, slice, shader)
            pass:setInputs(below, Samplers.LinearClamp) -- below
            local p = allocParams(pass, shader, "dust_cloud_mip")
            set(p.cells, CELLS[1] / div, CELLS[2] / div, CELLS[3] * SLABS / div, slice)
            pass:drawFullscreen()
            pass:finish()
            step()
        end
    end
end

--- Takes the storms as they are this frame, gives the slabs to those that look largest and bakes what
--- is new. A storm that ended has already thinned out to nothing, so its slab is free at once.
---@param storms StormNear[]
---@param eye Position
---@param now number seconds
function StormVolumes:update(storms, eye, now)
    local dt = math.min(math.max(now - (self.time or now), 0), 0.1)
    self.time = now
    for i = #self.drawn, 1, -1 do self.drawn[i] = nil end
    if #storms == 0 and not self.gas then return end
    if not self.gas then
        self.gas = Tex3D.Create(CELLS[1], CELLS[2], CELLS[3] * SLABS, TexFormat.RG16F, { mips = LEVELS })
        for i = 1, SLABS do self.slabs[i] = { index = i - 1, shown = 0, baked = false } end
    end

    local ranked = {}
    for i, s in ipairs(storms) do
        local dx, dy, dz = s.x - eye.x, s.y - eye.y, s.z - eye.z
        ranked[i] = { storm = s, looks = s.radius / math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-3) }
    end
    table.sort(ranked, function(a, b) return a.looks > b.looks end)

    local wanted, held = {}, {}
    for i = 1, math.min(#ranked, SLABS) do wanted[ranked[i].storm.shape] = true end
    local busy = self.task and not self.task:isDone()
    for _, slab in ipairs(self.slabs) do
        if slab.shape and not wanted[slab.shape] and not (busy and slab == self.baking) then
            slab.shape, slab.baked, slab.shown = nil, false, 0
        end
        if slab.shape then held[slab.shape] = slab end
        if slab.baked then slab.shown = math.min(1, slab.shown + dt / FADE_S) end
    end
    for i = 1, math.min(#ranked, SLABS) do
        local storm = ranked[i].storm
        local slab = held[storm.shape]
        if slab then
            if slab.baked then self.drawn[#self.drawn + 1] = { storm = storm, slab = slab } end
        elseif not busy then
            for _, s in ipairs(self.slabs) do
                if not s.shape then slab = s break end
            end
            if slab then
                slab.shape, slab.baked, slab.shown = storm.shape, false, 0
                self.baking, busy = slab, true
                self.task = FrameScheduler:spawn("Ion storm bake", function()
                    self:_bake(slab)
                    slab.baked = true
                end)
            end
        end
    end
end

--- The volume as a fog pass's `stormGas` (its group 1: include/storm), an empty one until a storm has
--- formed.
---@param pass RenderPass
---@param shader Shader
---@param name string the shader's, to keep its bind group by
function StormVolumes:bind(pass, shader, name)
    local texture = self.gas
    if not texture then
        self.none = self.none or Tex3D.Create(1, 1, 1, TexFormat.RG16F)
        texture = self.none
    end
    local kept = self.groups[name]
    if not kept or kept.texture ~= texture then
        local desc = BindGroupDesc.Create(shader, 1)
        desc:texture("stormGas", texture:view(), Samplers.LinearMipClamp)
        kept = { texture = texture, group = Renderer:createBindGroup(desc) }
        self.groups[name] = kept
    end
    pass:setBindGroup(1, kept.group)
end

--- The storms into a fog pass's Params (include/storm), and the brightest discharge now.
---@param p ffi.cdata*
---@param eye Position
function StormVolumes:pack(p, eye)
    for i, drawn in ipairs(self.drawn) do
        local storm, slab, k = drawn.storm, drawn.slab, i - 1
        local s = storm.shape
        local unit = storm.radius * s.UNIT
        local cx, cy, cz = storm.x - eye.x, storm.y - eye.y, storm.z - eye.z
        local x, y, z = s:axes(storm.age)
        setAt(p.stormPos, k, cx, cy, cz, unit)
        setAt(p.stormX, k, x.x, x.y, x.z, s.half.x)
        setAt(p.stormY, k, y.x, y.y, y.z, s.half.y)
        setAt(p.stormZ, k, z.x, z.y, z.z, s.half.z)
        setAt(p.stormSeed, k, s.seed.x, s.seed.y, s.seed.z, slab.index)
        setAt(p.stormLook, k, slab.shown * storm.strength, s.depth, s.wind, s.twist)
        local c = s.palette
        local g = c.glow * SHINE
        setAt(p.stormThin, k, c.thin[1] * g, c.thin[2] * g, c.thin[3] * g, 0)
        setAt(p.stormMiddle, k, c.middle[1] * g, c.middle[2] * g, c.middle[3] * g, 0)
        setAt(p.stormDense, k, c.dense[1] * g, c.dense[2] * g, c.dense[3] * g, 0)
        setAt(p.stormBolt, k, c.bolt[1] * SHINE, c.bolt[2] * SHINE, c.bolt[3] * SHINE, 0)
        setAt(p.stormLit, k, c.lit[1] * SHINE, c.lit[2] * SHINE, c.lit[3] * SHINE, 0)
    end
    p.stormCount = #self.drawn
    self:packStrike(p, eye)
end

--- The drawn storms' brightest discharge now into a fog pass's Params (include/strike).
---@param p ffi.cdata*
---@param eye Position
---@return boolean struck whether there is one
function StormVolumes:packStrike(p, eye)
    set(p.strikeLook, -1, 1, 0, 0)
    local index = self:brightestStrike()
    if not index then return false end
    local storm = self.drawn[index].storm
    local s, strike = storm.shape, storm.strike
    local unit = storm.radius * s.UNIT
    local cx, cy, cz = storm.x - eye.x, storm.y - eye.y, storm.z - eye.z
    local x, y, z = s:axes(storm.age)
    set(p.strikeLook, index - 1, strike.reach * unit, 0, 0)
    for j = 0, 5 do
        local px, py, pz = strike.path[j * 3 + 1], strike.path[j * 3 + 2], strike.path[j * 3 + 3]
        setAt(p.strikePath, j, cx + (x.x * px + y.x * py + z.x * pz) * unit,
            cy + (x.y * px + y.y * py + z.y * pz) * unit, cz + (x.z * px + y.z * py + z.z * pz) * unit,
            strike.light[j + 1])
    end
    return true
end

--- Which of the drawn storms has the brightest discharge now, or nil without one.
---@return integer|nil
function StormVolumes:brightestStrike()
    local index, brightest = nil, 0
    for i, drawn in ipairs(self.drawn) do
        local strike = drawn.storm.strike
        if strike and strike.light[1] > brightest then index, brightest = i, strike.light[1] end
    end
    return index
end

--- The light the brightest discharge gives the gas, into light/fog_segment's Params: a quarter its
--- lightning's colour, the rest the lit gas's; and the storm's extinction.
---@param p ffi.cdata*
---@param eye Position
function StormVolumes:packStrikeLight(p, eye)
    if not self:packStrike(p, eye) then return end
    local s = self.drawn[self:brightestStrike()].storm.shape
    local lit, bolt = s.palette.lit, s.palette.bolt
    local function mix(i) return (0.75 * lit[i] + 0.25 * bolt[i]) * SHINE end
    set(p.strikeTint, mix(1), mix(2), mix(3), s.depth)
end

return StormVolumes
