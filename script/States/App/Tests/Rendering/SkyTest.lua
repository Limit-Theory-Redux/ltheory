-- The game's sky (`Shared/Generation/Skybox`), without a scene: each seed makes a sky of its own, beside the
-- one another seed made before it, and the same seed makes the same one again.
-- Logs each check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Rendering/SkyTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local Skybox = require("Shared.Generation.Skybox")

---@class SkyTest: Application
local SkyTest = Subclass("SkyTest", Application)

function SkyTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
        Log.Info("SkyTest: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Error("SkyTest: FAILED: %s", what)
    end
end

---What the sky of a seed keeps: its maps, stars and light direction.
---@param seed integer
---@return Entity sky, table made
local function skyOf(seed)
    local sky = Skybox.Create(seed, true)
    return sky, sky:get(CoreComponents.Empty)
end

---@param a table
---@param b table
---@return boolean
local function sameLight(a, b)
    return a.starDir.x == b.starDir.x and a.starDir.z == b.starDir.z
end

function SkyTest:onInit()
    self.passed, self.failed = 0, 0
    local first, a = skyOf(11)
    local second, b = skyOf(12)
    self:check(a ~= b and a.envMap ~= b.envMap and a.stars ~= b.stars, "another seed makes a sky of its own")
    self:check(not sameLight(a, b), "with its own light direction")
    Registry:destroyEntity(first)
    self:check(b.envMap ~= nil and second:get(CoreComponents.Empty) == b, "which stays when the first one goes")
    local _, again = skyOf(11)
    self:check(sameLight(a, again), "the first seed makes the same sky again")
    Log.Info("SkyTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SkyTest
