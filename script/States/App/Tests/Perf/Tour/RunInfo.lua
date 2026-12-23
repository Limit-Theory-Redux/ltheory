-- What a benchmark tour run was: the report's heading line, and the digest's `run` (`Perf/Tour/Digest`):
-- its setup (what must match for two runs to be compared: seed, step, legs, window, graphics
-- settings), the build (version, debug or release, the git commit it runs from) and the machine (the
-- GPU's adapter and driver, the CPU).
local JsonText     = require("Shared.Tools.JsonText")
local UserSettings = require("Shared.UserSettings")
local Flights      = require("States.App.Tests.Perf.Tour.Flights")

local obj = JsonText.object

local RunInfo = {}

---@param list table[] A settings list (`UserSettings.textureQualities`...)
---@param index integer|nil
---@return string
local function settingName(list, index)
    return list[index or 0] and list[index].name or tostring(index)
end

---@return boolean
local function inBackground()
    return os.getenv("LTHEORY_BACKGROUND") ~= nil
end

---The report's first line: the run's seed, step, window and graphics settings.
---@param seed integer
---@param fixedStep boolean
---@return string
function RunInfo.heading(seed, fixedStep)
    local r = GameState.render
    local background = inBackground() and " Run in the background (LTHEORY_BACKGROUND): presenting is throttled,"
        .. " so the frame times aren't a player's." or ""
    return string.format("Seed %d, %s; %dx%d, VSync %s; textures %s, effects %s, volumes %s, asteroid detail %s;"
        .. " %s.%s", seed, fixedStep and "a fixed step of 1/60 s" or "the simulation on the frames' times",
        Window:width(), Window:height(), r.vsync and "on" or "off",
        settingName(UserSettings.textureQualities, r.textureQuality),
        settingName(UserSettings.effectQualities, r.effectQuality),
        settingName(UserSettings.volumeQualities, r.volumeQuality),
        settingName(UserSettings.asteroidDetails, r.asteroidDetail), os.date("%Y-%m-%d %H:%M"), background)
end

---A file's first line, or nil.
---@param path string
---@return string|nil
local function firstLine(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local line = file:read("*l")
    file:close()
    return line
end

---The commit checked out where the game runs from, when that is a git checkout (a worktree's `.git`
---is a file naming its folder in the repository's, where the branches are); nil otherwise.
---@return string|nil
local function gitCommit()
    local dir, common = ".git", ".git"
    local link = firstLine(".git")
    local gitdir = link and link:match("^gitdir:%s*(.-)%s*$")
    if gitdir then
        dir = gitdir
        local rel = firstLine(dir .. "/commondir")
        common = rel and (rel:match("^%a:") and rel or dir .. "/" .. rel) or dir
    end
    local head = firstLine(dir .. "/HEAD")
    if not head then return nil end
    local ref = head:match("^ref:%s*(.-)%s*$")
    if not ref then return head:match("^%x+$") end
    local commit = firstLine(common .. "/" .. ref)
    if commit then return commit:match("^%x+") end
    local packed = io.open(common .. "/packed-refs", "r")
    if not packed then return nil end
    for line in packed:lines() do
        local hash, name = line:match("^(%x+) (.+)$")
        if name == ref then
            commit = hash
            break
        end
    end
    packed:close()
    return commit
end

---The renderer's adapter and driver (`Renderer:backendInfo`'s `key=value` lines).
---@return table<string, string>
local function backend()
    local info = {}
    for key, value in ffi.string(Renderer:backendInfo()):gmatch("([%w_]+)=([^\n]*)") do info[key] = value end
    return info
end

---The digest's `run`: kind (`tourKind.file`), title, the label LTHEORY_TOUR_LABEL gives it, the date,
---the build, the setup and the machine.
---@param kind table The run's kind (`Perf/Tour`'s `tourKind`)
---@param legs table[] The legs chosen
---@param seed integer
---@param fixedStep boolean
---@return table
function RunInfo.of(kind, legs, seed, fixedStep)
    local r, gpu = GameState.render, backend()
    local names = {}
    for i, leg in ipairs(legs) do names[i] = leg.name end
    return obj("kind", kind.file, "title", kind.title, "label", os.getenv("LTHEORY_TOUR_LABEL"),
        "date", os.date("%Y-%m-%dT%H:%M:%S"),
        "build", obj("version", Config.gameVersion, "debug", __debug__ == true, "commit", gitCommit()),
        "setup", obj("seed", seed, "step", fixedStep and "fixed 1/60 s" or "frame time", "legs", names,
            "battleFightersPerSide", Flights.battleFighters, "crowdShips", Flights.crowdShips,
            "window", { Window:width(), Window:height() }, "vsync", r.vsync == true,
            "textures", settingName(UserSettings.textureQualities, r.textureQuality),
            "effects", settingName(UserSettings.effectQualities, r.effectQuality),
            "volumes", settingName(UserSettings.volumeQualities, r.volumeQuality),
            "asteroidDetail", settingName(UserSettings.asteroidDetails, r.asteroidDetail),
            "background", inBackground()),
        "machine", obj("adapter", gpu.adapter, "deviceType", gpu.device_type, "api", gpu.wgpu_backend,
            "driver", gpu.driver, "driverInfo", gpu.driver_info, "cpu", os.getenv("PROCESSOR_IDENTIFIER"),
            "cpuThreads", tonumber(os.getenv("NUMBER_OF_PROCESSORS"))))
end

return RunInfo
