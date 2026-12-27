---The size tiers a ship's length puts it in, T1 to T7, and the class of warship each is known by. A tier is a size and
---nothing else: a working ship has one too, and shows its own kind with it ("Tanker, T4"). What a kind's tier is
---follows from the length its hulls are built at (`HullClasses:tierOf`).
---Design: doc/script/ship-generators.md

---@class ShipTierDefinition
---@field name string The class of warship of this size
---@field upTo number|nil The length in metres it ends at; none for the last
---@field sharp boolean|nil A ship of just that length still counts to it, not to the next

---@class ShipTierDefs
local ShipTierDefs = {
    ---@type ShipTierDefinition[] The smallest first
    tiers = {
        { name = "Fighter", upTo = 60 },
        { name = "Corvette", upTo = 150 },
        { name = "Frigate", upTo = 250 },
        { name = "Destroyer", upTo = 500 },
        { name = "Cruiser", upTo = 1000, sharp = true },
        { name = "Battleship", upTo = 3000 },
        { name = "Dreadnought" },
    },
}

---The tier of a ship `length` metres long, by its longest side.
---@param length number
---@return integer tier 1 to 7
function ShipTierDefs.ofLength(length)
    for i, tier in ipairs(ShipTierDefs.tiers) do
        if not tier.upTo or length < tier.upTo or tier.sharp and length == tier.upTo then return i end
    end
    return #ShipTierDefs.tiers
end

---How a tier is written ("T4").
---@param tier integer
---@return string
function ShipTierDefs.label(tier) return "T" .. tier end

return ShipTierDefs
