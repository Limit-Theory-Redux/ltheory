-- AUTO GENERATED. DO NOT MODIFY!
-- Intercept -------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    return 0, 'Intercept'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local Intercept

    do -- C Definitions
        ffi.cdef [[
            uint32 Intercept_Solve     (double ox, double oy, double oz, double ovx, double ovy, double ovz, double px, double py, double pz, double vx, double vy, double vz, double ax, double ay, double az, double offx, double offy, double offz, double wx, double wy, double wz, double shotSpeed, double horizon, double range, double turnFloor, double turnLimit, double damping, double warm, double* out, uint64 out_size);
            void   Intercept_StepTrack (double px, double py, double pz, double vx, double vy, double vz, double ax, double ay, double az, double confidence, double cx, double cy, double cz, double mx, double my, double mz, double dt, double velocityResponse, double accelerationResponse, double sampleRate, double turnFloor, double turnLimit, double damping, double* out, uint64 out_size);
        ]]
    end

    do -- Global Symbol Table
        Intercept = {
            Solve     = libphx.Intercept_Solve,
            StepTrack = libphx.Intercept_StepTrack,
        }

        if onDef_Intercept then onDef_Intercept(Intercept, mt) end
        Intercept = setmetatable(Intercept, mt)
    end

    return Intercept
end

return Loader
