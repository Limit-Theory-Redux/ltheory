local libphx = require('libphx').lib

-- TexCube is now executor-owned (ResourceId, not a raw GL handle); every
-- GL-touching method takes the current Renderer as an explicit argument
-- (see doc/engine/render-thread.md). Inject the global `Renderer` set by
-- SetEngine so call sites don't change.

-- The optional `desc` of `Create`: `{ mips = true | <levels>, usage = <TexUsage bits> }`.
-- `mips = true` allocates the full mip chain; no `mips` is a single level, no
-- `usage` is the default for the texture kind.
---@param desc TexDesc
---@return integer
local function mipsOf(desc)
    local mips = desc.mips
    if mips == true then return 0 end
    if type(mips) == "number" then return mips end
    return 1
end

---@param t TexCube
---@param _mt FfiMetatable<TexCube>
function onDef_TexCube(t, _mt)
    ---@param size integer
    ---@param format TexFormat
    ---@param desc? TexDesc
    ---@return TexCube
    t.Create = function(size, format, desc)
        local _instance
        if desc then
            _instance = libphx.TexCube_CreateDesc(Renderer, size, format, mipsOf(desc), desc.usage or 0)
        else
            _instance = libphx.TexCube_Create(Renderer, size, format)
        end
        return assert(Core.ManagedObject(_instance, libphx.TexCube_Free))
    end

    ---@param path string
    ---@return TexCube
    t.Load = function(path)
        local _instance = libphx.TexCube_Load(Renderer, path)
        return assert(Core.ManagedObject(_instance, libphx.TexCube_Free))
    end
end

---@param _t TexCube
---@param mt FfiMetatable<TexCube>
function onDef_TexCube_t(_t, mt)
    -- `tex:view()` is the whole texture (level 0 as an attachment);
    -- `tex:view{ baseMip = 1, mipCount = 3 }` restricts the levels sampled
    -- (`mipCount` 0 = all remaining).
    local view = mt.__index.view
    ---@param self TexCube
    ---@param opts? TexViewOpts
    ---@return TexView
    mt.__index.view = function(self, opts)
        local v = view(self)
        if opts then
            return v:mips(opts.baseMip or 0, opts.mipCount or 0)
        end
        return v
    end

    ---@param self TexCube
    ---@param red number
    ---@param green number
    ---@param blue number
    ---@param alpha number
    mt.__index.clear = function(self, red, green, blue, alpha)
        libphx.TexCube_Clear(self, Renderer, red, green, blue, alpha)
    end

    ---@param self TexCube
    ---@param path string
    mt.__index.save = function(self, path)
        libphx.TexCube_Save(self, Renderer, path)
    end

    ---@param self TexCube
    ---@param path string
    ---@param level integer
    mt.__index.saveLevel = function(self, path, level)
        libphx.TexCube_SaveLevel(self, Renderer, path, level)
    end

    ---@param self TexCube
    ---@param face CubeFace
    ---@param level integer
    ---@param tf PixelFormat|TexFormat
    ---@param df DataFormat
    ---@return Bytes
    mt.__index.getDataBytes = function(self, face, level, tf, df)
        local _instance = libphx.TexCube_GetDataBytes(self, Renderer, face, level, tf, df)
        return assert(Core.ManagedObject(_instance, libphx.Bytes_Free))
    end

    mt.__index.genMipmap = function(self)
        libphx.TexCube_GenMipmap(self, Renderer)
    end

    ---@param self TexCube
    ---@param data Bytes|ffi.cdata*
    ---@param face CubeFace
    ---@param level integer
    ---@param tf PixelFormat|TexFormat
    ---@param df DataFormat
    mt.__index.setDataBytes = function(self, data, face, level, tf, df)
        libphx.TexCube_SetDataBytes(self, Renderer, data, face, level, tf, df)
    end

    ---@param self TexCube
    ---@param sampleCount integer
    ---@return TexCube
    mt.__index.genIRMap = function(self, sampleCount)
        local _instance = libphx.TexCube_GenIRMap(self, Renderer, sampleCount)
        return assert(Core.ManagedObject(_instance, libphx.TexCube_Free))
    end
end
