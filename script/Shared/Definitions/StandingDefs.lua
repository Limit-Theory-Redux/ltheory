-- Design: doc/script/law.md ("Reputation")

---The player's standing with a realm, read as a level: the levels from the bottom up,
---each up to `below` (−1..1), with what it does:
--- - `tax`: the market tax times this, for the player and their fleet, shown as a
---   line of its own ("Standing markup +2 %");
--- - `dock`: whether the realm's stations let the player's ships dock.
---And what standing contracts and warships call for, and how far finished work raises it.
---@class StandingDefs
local StandingDefs = {
    levels = {
        { name = "Hostile", below = -0.6, tax = 2, dock = false },
        { name = "Unfriendly", below = -0.2, tax = 1.5, dock = true },
        { name = "Neutral", below = 0.2, tax = 1, dock = true },
        { name = "Friendly", below = 0.6, tax = 0.75, dock = true },
        { name = "Allied", below = math.huge, tax = 0.5, dock = true },
    },
    -- The level a contract's kind calls for (security work), and a haul worth this much in fees in all
    -- (valuable cargo).
    contractLevel = { patrol = "Friendly", sweep = "Friendly", escort = "Friendly" },
    valuableHaul = 20000,
    valuableLevel = "Friendly",
    -- The level a realm's shipyards ask for a warship, by its kind (`ShipTrust`); any other ship asks for none.
    shipLevel = {
        Bomber = "Neutral", Corvette = "Neutral", Frigate = "Friendly", Destroyer = "Friendly",
        Cruiser = "Allied", Battleship = "Allied",
    },
    -- Standing a paid contract or bounty raises with its issuer's realm: this much per `gainPer`
    -- credits paid, at most `gainMax` a payment; the realm's liege half as much. A whole contract
    -- finished raises it by at least `jobGain`, however little it paid.
    gainPer = 10000,
    gainStep = 0.01,
    gainMax = 0.05,
    jobGain = 0.01,
    -- Standing for a ship saved from a raider, with its realm; the realm's liege half as much.
    rescueGain = 0.02,
}

---The level a standing reads as.
---@param value number
---@return table level
function StandingDefs.levelOf(value)
    for _, level in ipairs(StandingDefs.levels) do
        if value < level.below then return level end
    end
    return StandingDefs.levels[#StandingDefs.levels]
end

---A level by name, and its place from the bottom.
---@param name string
---@return table|nil level, integer|nil rank
function StandingDefs.named(name)
    for i, level in ipairs(StandingDefs.levels) do
        if level.name == name then return level, i end
    end
end

---Whether a standing reaches a level.
---@param value number
---@param name string
---@return boolean
function StandingDefs.reaches(value, name)
    local _, need = StandingDefs.named(name)
    local _, have = StandingDefs.named(StandingDefs.levelOf(value).name)
    return need == nil or have >= need
end

return StandingDefs
