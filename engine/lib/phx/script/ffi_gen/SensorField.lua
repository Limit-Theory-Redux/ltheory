-- AUTO GENERATED. DO NOT MODIFY!
-- SensorField -----------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct SensorField {} SensorField;
    ]]

    return 1, 'SensorField'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local SensorField

    do -- C Definitions
        ffi.cdef [[
            void         SensorField_Free             (SensorField*);
            SensorField* SensorField_Create           ();
            void         SensorField_Clear            (SensorField*, double rockDistance, double glareCos, double glareMinDistance);
            uint32       SensorField_Add              (SensorField*, double x, double y, double z, double radius, uint32 kind);
            void         SensorField_Evaluate         (SensorField*);
            uint32       SensorField_GetCount         (SensorField const*);
            bool         SensorField_IsBlocked        (SensorField const*, uint32 i);
            double       SensorField_GetEm            (SensorField const*, uint32 i);
            double       SensorField_GetHeat          (SensorField const*, uint32 i);
            double       SensorField_GetLight         (SensorField const*, uint32 i);
            uint32       SensorField_GetBy            (SensorField const*, uint32 i);
            uint32       SensorField_GetRocks         (SensorField const*, uint32 i);
            uint32       SensorField_GetPlanetsBehind (SensorField const*, uint32 i);
            void         SensorField_ClearCandidates  (SensorField*);
            void         SensorField_AddCandidate     (SensorField*, double x, double y, double z);
            uint32       SensorField_GroupCandidates  (SensorField*, double resolutionDegrees);
            uint32       SensorField_GetGroup         (SensorField const*, uint32 i);
        ]]
    end

    do -- Global Symbol Table
        SensorField = {
            Create           = function()
                local _instance = libphx.SensorField_Create()
                return Core.ManagedObject(_instance, libphx.SensorField_Free)
            end,
        }

        if onDef_SensorField then onDef_SensorField(SensorField, mt) end
        SensorField = setmetatable(SensorField, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('SensorField')
        local mt = {
            __index = {
                clear            = libphx.SensorField_Clear,
                add              = libphx.SensorField_Add,
                evaluate         = libphx.SensorField_Evaluate,
                getCount         = libphx.SensorField_GetCount,
                isBlocked        = libphx.SensorField_IsBlocked,
                getEm            = libphx.SensorField_GetEm,
                getHeat          = libphx.SensorField_GetHeat,
                getLight         = libphx.SensorField_GetLight,
                getBy            = libphx.SensorField_GetBy,
                getRocks         = libphx.SensorField_GetRocks,
                getPlanetsBehind = libphx.SensorField_GetPlanetsBehind,
                clearCandidates  = libphx.SensorField_ClearCandidates,
                addCandidate     = libphx.SensorField_AddCandidate,
                groupCandidates  = libphx.SensorField_GroupCandidates,
                getGroup         = libphx.SensorField_GetGroup,
            },
        }

        if onDef_SensorField_t then onDef_SensorField_t(t, mt) end
        SensorField_t = ffi.metatype(t, mt)
    end

    return SensorField
end

return Loader
