local LiveLegends = require("Shared.History.LiveLegends")

-- Design: doc/script/history.md (The player's deeds)

---The fights round the player, and which of them the player took part in: ships lost near them within a while
---of each other are one fight, counted by whose they were, and it is theirs once they struck or were struck in it.
---Plain data in, plain data out; the state is saved as it is.
---@class HistoryPlayerFights
local PlayerFights = {}

---@class PlayerFightSide
---@field key integer|string A faction of the history, "raiders", "own" (the player's) or "others"
---@field lost integer Ships it lost

---@class PlayerFight
---@field id integer
---@field system integer
---@field sides PlayerFightSide[]
---@field lost integer All of them together
---@field kills integer The ships the player destroyed
---@field joined boolean|nil Whether the player took part
---@field crime boolean|nil Whether a crime of theirs was seen in it
---@field on number When a ship was last lost or the player last struck
---@field at number[]|nil Where most were lost (`LiveLegends.mark`)
---@field told integer|nil The ships lost when the history last heard of it

---@class PlayerFightState
---@field fight PlayerFight|nil
---@field lastId integer

---@return PlayerFightState
function PlayerFights.state() return { lastId = 0 } end

---The fight under way in `system`, or a new one.
---@param state PlayerFightState
---@param system integer
---@param now number
---@param gap number Seconds after which another fight begins
---@return PlayerFight fight
---@return PlayerFight|nil over The one that was under way until now
local function current(state, system, now, gap)
    local fight = state.fight
    if fight and fight.system == system and now - fight.on <= gap then
        fight.on = now
        return fight, nil
    end
    state.lastId = state.lastId + 1
    state.fight = { id = state.lastId, system = system, sides = {}, lost = 0, kills = 0, on = now }
    return state.fight, fight
end

---The player hit someone or was hit.
---@param state PlayerFightState
---@param system integer
---@param now number
---@param gap number
---@return PlayerFight|nil over
function PlayerFights.struck(state, system, now, gap)
    local fight, over = current(state, system, now, gap)
    fight.joined = true
    return over
end

---@class PlayerFightLoss
---@field key integer|string As `PlayerFightSide.key`
---@field byPlayer boolean|nil
---@field x number|nil
---@field y number|nil
---@field z number|nil

---A ship was lost near the player.
---@param state PlayerFightState
---@param system integer
---@param loss PlayerFightLoss
---@param now number
---@param gap number
---@param reach number How far apart ships are lost in one place
---@return PlayerFight|nil over
function PlayerFights.lost(state, system, loss, now, gap, reach)
    local fight, over = current(state, system, now, gap)
    local side = nil
    for _, known in ipairs(fight.sides) do
        if known.key == loss.key then side = known end
    end
    if not side then
        side = { key = loss.key, lost = 0 }
        fight.sides[#fight.sides + 1] = side
    end
    side.lost, fight.lost = side.lost + 1, fight.lost + 1
    if loss.byPlayer then fight.joined, fight.kills = true, fight.kills + 1 end
    if loss.x then fight.at = LiveLegends.mark(fight.at, loss.x, loss.y, loss.z, 1, reach) end
    return over
end

---What the history is told of a fight now: a copy, or nil when it is none of the player's or nothing changed.
---@param fight PlayerFight|nil
---@return PlayerDeed|nil
function PlayerFights.telling(fight)
    if not fight or not fight.joined or fight.lost == 0 or fight.told == fight.lost then return nil end
    fight.told = fight.lost
    local sides = {}
    for i, side in ipairs(fight.sides) do sides[i] = { key = side.key, lost = side.lost } end
    return { kind = "fight", id = fight.id, system = fight.system, sides = sides, lost = fight.lost,
        kills = fight.kills, crime = fight.crime, at = fight.at and { fight.at[1], fight.at[2], fight.at[3] } }
end

return PlayerFights
