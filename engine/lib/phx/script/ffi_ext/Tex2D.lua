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
    local mips = desc.mips
    if mips == true then return 0 end
    if type(mips) == "number" then return mips end
    return 1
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
        local _instance
        if desc then
            _instance = libphx.Tex2D_CreateDesc(Renderer, sx, sy, format, mipsOf(desc), desc.usage or 0)
        else
            _instance = libphx.Tex2D_Create(Renderer, sx, sy, format)
        end
        return assert(Core.ManagedObject(_instance, libphx.Tex2D_Free))
    end

    ---@param name string
    ---@return Tex2D
    t.Load = function(name)
        local _instance = libphx.Tex2D_Load(Renderer, name)
        return assert(Core.ManagedObject(_instance, libphx.Tex2D_Free))
    end

    ---@param name string
    ---@return Tex2D
    t.LoadSrgb = function(name)
        local _instance = libphx.Tex2D_LoadSrgb(Renderer, name)
        return assert(Core.ManagedObject(_instance, libphx.Tex2D_Free))
    end

    t.ScreenCapture = function()
        local _instance = libphx.Tex2D_ScreenCapture(Renderer)
        return assert(Core.ManagedObject(_instance, libphx.Tex2D_Free))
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

    ---@param self Tex2D
    ---@param path string
    mt.__index.save = function(self, path)
        libphx.Tex2D_Save(self, Renderer, path)
    end

    ---@param self Tex2D
    ---@param red number
    ---@param green number
    ---@param blue number
    ---@param alpha number
    mt.__index.clear = function(self, red, green, blue, alpha)
        libphx.Tex2D_Clear(self, Renderer, red, green, blue, alpha)
    end

    mt.__index.deepClone = function(self)
        local _instance = libphx.Tex2D_DeepClone(self, Renderer)
        return assert(Core.ManagedObject(_instance, libphx.Tex2D_Free))
    end

    mt.__index.genMipmap = function(self)
        libphx.Tex2D_GenMipmap(self, Renderer)
    end

    ---@param self Tex2D
    ---@param pf PixelFormat
    ---@param df DataFormat
    ---@return Bytes
    mt.__index.getDataBytes = function(self, pf, df)
        local _instance = libphx.Tex2D_GetDataBytes(self, Renderer, pf, df)
        return assert(Core.ManagedObject(_instance, libphx.Bytes_Free))
    end

    ---@param self Tex2D
    ---@param data Bytes|ffi.cdata*
    ---@param pf PixelFormat
    ---@param df DataFormat
    mt.__index.setDataBytes = function(self, data, pf, df)
        libphx.Tex2D_SetDataBytes(self, Renderer, data, pf, df)
    end

    ---@param self Tex2D
    ---@param x integer
    ---@param y integer
    ---@param red number
    ---@param green number
    ---@param blue number
    ---@param alpha number
    mt.__index.setTexel = function(self, x, y, red, green, blue, alpha)
        libphx.Tex2D_SetTexel(self, Renderer, x, y, red, green, blue, alpha)
    end
end
