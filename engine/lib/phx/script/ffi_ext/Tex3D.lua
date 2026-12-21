local libphx = require('libphx').lib

-- These now take the current Renderer as an explicit argument (see
-- doc/engine/render-thread.md); inject the global `Renderer` set by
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

---@param t Tex3D
---@param _mt FfiMetatable<Tex3D>
function onDef_Tex3D(t, _mt)
    ---@param sx integer
    ---@param sy integer
    ---@param sz integer
    ---@param format TexFormat
    ---@param desc? TexDesc
    ---@return Tex3D
    t.Create = function(sx, sy, sz, format, desc)
        ---@type ffi.cdata*?
        local _instance
        if desc then
            _instance = libphx.Tex3D_CreateDesc(Renderer, sx, sy, sz, format, mipsOf(desc), desc.usage or 0) --[[@as ffi.cdata*?]]
        else
            _instance = libphx.Tex3D_Create(Renderer, sx, sy, sz, format) --[[@as ffi.cdata*?]]
        end
        return Core.ManagedObject(_instance, libphx.Tex3D_Free) --[[@as Tex3D]]
    end
end

---@param _t Tex3D
---@param mt FfiMetatable<Tex3D>
function onDef_Tex3D_t(_t, mt)
    -- `tex:view()` is the whole texture (level 0 as an attachment);
    -- `tex:view{ baseMip = 1, mipCount = 3 }` restricts the levels sampled
    -- (`mipCount` 0 = all remaining).
    local view = mt.__index.view
    ---@param self Tex3D
    ---@param opts? TexViewOpts
    ---@return TexView
    mt.__index.view = function(self, opts)
        local v = view(self)
        if opts then
            return v:mips(opts.baseMip or 0, opts.mipCount or 0)
        end
        return v
    end

    mt.__index.genMipmap = function(self)
        libphx.Tex3D_GenMipmap(self, Renderer)
    end

    mt.__index.getDataBytes = function(self, pf, df)
        ---@type ffi.cdata*?
        local _instance = libphx.Tex3D_GetDataBytes(self, Renderer, pf, df)
        return Core.ManagedObject(_instance, libphx.Bytes_Free) --[[@as Bytes]]
    end

    mt.__index.setDataBytes = function(self, data, pf, df)
        libphx.Tex3D_SetDataBytes(self, Renderer, data, pf, df)
    end
end
