-- AUTO GENERATED. DO NOT MODIFY!
-- AimField --------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct AimField {} AimField;
    ]]

    return 1, 'AimField'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local AimField

    do -- C Definitions
        ffi.cdef [[
            void      AimField_Free       (AimField*);
            AimField* AimField_Create     ();
            void      AimField_BeginFrame (AimField*, uint64 seed);
            void      AimField_Reset      (AimField*, uint32 slot);
            void      AimField_Point      (AimField*, uint32 slot, Position const* source, RigidBody const* target, TargetSurface const* surface, uint64 pointSeed, double time, double amplitude, double frequency, double minFacing, double* out, uint64 out_size);
            uint32    AimField_Aim        (AimField*, uint32 slot, RigidBody* mount, RigidBody const* parent, RigidBody const* target, TargetSurface const* surface, uint64 pointSeed, uint64 accuracySeed, double const* inp, uint64 inp_size, double* out, uint64 out_size);
        ]]
    end

    do -- Global Symbol Table
        AimField = {
            Create     = function()
                local _instance = libphx.AimField_Create()
                return (Core.ManagedObject(_instance, libphx.AimField_Free))
            end,
        }

        if onDef_AimField then onDef_AimField(AimField, mt) end
        AimField = setmetatable(AimField, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('AimField')
        local mt = {
            __index = {
                beginFrame = libphx.AimField_BeginFrame,
                reset      = libphx.AimField_Reset,
                point      = libphx.AimField_Point,
                aim        = libphx.AimField_Aim,
            },
        }

        if onDef_AimField_t then onDef_AimField_t(t, mt) end
        AimField_t = ffi.metatype(t, mt)
    end

    return AimField
end

return Loader
