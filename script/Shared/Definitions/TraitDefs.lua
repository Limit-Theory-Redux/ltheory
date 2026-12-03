---The traits a person is born with, each a value from 0 to 1 drawn round its `mean` (most people near
---it, a few far off). Decisions read them: a captain's in battle (`CombatTacticsSystem`: aggressive
---ones press the attack and stay longer, cautious ones jink sooner and break off earlier, undisciplined
---wingmen leave their slot). Traits are data: a new one is an entry here.

---@class TraitDefinition
---@field id string
---@field mean number
---@field spread number How far from the mean most values fall

---@type table<string, TraitDefinition>
local Traits = {
    aggression = { id = "aggression", mean = 0.5, spread = 0.25 },
    caution = { id = "caution", mean = 0.5, spread = 0.25 },
    discipline = { id = "discipline", mean = 0.6, spread = 0.25 },
}

---@class TraitDefs
local TraitDefs = { traits = Traits }

---A person's traits, drawn from `rng`: each the mean plus the spread times the sum of two uniform
---draws (a bell round the mean), kept between 0 and 1.
---@param rng RNG
---@return table<string, number>
function TraitDefs.draw(rng)
    local ids = {}
    for id in pairs(Traits) do ids[#ids + 1] = id end
    table.sort(ids)
    local values = {}
    for _, id in ipairs(ids) do
        local trait = Traits[id]
        local bell = (rng:getUniform() + rng:getUniform()) - 1
        values[id] = math.max(0, math.min(1, trait.mean + bell * trait.spread * 2))
    end
    return values
end

return TraitDefs
