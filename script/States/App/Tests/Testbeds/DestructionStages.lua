-- How hulls look as they are shot to pieces: the Destruction Showcase's hulls, one after another, each worn down
-- until it dies, with a picture of every stage. Checked: each hull shows its damage, dies, and leaves what it should
-- (a field of its pieces, or its hull burnt out, its moving parts with it), and no frame its hull breaks up in is
-- held up by cutting it (`DebrisFieldSystem:prepare` had the pieces ready).
--
--   LTHEORY_STAGES_SHOTS=<folder>   the pictures: <kind>-<n>-<stage>.png
--   LTHEORY_STAGES_KINDS=<a,b>      the hulls, by the showcase's names ("Fighter,Frigate,Hauler,Station")
--   LTHEORY_STAGES_STYLE=<name>     whose they are, an `Enums.FactionType` name (the showcase's)
--   LTHEORY_STAGES_RADII=<n>        how far out the camera is, in the hull's radii (3)
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Testbeds/DestructionStages

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local ConstructComponents = require('Modules.Constructs.Components')
local CoreComponents = require('Modules.Core.Components')
local HullCutter = require('Shared.Generation.Hulls.HullCutter')
local Salvage = require('Modules.Salvage.Components')
local SimClock = require('Shared.Helpers.SimClock')
local Game = require('States.App.LTheoryRedux')

---@class DestructionStages: LimitTheoryRedux
local DestructionStages = Subclass("DestructionStages", Game)

local SHOTS = os.getenv('LTHEORY_STAGES_SHOTS')
local STYLE = os.getenv('LTHEORY_STAGES_STYLE')
local RADII = tonumber(os.getenv('LTHEORY_STAGES_RADII')) or 3
local SETTLE_FRAMES = 60
-- The showcase's hulls by its order of them, and whether each breaks up.
local INDEX = { Fighter = 1, Hauler = 2, Frigate = 3, Bomber = 4, Miner = 5, Station = 6 }
local WHOLE = { Hauler = true, Station = true }
-- A picture once this much of its health is gone; then these seconds after its final blast.
local WORN = { { "whole", 0 }, { "damaged", 0.4 }, { "failing", 0.85 } }
local AFTER = { { "blast", 0.4 }, { "after", 5 }, { "cold", 45 } }
-- The most seconds a hull may take to die, and the longest cut (milliseconds) in the frame it breaks up in.
local DIE_WITHIN_S, CUT_MS = 120, 5

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'DestructionStages')

local scenario = {}
for key, value in pairs(Scenarios.find("DestructionShowcase")) do scenario[key] = value end
DestructionStages.autostartScenario = scenario

