local PlanetLook = require("Modules.CelestialObjects.PlanetLook")
local PlanetBodies = require("Config.Gen.Rulesets.Shared.PlanetBodies")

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

---The planet types a ruleset's planet type rule can draw: those of its values with a weight
---anywhere (unconditioned, or in one of its condition's ranges).
---@param ruleset Ruleset
---@return table<string, boolean>
function RulesetValidator.planetTypesDrawn(ruleset)
    local drawn = {}
    local rule = ruleset.planets and ruleset.planets.aspects and ruleset.planets.aspects.type
    if not rule then return drawn end
    if rule.type == Enums.Gen.Rule.Fixed then
        if rule.value then drawn[rule.value] = true end
        return drawn
    end
    local ranges = rule.condition and (rule.condition.ranges or rule.condition.criteria)
    for _, v in ipairs(rule.values or {}) do
        if ranges then
            for _, range in ipairs(ranges) do
                local w = range.weights and range.weights[v.value]
                if w == nil then w = v.weight end
                if (w or 0) > 0 then drawn[v.value] = true end
            end
        elseif (v.weight or 0) > 0 then
            drawn[v.value] = true
        end
    end
    return drawn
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
        local body = PlanetLook.body(ruleset, planetType)
        for key, rule in pairs(body) do
            if key ~= "look" and isRule(rule) then checkRule(rule, label .. "." .. key, problems) end
        end
        local look = body.look
        if type(look) ~= "table" then
            problems[#problems + 1] = string.format("%s: no look", label)
        else
            for _, entry in ipairs(PlanetLook.KEYS) do
                local key = entry[1]
                if look[key] then
                    checkRule(look[key], label .. ".look." .. key, problems)
                elseif key == "style" or key == "palette" then
                    problems[#problems + 1] = string.format("%s.look: no %s", label, key)
                end
            end
        end
    end
    return problems
end

---Checks every star system ruleset in `rulesets` (a `Config/Gen/Rulesets` table: the entries with a
---`planets` section) and that every planet type is drawn by one of them, the showcase aside.
---@param rulesets table<string, Ruleset>
---@return string[]
function RulesetValidator.validateAll(rulesets)
    local problems, drawn = {}, {}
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
        end
    end
    local types = {}
    for _, t in pairs(Enums.Gen.PlanetTypes) do types[#types + 1] = t end
    table.sort(types)
    for _, t in ipairs(types) do
        if not drawn[t] then problems[#problems + 1] = string.format("planet type %s: no ruleset draws it", t) end
    end
    return problems
end

return RulesetValidator
