---What a war fleet of the history is made of in the live game: its worth, in solo hulls (`HullClasses`),
---as ships of each kind. The largest kinds take their share first, as whole ships, and what a share is short of a
---whole ship goes to the next smaller warship (`passes`); fighters are the rest.
---@class WarFleetDefs
local WarFleetDefs = {
    ---@type { kind: string, share: number, passes: boolean|nil }[] A kind's share of a fleet's worth
    kinds = {
        { kind = "Battleship", share = 0.2, passes = true },
        { kind = "Cruiser", share = 0.15, passes = true },
        { kind = "Destroyer", share = 0.15, passes = true },
        { kind = "Frigate", share = 0.2, passes = true },
        { kind = "Corvette", share = 0.1 },
        { kind = "Bomber", share = 0.1 },
    },
    rest = "Fighter",
}

---@param kind string
---@return integer
local function weightOf(kind)
    return require("Shared.Economy.HullClasses"):weightOf(kind)
end

---The ships a fleet worth so many solo hulls is made of, the largest first.
---@param worth number
---@return { kind: string, count: integer }[]
function WarFleetDefs.compose(worth)
    local ships, left, passed = {}, worth, 0
    for _, k in ipairs(WarFleetDefs.kinds) do
        local share, weight = worth * k.share + passed, weightOf(k.kind)
        -- (A hair over, for a share that is a whole ship but for its rounding.)
        local count = math.floor(share / weight + 1e-9)
        passed = k.passes and share - count * weight or 0
        if count > 0 then
            ships[#ships + 1] = { kind = k.kind, count = count }
            left = left - count * weight
        end
    end
    local rest = math.floor(left / weightOf(WarFleetDefs.rest) + 0.5)
    if rest > 0 then ships[#ships + 1] = { kind = WarFleetDefs.rest, count = rest } end
    return ships
end

---What ships are worth together, in solo hulls.
---@param ships { kind: string, count: integer }[]
---@return integer
function WarFleetDefs.worthOf(ships)
    local worth = 0
    for _, s in ipairs(ships) do worth = worth + s.count * weightOf(s.kind) end
    return worth
end

-- What a fleet is called by its largest ship; one led by a smaller kind is a raid.
local NAMES = { Battleship = "Line", Cruiser = "Strike", Destroyer = "Strike", Frigate = "Strike" }

---What a fleet that attacks is called: by its largest ship.
---@param ships { kind: string, count: integer }[]
---@return string
function WarFleetDefs.nameOf(ships)
    return NAMES[ships[1] and ships[1].kind or ""] or "Raid"
end

return WarFleetDefs
