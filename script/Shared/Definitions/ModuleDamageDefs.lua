---How a ship's modules wear and mend: what a hit on the hull does to them (`ModuleDamage`), how fast they mend in a
---dock (`ModuleHealthSystem`), and what a repair module mends in flight (`RepairSystem`; how fast is its design's).
---Every figure here is a starting value, to tune.
---Design: doc/script/fitting.md

---@class RepairDefinition
---@field order string[] The module types (`ModuleTypeDefs`) in the order they are mended in; the rest come after them
---@field firstTo number The share of its health each module gets back before any is made whole
---@field rangeM number How far a ship's repair modules reach to its owner's other ships, hull to hull
---@field everyS number Seconds between two turns of a ship's repair modules
---@field foldShare number How much of a module's health they give a ship's modules, as a share, before the ship is
---folded again. One that works again or is mended as far as it should be counts at once.

---@class ModuleDamageDefinition
---@field share number The share of its modules a ship has lost with the whole of its hull. A hit takes it from the
---one module it strikes, as a share of that one's own health, so it does as much to ships of every size.
---@field sizeWeights table<string, number> How likely a module of a size is hit, against the others, by what
---strikes the ship nowhere in particular (a star's heat, a fight away from the camera)
---@field foldS number Seconds from a hit until the ship has what its worn modules come to: a beam hits every
---step. A module that breaks counts at the next step.
---@field mendPerS number The share of its whole health a docked ship's module gets back a second
---@field mendEveryS number Seconds between two rounds of mending
---@field repair RepairDefinition

---@type ModuleDamageDefinition
local ModuleDamageDefs = {
    share = 0.5,
    sizeWeights = { sm = 1, m = 2, l = 4, xl = 8 },
    foldS = 0.25,

    mendPerS = 0.01,
    mendEveryS = 1,

    repair = {
        -- Itself first, as it mends as fast as it is whole. Then what keeps the ship alive, what it flies by, and what
        -- it fights and sees by.
        order = { "repair-module", "reactor", "shield-generator", "engine", "maneuvering-thrusters", "capacitor",
            "sensor-array", "computer" },
        firstTo = 0.5,
        rangeM = 5000,
        everyS = 1,
        foldShare = 0.05,
    },
}

return ModuleDamageDefs
