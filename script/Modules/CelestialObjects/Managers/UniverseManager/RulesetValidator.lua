local PlanetLook = require("Modules.CelestialObjects.PlanetLook")
local PlanetBodies = require("Config.Gen.Rulesets.Shared.PlanetBodies")
local MoonBodies = require("Config.Gen.Rulesets.Shared.MoonBodies")
local StarBodies = require("Config.Gen.Rulesets.Shared.StarBodies")
local StarLook = require("Modules.CelestialObjects.StarLook")

--- Checks rulesets (`Config/Gen/Rulesets`) for what generation would trip over or never reach:
--- rules without a known type or condition, planet types without a body or a look, and planet
--- types no ruleset ever draws. Each problem is a line naming the rule.
---@class RulesetValidator
local RulesetValidator = {}

local RULE_TYPES, CONDITIONS = {}, {}
for _, v in pairs(Enums.Gen.Rule) do RULE_TYPES[v] = true end
for _, v in pairs(Enums.Gen.Condition) do CONDITIONS[v] = true end

---Whether `t` reads as a rule (a table with a `type` that is not a planet body or look table).
local function isRule(t)
    return type(t) == "table" and type(t.type) == "number" and RULE_TYPES[t.type] ~= nil
end

---Checks one rule: a known type, a known condition with what it matches by.
local function checkRule(rule, label, problems)
    if type(rule) ~= "table" or rule.type == nil then
        problems[#problems + 1] = string.format("%s: not a rule", label)
        return
    end
    if not RULE_TYPES[rule.type] then
        problems[#problems + 1] = string.format("%s: unknown rule type %s", label, tostring(rule.type))
    end
    if rule.type == Enums.Gen.Rule.Weighted and (type(rule.values) ~= "table" or #rule.values == 0) then
        problems[#problems + 1] = string.format("%s: a Weighted rule without values", label)
    end
    local c = rule.condition
    if c then
        if not CONDITIONS[c.type] then
            problems[#problems + 1] = string.format("%s: unknown condition %s", label, tostring(c.type))
        elseif c.type == Enums.Gen.Condition.Context and type(c.key) ~= "string" then
            problems[#problems + 1] = string.format("%s: a Context condition without its key", label)
        elseif not (c.ranges or c.types or c.criteria) then
            problems[#problems + 1] = string.format("%s: a condition with no ranges, types or criteria", label)
        end
    end
end

---The values a type rule can draw: those with a weight anywhere (unconditioned, or in one of its
---condition's ranges, criteria or types).
---@param rule Rule|nil
---@return table<string, boolean>
local function typesDrawn(rule)
    local drawn = {}
    if not rule then return drawn end
    if rule.type == Enums.Gen.Rule.Fixed then
        if rule.value then drawn[rule.value] = true end
        return drawn
    end
    local cases = {}
    local condition = rule.condition
    if condition then
        for _, c in ipairs(condition.ranges or condition.criteria or {}) do cases[#cases + 1] = c end
        for _, c in pairs(condition.types or {}) do cases[#cases + 1] = c end
    end
    for _, v in ipairs(rule.values or {}) do
        if #cases > 0 then
            for _, case in ipairs(cases) do
                local w = case.weights and case.weights[v.value]
                if w == nil then w = v.weight end
                if (w or 0) > 0 then drawn[v.value] = true end
            end
        elseif (v.weight or 0) > 0 then
            drawn[v.value] = true
        end
    end
    return drawn
end

---The planet types a ruleset's planet type rule can draw.
---@param ruleset Ruleset
---@return table<string, boolean>
function RulesetValidator.planetTypesDrawn(ruleset)
    return typesDrawn(ruleset.planets and ruleset.planets.aspects and ruleset.planets.aspects.type)
end

---The moon types a ruleset's moon type rule can draw (a rocky moon without one).
---@param ruleset Ruleset
---@return table<string, boolean>
function RulesetValidator.moonTypesDrawn(ruleset)
    local rule = ruleset.moons and ruleset.moons.aspects and ruleset.moons.aspects.type
    if not rule then return { [Enums.Gen.MoonTypes.Rocky] = true } end
    return typesDrawn(rule)
end

---The star types a ruleset's star type rule can draw (a G star without one).
---@param ruleset Ruleset
---@return table<string, boolean>
function RulesetValidator.starTypesDrawn(ruleset)
    local rule = ruleset.stars and ruleset.stars.aspects and ruleset.stars.aspects.type
    if not rule then return { [Enums.Gen.StarTypes.G] = true } end
    return typesDrawn(rule)
end

---Checks a star's body: its temperature, radius and mass rules, and its look's.
local function checkStarBody(body, label, problems)
    for _, key in ipairs({ "temperature", "radius", "mass" }) do
        if isRule(body[key]) then
            checkRule(body[key], label .. "." .. key, problems)
        else
            problems[#problems + 1] = string.format("%s: no %s", label, key)
        end
    end
    if body.luminosity then checkRule(body.luminosity, label .. ".luminosity", problems) end
    if type(body.look) ~= "table" then
        problems[#problems + 1] = string.format("%s: no look", label)
        return
    end
    for _, key in ipairs(StarLook.KEYS) do
        if body.look[key] then checkRule(body.look[key], label .. ".look." .. key, problems) end
    end
end

---Checks a body's rules and its look: every rule well formed, the look with what every look needs.
local function checkBody(body, label, problems)
    for key, rule in pairs(body) do
        if key ~= "look" and isRule(rule) then checkRule(rule, label .. "." .. key, problems) end
    end
    local look = body.look
    if type(look) ~= "table" then
        problems[#problems + 1] = string.format("%s: no look", label)
        return
    end
    for _, entry in ipairs(PlanetLook.KEYS) do
        local key = entry[1]
        if look[key] then
            checkRule(look[key], label .. ".look." .. key, problems)
        elseif key == "style" or key == "palette" then
            problems[#problems + 1] = string.format("%s.look: no %s", label, key)
        end
    end
    for _, key in ipairs(PlanetLook.WATER_KEYS) do
        if look[key] then checkRule(look[key], label .. ".look." .. key, problems) end
    end
    for _, key in ipairs(PlanetLook.GROUND_KEYS) do
        if look[key] then checkRule(look[key], label .. ".look." .. key, problems) end
    end
    if look.airMass then checkRule(look.airMass, label .. ".look.airMass", problems) end
end

---Checks one ruleset. Returns its problems (empty when it has none).
---@param ruleset Ruleset
---@param name string|nil
---@return string[]
function RulesetValidator.validate(ruleset, name)
    local problems = {}
    name = name or ruleset.name or "ruleset"
    for _, section in ipairs({ "starSystems", "stars", "planets", "moons", "asteroidRings", "asteroidBelts" }) do
        local s = ruleset[section]
        if s then
            if s.count then checkRule(s.count, string.format("%s.%s.count", name, section), problems) end
            for key, rule in pairs(s.aspects or {}) do
                checkRule(rule, string.format("%s.%s.aspects.%s", name, section, key), problems)
            end
        end
    end
    -- Every type it draws: a body, and a look with what every look needs.
    for planetType in pairs(RulesetValidator.planetTypesDrawn(ruleset)) do
        local label = string.format("%s.planets.bodies.%s", name, tostring(planetType))
        local own = ruleset.planets.bodies and ruleset.planets.bodies[planetType]
        if not (own or PlanetBodies[planetType]) then
            problems[#problems + 1] = string.format("%s: no body for this type", label)
        end
        checkBody(PlanetLook.body(ruleset, planetType), label, problems)
    end
    for moonType in pairs(RulesetValidator.moonTypesDrawn(ruleset)) do
        local label = string.format("%s.moons.bodies.%s", name, tostring(moonType))
        local own = ruleset.moons and ruleset.moons.bodies and ruleset.moons.bodies[moonType]
        if not (own or MoonBodies[moonType]) then
            problems[#problems + 1] = string.format("%s: no body for this type", label)
        end
        checkBody(PlanetLook.moonBody(ruleset, moonType), label, problems)
    end
    for starType in pairs(RulesetValidator.starTypesDrawn(ruleset)) do
        local label = string.format("%s.stars.bodies.%s", name, tostring(starType))
        local own = ruleset.stars and ruleset.stars.bodies and ruleset.stars.bodies[starType]
        if not (own or StarBodies[starType]) then
            problems[#problems + 1] = string.format("%s: no body for this type", label)
        end
        checkStarBody(StarLook.body(ruleset, starType), label, problems)
    end
    return problems
end

---Checks every star system ruleset in `rulesets` (a `Config/Gen/Rulesets` table: the entries with a
---`planets` section) and that every planet, moon and star type is drawn by one of them, the showcases
---aside.
---@param rulesets table<string, Ruleset>
---@return string[]
function RulesetValidator.validateAll(rulesets)
    local problems, drawn, moonsDrawn, starsDrawn = {}, {}, {}, {}
    local names = {}
    for name, ruleset in pairs(rulesets) do
        if type(ruleset) == "table" and ruleset.planets then names[#names + 1] = name end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local ruleset = rulesets[name]
        for _, p in ipairs(RulesetValidator.validate(ruleset, name)) do problems[#problems + 1] = p end
        if not name:find("Showcase") then
            for t in pairs(RulesetValidator.planetTypesDrawn(ruleset)) do drawn[t] = true end
            for t in pairs(RulesetValidator.moonTypesDrawn(ruleset)) do moonsDrawn[t] = true end
            for t in pairs(RulesetValidator.starTypesDrawn(ruleset)) do starsDrawn[t] = true end
        end
    end
    local types = {}
    for _, t in pairs(Enums.Gen.PlanetTypes) do types[#types + 1] = t end
    table.sort(types)
    for _, t in ipairs(types) do
        if not drawn[t] then problems[#problems + 1] = string.format("planet type %s: no ruleset draws it", t) end
    end
    local moonTypes = {}
    for _, t in pairs(Enums.Gen.MoonTypes) do moonTypes[#moonTypes + 1] = t end
    table.sort(moonTypes)
    for _, t in ipairs(moonTypes) do
        if not moonsDrawn[t] then problems[#problems + 1] = string.format("moon type %s: no ruleset draws it", t) end
    end
    local starTypes = {}
    for _, t in pairs(Enums.Gen.StarTypes) do starTypes[#starTypes + 1] = t end
    table.sort(starTypes)
    for _, t in ipairs(starTypes) do
        if not starsDrawn[t] then problems[#problems + 1] = string.format("star type %s: no ruleset draws it", t) end
    end
    return problems
end

return RulesetValidator
