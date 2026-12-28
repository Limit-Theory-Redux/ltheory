---What a hull can do without a working module for it: enough to limp home on. A ship has the better of
---this and what its modules give (`StatFold`), so a module replaces its part of this rather than adding
---to it. Every figure here is a starting value, to tune.
---Design: doc/script/fitting.md

---@class BareHullDefinition
---@field thrust number The share of the thrust it is built with, forward and aside, without engines or thrusters
---@field turn number The share of the torque it is built with, without thrusters
---@field sensor { sensitivity: number, resolution: number, heatBand: boolean, power: number } What it
---makes out by eye, without a sensor array (`SensorDials`)
---@field scanTime number Seconds to read one tier of a contact without a computer
---@field comms number How far the transmitter every hull has reaches without a comms relay, m

---@type BareHullDefinition
local BareHull = {
    thrust = 0.1,
    turn = 0.2,
    sensor = { sensitivity = 0.05, resolution = 1, heatBand = false, power = 20 },
    scanTime = 6,
    comms = 10000,
}

return BareHull
