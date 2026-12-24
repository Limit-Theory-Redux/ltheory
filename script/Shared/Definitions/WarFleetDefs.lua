---What a war fleet of the history is made of in the live game: its worth, in solo hulls (`HullClasses`),
---as ships of each kind. The largest kinds take their share first, as whole ships; fighters are the rest.
---@class WarFleetDefs
local WarFleetDefs = {
    ---@type { kind: string, share: number }[] A kind's most of a fleet's worth
    kinds = {
        { kind = "Battleship", share = 0.25 },
        { kind = "Frigate", share = 0.35 },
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
    local ships, left = {}, worth
    for _, k in ipairs(WarFleetDefs.kinds) do
        local count = math.floor(worth * k.share / weightOf(k.kind))
        if count > 0 then
            ships[#ships + 1] = { kind = k.kind, count = count }
            left = left - count * weightOf(k.kind)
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

---What a fleet that attacks is called: by its largest ship.
---@param ships { kind: string, count: integer }[]
---@return string
function WarFleetDefs.nameOf(ships)
    local first = ships[1] and ships[1].kind
    return first == "Battleship" and "Line" or first == "Frigate" and "Strike" or "Raid"
end

return WarFleetDefs
