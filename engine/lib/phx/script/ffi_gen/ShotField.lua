-- AUTO GENERATED. DO NOT MODIFY!
-- ShotField -------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct ShotField {} ShotField;
    ]]

    return 1, 'ShotField'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local ShotField

    do -- C Definitions
        ffi.cdef [[
            void       ShotField_Free            (ShotField*);
            ShotField* ShotField_Create          ();
            uint32     ShotField_Add             (ShotField*, double x, double y, double z, double vx, double vy, double vz, double lifetime, uint64 source, uint64 sourceShip, uint64 target, double proximity);
            void       ShotField_SetGuidance     (ShotField*, uint32 slot, double turnRate, double accel, double maxSpeed, double lead, double leastLead, double fuel);
            void       ShotField_Remove          (ShotField*, uint32 slot);
            uint32     ShotField_GetGeneration   (ShotField const*, uint32 slot);
            bool       ShotField_IsCurrent       (ShotField const*, uint32 slot, uint32 generation);
            uint32     ShotField_GetCount        (ShotField const*);
            void       ShotField_ClearContacts   (ShotField*);
            void       ShotField_AddContact      (ShotField*, uint64 id, double x, double y, double z, double vx, double vy, double vz, double radius, bool alive, uint64 owner);
            uint32     ShotField_Step            (ShotField*, double dt);
            uint32     ShotField_GetEventSlot    (ShotField const*, uint32 i);
            uint32     ShotField_GetEventKind    (ShotField const*, uint32 i);
            uint64     ShotField_GetEventContact (ShotField const*, uint32 i);
            void       ShotField_GetEventAt      (ShotField const*, uint32 i, Position* out);
            void       ShotField_GetEventFrom    (ShotField const*, uint32 i, Position* out);
            void       ShotField_GetEventTo      (ShotField const*, uint32 i, Position* out);
            void       ShotField_GetPos          (ShotField const*, uint32 slot, Position* out);
            void       ShotField_SetPos          (ShotField*, uint32 slot, double x, double y, double z);
            void       ShotField_GetVelocity     (ShotField const*, uint32 slot, Vec3f* out);
            double     ShotField_GetFlown        (ShotField const*, uint32 slot);
            bool       ShotField_IsSteering      (ShotField const*, uint32 slot);
        ]]
    end

    do -- Global Symbol Table
        ShotField = {
            Create          = function()
                local _instance = libphx.ShotField_Create()
                return (Core.ManagedObject(_instance, libphx.ShotField_Free))
            end,
        }

        if onDef_ShotField then onDef_ShotField(ShotField, mt) end
        ShotField = setmetatable(ShotField, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('ShotField')
        local mt = {
            __index = {
                add             = libphx.ShotField_Add,
                setGuidance     = libphx.ShotField_SetGuidance,
                remove          = libphx.ShotField_Remove,
                getGeneration   = libphx.ShotField_GetGeneration,
                isCurrent       = libphx.ShotField_IsCurrent,
                getCount        = libphx.ShotField_GetCount,
                clearContacts   = libphx.ShotField_ClearContacts,
                addContact      = libphx.ShotField_AddContact,
                step            = libphx.ShotField_Step,
                getEventSlot    = libphx.ShotField_GetEventSlot,
                getEventKind    = libphx.ShotField_GetEventKind,
                getEventContact = libphx.ShotField_GetEventContact,
                getEventAt      = libphx.ShotField_GetEventAt,
                getEventFrom    = libphx.ShotField_GetEventFrom,
                getEventTo      = libphx.ShotField_GetEventTo,
                getPos          = libphx.ShotField_GetPos,
                setPos          = libphx.ShotField_SetPos,
                getVelocity     = libphx.ShotField_GetVelocity,
                getFlown        = libphx.ShotField_GetFlown,
                isSteering      = libphx.ShotField_IsSteering,
            },
        }

        if onDef_ShotField_t then onDef_ShotField_t(t, mt) end
        ShotField_t = ffi.metatype(t, mt)
    end

    return ShotField
end

return Loader