function DestructionStages:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    self.passed, self.failed, self.kinds, self.frames = 0, 0, {}, 0
    for name in (os.getenv('LTHEORY_STAGES_KINDS') or "Fighter,Frigate,Hauler,Station"):gmatch("[^,]+") do
        self.kinds[#self.kinds + 1] = name
    end
end

function DestructionStages:check(ok, what, ...)
    local text = string.format(what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("DestructionStages: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("DestructionStages: FAILED: %s", text)
    end
end

function DestructionStages:captureTick()
    if not self.shot then return end
    self:captureSave(self.shot)
    self.shot = nil
end

---Takes the picture of a stage at the end of this frame.
function DestructionStages:picture(stage)
    self.case.taken = self.case.taken + 1
    if SHOTS then
        self.shot = string.format("%s/%s-%d-%s.png", SHOTS, self.case.name:lower(), self.case.taken, stage)
    end
end

---Brings the next hull into the showcase, or ends after the last.
function DestructionStages:nextCase(now)
    self.index = (self.index or 0) + 1
    local name = self.kinds[self.index]
    if not name then
        self.finished = true
        Log.Info("DestructionStages: %d checks passed, %d failed", self.passed, self.failed)
        return self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
    local data = self.scenarioData
    if STYLE then data.style = STYLE end
    data.breaks = not WHOLE[name]
    -- The showcase's regenerate brings the kind after its current one.
    data.kind = (INDEX[name] or 1) - 1
    scenario.regenerate(self)
    self.case = { name = name, started = now, taken = 0, root = data.handle.root }
    self.case.radius = data.handle.rigidBody:getBoundingRadius()
end

---Whether every moving part of a burnt station is burnt with it.
local function partsBurnt(station)
    local parts, burnt = 0, 0
    for entity in Registry:view(ConstructComponents.StationPart) do
        if entity:get(ConstructComponents.StationPart).station == station then
            parts = parts + 1
            if entity:get(Salvage.Burnt) then burnt = burnt + 1 end
        end
    end
    return parts, burnt
end

---What a hull left, a while after its final blast.
function DestructionStages:checkLeft(case)
    local data = self.scenarioData
    if WHOLE[case.name] then
        local hulk = case.root
        if case.name ~= "Station" then
            local WreckSystem = require('Modules.Salvage.Systems.WreckSystem')
            local handle = data.wreck and WreckSystem.hulks[data.wreck.id]
            hulk = handle and handle.root
        end
        self:check(hulk and Registry:hasEntity(hulk) and hulk:get(Salvage.Burnt), "%s: its hull stays, burnt out",
            case.name)
        if case.name == "Station" and hulk then
            local parts, burnt = partsBurnt(hulk)
            self:check(parts > 0 and parts == burnt, "%s: %d of its %d moving parts burnt with it", case.name, burnt,
                parts)
        end
        return
    end
    local field = data.wreck and data.wreck:get(Salvage.Wreck):getField()
    local pieces = field and field:get(Salvage.DebrisField).pieces or {}
    local triangles = 0
    for _, piece in ipairs(pieces) do triangles = triangles + piece.tris end
    self:check(#pieces > 3, "%s: it broke into %d pieces of %d triangles", case.name, #pieces, triangles)
    self:check(case.cutMs and case.cutMs <= CUT_MS, "%s: its pieces were ready when it broke (%.1f ms to have them)",
        case.name, case.cutMs or -1)
end

-- How long a hull that breaks up waits for its pieces: timed on the cut asked for outside a task.
local cut = HullCutter.cut
function HullCutter.cut(...)
    if require("Shared.Tools.FrameScheduler"):inTask() then return cut(...) end
    local t = TimeStamp.Now()
    local pieces = cut(...)
    HullCutter.lastMs = t:getElapsedMs()
    return pieces
end

function DestructionStages:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip or self.historyTimelapse or self.loadJob or self.finished or self.shot then return end
    self.frames = self.frames + 1
    if self.frames < SETTLE_FRAMES then return end
    local now, case = SimClock:now(), self.case
    if not case then return self:nextCase(now) end
    self.hudHidden = true
    -- Close enough to see its plates.
    local distances = self:orbitDistances(case.radius)
    distances.distance = case.radius * RADII
    distances.minDistance = math.min(distances.minDistance, distances.distance)
    if not case.blast and not case.framed then
        case.framed = true
        self:setOrbitFocus(case.root, distances)
        case.showAt = now + 0.5
        return
    end
    if now < case.showAt then return end

    if not case.blast then
        local alive = Registry:hasEntity(case.root)
        local health = alive and case.root:get(CoreComponents.Health)
        local gone = health and 1 - health:getCurrentHealth() / health:getMaxHealth() or 1
        local stage = WORN[case.taken + 1]
        if stage and gone >= stage[2] and gone < 1 then
            if case.taken == 2 then
                local damage = case.root:get(Salvage.HullDamage)
                self:check(damage and damage.damage > 0.5, "%s: %.0f%% of its hull gone shows on it", case.name,
                    100 * gone)
            end
            return self:picture(stage[1])
        end
        local dying = alive and case.root:get(Salvage.Dying)
        if (dying and dying.blasted) or not alive then
            case.blast, case.cutMs, case.after = now, HullCutter.lastMs, 0
        elseif now - case.started > DIE_WITHIN_S then
            self:check(false, "%s dies within %d s", case.name, DIE_WITHIN_S)
            return self:nextCase(now)
        end
        return
    end

    local stage = AFTER[case.after + 1]
    if not stage then return self:nextCase(now) end
    if now - case.blast >= stage[2] then
        case.after = case.after + 1
        if case.after == 2 then self:checkLeft(case) end
        self:picture(stage[1])
    end
end

return DestructionStages
