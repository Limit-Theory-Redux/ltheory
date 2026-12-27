-- A cube generated a step at a time over frames (`TexGen.CubeJob`, as a load or New Game generates
-- a body's surface) is the cube generated at once (`TexGen.Cube`): generates a body's surface both
-- ways, the stepped one in tiny steps across real frames (each step closes its face pass and the
-- next opens it again, the frames' own passes in between), and compares every face texel for
-- texel, and a level of the mip chain; and once more drawn without waiting for the GPU, some rows a
-- frame (`job:drawRows`, as play makes a planet's full map). Then the same for a mesh's ambient occlusion bake
-- (`Mesh:aoJob`, as a load or New Game bakes a hull's): baked while the frames go on, it is the bake
-- waited for, vertex for vertex. And for a procedural rock (`AsteroidProcMesh.generate`, plain and with a cave cut
-- into it): each level of the one made in a task, over frames, is the one made at once, vertex for vertex and index
-- for index; so is that of a task ended early (`FrameScheduler:finish`).
--
--   LTHEORY_TEXGEN_SIZE   the cube's size (default 128)
local Application = require('States.Application')
local AsteroidProcMesh = require('Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local GenUtil     = require('Core.ECS.Mesh.Util.GenUtil')
local AsteroidMeshPool = require('Modules.CelestialObjects.Systems.AsteroidMeshPool')

---@class TexGenJobTest: Application
local TexGenJobTest = Subclass('TexGenJobTest', Application)

local SIZE = tonumber(os.getenv('LTHEORY_TEXGEN_SIZE')) or 128
-- Seconds a step may take: far less than a slice of rows, so a face takes many steps.
local STEP_SECONDS = 0.0002
-- Rows a frame of the cube drawn without waiting: some steps end one face and begin the next.
local ROWS = 37
-- The mip level compared besides the top one.
local MIP = 3
-- The bake's mesh: a sphere fine enough for its bake to outlast a frame.
local AO_RES = 100

---A mesh for the bake: the same every time.
local function aoMesh()
    local mesh = Mesh.BoxSphere(AO_RES)
    mesh:computeNormals()
    return mesh
end

-- The rocks: a plain one, one with a tunnel, and one whose task is ended after its first frames.
local ROCKS = {
    { name = 'plain', seed = 4711, opts = { sizeClass = 'large' } },
    { name = 'carved', seed = 815, opts = { sizeClass = 'large', carve = true } },
    { name = 'ended early', seed = 99, opts = { sizeClass = 'large' }, frames = 4 },
}

---The vertices and indices in which two meshes differ, and how many there are.
local function meshDifference(a, b)
    local n, m = a:getVertexCount(), a:getIndexCount()
    if n ~= b:getVertexCount() or m ~= b:getIndexCount() then return math.huge, n + m end
    local differ = 0
    for i = 0, n - 1 do
        local v, w = a:getVertex(i), b:getVertex(i)
        if v.px ~= w.px or v.py ~= w.py or v.pz ~= w.pz or v.nx ~= w.nx or v.ny ~= w.ny or v.nz ~= w.nz
            or v.uvx ~= w.uvx or v.uvy ~= w.uvy then
            differ = differ + 1
        end
    end
    for i = 0, m - 1 do
        if a:getIndex(i) ~= b:getIndex(i) then differ = differ + 1 end
    end
    return differ, n + m
end

local function options()
    local shader = Cache.Shader('fullscreen_ndc', 'gen/planet')
    return {
        label  = 'TexGenJobTest',
        shader = shader,
        size   = SIZE,
        format = TexFormat.RGBA16F,
        params = GenUtil.buildParams(shader, { seed = 0.37, craters = 0.6, maria = 0.4 }),
        mips   = true,
        inputs = GenUtil.defaultInputs('gen/planet'),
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
    self.rowsJob, self.rowsSteps = TexGen.CubeJob(self.opts), 0
    self.steps = 0
end

function TexGenJobTest:onInput(data)
    Application.onInput(self, data)
    if self.done then return end
    if not self.rows then
        self.rowsSteps = self.rowsSteps + 1
        if self.rowsJob:drawRows(Renderer, ROWS) then self.rows = TexGen.FinishCubeJob(self.rowsJob, self.opts) end
    end
    -- One step a frame.
    self.steps = self.steps + 1
    local before = self.job:progress()
    if not self.job:step(Renderer, STEP_SECONDS) then
        if self.job:progress() < before then self.backwards = true end
        return
    end
    if not self.rows then return end
    self.done = true
    local rowSeconds = self.job:rowSeconds()
    local stepped = TexGen.FinishCubeJob(self.job, self.opts)
    local top, mip = difference(self.whole, stepped, 0), difference(self.whole, stepped, MIP)
    local rows = math.max(difference(self.whole, self.rows, 0), difference(self.whole, self.rows, MIP))
    local ok = self.steps > 12 and top == 0 and mip == 0 and not self.backwards
        and rows == 0 and self.rowsSteps == math.ceil(6 * SIZE / ROWS) and rowSeconds > 0
    Log.Info('TexGenJobTest: drawn %d rows a frame in %d frames; largest difference %g', ROWS, self.rowsSteps, rows)
    Log.Info('TexGenJobTest: %d x %d cube in %d steps over frames; largest difference %g (level 0), %g (level %d): %s',
        SIZE, SIZE, self.steps, top, mip, MIP, ok and 'PASS' or 'FAIL')
    self.cubeOk = ok
    -- The bake: once waited for, once while the frames go on.
    self.aoWhole = aoMesh()
    self.aoWhole:computeAO(0.5)
    self.aoStepped = aoMesh()
    self.aoJob = self.aoStepped:aoJob(0.5)
    self.aoSteps = 0
end

function TexGenJobTest:onPostInput(data)
    Application.onPostInput(self, data)
    if self.rock then return self:nextRock() end
    if not self.aoJob or self.aoDone then return end
    self.aoSteps = self.aoSteps + 1
    if not self.aoJob:poll() then return end
    self.aoDone = true
    local worst, n = 0, self.aoWhole:getVertexCount()
    for i = 0, n - 1 do
        local d = math.abs(self.aoWhole:getVertex(i).uvx - self.aoStepped:getVertex(i).uvx)
        if d ~= d then d = math.huge end
        worst = math.max(worst, d)
    end
    local ok = self.aoSteps > 1 and worst == 0
    Log.Info('TexGenJobTest: ambient occlusion of %d vertices over %d frames; largest difference %g: %s',
        n, self.aoSteps, worst, ok and 'PASS' or 'FAIL')
    self.bakeOk, self.rock = ok, 0
end

---Makes the rocks one after another: in a task over the frames, then at once, and compares them.
function TexGenJobTest:nextRock()
    local task = self.rockTask
    if task then
        self.rockFrames = self.rockFrames + 1
        local case = ROCKS[self.rock]
        if case.frames and self.rockFrames >= case.frames then FrameScheduler:finish(task) end
        if not task:isDone() then return end
        local over = task:getResult()
        local whole = over and AsteroidProcMesh.generate(self.spec)
        local differ, of, levels = 0, 0, #AsteroidMeshPool.getLodRanges()
        for lod = 1, whole and levels or 0 do
            local d, n = meshDifference(AsteroidMeshPool.meshAt(whole, lod), AsteroidMeshPool.meshAt(over, lod))
            differ, of = differ + d, of + n
        end
        local ok = differ == 0 and of > 0 and self.rockFrames > 3
        self.rocksOk = self.rocksOk ~= false and ok
        Log.Info('TexGenJobTest: rock (%s) of %d levels over %d frames; %g of %d vertices and indices differ: %s',
            case.name, levels, self.rockFrames, differ, of, ok and 'PASS' or 'FAIL')
    end
    self.rock = self.rock + 1
    local case = ROCKS[self.rock]
    if not case then
        self:quit(self.cubeOk and self.bakeOk and self.rocksOk and Core.ExitCode.Success or Core.ExitCode.Failure)
        return
    end
    self.spec = AsteroidProcMesh.roll(case.seed, case.opts)
    self.rockTask, self.rockFrames = FrameScheduler:spawn('rock', AsteroidProcMesh.generate, self.spec), 0
end

return TexGenJobTest
