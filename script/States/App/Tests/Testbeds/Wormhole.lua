-- Wormhole testbed: the crossing between star systems as the player sees it (`UI/HmGui/Pages/JumpTransit`:
-- the wormhole, fragment/effect/wormhole.glsl, and the overlay over it), without a game: a made-up jump
-- runs its course in `LTHEORY_WORMHOLE_SECONDS`, comes out (the overlay fades, the tunnel's end blooms
-- out) and starts again. For working on the look without crossing a real galaxy.
--
--   LTHEORY_WORMHOLE_SECONDS  how long the crossing takes (default 12)
--   LTHEORY_WORMHOLE_SHOTS    a folder: screenshots at LTHEORY_WORMHOLE_AT (seconds into the crossing,
--                             comma-separated; default 0.4,1.5,4,9 and the exit), then it quits
--   LTHEORY_WORMHOLE_SEED     the tunnel's seed (default 3)
local Application = require('States.Application')
local SaveGame = require('Core.Save.SaveGame')
local JumpTransit = require('UI.HmGui.Pages.JumpTransit')

---@class WormholeTestbed: Application
local Wormhole = Subclass("WormholeTestbed", Application)

local SECONDS = tonumber(os.getenv('LTHEORY_WORMHOLE_SECONDS')) or 12
local SHOTS = os.getenv('LTHEORY_WORMHOLE_SHOTS')
local SEED = tonumber(os.getenv('LTHEORY_WORMHOLE_SEED')) or 3

local function shotTimes()
    local times = {}
    for v in (os.getenv('LTHEORY_WORMHOLE_AT') or "0.4,1.5,4,9"):gmatch("[^,]+") do times[#times + 1] = tonumber(v) end
    -- And one in the exit's bloom.
    times[#times + 1] = SECONDS + JumpTransit.EXIT_SECONDS * 0.45
    return times
end

function Wormhole:onInit()
    if SHOTS then
        self.captureMode = true
        self.shots, self.shotIndex = shotTimes(), 1
    end
    self:begin()
end

---Starts a made-up crossing.
function Wormhole:begin()
    self.job = {
        kind = "jump", name = "Soupisond", fraction = 0, label = "Charting the system", skyFrom = SEED, skyTo = SEED + 17,
        star = { 1.0, 0.86, 0.7, 2.2 },
        describe = {
            name = "Soupisond",
            line = "Sausoux Cluster   ·   held by Briast Directorate",
            facts = { "Contested by Ceicom Union", "3.0 light years from Pisish", "3 links onward", "Moderate danger" },
            card = {
                { label = "HELD BY", value = "Briast Directorate" },
                { label = "POPULATION", value = "2.4 million  ·  6 stations" },
                { label = "SECURITY", value = "Moderate" },
                { label = "RESOURCES", value = "Metals  ·  Ices" },
                { label = "STAR", charted = true },
            },
        },
    }
    SaveGame.loading = self.job
    JumpTransit:onPageOpen()
    self.start = Engine:getTime()
end

function Wormhole:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("Wormhole: saved %s", path)
end

function Wormhole:onInput(data)
    self:handleAppInput()
    local t = Engine:getTime() - self.start
    local job = self.job
    if t < SECONDS then
        job.fraction = t / SECONDS
        job.label = job.fraction < 0.7 and format("Charting the system   %d / 43", math.floor(job.fraction / 0.7 * 43))
            or "Reading the traffic"
    elseif not job.exitAt then
        job.fraction, job.label = 1, "Arriving"
        job.exitAt = Engine:getTime()
    elseif t > SECONDS + JumpTransit.EXIT_SECONDS + 1 then
        if self.shots then
            self:quit(Core.ExitCode.Success)
            return
        end
        self:begin()
    end
    if self.shots and self.shots[self.shotIndex] and t >= self.shots[self.shotIndex] then
        self.shot = format("%s/wormhole-%d.png", SHOTS, self.shotIndex)
        self.shotIndex = self.shotIndex + 1
    end
end

function Wormhole:onRender(data)
    Application.onRender(self, data)
    self:immediateUI(function()
        JumpTransit.drawBackdrop(self.resX, self.resY)
    end)
end

return Wormhole
