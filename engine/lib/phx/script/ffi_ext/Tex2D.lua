local libphx = require('libphx').lib

-- Tex2D is now executor-owned (ResourceId, not a raw GL handle); every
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

---@param t Tex2D
---@param _mt FfiMetatable<Tex2D>
function onDef_Tex2D(t, _mt)
    ---@param sx integer
    ---@param sy integer
    ---@param format TexFormat
    ---@param desc? TexDesc
    ---@return Tex2D
    t.Create = function(sx, sy, format, desc)
        ---@type ffi.cdata*?
        local _instance
        if desc then
            _instance = libphx.Tex2D_CreateDesc(Renderer, sx, sy, format, mipsOf(desc), desc.usage or 0) --[[@as ffi.cdata*?]]
        else
            _instance = libphx.Tex2D_Create(Renderer, sx, sy, format) --[[@as ffi.cdata*?]]
        end
        return Core.ManagedObject(_instance, libphx.Tex2D_Free) --[[@as Tex2D]]
    end

    t.Load = function(name)
        ---@type ffi.cdata*?
        local _instance = libphx.Tex2D_Load(Renderer, name)
        return Core.ManagedObject(_instance, libphx.Tex2D_Free) --[[@as Tex2D]]
    end

    t.ScreenCapture = function()
        ---@type ffi.cdata*?
        local _instance = libphx.Tex2D_ScreenCapture(Renderer)
        return Core.ManagedObject(_instance, libphx.Tex2D_Free) --[[@as Tex2D]]
    end
end

---@param _t Tex2D
---@param mt FfiMetatable<Tex2D>
function onDef_Tex2D_t(_t, mt)
    -- `tex:view()` is the whole texture (level 0 as an attachment);
    -- `tex:view{ baseMip = 1, mipCount = 3 }` restricts the levels sampled
    -- (`mipCount` 0 = all remaining).
    local view = mt.__index.view
    ---@param self Tex2D
    ---@param opts? TexViewOpts
    ---@return TexView
    mt.__index.view = function(self, opts)
        local v = view(self)
        if opts then
            return v:mips(opts.baseMip or 0, opts.mipCount or 0)
        end
        return v
    end

    mt.__index.save = function(self, path)
        libphx.Tex2D_Save(self, Renderer, path)
    end

    mt.__index.clear = function(self, red, green, blue, alpha)
        libphx.Tex2D_Clear(self, Renderer, red, green, blue, alpha)
    end

    mt.__index.deepClone = function(self)
        ---@type ffi.cdata*?
        local _instance = libphx.Tex2D_DeepClone(self, Renderer)
        return Core.ManagedObject(_instance, libphx.Tex2D_Free) --[[@as Tex2D]]
    end

    mt.__index.genMipmap = function(self)
        libphx.Tex2D_GenMipmap(self, Renderer)
    end

    mt.__index.getDataBytes = function(self, pf, df)
        ---@type ffi.cdata*?
        local _instance = libphx.Tex2D_GetDataBytes(self, Renderer, pf, df)
        return Core.ManagedObject(_instance, libphx.Bytes_Free) --[[@as Bytes]]
    end

    mt.__index.setDataBytes = function(self, data, pf, df)
        libphx.Tex2D_SetDataBytes(self, Renderer, data, pf, df)
    end

    mt.__index.setTexel = function(self, x, y, red, green, blue, alpha)
        libphx.Tex2D_SetTexel(self, Renderer, x, y, red, green, blue, alpha)
    end
end
