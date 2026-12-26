-- The game the tests of the history's legends play in: a small Galaxy new game that knows only home and
-- has a history, with its test written as one script (`playScript`, a coroutine) that waits for frames,
-- jumps to any system, saves and loads. A test makes its class with `define`, gives it a `playScript`, and
-- ends with a failure exit code when a check failed.
local Scenarios         = require('Config.Scenarios')
local Registry          = require('Core.ECS.Registry')
local GameSave          = require('States.GameSave')
local Game              = require('States.App.LTheoryRedux')
local PlayerManager     = require('Modules.Player.Managers.PlayerManager')
local PhysicsComponents = require('Modules.Physics.Components')
local Discovery         = require('Modules.Discovery')
local ScaleConfig       = require('Config.Gen.UniverseScaleConfig')

local SETTLE_FRAMES = 60
-- The most frames a jump, a save or a load may take.
local JOB_FRAMES = 60 * 120
-- A load builds the world over frames, its ships' hulls among it: long on a busy machine (seconds by the clock).
local LOAD_SECONDS = 300

---@class LegendGame: LimitTheoryRedux
local LegendGame = Subclass("LegendGame", Game)

---A test's class. `shots`: the environment variable that names its screenshots' folder.
---@param name string
---@param options { seed: integer|nil, years: integer|nil, shots: string|nil }|nil
---@return LegendGame
function LegendGame.define(name, options)
    options = options or {}
    local test = Subclass(name, LegendGame)
    local scenario = {}
    for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
    scenario.economyDensity = 0.3
    scenario.historyYears = options.years or 600
    scenario.knowledge = "home"
    test.autostartScenario = scenario
    test.autostartSeed = options.seed or 7
    test.testName = name
    test.shots = options.shots and os.getenv(options.shots)
    -- Its own files (settings, saves, learned pipelines), apart from the player's.
    Config.paths.files = Directory.GetPrefPath(Config.org, name)
    return test
end

function LegendGame:onInit()
    self.passed, self.failed = 0, 0
    if self.shots then self.captureMode = true end
    Game.onInit(self)
end

function LegendGame:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn(self.testName .. ": FAILED: " .. what, ...)
    end
    return ok
end

