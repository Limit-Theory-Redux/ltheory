--[[----------------------------------------------------------------------------
  test-planet-recipes: headless tests of the planet recipes
  (script/Shared/Rendering/PlanetRecipes.lua): every recipe sets every
  bake parameter and look field with a sane value, only real planet types
  have one, and a seed always makes the same recipe. The same for the rings'
  (script/Shared/Rendering/RingRecipes.lua).

  Usage:
      luajit tools/tests/test-planet-recipes.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-planet%-recipes%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })
dofile(repoRoot .. "/script/Enums/Gen.lua")

local PlanetRecipes = require("Shared.Rendering.PlanetRecipes")
local RingRecipes = require("Shared.Rendering.RingRecipes")

local passed = 0
local failed = 0

---@param cond boolean
---@param label string
local function check(cond, label)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write("FAIL: " .. label .. "\n")
    end
end

--- The fields of `gen/planetbake`'s `Params` past the cube face's and the
--- two PlanetBake fills in (seedOffset, pass), read from the shader: a
--- recipe must set every one.
---@return string[]
local function bakeParams()
    local f = assert(io.open(repoRoot .. "/res/shader/fragment/gen/planetbake.glsl", "r"))
    local src = f:read("*a")
    f:close()
    local block = assert(src:match("uniform Params%s*{(.-)};"), "Params block")
    local names = {}
    for name in block:gmatch("[%w]+%s+([%w_]+)%s*;") do
        if not name:match("^gen") and name ~= "seedOffset" and name ~= "pass" then
            names[#names + 1] = name
        end
    end
    return names
end

---@param v number|Vec3f|boolean|nil
---@return boolean
local function finite(v)
    if type(v) == "number" then return v == v and v > -1e6 and v < 1e6 end
    if type(v) == "table" then return finite(v.x) and finite(v.y) and finite(v.z) end
    return false
end

local validTypes = {}
for _, t in pairs(Enums.Gen.PlanetTypes) do validTypes[t] = true end

local params = bakeParams()
check(#params >= 10, "the bake's Params were read from the shader")
local lookFields = { "glowColor", "glow", "nightOnly", "cloudTint", "cloudOpacity", "cloudSpeed", "airDensity", "haze",
                     "atmoTint", "atmoScale", "sunLight", "eyeball", "eyeHot",
                     "jets", "jetSpeed", "stormSpeed", "storm1", "storm2", "storm3" }

-- PlanetBake lists the fields it hands the bake one by one: one left out
-- would reach the shader as 0
do
    local f = assert(io.open(repoRoot .. "/script/Shared/Rendering/PlanetBake.lua", "r"))
    local src = f:read("*a")
    f:close()
    for _, name in ipairs(params) do
        check(src:find(name .. " = b." .. name, 1, true) ~= nil, "PlanetBake passes bake." .. name)
    end
end

local types = PlanetRecipes.types()
for planetType in pairs(validTypes) do
    check(PlanetRecipes.has(planetType), planetType .. " has a recipe")
end
for _, planetType in ipairs(types) do
    check(validTypes[planetType] == true, planetType .. " is a planet type")
    check(PlanetRecipes.has(planetType), planetType .. " has a recipe")
    for seed = 1, 20 do
        local recipe = assert(PlanetRecipes.make(planetType, RNG.Create(seed)))
        local bake = recipe.bake --[[@as table<string, number|Vec3f>]]
        for _, name in ipairs(params) do
            check(finite(bake[name]), ("%s seed %d sets bake.%s"):format(planetType, seed, name))
        end
        for name in pairs(bake) do
            local known = false
            for _, p in ipairs(params) do known = known or p == name end
            check(known, ("%s bake.%s is a Params field of gen/planetbake"):format(planetType, name))
        end
        local look = recipe.look --[[@as table<string, number|Vec3f>]]
        for _, name in ipairs(lookFields) do
            check(finite(look[name]), ("%s seed %d sets look.%s"):format(planetType, seed, name))
        end
        check(look.sunLight > 0, planetType .. " is lit")
        check(type(recipe.clouds) == "boolean", planetType .. " says whether it has clouds")
    end

    -- Determinism: the same seed, the same recipe
    local a = assert(PlanetRecipes.make(planetType, RNG.Create(77)))
    local b = assert(PlanetRecipes.make(planetType, RNG.Create(77)))
    for _, name in ipairs(params) do
        local va = (a.bake --[[@as table<string, number|Vec3f>]])[name]
        local vb = (b.bake --[[@as table<string, number|Vec3f>]])[name]
        local same = type(va) == "number" and va == vb
            or type(va) == "table" and va.x == vb.x and va.y == vb.y and va.z == vb.z
        check(same, ("%s bake.%s is the same for the same seed"):format(planetType, name))
    end
end

-- Moons: every mineral a moon can hold (ores.toml) has colours of its own
do
    local f = assert(io.open(repoRoot .. "/res/data/ores.toml", "r"))
    local src = f:read("*a")
    f:close()
    local minerals = 0
    for _, kind in ipairs({ "moon_icy", "moon_rocky" }) do
        local block = assert(src:match("%[composition%." .. kind .. "%]%s*ores = %[(.-)\n%]"), kind)
        for mineral in block:gmatch('item = "([^"]+)"') do
            minerals = minerals + 1
            check(PlanetRecipes.hasMoon(mineral), mineral .. " colours the moons that hold it")
            for seed = 1, 20 do
                local recipe = PlanetRecipes.moon(mineral, RNG.Create(seed))
                local bake = recipe.bake --[[@as table<string, number|Vec3f>]]
                for _, name in ipairs(params) do
                    check(finite(bake[name]), ("%s moon seed %d sets bake.%s"):format(mineral, seed, name))
                end
                check(recipe.bake.frozen == (kind == "moon_icy" and 1 or 0), mineral .. ": only an icy moon is ice")
            end
        end
    end
    check(minerals >= 4, "the moons' minerals were read from ores.toml")
    check(PlanetRecipes.moon("Unheard-of", RNG.Create(1)) ~= nil, "an unknown mineral is still a moon")
end

-- Rings: every kind round every planet type (and round none) sets every look
-- field the material takes, the same for the same seed
do
    local f = assert(io.open(repoRoot .. "/script/Shared/Rendering/PlanetMaterials.lua", "r"))
    local src = f:read("*a")
    f:close()
    local ringTypes = { Enums.Gen.AsteroidRingTypes.Rocky, Enums.Gen.AsteroidRingTypes.Icy }
    local planets = PlanetRecipes.types()
    planets[#planets + 1] = "NotAType"
    for _, ringType in ipairs(ringTypes) do
        for _, planetType in ipairs(planets) do
            local label = ringType .. " ring of " .. planetType
            for seed = 1, 20 do
                local ring = RingRecipes.make(ringType, planetType, RNG.Create(seed))
                local again = RingRecipes.make(ringType, planetType, RNG.Create(seed)) --[[@as table<string, number|Vec3f>]]
                for name, value in pairs(ring --[[@as table<string, number|Vec3f>]]) do
                    check(finite(value), ("%s seed %d sets %s"):format(label, seed, name))
                    check(src:find("look." .. name, 1, true) ~= nil, "PlanetMaterials.ring passes look." .. name)
                    local other = again[name]
                    check(type(value) == "number" and value == other
                        or type(value) == "table" and value.x == other.x and value.y == other.y and value.z == other.z,
                        ("%s: %s is the same for the same seed"):format(label, name))
                end
                check(ring.innerEnd > 0 and ring.mainEnd > ring.innerEnd and ring.mainEnd < 0.9,
                    label .. ": its bands are in order, with room for the gap and the outer band")
                local shadow = RingRecipes.shadow(ring)
                check(shadow > 0 and shadow <= 1, label .. ": its shadow is within bounds")
            end
        end
    end
end

check(PlanetRecipes.make(nil, RNG.Create(1)) == nil, "no type, no recipe")
check(not PlanetRecipes.has("NotAType"), "an unknown type has no recipe")

print(("test-planet-recipes: %d passed, %d failed"):format(passed, failed))
if failed > 0 then os.exit(1) end
