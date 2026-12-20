-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class ProcessMemory
ProcessMemory = {}

-- The memory the process has in RAM now (its working set on Windows, its resident set on
-- Linux and macOS), in bytes; 0 where it isn't read (other platforms).
---@return integer
function ProcessMemory.ResidentBytes() end

-- The most the process has had in RAM since it started, in bytes; 0 where it isn't read.
---@return integer
function ProcessMemory.PeakResidentBytes() end
