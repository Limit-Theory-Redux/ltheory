-- AUTO GENERATED. DO NOT MODIFY!
-- ProcessMemory ---------------------------------------------------------------
local Loader = {}

function Loader.declareType()
    return 0, 'ProcessMemory'
end

function Loader.defineType()
    local ffi = require('ffi')
    local libphx = require('libphx').lib
    local ProcessMemory

    do -- C Definitions
        ffi.cdef [[
            uint64 ProcessMemory_ResidentBytes     ();
            uint64 ProcessMemory_PeakResidentBytes ();
        ]]
    end

    do -- Global Symbol Table
        ProcessMemory = {
            ResidentBytes     = libphx.ProcessMemory_ResidentBytes,
            PeakResidentBytes = libphx.ProcessMemory_PeakResidentBytes,
        }

        if onDef_ProcessMemory then onDef_ProcessMemory(ProcessMemory, mt) end
        ProcessMemory = setmetatable(ProcessMemory, mt)
    end

    return ProcessMemory
end

return Loader
