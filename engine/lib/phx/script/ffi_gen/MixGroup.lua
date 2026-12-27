-- AUTO GENERATED. DO NOT MODIFY!
-- MixGroup --------------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    ffi.cdef [[
        typedef uint8 MixGroup;
    ]]

    return 2, 'MixGroup'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local MixGroup

    do -- C Definitions
        ffi.cdef [[
            cstr     MixGroup_ToString(MixGroup);
        ]]
    end

    do -- Global Symbol Table
        MixGroup = {
            Music     = 0,
            Interface = 1,
            Effects   = 2,
            Engine    = 3,
            Own       = 4,
            World     = 5,
            Distant   = 6,
            Around    = 7,

            ToString  = libphx.MixGroup_ToString,
        }

        if onDef_MixGroup then onDef_MixGroup(MixGroup, mt) end
        MixGroup = setmetatable(MixGroup, mt)
    end

    return MixGroup
end

return Loader
