local Atlas = require("Modules.Discovery.Managers.Atlas")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")

-- Design: doc/script/intel.md

---How a piece of intel reads on the player's screens.
---@class IntelText
local IntelText = {}

---How long ago something happened, by its largest unit.
---@param at number (`MarketplaceSystem:now()`)
---@return string
function IntelText.age(at)
    local minutes = math.floor(math.max(0, MarketplaceSystem:now() - at) / 60)
    if minutes < 1 then return "just now" end
    if minutes < 60 then return string.format("%d min ago", minutes) end
    if minutes < 48 * 60 then return string.format("%d h ago", math.floor(minutes / 60)) end
    return string.format("%d days ago", math.floor(minutes / (24 * 60)))
end

---What a piece is about.
---@param piece IntelPiece
---@return string
function IntelText.title(piece)
    if piece.what == "loss" then return "The loss of " .. piece.name end
    if piece.what == "fleet" then return string.format("%s fleet, %d warships", piece.name, piece.ships) end
    if piece.what == "battle" then return "Battle of " .. piece.name end
    return string.format("%s, a station of %s", piece.name, piece.faction)
end

---How it was learned and what it tells: whose ship and nothing more while it is encrypted.
---@param piece IntelPiece
---@return string
function IntelText.detail(piece)
    local parts = {}
    local function add(format, value)
        if value then parts[#parts + 1] = string.format(format, value) end
    end
    if piece.how == "box" then add("%s", piece.locked and "Encrypted black box" or "Black box") end
    if piece.what == "loss" then add("%s", piece.faction) end
    if piece.what == "battle" then add("%d warships", piece.ships) end
    if piece.locked then
        add("%s", IntelText.age(piece.at))
        return table.concat(parts, "  ·  ")
    end
    if piece.story then
        add("%s", piece.story)
    else
        add("%s", piece.job)
        local killer = piece.otherName and piece.other and string.format("%s (%s)", piece.otherName, piece.other)
        add("killed by %s", killer or piece.otherName or piece.what == "loss" and piece.other or nil)
    end
    if piece.system ~= Atlas.here then add("%s", "in another system") else add("near %s", piece.place) end
    -- An entry of the history's gives its year itself.
    if not piece.story then add("%s", IntelText.age(piece.at)) end
    return table.concat(parts, "  ·  ")
end

return IntelText
