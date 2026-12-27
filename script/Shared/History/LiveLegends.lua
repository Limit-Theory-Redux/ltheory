local Legends = require("Shared.History.Legends")

-- Design: doc/script/history.md (The player's deeds)

---The legends the running game makes: a fight in the live system that cost ships enough (the ruleset's
---`minShips`) is remembered as a battle of the past is, and the player's own is named after them. They
---follow the history's own legends, so no id changes. A fight goes on from tick to tick of the live history
---while ships are lost in it, and ends with the first tick without a loss. Plain data in, plain data out.
---@class HistoryLiveLegends
local LiveLegends = {}

---@class LiveFight
---@field system integer
---@field event integer|nil What the chronicle has of it
---@field sides integer[] The history's factions; the player's victim alone
---@field lost number[] The live ships each side lost
---@field who string|nil How the player is called, for a fight of theirs
---@field player boolean|nil Whether it is the player's
---@field at number[]|nil Where it was fought: { x, y, z, weight } in the live system (`mark`)
---@field reach number|nil How far apart ships are lost in one place
---@field legend integer|nil The legend it became (`CivLegend.id`)
---@field on boolean|nil Whether ships were lost in it since the last `endTick`

---Marks where ships were lost: the place most of them were, whoever was lost far from it. Each loss within
---`reach` of the place marked weighs for it, each other one against it, until another place has it.
---@param at number[]|nil The place marked so far: { x, y, z, weight }, changed in place
---@param x number
---@param y number
---@param z number
---@param weight number
---@param reach number
---@return number[] at
function LiveLegends.mark(at, x, y, z, weight, reach)
    if not at then return { x, y, z, weight } end
    local dx, dy, dz = x - at[1], y - at[2], z - at[3]
    if dx * dx + dy * dy + dz * dz <= reach * reach then
        at[4] = at[4] + weight
    elseif weight > at[4] then
        at[1], at[2], at[3], at[4] = x, y, z, weight - at[4]
    else
        at[4] = at[4] - weight
    end
    return at
end

---The fight under way (`model.fights`) that losses between these sides belong to, or nil.
---@param model CivModel
---@param fight { system: integer, sides: integer[], player: boolean|nil }
---@return LiveFight|nil
function LiveLegends.underWay(model, fight)
    for _, known in ipairs(model.fights or {}) do
        if known.system == fight.system and known.player == fight.player and known.sides[1] == fight.sides[1]
            and known.sides[2] == fight.sides[2] then
            return known
        end
    end
    return nil
end

---The legend of a fight that cost enough: the side that lost more first.
---@param model CivModel
---@param fight LiveFight
---@return CivLegend
local function remember(model, fight)
    local loser, winner = 1, fight.sides[2] and 2 or nil
    if winner and fight.lost[2] > fight.lost[1] then loser, winner = 2, 1 end
    local defender = Legends.admiralAt(model, fight.sides[loser], model.year)
    local victor = winner and Legends.admiralAt(model, fight.sides[winner], model.year) or nil
    local legend = {
        kind = Legends.Kind.Battle, system = fight.system, year = model.year, event = fight.event,
        outcome = fight.player and Legends.Outcome.Deed or Legends.Outcome.Battle,
        sides = { fight.sides[loser], fight.sides[winner] }, lost = { fight.lost[loser], fight.lost[winner] },
        figures = { defender or victor }, victor = victor, defender = defender, notable = true, live = true,
        at = fight.at and { fight.at[1], fight.at[2], fight.at[3] },
        who = fight.player and (fight.who or Legends.setting("nameless")) or nil,
    }
    fight.legend = Legends.add(model, legend)
    if fight.event then model.events[fight.event].legend = fight.legend end
    return legend
end

---Adds a tick's losses to the fight they belong to, which becomes a legend once it has cost enough; what it
---costs from then on adds to the legend's losses. The sides come in the same order every time.
---@param model CivModel
---@param fight LiveFight
---@return CivLegend|nil
function LiveLegends.fought(model, fight)
    if not model.legends then return nil end
    model.fights = model.fights or {}
    local known = LiveLegends.underWay(model, fight)
    local legend = known and model.legends[known.legend]
    if legend then
        for i, side in ipairs(legend.sides) do
            for j, own in ipairs(fight.sides) do
                if own == side then legend.lost[i] = legend.lost[i] + fight.lost[j] end
            end
        end
    end
    if known then
        for i in ipairs(known.sides) do known.lost[i] = known.lost[i] + fight.lost[i] end
        known.event, known.who = fight.event or known.event, fight.who or known.who
        local at = fight.at
        if at then known.at = LiveLegends.mark(known.at, at[1], at[2], at[3], at[4] or 1, fight.reach or 0) end
    else
        known = { system = fight.system, sides = { fight.sides[1], fight.sides[2] },
            lost = { fight.lost[1], fight.lost[2] }, event = fight.event, who = fight.who,
            at = fight.at and { fight.at[1], fight.at[2], fight.at[3], fight.at[4] or 1 }, player = fight.player }
        model.fights[#model.fights + 1] = known
    end
    known.on = true
    if legend or known.lost[1] + (known.lost[2] or 0) < Legends.setting("minShips") then return legend end
    return remember(model, known)
end

---Ends a tick of the live history: the fights without a loss in it are over.
---@param model CivModel
function LiveLegends.endTick(model)
    local fights = model.fights or {}
    for i = #fights, 1, -1 do
        if fights[i].on then fights[i].on = nil else table.remove(fights, i) end
    end
end

return LiveLegends
