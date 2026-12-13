-- AUTO GENERATED. DO NOT MODIFY!
-- NpcFlight -------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct NpcFlight {} NpcFlight;
    ]]

    return 1, 'NpcFlight'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local NpcFlight

    do -- C Definitions
        ffi.cdef [[
            void       NpcFlight_Free             (NpcFlight*);
            NpcFlight* NpcFlight_Create           ();
            void       NpcFlight_ClearObstacles   (NpcFlight*);
            void       NpcFlight_AddObstacle      (NpcFlight*, uint64 key, double x, double y, double z, double r, double surface);
            uint32     NpcFlight_GetObstacleCount (NpcFlight const*);
            void       NpcFlight_Forget           (NpcFlight*, uint64 ship);
            bool       NpcFlight_Waypoint         (NpcFlight*, uint64 ship, double fx, double fy, double fz, double gx, double gy, double gz);
            void       NpcFlight_GetWaypoint      (NpcFlight const*, Position* out);
            void       NpcFlight_Steer            (NpcFlight*, uint64 ship, RigidBody* body, bool hasGoal, double gx, double gy, double gz, double range, double top, double accel, double turnRate, double vx, double vy, double vz, double dt);
            void       NpcFlight_Glide            (NpcFlight*, uint64 ship, RigidBody* body, double gx, double gy, double gz, double speed, double step, double turnRate, double dt);
            double     NpcFlight_GetVelX          (NpcFlight const*);
            double     NpcFlight_GetVelY          (NpcFlight const*);
            double     NpcFlight_GetVelZ          (NpcFlight const*);
        ]]
    end

    do -- Global Symbol Table
        NpcFlight = {
            Create           = function()
                local _instance = libphx.NpcFlight_Create()
                return Core.ManagedObject(_instance, libphx.NpcFlight_Free)
            end,
        }

        if onDef_NpcFlight then onDef_NpcFlight(NpcFlight, mt) end
        NpcFlight = setmetatable(NpcFlight, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('NpcFlight')
        local mt = {
            __index = {
                clearObstacles   = libphx.NpcFlight_ClearObstacles,
                addObstacle      = libphx.NpcFlight_AddObstacle,
                getObstacleCount = libphx.NpcFlight_GetObstacleCount,
                forget           = libphx.NpcFlight_Forget,
                waypoint         = libphx.NpcFlight_Waypoint,
                getWaypoint      = libphx.NpcFlight_GetWaypoint,
                steer            = libphx.NpcFlight_Steer,
                glide            = libphx.NpcFlight_Glide,
                getVelX          = libphx.NpcFlight_GetVelX,
                getVelY          = libphx.NpcFlight_GetVelY,
                getVelZ          = libphx.NpcFlight_GetVelZ,
            },
        }

        if onDef_NpcFlight_t then onDef_NpcFlight_t(t, mt) end
        NpcFlight_t = ffi.metatype(t, mt)
    end

    return NpcFlight
end

return Loader
