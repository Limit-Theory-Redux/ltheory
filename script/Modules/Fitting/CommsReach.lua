---How far a ship reaches by radio: as far as its best comms relay that runs and isn't broken, by its health, and
---never less than the transmitter every hull has (`BareHullDefs`). A call for help carries as far as the caller
---reaches (`SelfDefenceSystem`); two ships share what they hear while each reaches the other (`FleetContacts`).
---Design: doc/script/fitting.md

local BareHull = require("Shared.Definitions.BareHullDefs")
local FittingComponents = require("Modules.Fitting.Components")
local ShipPower = require("Modules.Fitting.ShipPower")

local CommsReach = {}

-- What each ship's relays are in use for now, by its power.
---@type table<ShipPower, table<string, boolean>>
local uses = setmetatable({}, { __mode = "k" })

---@param ship Entity
---@return number metres
function CommsReach.of(ship)
    local slots = ship:get(FittingComponents.Slots)
    local stats = slots and slots:getStats()
    return stats and stats.comms or BareHull.comms
end

---How far apart two ships can be and still reach each other: as far as the one that reaches less.
---@param a Entity
---@param b Entity
---@return number metres
function CommsReach.between(a, b)
    return math.min(CommsReach.of(a), CommsReach.of(b))
end

---Starts or ends a use of a ship's relays, which work at full power while they are in any.
---@param ship Entity
---@param what string The use: "help" or "fleet"
---@param on boolean
function CommsReach.use(ship, what, on)
    local power = ShipPower.of(ship)
    if not power then return end
    local mine = uses[power] or {}
    uses[power] = mine
    mine[what] = on or nil
    power:ask("comms-relay", next(mine) and 1 or 0)
end

return CommsReach
