local Cache          = require("Render.Cache")
local Pipelines      = require("Render.Pipelines")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

--- The dust clouds the space fog draws, baked: one volume of the clouds' density (gen/dust_cloud, with
--- its coarser levels: gen/dust_cloud_mip) and one of how much dust lies between each place and the star
--- and round it (gen/dust_cloud_light), each with a slab per cloud, SLABS of them one behind the other
--- along z. The clouds that look largest from the eye have a slab; a cloud is baked over a few frames as
--- it gets one (SLICES_PER_FRAME slices each) and faded in, and faded out before another takes its slab.
--- A cloud's light is baked again only where the star has moved as seen from it.
---@class DustCloudVolumes
local DustCloudVolumes = {
    slabs = {}, ---@type DustCloudSlab[]
}

---@class DustCloudSlab
---@field index integer its place along the volumes' z (0 first)
---@field shape DustCloudShape|nil the cloud it holds
---@field near DustCloudNear|nil the cloud as it is this frame
---@field half Vec3f half its box, in the cloud's unit
---@field middle number where the box's middle lies along the cloud's z
---@field sun Vec3f toward the star in the cloud's axes, as its light was baked
---@field baked boolean
---@field shown number 0..1, how far it has faded in

-- The volumes' layout: as include/dust_cloud's DUST_SLABS, DUST_CELLS and DUST_LIGHT_CELLS.
local SLABS = 4
local CELLS = { 240, 80, 160 }
local LIGHT_CELLS = { 72, 32, 56 }
local LEVELS = 4
local SLICES_PER_FRAME = 16
-- Seconds a cloud takes to fade in or out.
local FADE_S = 1.5
-- How far the star may turn as seen from a cloud before its light is baked again (its cosine: 1 degree).
local SUN_TURN = math.cos(math.rad(1))
-- A cloud with a slab keeps it from one that looks no more than this much larger.
local KEEP = 1.3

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

--- The box round a cloud, in its unit: half its size, and where its middle lies along z.
---@param shape DustCloudShape
---@return Vec3f half, number middle
local function boxOf(shape)
    local b = shape.body
    local x = 2.2 * b.x
    -- Its ends bend toward z: as far as they still hold dust to speak of
    local bend = shape.bow * (1.5 * b.x) ^ 2
    return Vec3f(x, 2.2 * b.y, 2.0 * b.z + 0.5 * bend), 0.5 * bend
end

function DustCloudVolumes:_volumes()
    if self.density then return end
    self.density = Tex3D.Create(CELLS[1], CELLS[2], CELLS[3] * SLABS, TexFormat.R16F, { mips = LEVELS })
    self.light = Tex3D.Create(LIGHT_CELLS[1], LIGHT_CELLS[2], LIGHT_CELLS[3] * SLABS, TexFormat.RG16F)
    for i = 1, SLABS do self.slabs[i] = { index = i - 1, shown = 0, baked = false } end
end

---@param texture Tex3D
---@param level integer
---@param slice integer
---@param shader Shader
---@return RenderPass
local function beginSlice(texture, level, slice, shader)
    local desc = RenderPassDesc.Create("Fog.dustCloud")
    desc:color(0, texture:layerMipView(slice, level), LoadOp.Clear, 0, 0, 0, 0)
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    return pass
end

