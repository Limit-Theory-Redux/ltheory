local Legends = require("Shared.History.Legends")

-- Design: doc/script/history.md (The player's deeds)

---The legends the running game makes: a fight in the live system that cost ships enough (the ruleset's
---`minLiveShips`) is remembered as a battle of the past is, and the player's own is named after them. They
---follow the history's own legends, so no id changes. A year's fights between the same sides in a system are
---one battle. Plain data in, plain data out.
---@class HistoryLiveLegends
local LiveLegends = {}

---@class LiveFight
---@field system integer
---@field event integer|nil What the chronicle has of it
---@field sides integer[] The history's factions: the one that lost more first; the player's victim alone
---@field lost number[] The live ships each side lost
---@field who string|nil How the player is called, for a fight of theirs
---@field player boolean|nil Whether it is the player's
---@field at number[]|nil Where it was fought: { x, y, z } in the live system

---The battle remembered from this year between the sides of a fight, or nil.
---@param model CivModel
---@param fight LiveFight
---@return CivLegend|nil
local function sameBattle(model, fight)
    for _, legend in ipairs(Legends.at(model, fight.system)) do
        if legend.live and legend.kind == Legends.Kind.Battle and (legend.who ~= nil) == (fight.player == true)
            and math.floor(legend.year) == math.floor(model.year) then
            local a, b = legend.sides[1], legend.sides[2]
            if a == fight.sides[1] and b == fight.sides[2] or (b and a == fight.sides[2] and b == fight.sides[1]) then
                return legend
            end
        end
    end
    return nil
end

---Remembers a fight, when it cost enough or goes on from one remembered this year.
---@param model CivModel
---@param fight LiveFight
---@return CivLegend|nil
function LiveLegends.fought(model, fight)
    if not model.legends then return nil end
    local known = sameBattle(model, fight)
    if known then
        for i, side in ipairs(known.sides) do
            for j, own in ipairs(fight.sides) do
                if own == side then known.lost[i] = known.lost[i] + fight.lost[j] end
            end
        end
        return known
    end
    if fight.lost[1] + (fight.lost[2] or 0) < Legends.setting("minLiveShips") then return nil end
    local loser, winner = fight.sides[1], fight.sides[2]
    local defender = Legends.admiralAt(model, loser, model.year)
    local victor = winner and Legends.admiralAt(model, winner, model.year) or nil
    local legend = {
        kind = Legends.Kind.Battle, system = fight.system, year = model.year, event = fight.event,
        outcome = fight.player and Legends.Outcome.Deed or Legends.Outcome.Battle,
        sides = { loser, winner }, lost = { fight.lost[1], fight.lost[2] }, figures = { defender or victor },
        victor = victor, defender = defender, notable = true, live = true, at = fight.at,
        who = fight.player and (fight.who or Legends.setting("nameless")) or nil,
    }
    Legends.add(model, legend)
    return legend
end

return LiveLegends
