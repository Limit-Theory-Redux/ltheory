-- AUTO GENERATED. DO NOT MODIFY!
-- PayloadArray ----------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct PayloadArray {} PayloadArray;
    ]]

    return 1, 'PayloadArray'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local PayloadArray

    do -- C Definitions
        ffi.cdef [[
            void           PayloadArray_Free    (PayloadArray*);
            PayloadArray*  PayloadArray_Create  ();
            uint64         PayloadArray_Len     (PayloadArray const*);
            bool           PayloadArray_IsEmpty (PayloadArray const*);
            Payload const* PayloadArray_Get     (PayloadArray const*, uint64 index);
            void           PayloadArray_Add     (PayloadArray*, Payload* value);
        ]]
    end

    do -- Global Symbol Table
        PayloadArray = {
            Create  = function()
                local _instance = libphx.PayloadArray_Create()
                return (Core.ManagedObject(_instance, libphx.PayloadArray_Free))
            end,
        }

        if onDef_PayloadArray then onDef_PayloadArray(PayloadArray, mt) end
        PayloadArray = setmetatable(PayloadArray, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('PayloadArray')
        local mt = {
            __index = {
                len     = libphx.PayloadArray_Len,
                isEmpty = libphx.PayloadArray_IsEmpty,
                get     = libphx.PayloadArray_Get,
                add     = function(self, value)
                    ffi.gc(value, nil)
                    libphx.PayloadArray_Add(self, value)
                end,
            },
        }

        if onDef_PayloadArray_t then onDef_PayloadArray_t(t, mt) end
        PayloadArray_t = ffi.metatype(t, mt)
    end

    return PayloadArray
end

return Loader
