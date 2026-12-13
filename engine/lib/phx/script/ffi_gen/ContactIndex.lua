-- AUTO GENERATED. DO NOT MODIFY!
-- ContactIndex ----------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct ContactIndex {} ContactIndex;
    ]]

    return 1, 'ContactIndex'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local ContactIndex

    do -- C Definitions
        ffi.cdef [[
            void          ContactIndex_Free             (ContactIndex*);
            ContactIndex* ContactIndex_Create           ();
            void          ContactIndex_Clear            (ContactIndex*, double cellSize);
            void          ContactIndex_Add              (ContactIndex*, uint32 index, double x, double y, double z);
            uint32        ContactIndex_GetCount         (ContactIndex const*);
            uint32        ContactIndex_Query            (ContactIndex*, double x, double y, double z, double radius);
            uint32        ContactIndex_GetFound         (ContactIndex const*, uint32 i);
            double        ContactIndex_GetFoundDistance (ContactIndex const*, uint32 i);
        ]]
    end

    do -- Global Symbol Table
        ContactIndex = {
            Create           = function()
                local _instance = libphx.ContactIndex_Create()
                return Core.ManagedObject(_instance, libphx.ContactIndex_Free)
            end,
        }

        if onDef_ContactIndex then onDef_ContactIndex(ContactIndex, mt) end
        ContactIndex = setmetatable(ContactIndex, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('ContactIndex')
        local mt = {
            __index = {
                clear            = libphx.ContactIndex_Clear,
                add              = libphx.ContactIndex_Add,
                getCount         = libphx.ContactIndex_GetCount,
                query            = libphx.ContactIndex_Query,
                getFound         = libphx.ContactIndex_GetFound,
                getFoundDistance = libphx.ContactIndex_GetFoundDistance,
            },
        }

        if onDef_ContactIndex_t then onDef_ContactIndex_t(t, mt) end
        ContactIndex_t = ffi.metatype(t, mt)
    end

    return ContactIndex
end

return Loader
