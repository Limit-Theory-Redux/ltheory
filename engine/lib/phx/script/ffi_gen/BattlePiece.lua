-- AUTO GENERATED. DO NOT MODIFY!
-- BattlePiece -----------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct BattlePiece {} BattlePiece;
    ]]

    return 1, 'BattlePiece'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local BattlePiece

    do -- C Definitions
        ffi.cdef [[
            void         BattlePiece_Free      (BattlePiece*);
            BattlePiece* BattlePiece_Compose   (uint32 seed, cstr last, cstr without, bool isHurried);
            bool         BattlePiece_IsReady   (BattlePiece const*);
            cstr         BattlePiece_GetFamily (BattlePiece const*);
            double       BattlePiece_GetBar    (BattlePiece const*);
            Sound*       BattlePiece_GetSound  (BattlePiece const*, cstr part);
        ]]
    end

    do -- Global Symbol Table
        BattlePiece = {
            Compose   = function(seed, last, without, isHurried)
                local _instance = libphx.BattlePiece_Compose(seed, last, without, isHurried)
                return (Core.ManagedObject(_instance, libphx.BattlePiece_Free))
            end,
        }

        if onDef_BattlePiece then onDef_BattlePiece(BattlePiece, mt) end
        BattlePiece = setmetatable(BattlePiece, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('BattlePiece')
        local mt = {
            __index = {
                isReady   = libphx.BattlePiece_IsReady,
                getFamily = libphx.BattlePiece_GetFamily,
                getBar    = libphx.BattlePiece_GetBar,
                getSound  = function(self, part)
                    local _instance = libphx.BattlePiece_GetSound(self, part)
                    return (Core.ManagedObject(_instance, libphx.Sound_Free))
                end,
            },
        }

        if onDef_BattlePiece_t then onDef_BattlePiece_t(t, mt) end
        BattlePiece_t = ffi.metatype(t, mt)
    end

    return BattlePiece
end

return Loader