--- Bakes a cloud's density and its coarser levels into its slab.
---@param slab DustCloudSlab
---@param noise Tex3D the fog's noise volume
function DustCloudVolumes:_bakeDensity(slab, noise)
    local shape, done = slab.shape, 0
    local function step()
        done = done + 1
        if done % SLICES_PER_FRAME == 0 then coroutine.yield() end
    end
    local shader = Cache.Shader("fullscreen_ndc", "gen/dust_cloud")
    for z = 0, CELLS[3] - 1 do
        local pass = beginSlice(self.density, 0, slab.index * CELLS[3] + z, shader)
        pass:setInputs(noise:view(), Samplers.LinearMipRepeat) -- fogNoise
        local p = allocParams(pass, shader, "dust_cloud")
        set(p.cells, CELLS[1], CELLS[2], CELLS[3], z)
        set(p.half_, slab.half.x, slab.half.y, slab.half.z, slab.middle)
        set(p.body, shape.body.x, shape.body.y, shape.body.z, shape.bow)
        set(p.seed, shape.seed.x, shape.seed.y, shape.seed.z, shape.shear)
        p.taper = shape.taper
        pass:drawFullscreen()
        pass:finish()
        step()
    end
    shader = Cache.Shader("fullscreen_ndc", "gen/dust_cloud_mip")
    for level = 1, LEVELS - 1 do
        local div = 2 ^ level
        local below = self.density:view({ baseMip = level - 1, mipCount = 1 })
        for z = 0, CELLS[3] / div - 1 do
            local slice = slab.index * CELLS[3] / div + z
            local pass = beginSlice(self.density, level, slice, shader)
            pass:setInputs(below, Samplers.LinearClamp) -- below
            local p = allocParams(pass, shader, "dust_cloud_mip")
            set(p.cells, CELLS[1] / div, CELLS[2] / div, CELLS[3] * SLABS / div, slice)
            pass:drawFullscreen()
            pass:finish()
            step()
        end
    end
end

--- Bakes how the star's light, from `sun` (in the cloud's axes), reaches into a baked cloud.
---@param slab DustCloudSlab
---@param sun Vec3f
function DustCloudVolumes:_bakeLight(slab, sun)
    local shader = Cache.Shader("fullscreen_ndc", "gen/dust_cloud_light")
    for z = 0, LIGHT_CELLS[3] - 1 do
        local pass = beginSlice(self.light, 0, slab.index * LIGHT_CELLS[3] + z, shader)
        pass:setInputs(self.density:view(), Samplers.LinearMipClamp) -- dustDensity
        local p = allocParams(pass, shader, "dust_cloud_light")
        set(p.cells, LIGHT_CELLS[1], LIGHT_CELLS[2], LIGHT_CELLS[3], z)
        set(p.half_, slab.half.x, slab.half.y, slab.half.z, 0)
        set(p.sun, sun.x, sun.y, sun.z, 0)
        set(p.slab, slab.index, SLABS, CELLS[1], CELLS[3])
        pass:drawFullscreen()
        pass:finish()
        if (z + 1) % SLICES_PER_FRAME == 0 then coroutine.yield() end
    end
    slab.sun = sun
end

---@param near DustCloudNear
---@return Vec3f sun toward the star, in the cloud's axes
local function sunIn(near)
    local s = near.sun
    return (Vec3f(s:dot(near.xAxis), s:dot(near.yAxis), s:dot(near.zAxis)))
end

local function largestFirst(a, b) return a.looks > b.looks end

