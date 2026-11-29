local ShipBasic   = require('Shared.Generation.Meshes.ShipBasic')
local ShipCapital = require('Shared.Generation.Meshes.ShipCapital')
local ShipFighter = require('Shared.Generation.Meshes.ShipFighter')

local Ship        = {}

-- TODO : These function names are confusing as hell. require('Gen.ShipFighter') ~= Gen.ShipFighter

function Ship.ShipFighter(seed, hull, res)
    Log.Debug("@@@ Ship.ShipFighter:(create) - hull = %s, res = %s", hull, res)
    local rng = RNG.Create(seed)

    -- The draw is kept so a seed's hull stays the same; both of its outcomes build the standard
    -- fighter (`ShipFighter.Surreal` is not in the rotation).
    local _ = rng:choose({ 1, 2 })
    Profiler.Begin('Gen.ShipFighter.Standard')
    local result = ShipFighter.Standard(rng, hull)
    Profiler.End()
    return result
end

function Ship.ShipCapital(seed, hull, res)
    Log.Debug("@@@ Ship.ShipCapital:(create) - hull = %s, res = %s", hull, res)
    local rng = RNG.Create(seed)
    Profiler.Begin('Gen.ShipCapital')
    local result = ShipCapital.Sausage(rng, hull)
    Profiler.End()
    return result
end

function Ship.ShipBasic(seed, hull, res)
    Log.Debug("@@@ Ship.ShipBasic:(create) - hull = %s, res = %s", hull, res)
    local rng = RNG.Create(seed)
    Profiler.Begin('Gen.ShipBasic')
    local result = ShipBasic.Tube(rng, hull)
    Profiler.End()
    return result
end

return Ship
