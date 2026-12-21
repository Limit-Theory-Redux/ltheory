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
    if desc.mips == true then return 0 end
    return desc.mips --[[@as integer|false|nil]] or 1
end

---@param t TexCube
---@param _mt FfiMetatable<TexCube>
function onDef_TexCube(t, _mt)
    ---@param size integer
    ---@param format TexFormat
    ---@param desc? TexDesc
    ---@return TexCube
    t.Create = function(size, format, desc)
        ---@type ffi.cdata*?
        local _instance
        if desc then
            _instance = libphx.TexCube_CreateDesc(Renderer, size, format, mipsOf(desc), desc.usage or 0) --[[@as ffi.cdata*?]]
        else
            _instance = libphx.TexCube_Create(Renderer, size, format) --[[@as ffi.cdata*?]]
        end
        return Core.ManagedObject(_instance, libphx.TexCube_Free) --[[@as TexCube]]
    end

    t.Load = function(path)
        ---@type ffi.cdata*?
        local _instance = libphx.TexCube_Load(Renderer, path)
        return Core.ManagedObject(_instance, libphx.TexCube_Free) --[[@as TexCube]]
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

    mt.__index.clear = function(self, red, green, blue, alpha)
        libphx.TexCube_Clear(self, Renderer, red, green, blue, alpha)
    end

    mt.__index.save = function(self, path)
        libphx.TexCube_Save(self, Renderer, path)
    end

    mt.__index.saveLevel = function(self, path, level)
        libphx.TexCube_SaveLevel(self, Renderer, path, level)
    end

    mt.__index.getDataBytes = function(self, face, level, tf, df)
        ---@type ffi.cdata*?
        local _instance = libphx.TexCube_GetDataBytes(self, Renderer, face, level, tf, df)
        return Core.ManagedObject(_instance, libphx.Bytes_Free) --[[@as Bytes]]
    end

    mt.__index.genMipmap = function(self)
        libphx.TexCube_GenMipmap(self, Renderer)
    end

    mt.__index.setDataBytes = function(self, data, face, level, tf, df)
        libphx.TexCube_SetDataBytes(self, Renderer, data, face, level, tf, df)
    end

    mt.__index.genIRMap = function(self, sampleCount)
        ---@type ffi.cdata*?
        local _instance = libphx.TexCube_GenIRMap(self, Renderer, sampleCount)
        return Core.ManagedObject(_instance, libphx.TexCube_Free) --[[@as TexCube]]
    end
end
