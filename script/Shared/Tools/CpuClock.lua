-- Whether a slow stretch was slow work or a slow processor: how long the calling thread was on a
-- processor (`threadSeconds`: less than the time that passed when it waited, or other programs or
-- threads had its core), and how fast that core runs just now (`describe`, on Linux: a power-saving
-- governor lowers the clock of a core that sleeps between frames, and the next work takes several
-- times as long).
local ffi = require("ffi")

local CpuClock = {}

-- The clock of the calling thread's processor time, by system; none on Windows.
local THREAD_CPUTIME = { Linux = 3, OSX = 16 }
local clock = THREAD_CPUTIME[ffi.os]
local now

if clock then
    ffi.cdef [[
        typedef struct { long seconds; long nanoseconds; } CpuClockTime;
        int clock_gettime(int clock, void* time);
    ]]
    now = ffi.new("CpuClockTime")
end
if ffi.os == "Linux" then ffi.cdef [[ int sched_getcpu(void); ]] end

---The processor time the calling thread has used, in seconds; nil where it can't be told.
---@return number|nil
function CpuClock.threadSeconds()
    if not clock or ffi.C.clock_gettime(clock, now) ~= 0 then return nil end
    return tonumber(now.seconds) + tonumber(now.nanoseconds) * 1e-9
end

---@param path string
---@return string|nil
local function firstLine(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local line = file:read("*l")
    file:close()
    return line
end

---The core the calling thread is on: its clock now and at most, and its governor; nil where the
---system doesn't tell.
---@return string|nil
function CpuClock.describe()
    if ffi.os ~= "Linux" then return nil end
    local core = ffi.C.sched_getcpu()
    local dir = string.format("/sys/devices/system/cpu/cpu%d/cpufreq/", core)
    local khz, most = tonumber(firstLine(dir .. "scaling_cur_freq")), tonumber(firstLine(dir .. "cpuinfo_max_freq"))
    if not khz or not most then return nil end
    return string.format("core %d at %.1f of %.1f GHz, governor %s", core, khz / 1e6, most / 1e6,
        firstLine(dir .. "scaling_governor") or "unknown")
end

return CpuClock
