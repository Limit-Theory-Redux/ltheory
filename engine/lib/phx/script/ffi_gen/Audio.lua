-- AUTO GENERATED. DO NOT MODIFY!
-- Audio -----------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct Audio {} Audio;
    ]]

    return 1, 'Audio'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local Audio

    do -- C Definitions
        ffi.cdef [[
            void           Audio_Free                     (Audio*);
            Audio*         Audio_Create                   ();
            SoundInstance* Audio_Play                     (Audio*, Sound* sound, double initVolume, uint64 fadeMillis);
            SoundInstance* Audio_Play3D                   (Audio*, Sound* sound, double initVolume, uint64 fadeMillis, Position initPos, float minDistance, float maxDistance);
            void           Audio_SetListenerPos           (Audio*, Position const* pos);
            Position       Audio_ListenerPos              (Audio const*);
            void           Audio_SetListenerRot           (Audio*, Quat const* rot);
            Quat           Audio_ListenerRot              (Audio const*);
            void           Audio_SetOriginPos             (Audio*, Position const* origin);
            Position       Audio_OriginPos                (Audio const*);
            uint64         Audio_GetLoadedCount           (Audio*);
            uint64         Audio_GetTotalCount            (Audio*);
            bool           Audio_StartProceduralMusic     (Audio*, float volume);
            void           Audio_StopProceduralMusic      (Audio*);
            void           Audio_SetProceduralMusicVolume (Audio*, float volume);
            void           Audio_SetProceduralMusicState  (Audio*, float intensity, float warp, float docked, float hostility, uint32 seed);
            bool           Audio_StartFlightAudio         (Audio*, float volume);
            void           Audio_StopFlightAudio          (Audio*);
            void           Audio_SetFlightAudioVolume     (Audio*, float volume);
            void           Audio_SetFlightAudioState      (Audio*, float flight, float boost, float charge, float travel, float well, float docked);
            void           Audio_SetFlightAudioTimbre     (Audio*, float timbre);
            void           Audio_PlaySfx                  (Audio*, cstr kind, float volume);
            void           Audio_PlaySfxSpatial           (Audio*, cstr kind, float volume, float pitch, float distance, float pan);
            void           Audio_PlayWeapon               (Audio*, cstr family, float calibre, float pitch, uint32 seed, float volume, float distance, float pan);
            void           Audio_PlayExplosion            (Audio*, float size, uint32 seed, float volume, float distance, float pan);
        ]]
    end

    do -- Global Symbol Table
        Audio = {
            Create                   = function()
                local _instance = libphx.Audio_Create()
                return Core.ManagedObject(_instance, libphx.Audio_Free)
            end,
        }

        if onDef_Audio then onDef_Audio(Audio, mt) end
        Audio = setmetatable(Audio, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('Audio')
        local mt = {
            __index = {
                play                     = function(self, sound, initVolume, fadeMillis)
                    local _instance = libphx.Audio_Play(self, sound, initVolume, fadeMillis)
                    return Core.ManagedObject(_instance, libphx.SoundInstance_Free)
                end,
                play3D                   = function(self, sound, initVolume, fadeMillis, initPos, minDistance, maxDistance)
                    local _instance = libphx.Audio_Play3D(self, sound, initVolume, fadeMillis, initPos, minDistance, maxDistance)
                    return Core.ManagedObject(_instance, libphx.SoundInstance_Free)
                end,
                setListenerPos           = libphx.Audio_SetListenerPos,
                listenerPos              = libphx.Audio_ListenerPos,
                setListenerRot           = libphx.Audio_SetListenerRot,
                listenerRot              = libphx.Audio_ListenerRot,
                setOriginPos             = libphx.Audio_SetOriginPos,
                originPos                = libphx.Audio_OriginPos,
                getLoadedCount           = libphx.Audio_GetLoadedCount,
                getTotalCount            = libphx.Audio_GetTotalCount,
                startProceduralMusic     = libphx.Audio_StartProceduralMusic,
                stopProceduralMusic      = libphx.Audio_StopProceduralMusic,
                setProceduralMusicVolume = libphx.Audio_SetProceduralMusicVolume,
                setProceduralMusicState  = libphx.Audio_SetProceduralMusicState,
                startFlightAudio         = libphx.Audio_StartFlightAudio,
                stopFlightAudio          = libphx.Audio_StopFlightAudio,
                setFlightAudioVolume     = libphx.Audio_SetFlightAudioVolume,
                setFlightAudioState      = libphx.Audio_SetFlightAudioState,
                setFlightAudioTimbre     = libphx.Audio_SetFlightAudioTimbre,
                playSfx                  = libphx.Audio_PlaySfx,
                playSfxSpatial           = libphx.Audio_PlaySfxSpatial,
                playWeapon               = libphx.Audio_PlayWeapon,
                playExplosion            = libphx.Audio_PlayExplosion,
            },
        }

        if onDef_Audio_t then onDef_Audio_t(t, mt) end
        Audio_t = ffi.metatype(t, mt)
    end

    return Audio
end

return Loader
