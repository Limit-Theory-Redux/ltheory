local ffi = require('ffi')
local GenUtil = {}

--[[
--TODO: From Systems/Gen/GenUtil.lua Not Used Currently

-- Find a suitable point on the given mesh for mounting a module.
-- Normal gives the module's desired surface normal direction, while facing
-- gives the direction in which the module should be free of obstruction
function GenUtil.FindMountPoint(mesh, bsp, rng, normal, facing, maxTries)
    local radius = mesh:getRadius()
    local center = mesh:getCenter()
    --Log.Debug("@@@ GenUtil.FindMountPoint - radius = %s, center = %s", radius, center)
    local e2, e3 = Math.OrthoBasis(normal)
    local t = ffi.new('float[1]')
    for i = 1, maxTries do
        local ortho = rng:getDisc():scale(radius)
        local p1 = center + normal:scale(radius) + e2:scale(ortho.x) + e3:scale(ortho.y)
        local p2 = p1 - normal:scale(2.0 * radius)
        local ray = Ray(p1.x, p1.y, p1.z, p2.x - p1.x, p2.y - p1.y, p2.z - p1.z, 0, 1)
        if bsp:intersectRay(ray, t) then
            local p3 = ray:getPoint(t[0])
            local p4 = p3 + facing:scale(0.01)
            local p5 = p4 + facing:scale(radius)
            local ray2 = Ray(p4.x, p4.y, p4.z, p5.x - p4.x, p5.y - p4.y, p5.z - p4.z, 0, 1)
            if not bsp:intersectRay(ray2, t) then
                return p3
            end
        end
    end
    return nil
end
--]]

--- Write `value` into the `Params` field `p[name]`: numbers and booleans
--- directly, vectors component by component (`Vec3f` into a `vec3`, ...).
local function assignField(p, name, value)
    local t = type(value)
    if t == 'number' then
        p[name] = value
    elseif t == 'boolean' then
        p[name] = value and 1.0 or 0.0
    else
        local field = p[name]
        local components = ffi.sizeof(field) / 4 -- Vec2f/Vec3f/Vec4f
        field.x = value.x
        if components >= 2 then field.y = value.y end
        if components >= 3 then field.z = value.z end
        if components >= 4 then field.w = value.w end
    end
end

--- The `Params` struct of `shader` with `args` written into it. Arguments the
--- shader does not declare are ignored.
---@param shader Shader
---@param args table<string, number|boolean|Vec2f|Vec3f|Vec4f>|nil
---@return ffi.cdata*
local function buildParams(shader, args)
    local T = shader:blockType('Params')
    local p = T()
    for k, v in pairs(args or {}) do
        if ffi.offsetof(T, k) ~= nil then
            assignField(p, k, v)
        end
    end
    return p
end

-- Sampler inputs of generating shaders that declare any, by fragment shader: what they read when their caller
-- gives none.
local defaultInputs = {
    -- The planet's channels: none, its ground as it stands (with `carve` 0).
    ['gen/planet'] = function()
        return { { require("Modules.CelestialObjects.PlanetChannelMap").empty():view(), Samplers.Point } }
    end,
}

---The sampler inputs a generating shader reads when its caller gives none (nil if it declares none).
---@param fragShader string
---@return table|nil
function GenUtil.defaultInputs(fragShader)
    return defaultInputs[fragShader] and defaultInputs[fragShader]()
end

---Creates a Tex3D from a fullscreen generating shader (`TexGen.Volume`): one
---pass per z-slice over [-1,1]^3.
---@param fragShader string fragment shader name, e.g. 'sdf/asteroid'
---@param res integer
---@param fmt TexFormat
---@param args table<string, number|boolean|Vec2f|Vec3f|Vec4f>|nil `Params` fields
---@return Tex3D
function GenUtil.ShaderToTex3D(fragShader, res, fmt, args)
    local shader = Cache.Shader('fullscreen_ndc', fragShader)
    return TexGen.Volume {
        label  = 'GenUtil.ShaderToTex3D',
        shader = shader,
        size   = res,
        format = fmt,
        params = buildParams(shader, args),
    }
end

-- Seconds of each frame a cube's generation may take when it is spread over frames: the loading
-- screen still draws at 30 frames a second or so, and the generation loses little to it.
GenUtil.STEP_SECONDS = 0.025

---Hears how far a cube spread over frames is (0..1), while one is generated (`ShaderToTexCube`).
---@type fun(progress: number)|nil
GenUtil.onStep = nil

---What `TexGen` generates a mipped cube with, from a fullscreen generating shader.
---@param res integer
---@param fmt TexFormat
---@param fragShader string
---@param args table|nil
---@param inputs table|nil
---@return table
function GenUtil.cubeOptions(res, fmt, fragShader, args, inputs)
    local shader = Cache.Shader('fullscreen_ndc', fragShader)
    return {
        label  = 'GenUtil.ShaderToTexCube',
        shader = shader,
        size   = res,
        format = fmt,
        params = buildParams(shader, args),
        mips   = true,
        inputs = inputs or GenUtil.defaultInputs(fragShader),
    }
end

---Creates a TexCube from a fullscreen generating shader (`TexGen.Cube`),
---with its mip chain. Run in a task (`FrameScheduler`), it is generated over frames,
---`STEP_SECONDS` of each, and the task waits for it.
---@param res integer
---@param fmt TexFormat
---@param fragShader string fragment shader name, e.g. 'gen/planet'
---@param args table<string, number|boolean|Vec2f|Vec3f|Vec4f>|nil `Params` fields
---@param inputs table|nil its sampler inputs (`{ { view, sampler }, ... }`), else its default ones
---@return TexCube
---@return number|nil rowSeconds in a task: the GPU's seconds for a row of a face
function GenUtil.ShaderToTexCube(res, fmt, fragShader, args, inputs)
    Profiler.Begin('Gen.ShaderToTexCube')
    local opts = GenUtil.cubeOptions(res, fmt, fragShader, args, inputs)
    local FrameScheduler = require("Shared.Tools.FrameScheduler")
    if FrameScheduler:inTask() then
        -- Run as a task (a load, a new game), the cube is generated a slice of each frame at a time,
        -- so the frames go on being drawn (a planet's surface takes the GPU hundreds of milliseconds).
        Profiler.End()
        local job = TexGen.CubeJob(opts)
        while not job:step(Renderer, GenUtil.STEP_SECONDS) do
            if GenUtil.onStep then GenUtil.onStep(job:progress()) end
            FrameScheduler:nextFrame()
        end
        return TexGen.FinishCubeJob(job, opts), job:rowSeconds()
    end
    local cube = TexGen.Cube(opts)
    Profiler.End()
    return cube
end

---Bakes a mesh's ambient occlusion (`Mesh:computeAO`). Run in a task (`FrameScheduler`), it is baked
---over frames, a band of about `STEP_SECONDS` of GPU time each, never waited for, and the task waits
---for the result: a big hull's bake takes the GPU hundreds of milliseconds.
---@param mesh Mesh
---@param radius number
function GenUtil.ComputeAO(mesh, radius)
    local FrameScheduler = require("Shared.Tools.FrameScheduler")
    if not FrameScheduler:inTask() then
        mesh:computeAO(radius)
        return
    end
    local job = mesh:aoJob(radius)
    while not job:step(Renderer, GenUtil.STEP_SECONDS) do
        FrameScheduler:nextFrame()
    end
end

GenUtil.buildParams = buildParams

return GenUtil
