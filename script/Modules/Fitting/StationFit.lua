---A station's modules: its loadout (`LoadoutDefs.Station`) in the slots of its hull, at work round the clock.
---They say what its reactor feeds, and so what a sensor hears of it (`FittedSignature`); its shield's strength
---and its guns are its spawner's still, so it isn't folded as a ship is (`ShipFit`). A station is given the
---same modules each time it is built, so a save holds none of them.
---Design: doc/script/fitting.md

local FittingComponents = require("Modules.Fitting.Components")
local Loadouts = require("Modules.Fitting.Loadouts")
local ShipPower = require("Modules.Fitting.ShipPower")
local SlotLayout = require("Modules.Fitting.SlotLayout")

local StationFit = {}

-- What a station always has at full work.
local ALWAYS = { "sensor-array", "computer", "comms-relay" }

---The slots of a station's hull (`SlotLayout.ofHull`), with its loadout's modules in them.
---@param mesh Mesh
---@param record table|nil Its generator's result
---@param scale number|nil
---@param seed integer Its hull's, which gives its modules their serial numbers
---@return SlotsComponent
function StationFit.slotsOf(mesh, record, scale, seed)
    local slots = FittingComponents.Slots(SlotLayout.ofHull(mesh, record, scale, "station"))
    Loadouts.fit(slots, "Station", seed)
    local power = ShipPower(slots)
    for _, moduleType in ipairs(ALWAYS) do power:ask(moduleType, 1) end
    power:measure()
    slots:setPower(power)
    return slots
end

return StationFit
