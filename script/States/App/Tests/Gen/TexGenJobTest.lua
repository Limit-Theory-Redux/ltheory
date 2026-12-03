-- A cube generated a step at a time over frames (`TexGen.CubeJob`, as a load or New Game generates
-- a body's surface) is the cube generated at once (`TexGen.Cube`): generates a moon surface both
-- ways, the stepped one in tiny steps across real frames (each step closes its face pass and the
-- next opens it again, the frames' own passes in between), and compares every face texel for
-- texel, and a level of the mip chain.
--
--   LTHEORY_TEXGEN_SIZE   the cube's size (default 128)
local Application = require('States.Application')
local GenUtil     = require('Core.ECS.Mesh.Util.GenUtil')

---@class TexGenJobTest: Application
local TexGenJobTest = Subclass('TexGenJobTest', Application)

local SIZE = tonumber(os.getenv('LTHEORY_TEXGEN_SIZE')) or 128
-- Seconds a step may take: far less than a slice of rows, so a face takes many steps.
local STEP_SECONDS = 0.0002
-- The mip level compared besides the top one.
local MIP = 3

local function options()
    local shader = Cache.Shader('fullscreen_ndc', 'gen/moon')
    return {
        label  = 'TexGenJobTest',
        shader = shader,
        size   = SIZE,
        format = TexFormat.RGBA16F,
        params = GenUtil.buildParams(shader, { seed = 0.37, craterDensity = 0.6, mariaAmount = 0.4 }),
        mips   = true,
    }
end

---The largest difference between two cubes' texels at `level`, over every face and channel.
local function difference(a, b, level)
    local size = math.max(1, math.floor(SIZE / 2 ^ level))
    local count = size * size * 4
    local worst = 0
    for face = 0, 5 do
        local x = Renderer:readSync(a:faceMipView(face, level), 0, 0, size, size, TexFormat.RGBA32F)
        local y = Renderer:readSync(b:faceMipView(face, level), 0, 0, size, size, TexFormat.RGBA32F)
        x:rewind()
        y:rewind()
        for _ = 1, count do
            local d = math.abs(x:readF32() - y:readF32())
            if d ~= d then d = math.huge end
            if d > worst then worst = d end
        end
    end
    return worst
end

function TexGenJobTest:onInit()
    self.whole = TexGen.Cube(options())
    self.opts = options()
    self.job = TexGen.CubeJob(self.opts)
    self.steps = 0
end

function TexGenJobTest:onInput(data)
    Application.onInput(self, data)
    if self.done then return end
    -- One step a frame.
    self.steps = self.steps + 1
    local before = self.job:progress()
    if not self.job:step(Renderer, STEP_SECONDS) then
        if self.job:progress() < before then self.backwards = true end
        return
    end
    self.done = true
    local stepped = TexGen.FinishCubeJob(self.job, self.opts)
    local top, mip = difference(self.whole, stepped, 0), difference(self.whole, stepped, MIP)
    local ok = self.steps > 12 and top == 0 and mip == 0 and not self.backwards
    Log.Info('TexGenJobTest: %d x %d cube in %d steps over frames; largest difference %g (level 0), %g (level %d): %s',
        SIZE, SIZE, self.steps, top, mip, MIP, ok and 'PASS' or 'FAIL')
    self:quit(ok and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return TexGenJobTest
