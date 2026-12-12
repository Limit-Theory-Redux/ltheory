-- Hull close-ups: a generated ship of each kind in `LTHEORY_HULL_KINDS`, whole and still, in the
-- Destruction Showcase's sunlit spot (its hits off), seen from the lit side at a few distances, a
-- screenshot at each: for judging the hull's surface (`res/shader/fragment/material/shiphull.glsl`)
-- up close. Quits after the last shot.
--
--   LTHEORY_HULL_SHOTS   the folder for the screenshots (default: the working folder)
--   LTHEORY_HULL_KINDS   the kinds, comma-separated (the showcase's: Fighter, Hauler, Frigate, Bomber,
--                        Miner, Station; default Fighter,Frigate)
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Testbeds/HullCloseups

local Scenarios = require('Config.Scenarios')
local Helpers = require('Config.Scenarios.Helpers')
local Game = require('States.App.LTheoryRedux')

---@class HullCloseupsTestbed: LimitTheoryRedux
local HullCloseups = Subclass("HullCloseups", Game)

local SHOTS = os.getenv('LTHEORY_HULL_SHOTS') or '.'
-- The showcase's kinds, in its order (`DestructionShowcase`'s `KINDS`).
local SHOWCASE = { "Fighter", "Hauler", "Frigate", "Bomber", "Miner", "Station" }
local KINDS = {}
for kind in (os.getenv('LTHEORY_HULL_KINDS') or "Fighter,Frigate"):gmatch("[^,]+") do KINDS[#KINDS + 1] = kind end
-- The camera's distances, in hull radii, a shot at each.
local DISTANCES = { 2.6, 1.3 }
-- Frames after a ship comes in (its build), and after the camera moves (its smoothing), before a shot.
local BUILD_FRAMES, SETTLE_FRAMES = 120, 40

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'HullCloseups')

local scenario = {}
for key, value in pairs(Scenarios.find("DestructionShowcase")) do scenario[key] = value end
-- Whole and still: no hits.
scenario.update = function() end
HullCloseups.autostartScenario = scenario
HullCloseups.autostartSeed = 3

local function showcaseIndex(name)
    for i, kind in ipairs(SHOWCASE) do
        if kind == name then return i end
    end
    error("HullCloseups: no showcase kind " .. tostring(name))
end

function HullCloseups:onInit()
    self.captureMode = true
    Game.onInit(self)
    self.kindAt, self.shotAt, self.wait = 0, 0, 0
end

function HullCloseups:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("HullCloseups: saved %s", path)
end

---Brings in the next kind, or quits after the last.
function HullCloseups:nextKind()
    self.kindAt = self.kindAt + 1
    local kind = KINDS[self.kindAt]
    if not kind then
        self:quit(Core.ExitCode.Success)
        return
    end
    -- The showcase's regenerate brings the kind after its current one.
    self.scenarioData.kind = showcaseIndex(kind) - 1
    scenario.regenerate(self)
    self.shotAt, self.wait = 0, BUILD_FRAMES
end

---The camera `radii` hull radii from the ship's middle.
function HullCloseups:frame(radii)
    local ship = self.scenarioData.handle.root
    local radius = Helpers.radius(ship)
    local distances = self:orbitDistances(radius)
    distances.distance, distances.minDistance = radius * radii, radius * math.min(radii, 1.2)
    self:setOrbitFocus(ship, distances)
end

function HullCloseups:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.loadJob or self.historyTimelapse or not self.scenarioData.handle then return end
    if self.kindAt == 0 then return self:nextKind() end
    if self.shot then return end
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    if self.framed then
        -- Settled: the shot.
        self.shot, self.framed = self.framed, nil
        return
    end
    self.shotAt = self.shotAt + 1
    local radii = DISTANCES[self.shotAt]
    if not radii then return self:nextKind() end
    self:frame(radii)
    self.wait = SETTLE_FRAMES
    self.framed = string.format("%s/hull-%s-%.1fr.png", SHOTS, KINDS[self.kindAt]:lower(), radii)
end

return HullCloseups
