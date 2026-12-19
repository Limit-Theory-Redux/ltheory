-- AUTO GENERATED. DO NOT MODIFY!
-- RockIndex -------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct RockIndex {} RockIndex;
    ]]

    return 1, 'RockIndex'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local RockIndex

    do -- C Definitions
        ffi.cdef [[
            void       RockIndex_Free           (RockIndex*);
            RockIndex* RockIndex_Create         ();
            void       RockIndex_Clear          (RockIndex*, double cellSize);
            void       RockIndex_Add            (RockIndex*, double x, double y, double z);
            uint32     RockIndex_GetCount       (RockIndex const*);
            uint32     RockIndex_Nearest        (RockIndex*, double x, double y, double z, double radius, uint32 k);
            uint32     RockIndex_Within         (RockIndex*, double x, double y, double z, double radius);
            uint32     RockIndex_GetFound       (RockIndex const*, uint32 i);
            double     RockIndex_GetFoundDistSq (RockIndex const*, uint32 i);
        ]]
    end

    do -- Global Symbol Table
        RockIndex = {
            Create         = function()
                local _instance = libphx.RockIndex_Create()
                return Core.ManagedObject(_instance, libphx.RockIndex_Free)
            end,
        }

        if onDef_RockIndex then onDef_RockIndex(RockIndex, mt) end
        RockIndex = setmetatable(RockIndex, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('RockIndex')
        local mt = {
            __index = {
                clear          = libphx.RockIndex_Clear,
                add            = libphx.RockIndex_Add,
                getCount       = libphx.RockIndex_GetCount,
                nearest        = libphx.RockIndex_Nearest,
                within         = libphx.RockIndex_Within,
                getFound       = libphx.RockIndex_GetFound,
                getFoundDistSq = libphx.RockIndex_GetFoundDistSq,
            },
        }

        if onDef_RockIndex_t then onDef_RockIndex_t(t, mt) end
        RockIndex_t = ffi.metatype(t, mt)
    end

    return RockIndex
end

return Loader
