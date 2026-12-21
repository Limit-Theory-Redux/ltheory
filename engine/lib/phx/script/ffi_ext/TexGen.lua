local ffi = require('ffi')
local libphx = require('libphx').lib

-- `TexGen` fills cube maps and volumes with a fullscreen shader (see
-- doc/engine/render-api-v2.md, section 3e). The generating shader declares a
-- group-2 `Params` block whose first three members carry the face or slice
-- (render/gpu/gen.rs); the rest is `shader:blockType('Params')`.
--
--     local P = shader:blockType('Params')
--     local p = P()
--     p.seed, p.freq = s, f
--     local tex = TexGen.Cube { size = 2048, format = TexFormat.RGBA16F, shader = shader, params = p, mips = true }
--     local vol = TexGen.Volume { size = 96, format = TexFormat.R32F, shader = shader, params = p }
--
-- Fields: `shader` (required), `size`, `format`, `params` (a `Params` struct),
-- `inputs` (a list of `{ view, sampler }`, group-3 slots 0..3), `label`,
-- `mips` (cubes: generate the mip chain). `TexGen.CubeInto` fills an existing
-- cube: `TexGen.CubeInto(cube, { shader = ..., params = ..., inputs = ... })`.
--
-- A cube is filled a few rows at a time, each waited for on the GPU. Set
-- `TexGen.pause` to a function and `TexGen.Cube` hands it control after each
-- `TexGen.sliceBudget` seconds of that (a loading screen yields a frame
-- there, so it keeps moving while planets are made); with none it fills the
-- cube straight through.

---@param opts TexGenOpts
---@return GenDesc
local function describe(opts)
    local desc = GenDesc.Create(opts.shader)
    if opts.label then desc:label(opts.label) end
    local params = opts.params
    if params ~= nil then
        desc:params(ffi.cast('const uint8_t*', params), (assert(ffi.sizeof(params), "params has a fixed size")))
    end
    local inputs = opts.inputs
    if inputs then
        for slot, input in ipairs(inputs) do
            desc:input(slot - 1, input[1], input[2])
        end
    end
    return desc
end

---@param t TexGen
---@param _mt FfiMetatable<TexGen>
function onDef_TexGen(t, _mt)
    t.pause = nil
    t.sliceBudget = 0.012

    ---@param opts TexGenOpts
    ---@return TexCube
    t.Cube = function(opts)
        local desc = describe(opts)
        ---@type TexCube
        local cube
        local pause = t.pause
        if pause then
            local job = TexGen.CubeBegin(Renderer, desc, opts.size, opts.format, opts.mips and 0 or 1)
            while not job:step(Renderer, t.sliceBudget) do pause() end
            cube = job:cube()
        else
            ---@type ffi.cdata*?
            local _instance = libphx.TexGen_Cube(Renderer, desc, opts.size, opts.format, opts.mips and 0 or 1)
            -- ffi knows only the C type: say which Lua class it is
            cube = assert(Core.ManagedObject(_instance, libphx.TexCube_Free)) --[[@as TexCube]]
        end
        if opts.mips then cube:genMipmap() end
        return cube
    end

    ---@param cube TexCube
    ---@param opts TexGenOpts
    t.CubeInto = function(cube, opts)
        libphx.TexGen_CubeInto(Renderer, describe(opts), cube)
    end

    ---@param opts TexGenOpts
    ---@return Tex3D
    t.Volume = function(opts)
        local desc = describe(opts)
        ---@type ffi.cdata*?
        local _instance = libphx.TexGen_Volume(Renderer, desc, opts.size, opts.format)
        return Core.ManagedObject(_instance, libphx.Tex3D_Free) --[[@as Tex3D]]
    end
end
