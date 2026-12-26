---The wings a realm sends after an offender it hunts (`HunterSystem`, doc/script/law.md), by how many
---it has sent: a pair of fighters first, then a frigate with a corvette, and every `heavyEvery`th wave a
---heavier one. Each ship is worth `worth` credits to the realm: once its losses pass the bounty it
---hunts for, it gives up.

---@class HunterWaveShips
---@field kind string A `ShipKindDefs` key
---@field count integer

---@class HunterWaveDefinition
---@field name string
---@field ships HunterWaveShips[] The leading kind first

local HunterWaveDefs = {
    Pair = { name = "Pair", ships = { { kind = "Fighter", count = 2 } } },
    Wing = { name = "Wing", ships = { { kind = "Frigate", count = 1 }, { kind = "Corvette", count = 1 } } },
    Heavy = { name = "Heavy", ships = { { kind = "Frigate", count = 2 }, { kind = "Corvette", count = 1 },
        { kind = "Fighter", count = 1 } } },
    heavyEvery = 3,
    -- What a hunter costs its realm when it is lost, by kind.
    worth = { Fighter = 6000, Bomber = 9000, Corvette = 14000, Frigate = 25000, Destroyer = 45000, Cruiser = 65000,
        Battleship = 90000, Dreadnought = 225000 },
}

---The wave a realm sends as its `n`th.
---@param n integer
---@return HunterWaveDefinition
function HunterWaveDefs.forWave(n)
    if n % HunterWaveDefs.heavyEvery == 0 then return HunterWaveDefs.Heavy end
    return n == 1 and HunterWaveDefs.Pair or HunterWaveDefs.Wing
end

---What a lost hunter of `kind` costs its realm.
---@param kind string|nil
---@return number
function HunterWaveDefs.worthOf(kind)
    return HunterWaveDefs.worth[kind or ""] or HunterWaveDefs.worth.Fighter
end

return HunterWaveDefs
