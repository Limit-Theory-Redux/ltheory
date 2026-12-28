local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/player.md (Lasers)

---The mining laser designs of the running game: the ones stations sell (`Config.game.mining.lasers`), then
---the old ones the player found, which the game saves. A found one is a single laser: it is fitted to one
---ship at a time, free, and is the player's again once taken off, as worn as it was. It goes with a ship that
---is lost or taken from the player.
---@class LaserDesigns
local LaserDesigns = {}

---@class LaserDesign
---@field model string Its key, unique in the game
---@field name string What the player reads
---@field maker string|nil
---@field archetype string|nil Its maker's name for it
---@field revision number|nil
---@field year integer|nil The history's year it was made in
---@field price integer What a station asks to fit it
---@field rangeM number
---@field rate number Units of ore a second, on a vein
---@field burnS number
---@field rechargeS number
---@field state "stored"|"fitted"|"gone"|nil Where a found one is; nil for one that stations sell
---@field condition number|nil The health a stored one has left, as a share; nil when whole. One that is fitted
---has its module's.

---@type LaserDesign[] In the order they were found
local found = {}

---@param model string
---@return LaserDesign|nil
local function foundOf(model)
    for _, design in ipairs(found) do
        if design.model == model then return design end
    end
    return nil
end

---The found design a ship's laser is of, working or not, or nil.
---@param ship Entity
---@return LaserDesign|nil design
---@return integer count How many lasers the ship has
---@return number|nil condition The health it has left, as a share
local function foundOn(ship)
    local count, model, condition = require("Modules.Fitting.ShipFit").lasersOf(ship)
    return model and foundOf(model) or nil, count, condition
end

---@param model string
---@return LaserDesign|nil
function LaserDesigns.get(model)
    for _, design in ipairs(Config.game.mining.lasers) do
        if design.model == model then return design end
    end
    return foundOf(model)
end

---The designs the player can have fitted: those for sale, then the found ones that are theirs.
---@return LaserDesign[]
function LaserDesigns.list()
    local out = {}
    for _, design in ipairs(Config.game.mining.lasers) do out[#out + 1] = design end
    for _, design in ipairs(found) do
        if design.state ~= "gone" then out[#out + 1] = design end
    end
    return out
end

---Draws an old laser by a find's rules (`Rulesets.Finds.Standard`).
---@param rng RNG
---@param rules table<string, Rule>
---@param model string Its key
---@param year integer|nil
---@return LaserDesign
function LaserDesigns.draw(rng, rules, model, year)
    local context = GenerationContext()
    local function draw(name) return RuleEvaluator.evaluate(rng, rules[name], context, name) end
    local maker, archetype = draw("maker"), draw("archetype")
    return {
        model = model, name = maker .. " " .. archetype, maker = maker, archetype = archetype, revision = 1,
        year = year, price = 0,
        rangeM = math.floor(draw("rangeM") / 50 + 0.5) * 50,
        rate = math.floor(draw("rate") * 10 + 0.5) / 10,
        burnS = math.floor(draw("burnS") + 0.5), rechargeS = math.floor(draw("rechargeS") + 0.5),
    }
end

---Gives the player a found laser, once.
---@param design LaserDesign
function LaserDesigns.add(design)
    if LaserDesigns.get(design.model) then return end
    local own = {}
    for k, v in pairs(design) do own[k] = v end
    own.state = "stored"
    found[#found + 1] = own
end

---A found laser is off its ship: the player's again, with the health it has left.
---@param design LaserDesign
---@param condition number|nil As a share; nil when whole
local function store(design, condition)
    design.state, design.condition = "stored", condition and condition < 1 and condition or nil
end

---Notes that a ship's laser of the model `from` was replaced with one of `to`; nil for no laser.
---@param from string|nil
---@param to string|nil
---@param condition number|nil The health the one replaced has left, as a share; nil when whole
function LaserDesigns.swapped(from, to, condition)
    local off, on = foundOf(from), foundOf(to)
    if off then store(off, condition) end
    if on then on.state, on.condition = "fitted", nil end
end

---Takes a found laser off a ship, which has the first design again.
---@param ship Entity
function LaserDesigns.takeOff(ship)
    local design, _, condition = foundOn(ship)
    if not design then return end
    require("Modules.Fitting.ShipFit").swapLasers(ship, Config.game.mining.lasers[1].model)
    store(design, condition)
end

---The player's ship with a found laser on it is no longer theirs, and the laser with it.
---@param ship Entity
function LaserDesigns.lose(ship)
    local design = foundOn(ship)
    if design then design.state = "gone" end
end

---The found lasers that are on no ship are not the player's any more.
function LaserDesigns.leaveStored()
    for _, design in ipairs(found) do
        if design.state == "stored" then design.state = "gone" end
    end
end

---Whether one of the player's found lasers waits to be fitted and `ship` could take it: it has a single
---laser, one that isn't a found one already.
---@param ship Entity
---@return boolean
function LaserDesigns.waitsFor(ship)
    local design, count = foundOn(ship)
    if design or count > 1 then return false end
    for _, other in ipairs(found) do
        if other.state == "stored" then return true end
    end
    return false
end

---The found designs as a save keeps them; nil when there are none.
---@return LaserDesign[]|nil
function LaserDesigns.data()
    return #found > 0 and found or nil
end

local NUMBERS = { "rangeM", "rate", "burnS", "rechargeS" }
local STATES = { stored = true, fitted = true, gone = true }

---Takes up the found designs of a save; one that lacks a number is left out and reported.
---@param data table[]
---@param ctx SaveContext
function LaserDesigns.load(data, ctx)
    found = {}
    for _, d in ipairs(data) do
        local ok = rawtype(d.model) == "string" and rawtype(d.name) == "string"
        for _, name in ipairs(NUMBERS) do ok = ok and rawtype(d[name]) == "number" and d[name] > 0 end
        if ok then
            d.price, d.state = d.price or 0, STATES[d.state] and d.state or "stored"
            local condition = rawtype(d.condition) == "number" and d.condition
            d.condition = condition and condition >= 0 and condition < 1 and condition or nil
            found[#found + 1] = d
        else
            ctx:warn("lasers: the design '%s' is incomplete", tostring(d.model))
        end
    end
end

---Forgets the found designs (the game ended).
function LaserDesigns.clear()
    found = {}
end

WorldEvents:subscribe("ShipLost", function(e) LaserDesigns.lose(e.ship) end)
WorldEvents:subscribe("Captured", function(e)
    local design = foundOn(e.ship)
    if not design then return end
    design.state = require("Modules.Factions.Managers.Reputation"):isPlayers(e.by) and "fitted" or "gone"
end)

return LaserDesigns
