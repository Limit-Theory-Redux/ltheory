-- AUTO GENERATED. DO NOT MODIFY!
-- ScopeTimers -----------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct ScopeTimers {} ScopeTimers;
    ]]

    return 1, 'ScopeTimers'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local ScopeTimers

    do -- C Definitions
        ffi.cdef [[
            void         ScopeTimers_Free         (ScopeTimers*);
            ScopeTimers* ScopeTimers_Create       ();
            void         ScopeTimers_SetWindow    (ScopeTimers*, double seconds);
            void         ScopeTimers_Begin        (ScopeTimers*, uint32 slot);
            bool         ScopeTimers_Stop         (ScopeTimers*);
            bool         ScopeTimers_EndFrame     (ScopeTimers*);
            uint64       ScopeTimers_GetReports   (ScopeTimers const*);
            uint32       ScopeTimers_GetFrames    (ScopeTimers const*);
            double       ScopeTimers_GetFrameMs   (ScopeTimers const*);
            uint32       ScopeTimers_GetSlotCount (ScopeTimers const*);
            double       ScopeTimers_GetMeanMs    (ScopeTimers const*, uint32 slot);
            double       ScopeTimers_GetWorstMs   (ScopeTimers const*, uint32 slot);
            double       ScopeTimers_GetCalls     (ScopeTimers const*, uint32 slot);
        ]]
    end

    do -- Global Symbol Table
        ScopeTimers = {
            Create       = function()
                local _instance = libphx.ScopeTimers_Create()
                return Core.ManagedObject(_instance, libphx.ScopeTimers_Free)
            end,
        }

        if onDef_ScopeTimers then onDef_ScopeTimers(ScopeTimers, mt) end
        ScopeTimers = setmetatable(ScopeTimers, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('ScopeTimers')
        local mt = {
            __index = {
                setWindow    = libphx.ScopeTimers_SetWindow,
                begin        = libphx.ScopeTimers_Begin,
                stop         = libphx.ScopeTimers_Stop,
                endFrame     = libphx.ScopeTimers_EndFrame,
                getReports   = libphx.ScopeTimers_GetReports,
                getFrames    = libphx.ScopeTimers_GetFrames,
                getFrameMs   = libphx.ScopeTimers_GetFrameMs,
                getSlotCount = libphx.ScopeTimers_GetSlotCount,
                getMeanMs    = libphx.ScopeTimers_GetMeanMs,
                getWorstMs   = libphx.ScopeTimers_GetWorstMs,
                getCalls     = libphx.ScopeTimers_GetCalls,
            },
        }

        if onDef_ScopeTimers_t then onDef_ScopeTimers_t(t, mt) end
        ScopeTimers_t = ffi.metatype(t, mt)
    end

    return ScopeTimers
end

return Loader