function LegendGame:finish()
    self.finished = true
    os.remove(GameSave.path(self.testName))
    Log.Info("%s: %d checks passed, %d failed", self.testName, self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function LegendGame:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("%s: saved %s", self.testName, path)
end

function LegendGame:onInput(data)
    Game.onInput(self, data)
    if self.finished then return end
    if not self.script then
        if not self.playerShip or self.historyTimelapse or self.loadJob then return end
        self.script = coroutine.create(function()
            self:wait(SETTLE_FRAMES)
            self:playScript()
        end)
    end
    local ok, err = coroutine.resume(self.script)
    if not ok then self:check(false, "%s", debug.traceback(self.script, tostring(err))) end
    if not ok or coroutine.status(self.script) == "dead" then self:finish() end
end

-- What a script does ------------------------------------------------------------------------------

---Lets `frames` frames pass.
function LegendGame:wait(frames)
    for _ = 1, frames do coroutine.yield() end
end

---Waits until `test()` holds, for `frames` frames and the time they take at 60 a second at most; a check that
---it came to hold.
---@return boolean
function LegendGame:waitUntil(what, frames, test)
    local clock, count = TimeStamp.Now(), 0
    while count < frames or clock:getElapsed() < frames / 60 do
        if test() then return true end
        count = count + 1
        coroutine.yield()
    end
    return self:check(false, "%s within %d frames", what, count)
end

---Jumps to system `to`, linked or not.
---@return boolean
function LegendGame:jumpTo(to)
    if to == self.galaxySystem then return true end
    self.devJumpAnywhere = to
    local ok, why = self:switchSystem(to)
    self.devJumpAnywhere = nil
    if not self:check(ok, "the jump to system %d starts (%s)", to, tostring(why)) then return false end
    -- The game forgets its job once it is done: the script keeps it.
    local job = self.loadJob
    self:waitUntil("the jump ends", JOB_FRAMES, function() return job.done end)
    self:check(job.ok == true, "the jump ended well (%s)", tostring(job.error))
    self:wait(SETTLE_FRAMES)
    return job.ok == true
end

---Saves the game and loads it again.
---@return boolean
function LegendGame:saveAndLoad()
    local saving = self:saveGame(self.testName, { name = self.testName })
    if not self:check(saving, "the game starts saving") then return false end
    self:waitUntil("the save ends", JOB_FRAMES, function() return not self.saveJob end)
    if not self:check(self:requestLoad(GameSave.path(self.testName)), "the save starts loading") then return false end
    local clock = TimeStamp.Now()
    while self.loadJob and clock:getElapsed() < LOAD_SECONDS do coroutine.yield() end
    -- Nothing can be asked of a world half loaded.
    if self.loadJob then return self:check(false, "the load didn't end in %d s", LOAD_SECONDS) end
    self:wait(SETTLE_FRAMES)
    return self:check(self.playerShip ~= nil, "the save loads")
end

---Saves a screenshot as `name`, when the test was asked for them.
function LegendGame:shoot(name)
    if not self.shots then return end
    self.shot = string.format("%s/%s.png", self.shots, name)
    self:waitUntil("a screenshot", 30, function() return not self.shot end)
end

-- What it looks at ----------------------------------------------------------------------------------

---@return CivModel
function LegendGame:model()
    return require('Modules.History').Genesis.last.model
end

---The live system's signals of legends, by legend id.
---@return table<integer, { entity: Entity, signal: SignalComponent }>
function LegendGame:legendSignals()
    local out = {}
    for entity, signal in Registry:view(Discovery.Components.Signal) do
        if signal.legend then out[signal.legend] = { entity = entity, signal = signal } end
    end
    return out
end

---The first legend `test` holds for, nearest to the live system by jumps, then by id.
---@param test fun(legend: CivLegend): boolean
---@return CivLegend|nil
function LegendGame:nearestLegend(test)
    local model = self:model()
    local seen, queue = { [self.galaxySystem] = true }, { self.galaxySystem }
    local first = 1
    while queue[first] do
        local id = queue[first]
        first = first + 1
        for _, legend in ipairs(require('Shared.History.Legends').at(model, id)) do
            if test(legend) then return legend end
        end
        for _, link in ipairs(model.systems[id].links) do
            if not seen[link] then
                seen[link] = true
                queue[#queue + 1] = link
            end
        end
    end
    return nil
end

---@param entity Entity
---@return RigidBody
function LegendGame.bodyOf(entity)
    return entity:get(PhysicsComponents.RigidBody):getRigidBody()
end

---Puts the player's ship `metres` from (x, y, z), at rest and facing it.
function LegendGame:putShip(x, y, z, metres)
    local body = LegendGame.bodyOf(PlayerManager:getShip())
    local d = Vec3f(0.6, 0.25, 0.75):normalize()
    local far = ScaleConfig:toGameUnits(metres, "starSystem")
    body:setPos(Position(x + d.x * far, y + d.y * far, z + d.z * far))
    body:setRot(Quat.FromLookUp(Vec3f(-d.x, -d.y, -d.z), Vec3f(0, 1, 0)))
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
end

---Flies to a signal's site and waits until it stands.
---@param entity Entity
function LegendGame:visit(entity)
    local signal = entity:get(Discovery.Components.Signal)
    self:putShip(signal.x, signal.y, signal.z, 3000)
    self:waitUntil("its site is made", 60 * 60, function()
        return require('Modules.Sites').System:isMade(entity)
    end)
end

---Maps a signal at once: the player examines it.
function LegendGame:examine(entity)
    Discovery.Knowledge:learn("entity", entity.id, require('Shared.Definitions.DiscoveryDefs').Level.Mapped, "survey",
        "signal", { entity = entity })
end

return LegendGame
