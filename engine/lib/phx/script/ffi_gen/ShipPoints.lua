-- AUTO GENERATED. DO NOT MODIFY!
-- ShipPoints ------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef struct ShipPoints {} ShipPoints;
    ]]

    return 1, 'ShipPoints'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local ShipPoints

    do -- C Definitions
        ffi.cdef [[
            void        ShipPoints_Free     (ShipPoints*);
            ShipPoints* ShipPoints_Create   ();
            void        ShipPoints_Clear    (ShipPoints*);
            void        ShipPoints_Add      (ShipPoints*, double x, double y, double z);
            uint32      ShipPoints_GetCount (ShipPoints const*);
            uint32      ShipPoints_Place    (ShipPoints*, Position const* pos, Quat const* rot, double scale);
            double      ShipPoints_GetX     (ShipPoints const*, uint32 i);
            double      ShipPoints_GetY     (ShipPoints const*, uint32 i);
            double      ShipPoints_GetZ     (ShipPoints const*, uint32 i);
        ]]
    end

    do -- Global Symbol Table
        ShipPoints = {
            Create   = function()
                local _instance = libphx.ShipPoints_Create()
                return Core.ManagedObject(_instance, libphx.ShipPoints_Free)
            end,
        }

        if onDef_ShipPoints then onDef_ShipPoints(ShipPoints, mt) end
        ShipPoints = setmetatable(ShipPoints, mt)
    end

    do -- Metatype for class instances
        local t  = ffi.typeof('ShipPoints')
        local mt = {
            __index = {
                clear    = libphx.ShipPoints_Clear,
                add      = libphx.ShipPoints_Add,
                getCount = libphx.ShipPoints_GetCount,
                place    = libphx.ShipPoints_Place,
                getX     = libphx.ShipPoints_GetX,
                getY     = libphx.ShipPoints_GetY,
                getZ     = libphx.ShipPoints_GetZ,
            },
        }

        if onDef_ShipPoints_t then onDef_ShipPoints_t(t, mt) end
        ShipPoints_t = ffi.metatype(t, mt)
    end

    return ShipPoints
end

return Loader
