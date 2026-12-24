local Cache            = require("Render.Cache")
local Pipelines        = require("Render.Pipelines")
local FrameScheduler   = require("Shared.Tools.FrameScheduler")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")

--- The gas round special stars (a pulsar's remnant, what a Wolf-Rayet star has blown off, a young star's
--- cloud, a magnetar's ring), each a volume baked once from the star's seed (gen/star_gas, laid out as
--- include/star_gas), over a few frames, SLICES_PER_FRAME slices each. A star keeps its volume alive through
--- its material; one built again while its volume still lives gets the same one.
---@class StarGasVolumes
local StarGasVolumes = {
    volumes = setmetatable({}, { __mode = "v" }), ---@type table<string, Tex3D>
    pending = 0,
    doneAt = -math.huge,
}

-- Texels per side of a volume.
local CELLS = 160
local SLICES_PER_FRAME = 4
-- Seconds until a baked volume has faded in (material/stargas), and a little more.
local SHOWN_AFTER_S = 1.7

local FullscreenState = { vertex = VertexLayout.Fullscreen }
local paramsType

---@param kind number which gas (`look.gas`)
---@param seed number the star's look's (0..1)
---@param amount number 0..1
---@return Tex3D
local function bake(kind, seed, amount)
    local volume = Tex3D.Create(CELLS, CELLS, CELLS, TexFormat.RGBA8, { mips = true })
    local shader = Cache.Shader("fullscreen_ndc", "gen/star_gas")
    paramsType = paramsType or shader:blockType("Params")
    for z = 0, CELLS - 1 do
        local desc = RenderPassDesc.Create("Star.gas")
        desc:color(0, volume:layerView(z), LoadOp.Clear, 0, 0, 0, 0)
        local pass = Renderer:beginPass(desc)
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        local p = pass:alloc(paramsType)
        p.slice, p.cells, p.kind, p.seed, p.amount = z, CELLS, kind, seed, amount
        pass:drawFullscreen()
        pass:finish()
        if (z + 1) % SLICES_PER_FRAME == 0 then FrameScheduler:nextFrame() end
    end
    volume:genMipmap()
    return volume
end

--- The gas of the star with `look`: `done` is called with its volume and the noise its finer threads are
--- drawn with once both are baked (some frames later).
---@param look StarLookValues
---@param done fun(volume: Tex3D, noise: Tex3D)
function StarGasVolumes:request(look, done)
    local key = string.format("%d %.17g %.17g", look.gas, look.seed, look.gasAmount)
    self.pending = self.pending + 1
    FrameScheduler:spawn("Star gas bake", function()
        local noise = RenderCoreSystem:fogNoise()
        while not noise do
            FrameScheduler:nextFrame()
            noise = RenderCoreSystem:fogNoise()
        end
        local volume = self.volumes[key]
        if not volume then
            volume = bake(look.gas, look.seed, look.gasAmount)
            self.volumes[key] = volume
        end
        self.pending, self.doneAt = self.pending - 1, Engine:getTime()
        done(volume, noise)
    end)
end

--- Whether a star's gas is still being baked or fading in.
---@return boolean
function StarGasVolumes:busy()
    return self.pending > 0 or Engine:getTime() - self.doneAt < SHOWN_AFTER_S
end

return StarGasVolumes
