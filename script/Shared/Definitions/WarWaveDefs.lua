---The strike wings a faction sends through a war front's gate (`WarFrontSystem`), by how many it has
---sent: raids of fighters first, then strikes led by a frigate, and every `lineEvery`th wave a line
---group led by a battleship (`BattleGroupDefs`' Line).

---@class WarWaveShips
---@field kind string A `ShipKindDefs` key
---@field count integer

---@class WarWaveDefinition
---@field name string
---@field ships WarWaveShips[] The leading kind first

local WarWaveDefs = {
    Raid = { name = "Raid", ships = { { kind = "Fighter", count = 3 } } },
    Strike = { name = "Strike", ships = { { kind = "Frigate", count = 1 }, { kind = "Fighter", count = 3 } } },
    Line = { name = "Line", ships = { { kind = "Battleship", count = 1 }, { kind = "Frigate", count = 2 }, { kind = "Fighter", count = 4 } } },
    lineEvery = 4,
}

---The wave a front sends as its `n`th.
---@param n integer
---@return WarWaveDefinition
function WarWaveDefs.forWave(n)
    if n % WarWaveDefs.lineEvery == 0 then return WarWaveDefs.Line end
    return n == 1 and WarWaveDefs.Raid or WarWaveDefs.Strike
end

return WarWaveDefs
