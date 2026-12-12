-- Hull close-ups: a generated ship of each kind in `LTHEORY_HULL_KINDS`, in each hull style of
-- `LTHEORY_HULL_STYLES`, whole and still, in the Destruction Showcase's sunlit spot (its hits off),
-- seen from the lit side at a few distances, at each age and upkeep of `LTHEORY_HULL_WEARS`, a
-- screenshot of each: for judging the hull's surface (`res/shader/fragment/material/shiphull.glsl`)
-- up close. Quits after the last shot.
--
--   LTHEORY_HULL_SHOTS      the folder for the screenshots (default: the working folder)
--   LTHEORY_HULL_KINDS      the kinds, comma-separated (the showcase's: Fighter, Hauler, Frigate,
--                           Bomber, Miner, Station; default Fighter,Frigate)
--   LTHEORY_HULL_STYLES     the faction types whose hull styles to show, comma-separated (default
--                           TradingGuild; Empire, TribalUnion and Marauders have styles of their own)
--   LTHEORY_HULL_WEARS      ages and upkeeps, comma-separated `age:upkeep` pairs (each 0..1; default:
--                           the hull's own, `HullMaterials.wearOf`)
--   LTHEORY_HULL_DISTANCES  the camera's distances in hull radii, comma-separated (default 2.6,1.3)
--   LTHEORY_HULL_TURRETS    1: a shot of the ship's first turret too, 3.5 turret radii off, at each wear
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Testbeds/HullCloseups

local Scenarios = require('Config.Scenarios')
local Helpers = require('Config.Scenarios.Helpers')
local Game = require('States.App.LTheoryRedux')
local HullMaterials = require('Shared.Helpers.HullMaterials')

---@class HullCloseupsTestbed: LimitTheoryRedux
local HullCloseups = Subclass("HullCloseups", Game)

local function list(name, default)
    local items = {}
    for item in (os.getenv(name) or default):gmatch("[^,]+") do items[#items + 1] = item end
    return items
end

local SHOTS = os.getenv('LTHEORY_HULL_SHOTS') or '.'
local TURRETS = os.getenv('LTHEORY_HULL_TURRETS') == '1'
-- The showcase's kinds, in its order (`DestructionShowcase`'s `KINDS`).
local SHOWCASE = { "Fighter", "Hauler", "Frigate", "Bomber", "Miner", "Station" }
-- Frames after a ship comes in (its build), and after the camera moves (its smoothing), before a shot.
local BUILD_FRAMES, SETTLE_FRAMES = 120, 40

local function showcaseIndex(name)
    for i, kind in ipairs(SHOWCASE) do
        if kind == name then return i end
    end
    error("HullCloseups: no showcase kind " .. tostring(name))
end

-- The shots, in order: each a ship (its style and kind), its wear (nil: its own) and the camera's distance.
local SHOT_LIST = {}
do
    local wears = {}
    for _, pair in ipairs(list('LTHEORY_HULL_WEARS', "")) do
        local age, upkeep = pair:match("^([%d.]+):([%d.]+)$")
        if not age then error("HullCloseups: a wear is age:upkeep, not " .. pair) end
        wears[#wears + 1] = { tonumber(age), tonumber(upkeep) }
    end
    if #wears == 0 then wears[1] = false end
    local distances = {}
    for _, d in ipairs(list('LTHEORY_HULL_DISTANCES', "2.6,1.3")) do distances[#distances + 1] = tonumber(d) end
    for _, style in ipairs(list('LTHEORY_HULL_STYLES', "TradingGuild")) do
        if not Enums.FactionType[style] then error("HullCloseups: no faction type " .. style) end
        for _, kind in ipairs(list('LTHEORY_HULL_KINDS', "Fighter,Frigate")) do
            showcaseIndex(kind)
            for _, wear in ipairs(wears) do
                for _, radii in ipairs(distances) do
                    SHOT_LIST[#SHOT_LIST + 1] = { style = style, kind = kind, wear = wear or nil, radii = radii }
                end
                if TURRETS then
                    SHOT_LIST[#SHOT_LIST + 1] = {
                        style = style, kind = kind, wear = wear or nil, radii = 3.5, turret = true,
                    }
                end
            end
        end
    end
end

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'HullCloseups')

local scenario = {}
for key, value in pairs(Scenarios.find("DestructionShowcase")) do scenario[key] = value end
-- Whole and still: no hits.
scenario.update = function() end
HullCloseups.autostartScenario = scenario
HullCloseups.autostartSeed = 3

function HullCloseups:onInit()
    self.captureMode = true
    Game.onInit(self)
    self.shotAt, self.wait = 0, 0
end

function HullCloseups:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("HullCloseups: saved %s", path)
end

---The file the shot `entry` is saved to.
local function pathOf(entry)
    local wear = entry.wear and string.format("-a%.1f-u%.1f", entry.wear[1], entry.wear[2]) or ""
    return string.format("%s/hull-%s-%s%s-%s%.1fr.png", SHOTS, entry.style:lower(), entry.kind:lower(), wear,
        entry.turret and "turret-" or "", entry.radii)
end

---Takes up the next shot: a new ship when its style or kind differs from the last shot's (waiting for
---its build); quits after the last.
function HullCloseups:nextShot()
    local last = SHOT_LIST[self.shotAt]
    self.shotAt = self.shotAt + 1
    local entry = SHOT_LIST[self.shotAt]
    if not entry then
        self:quit(Core.ExitCode.Success)
        return
    end
    self.wait = 0
    if not last or last.style ~= entry.style or last.kind ~= entry.kind then
        -- The showcase's regenerate brings the kind after its current one, in its current style.
        local data = self.scenarioData
        data.style = entry.style
        data.kind = showcaseIndex(entry.kind) - 1
        scenario.regenerate(self)
        self.wait = BUILD_FRAMES
    end
    self.pending = entry
end

---The ship's first turret, if it has one.
local function firstTurret(ship)
    local CoreComponents = require('Modules.Core.Components')
    local Constructs = require('Modules.Constructs.Components')
    local children = ship:get(CoreComponents.Children)
    for _, child in ipairs(children and children.children or {}) do
        if child:get(Constructs.Turret) then return child end
    end
    return nil
end

---The camera `entry.radii` radii from the ship's middle, or from its first turret's (`entry.turret`);
---false when the ship has no turret.
---@return boolean
function HullCloseups:frame(entry)
    local subject = self.scenarioData.handle.root
    if entry.turret then
        subject = firstTurret(subject)
        if not subject then
            Log.Warn("HullCloseups: the %s has no turret", entry.kind)
            return false
        end
    end
    local radius = Helpers.radius(subject)
    local distances = self:orbitDistances(radius)
    distances.distance, distances.minDistance = radius * entry.radii, radius * math.min(entry.radii, 1.2)
    self:setOrbitFocus(subject, distances)
    return true
end

function HullCloseups:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.loadJob or self.historyTimelapse or not self.scenarioData.handle then return end
    if self.shotAt == 0 then return self:nextShot() end
    if self.shot then return end
    self.wait = self.wait - 1
    if self.wait > 0 then return end
    if self.pending then
        -- Its ship is built: its wear, and the camera to its distance.
        local entry = self.pending
        self.pending = nil
        if entry.wear then HullMaterials.setWear(self.scenarioData.handle.root, entry.wear[1], entry.wear[2]) end
        if not self:frame(entry) then return self:nextShot() end
        self.framed = pathOf(entry)
        self.wait = SETTLE_FRAMES
        return
    end
    if self.framed then
        -- Settled: the shot.
        self.shot, self.framed = self.framed, nil
        return
    end
    self:nextShot()
end

return HullCloseups
