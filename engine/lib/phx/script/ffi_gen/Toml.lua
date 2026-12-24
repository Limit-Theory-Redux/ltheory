-- AUTO GENERATED. DO NOT MODIFY!
-- Toml ------------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct Toml {} Toml;
    ]]

    return 1, 'Toml'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local Toml

    do -- C Definitions
        ffi.cdef [[
            void           Toml_Free    (Toml*);
            Toml*          Toml_Parse   (cstr text);
            Payload const* Toml_Payload (Toml const*);
            cstr           Toml_Error   (Toml const*);
            cstr           Toml_Format  (Payload const* value, cstr* keyOrder, uint64 keyOrder_size, cstr* inlineKeys, uint64 inlineKeys_size);
        ]]
    end

    do -- Global Symbol Table
        Toml = {
            Parse   = function(text)
                local _instance = libphx.Toml_Parse(text)
                return (Core.ManagedObject(_instance, libphx.Toml_Free))
            end,
            Format  = libphx.Toml_Format,
        }

        if onDef_Toml then onDef_Toml(Toml, mt) end
        Toml = setmetatable(Toml, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('Toml')
        local mt = {
            __index = {
                payload = libphx.Toml_Payload,
                error   = libphx.Toml_Error,
            },
        }

        if onDef_Toml_t then onDef_Toml_t(t, mt) end
        Toml_t = ffi.metatype(t, mt)
    end

    return Toml
end

return Loader
