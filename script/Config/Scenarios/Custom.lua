-- Custom: the sandbox career with the common universe and start settings
-- picked on New Game. `Custom.build(settings)` makes the scenario for a set of
-- choices; a save keeps the choices (SaveGame: game.settings) and builds the
-- same scenario again on load.
--
-- Each setting is an index into one of the option lists below, except
-- `credits` (a number) and `homeLevel` (a Config.game.hostility level).
local Rulesets = require("Config.Gen.Rulesets")

---@class (exact) CustomSettings
---@field system integer the home star system, in Custom.systems
---@field galaxy integer the galaxy's size, in Custom.galaxySizes
---@field homeLevel integer the home system's hostility level (0 Peaceful .. 4 Lawless)
---@field pirates integer how many pirates there are, in Custom.pirateActivity
---@field hull integer the starting hull, in Custom.hulls
---@field credits number starting credits

---@class (exact) CustomSettingsInput
---@field system? integer
---@field galaxy? integer
---@field homeLevel? integer
---@field pirates? integer
---@field hull? integer
---@field credits? number

---@class (exact) CustomOption
---@field name string shown in the menu
---@field description string

local Custom = {}

---@type (CustomOption|{ ruleset: string })[]
Custom.systems = {
    { name = "Frontier", ruleset = "Frontier",
        description = "A quiet star and a temperate world with a ring of common ores. Balanced." },
    { name = "Shattered Belt", ruleset = "ShatteredBelt",
        description = "Three dense belts, the inner ones metal-rich. Ore everywhere: a miner's start." },
    { name = "Giant's Harbor", ruleset = "GiantsHarbour",
        description = "A gas giant with four to six icy moons in a deep gravity well. Ice and gases." },
    { name = "Frost Reach", ruleset = "FrostReach",
        description = "A dim star and ice worlds. Water and fuel gases in plenty, metal scarce." },
    { name = "Dying Star", ruleset = "DyingStar",
        description = "A red giant with rich metal belts deep in its well. Risk for reward." },
    { name = "Twin Suns", ruleset = "StandardBinarySolarSystem",
        description = "Two stars and the planets that orbit them both." },
    { name = "Three Suns", ruleset = "StandardTrinarySolarSystem",
        description = "Three stars in an unsteady dance, and their planets." },
}

-- Systems in the galaxy, the home one included (Config.game.galaxy.systemCount)
---@type (CustomOption|{ min: integer, max: integer })[]
Custom.galaxySizes = {
    { name = "Small", min = 5, max = 7, description = "5 to 7 star systems." },
    { name = "Medium", min = 10, max = 16, description = "10 to 16 star systems." },
    { name = "Large", min = 20, max = 26, description = "20 to 26 star systems." },
}

-- Scales the pirate ships each system wants (the roles named pirate*)
---@type (CustomOption|{ scale: number })[]
Custom.pirateActivity = {
    { name = "None", scale = 0.0, description = "No pirate ships anywhere." },
    { name = "Low", scale = 0.5, description = "Half as many pirates." },
    { name = "Normal", scale = 1.0, description = "The usual number of pirates." },
    { name = "High", scale = 1.5, description = "Half as many again." },
    { name = "Swarming", scale = 2.0, description = "Twice as many pirates." },
}

-- Shared/Definitions/HullDefs.lua, smallest first
Custom.hulls = { "Imp", "Harpy", "Griffin", "Manticore", "Hydra", "Leviathan" }

Custom.credits = { min = 0, max = 100000, step = 500 }

---@type CustomSettings
Custom.defaults = {
    system = 1,
    galaxy = 2,
    homeLevel = 0,
    pirates = 3,
    hull = 1,
    credits = 500,
}

---An index within 1..count, else `fallback`.
---@generic T
---@param value T a saved or picked index
---@param count integer
---@param fallback integer
---@return integer
local function pick(value, count, fallback)
    local n = tonumber(value)
    if n and n >= 1 and n <= count and n % 1 == 0 then return math.floor(n) end
    return fallback
end

---Settings with every field present and in range (missing or bad ones take
---the defaults): what the menu edits and a save keeps.
---@param settings CustomSettings|CustomSettingsInput|table<string, unknown>|nil
---@return CustomSettings
function Custom.normalize(settings)
    settings = settings or {}
    local d = Custom.defaults
    local level = tonumber(settings.homeLevel)
    local credits = tonumber(settings.credits) or d.credits
    ---@type CustomSettings
    local out = {
        system = pick(settings.system, #Custom.systems, d.system),
        galaxy = pick(settings.galaxy, #Custom.galaxySizes, d.galaxy),
        homeLevel = (level and Config.game.hostility.levels[level]) and math.floor(level) or d.homeLevel,
        pirates = pick(settings.pirates, #Custom.pirateActivity, d.pirates),
        hull = pick(settings.hull, #Custom.hulls, d.hull),
        credits = math.floor(math.max(Custom.credits.min, math.min(Custom.credits.max, credits))),
    }
    return out
end

---The Custom scenario for a set of choices.
---@param settings CustomSettings|CustomSettingsInput|table<string, unknown>|nil
---@return Scenario
function Custom.build(settings)
    local s = Custom.normalize(settings)
    local size = Custom.galaxySizes[s.galaxy]
    return {
        id = "Custom",
        name = "Custom",
        description = "Your own home system, galaxy, danger and start.",
        ruleset = assert(Rulesets[Custom.systems[s.system].ruleset], "a Custom system names a ruleset"),
        start = {
            credits = s.credits,
            hull = Custom.hulls[s.hull],
            weapons = { "Ember Repeater", "Mining Laser Mk I" },
            modules = {},
            homeLevel = s.homeLevel,
        },
        rules = {
            systemCount = { min = size.min, max = size.max },
            pirateScale = Custom.pirateActivity[s.pirates].scale,
        },
        settings = s,
    }
end

return Custom
