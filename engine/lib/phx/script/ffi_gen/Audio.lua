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
            void           Audio_Free            (Audio*);
            Audio*         Audio_Create          ();
            bool           Audio_HasDevice       (Audio const*);
            SoundInstance* Audio_Play            (Audio*, Sound* sound, double initVolume, uint64 fadeMillis);
            SoundInstance* Audio_PlayIn          (Audio*, MixGroup group, Sound* sound, double initVolume, uint64 fadeMillis);
            SoundInstance* Audio_Play3D          (Audio*, Sound* sound, double initVolume, uint64 fadeMillis, Position initPos, float minDistance, float maxDistance);
            void           Audio_SetListenerPos  (Audio*, Position const* pos);
            Position       Audio_ListenerPos     (Audio const*);
            void           Audio_SetListenerRot  (Audio*, Quat const* rot);
            Quat           Audio_ListenerRot     (Audio const*);
            void           Audio_SetOriginPos    (Audio*, Position const* origin);
            Position       Audio_OriginPos       (Audio const*);
            uint64         Audio_GetLoadedCount  (Audio*);
            uint64         Audio_GetTotalCount   (Audio*);
            void           Audio_Emit            (Audio*, uint32 sound, MixGroup group, uint32 source, Position const* pos, float gain, float pitch, float reach);
            uint32         Audio_StartVoice      (Audio*, uint32 sound, MixGroup group, Position const* pos, float gain, float pitch, float reach);
            void           Audio_SetVoice        (Audio*, uint32 voice, Position const* pos, float gain, float pitch, float muffle);
            void           Audio_StopVoice       (Audio*, uint32 voice, uint64 fadeMillis);
            void           Audio_Update          (Audio*, double seconds);
            uint32         Audio_GetVoiceCount   (Audio const*);
            void           Audio_SetGroupVolume  (Audio*, MixGroup group, double volume, uint64 fadeMillis);
            void           Audio_SetGroupMuffle  (Audio*, MixGroup group, float hz, uint64 fadeMillis);
            void           Audio_DipMusic        (Audio*, float db, uint64 downMillis, uint64 holdMillis, uint64 backMillis);
            void           Audio_SetRoom         (Audio*, float gain, float size, uint64 fadeMillis);
            void           Audio_SetDistantSound (Audio*, uint32 sound);
        ]]
    end

    do -- Global Symbol Table
        Audio = {
            Create          = function()
                local _instance = libphx.Audio_Create()
                return (Core.ManagedObject(_instance, libphx.Audio_Free))
            end,
        }

        if onDef_Audio then onDef_Audio(Audio, mt) end
        Audio = setmetatable(Audio, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('Audio')
        local mt = {
            __index = {
                hasDevice       = libphx.Audio_HasDevice,
                play            = function(self, sound, initVolume, fadeMillis)
                    local _instance = libphx.Audio_Play(self, sound, initVolume, fadeMillis)
                    return (Core.ManagedObject(_instance, libphx.SoundInstance_Free))
                end,
                playIn          = function(self, group, sound, initVolume, fadeMillis)
                    local _instance = libphx.Audio_PlayIn(self, group, sound, initVolume, fadeMillis)
                    return (Core.ManagedObject(_instance, libphx.SoundInstance_Free))
                end,
                play3D          = function(self, sound, initVolume, fadeMillis, initPos, minDistance, maxDistance)
                    local _instance = libphx.Audio_Play3D(self, sound, initVolume, fadeMillis, initPos, minDistance, maxDistance)
                    return (Core.ManagedObject(_instance, libphx.SoundInstance_Free))
                end,
                setListenerPos  = libphx.Audio_SetListenerPos,
                listenerPos     = libphx.Audio_ListenerPos,
                setListenerRot  = libphx.Audio_SetListenerRot,
                listenerRot     = libphx.Audio_ListenerRot,
                setOriginPos    = libphx.Audio_SetOriginPos,
                originPos       = libphx.Audio_OriginPos,
                getLoadedCount  = libphx.Audio_GetLoadedCount,
                getTotalCount   = libphx.Audio_GetTotalCount,
                emit            = libphx.Audio_Emit,
                startVoice      = libphx.Audio_StartVoice,
                setVoice        = libphx.Audio_SetVoice,
                stopVoice       = libphx.Audio_StopVoice,
                update          = libphx.Audio_Update,
                getVoiceCount   = libphx.Audio_GetVoiceCount,
                setGroupVolume  = libphx.Audio_SetGroupVolume,
                setGroupMuffle  = libphx.Audio_SetGroupMuffle,
                dipMusic        = libphx.Audio_DipMusic,
                setRoom         = libphx.Audio_SetRoom,
                setDistantSound = libphx.Audio_SetDistantSound,
            },
        }

        if onDef_Audio_t then onDef_Audio_t(t, mt) end
        Audio_t = ffi.metatype(t, mt)
    end

    return Audio
end

return Loader