--- Gives the slabs to the clouds that look largest, bakes what is new and moves the fades on.
---@param clouds DustCloudNear[] the clouds round the eye (NebulaCloudSystem:cloudsNear)
---@param noise Tex3D|nil the fog's noise volume, nil until it is baked
---@param now number seconds
function DustCloudVolumes:update(clouds, noise, now)
    local dt = math.min(math.max(now - (self.time or now), 0), 0.1)
    self.time = now
    if not noise or (#clouds == 0 and not self.density) then return end
    self:_volumes()

    local bySlab, ranked = {}, {}
    for _, slab in ipairs(self.slabs) do
        slab.near = nil
        if slab.shape then bySlab[slab.shape] = slab end
    end
    for i, near in ipairs(clouds) do
        local slab = bySlab[near.shape]
        if slab then slab.near = near end
        ranked[i] = { near = near, slab = slab,
            looks = near.fade * near.shape.size / math.max(near.dist, 1e-3) * (slab and KEEP or 1) }
    end
    table.sort(ranked, largestFirst)

    local busy = self.task and not self.task:isDone()
    for _, slab in ipairs(self.slabs) do slab.wanted = false end
    for i = 1, math.min(#ranked, SLABS) do
        if ranked[i].slab then ranked[i].slab.wanted = true end
    end
    for _, slab in ipairs(self.slabs) do
        local up = slab.wanted and slab.baked
        slab.shown = math.min(1, math.max(0, slab.shown + (up and dt or -dt) / FADE_S))
        if not slab.near then slab.shown = 0 end
        if slab.shape and not slab.wanted and slab.shown == 0 and slab ~= self.baking then
            slab.shape, slab.baked = nil, false
        end
    end
    if busy then return end
    self.baking = nil

    for i = 1, math.min(#ranked, SLABS) do
        local near, slab = ranked[i].near, ranked[i].slab
        if not slab then
            for _, s in ipairs(self.slabs) do
                if not s.shape then slab = s break end
            end
            if slab then
                slab.shape, slab.near, slab.baked, slab.shown = near.shape, near, false, 0
                slab.half, slab.middle = boxOf(near.shape)
                return self:_spawn(slab, noise, sunIn(near), true)
            end
        elseif not slab.baked then
            return self:_spawn(slab, noise, sunIn(near), true)
        else
            local sun = sunIn(near)
            if sun:dot(slab.sun) < SUN_TURN then return self:_spawn(slab, noise, sun, false) end
        end
    end
end

---@param slab DustCloudSlab
---@param noise Tex3D
---@param sun Vec3f
---@param density boolean its density too, not its light alone
function DustCloudVolumes:_spawn(slab, noise, sun, density)
    self.baking = slab
    self.task = FrameScheduler:spawn("Dust cloud bake", function()
        if density then self:_bakeDensity(slab, noise) end
        self:_bakeLight(slab, sun)
        slab.baked = true
    end)
end

--- The volumes for a fog pass's inputs, density and light: empty ones until a cloud has come near.
---@return Tex3D density, Tex3D light
function DustCloudVolumes:textures()
    if self.density then return self.density, self.light end
    self.none = self.none or Tex3D.Create(1, 1, 1, TexFormat.RG16F)
    return self.none, self.none
end

--- The clouds into a fog pass's Params (include/dust_cloud).
---@param p ffi.cdata*
function DustCloudVolumes:pack(p)
    local cfg = Config.render.spaceLight.dustClouds
    local n = 0
    for _, slab in ipairs(self.slabs) do
        local near = slab.near
        local fade = near and slab.baked and slab.shown * near.fade or 0
        if fade > 0 then
            local shape, k = slab.shape, n * 4
            local x, y, z, size = near.xAxis, near.yAxis, near.zAxis, shape.size
            local off = slab.middle * size
            p.dustPos[k], p.dustPos[k + 1] = near.x + z.x * off, near.y + z.y * off
            p.dustPos[k + 2], p.dustPos[k + 3] = near.z + z.z * off, size
            p.dustX[k], p.dustX[k + 1], p.dustX[k + 2], p.dustX[k + 3] = x.x, x.y, x.z, slab.half.x
            p.dustY[k], p.dustY[k + 1], p.dustY[k + 2], p.dustY[k + 3] = y.x, y.y, y.z, slab.half.y
            p.dustZ[k], p.dustZ[k + 1], p.dustZ[k + 2], p.dustZ[k + 3] = z.x, z.y, z.z, slab.half.z
            local s = near.sun
            p.dustSun[k], p.dustSun[k + 1], p.dustSun[k + 2], p.dustSun[k + 3] = s.x, s.y, s.z, slab.index
            p.dustSeed[k], p.dustSeed[k + 1] = shape.seed.x, shape.seed.y
            p.dustSeed[k + 2], p.dustSeed[k + 3] = shape.seed.z, shape.shear
            p.dustLook[k], p.dustLook[k + 1] = cfg.thickness * shape.depth * fade, slab.middle
            n = n + 1
        end
    end
    p.dustCount = n
end

return DustCloudVolumes
