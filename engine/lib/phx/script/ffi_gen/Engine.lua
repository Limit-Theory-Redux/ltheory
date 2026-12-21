-- AUTO GENERATED. DO NOT MODIFY!
-- Engine ----------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct Engine {} Engine;
    ]]

    return 1, 'Engine'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local Engine

    do -- C Definitions
        ffi.cdef [[
            void       Engine_Free               (Engine*);
            Window*    Engine_Window             (Engine*);
            Input*     Engine_Input              (Engine*);
            EventBus*  Engine_EventBus           (Engine*);
            TaskQueue* Engine_TaskQueue          (Engine*);
            HmGui*     Engine_HmGui              (Engine*);
            Renderer*  Engine_Renderer           (Engine*);
            void       Engine_Abort              ();
            int        Engine_GetBits            ();
            double     Engine_GetTime            (Engine const*);
            bool       Engine_IsHeadless         (Engine const*);
            bool       Engine_ConsoleColor       ();
            void       Engine_PushContext        (cstr text);
            void       Engine_PopContext         ();
            void       Engine_SetCrashFact       (cstr key, cstr value);
            cstr       Engine_WriteCrashReport   (cstr message, cstr luaTrace);
            void       Engine_UploadCrashReports (cstr prefDir);
            bool       Engine_GpuLost            ();
            cstr       Engine_GpuProblem         ();
            cstr       Engine_GetVersion         ();
            void       Engine_Exit               (Engine*);
            void       Engine_Terminate          ();
            void       Engine_Update             ();
        ]]
    end

    do -- Global Symbol Table
        Engine = {
            Abort              = libphx.Engine_Abort,
            GetBits            = libphx.Engine_GetBits,
            ConsoleColor       = libphx.Engine_ConsoleColor,
            PushContext        = libphx.Engine_PushContext,
            PopContext         = libphx.Engine_PopContext,
            SetCrashFact       = libphx.Engine_SetCrashFact,
            WriteCrashReport   = libphx.Engine_WriteCrashReport,
            UploadCrashReports = libphx.Engine_UploadCrashReports,
            GpuLost            = libphx.Engine_GpuLost,
            GpuProblem         = libphx.Engine_GpuProblem,
            GetVersion         = libphx.Engine_GetVersion,
            Terminate          = libphx.Engine_Terminate,
            Update             = libphx.Engine_Update,
        }

        if onDef_Engine then onDef_Engine(Engine, mt) end
        Engine = setmetatable(Engine, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('Engine')
        local mt = {
            __index = {
                window     = libphx.Engine_Window,
                input      = libphx.Engine_Input,
                eventBus   = libphx.Engine_EventBus,
                taskQueue  = libphx.Engine_TaskQueue,
                hmGui      = libphx.Engine_HmGui,
                renderer   = libphx.Engine_Renderer,
                getTime    = libphx.Engine_GetTime,
                isHeadless = libphx.Engine_IsHeadless,
                exit       = libphx.Engine_Exit,
            },
        }

        if onDef_Engine_t then onDef_Engine_t(t, mt) end
        Engine_t = ffi.metatype(t, mt)
    end

    return Engine
end

return Loader
