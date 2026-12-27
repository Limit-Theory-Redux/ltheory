---How a ship's modules wear and mend: what a hit on the hull does to them (`ModuleDamage`), and how fast they
---mend in a dock (`ModuleHealthSystem`). Every figure here is a starting value, to tune.
---Design: doc/script/fitting.md

---@class ModuleDamageDefinition
---@field share number The share of its modules a ship has lost with the whole of its hull. A hit takes it from the
---one module it strikes, as a share of that one's own health, so it does as much to ships of every size.
---@field sizeWeights table<string, number> How likely a module of a size is hit, against the others, by what
---strikes the ship nowhere in particular (a star's heat, a fight away from the camera)
---@field foldS number Seconds from a hit until the ship has what its worn modules come to: a beam hits every
---step. A module that breaks counts at the next step.
---@field mendPerS number The share of its whole health a docked ship's module gets back a second
---@field mendEveryS number Seconds between two rounds of mending

---@type ModuleDamageDefinition
local ModuleDamageDefs = {
    share = 0.5,
    sizeWeights = { sm = 1, m = 2, l = 4, xl = 8 },
    foldS = 0.25,

    mendPerS = 0.01,
    mendEveryS = 1,
}

return ModuleDamageDefs
