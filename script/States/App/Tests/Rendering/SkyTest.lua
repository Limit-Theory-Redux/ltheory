-- The game's sky (`Shared/Generation/Skybox`), without a scene: each seed makes a sky of its own, beside the
-- one another seed made before it, and the same seed makes the same one again, in the detailed and in the classic
-- look. Every kind of the detailed sky's rules (`SkyShape`) keeps to what its shaders hold.
-- Logs each check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Rendering/SkyTest
local Application = require("States.Application")
local CoreComponents = require("Modules.Core.Components")
local Skies = require("Config.Gen.Rulesets.Shared.Skies")
local Skybox = require("Shared.Generation.Skybox")
local SkyShape = require("Shared.Generation.SkyShape")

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

---@param shape SkyShape
---@return boolean ok every number of it is one, and its banks and stars fit the shaders
local function fits(shape)
    local ok = #shape.banks >= 1 and #shape.banks <= 4 and #shape.stars >= 1 and #shape.stars <= 4
    local function number(v) ok = ok and type(v) == "number" and v == v and math.abs(v) < 1e4 end
    local function walk(t)
        for _, v in pairs(t) do
            if type(v) == "table" then walk(v) elseif type(v) ~= "string" then number(v) end
        end
    end
    walk(shape)
    for _, bank in ipairs(shape.banks) do ok = ok and bank.radius > 0 and bank.flatness < 1 end
    return ok
end

function SkyTest:checkShapes()
    for kind in pairs(Skies.kinds) do
        local ok = true
        for seed = 1, 50 do ok = ok and fits(SkyShape.Create(RNG.Create(seed), kind)) end
        self:check(ok, format("the shapes of a %s sky fit its shaders", kind))
    end
    local kinds = {}
    for seed = 1, 200 do kinds[SkyShape.Create(RNG.Create(seed)).kind] = true end
    local all = true
    for kind in pairs(Skies.kinds) do all = all and kinds[kind] == true end
    self:check(all, "the seeds make every kind of sky")
    local a, b = SkyShape.Create(RNG.Create(7)), SkyShape.Create(RNG.Create(7))
    self:check(a.kind == b.kind and a.colours == b.colours and a.banks[1].radius == b.banks[1].radius
        and a.stars[1].hollow == b.stars[1].hollow, "a seed's shape is the same every time")
end

---@param look string which sky the settings ask for
function SkyTest:checkSkies(look)
    local first, a = skyOf(11)
    local second, b = skyOf(12)
    self:check(a ~= b and a.envMap ~= b.envMap and a.stars ~= b.stars, look .. ": another seed makes a sky of its own")
    self:check(not sameLight(a, b), look .. ": with its own light direction")
    Skybox.Destroy(first)
    self:check(a.envMap == nil and a.irMap == nil and a.through == nil, look .. ": a sky's maps go with it")
    self:check(b.envMap ~= nil and second:get(CoreComponents.Empty) == b,
        look .. ": another one's stay")
    local third, again = skyOf(11)
    self:check(sameLight(a, again), look .. ": the first seed makes the same sky again")
    Skybox.Destroy(second)
    Skybox.Destroy(third)
end

function SkyTest:onInit()
    self.passed, self.failed = 0, 0
    self:checkShapes()
    Config.gen.skyRes = 512
    GameState.render.sky = 2
    self:checkSkies("detailed")
    Config.gen.skyCompressed = false
    self:checkSkies("uncompressed")
    GameState.render.sky = 1
    self:checkSkies("classic")
    Log.Info("SkyTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SkyTest
