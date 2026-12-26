---What the modules in a hull's slots come to together, each by its health (`ShipModule.condition`): a
---module at half its health gives half of what it is built for, and a broken one nothing. Pure: it
---reads the slots and changes nothing; `ShipFit` gives a ship what it returns.
---Design: doc/script/fitting.md

local BareHull = require("Shared.Definitions.BareHullDefs")
local ShipModule = require("Modules.Fitting.ShipModule")

local StatFold = {}

---@class FittedDroneBay
---@field kind string A `DroneKindDefs` key
---@field capacity integer
---@field rangeM number
---@field launchS number
---@field quietS number
---@field rebuildS number

---@class FittedStats
---@field mass number kg of its modules, whatever their health
---@field thrust number N: forward, what an engine in every engine slot gives
---@field boost number The thrust full boost adds, as a share of `thrust`
---@field reverse number N, from the thrusters, as are the next five
---@field strafe number N
---@field lift number N
---@field pitch number Torque, in flight profile torque units
---@field yaw number
---@field roll number
---@field maxShield number
---@field shieldRegen number A second
---@field charge number The one pool its weapons draw on
---@field recharge number A second
---@field hold number Cargo mass its pods hold
---@field sensor { sensitivity: number, resolution: number, heatBand: boolean, power: number }
---@field scanTime number
---@field droneBay FittedDroneBay|nil Nil without a bay that holds a drone
---@field lasers integer Mining lasers that work
---@field laserModel string|nil The first one's model

-- Stats that add up over the modules: module type -> its stat -> the fold's.
local SUMS = {
    ["shield-generator"] = { maxShield = "maxShield", regen = "shieldRegen" },
    capacitor = { capacity = "charge", recharge = "recharge" },
    ["cargo-pod"] = { capacity = "hold" },
}

-- Stats averaged over the slots of a type, an empty one giving nothing: a hull flies on all its nozzles
-- together, so what it can do is an engine's thrust however many nozzles its design has.
local MEANS = {
    engine = { slot = "engine", stats = { thrust = "thrust" } },
    ["maneuvering-thrusters"] = { slot = "maneuvering", stats = {
        reverse = "reverse", strafe = "strafe", lift = "lift", pitch = "pitch", yaw = "yaw", roll = "roll",
    } },
}

---@return table
local function empty()
    local stats = { mass = 0, boost = 0, lasers = 0, scanTime = BareHull.scanTime }
    for _, names in pairs(SUMS) do
        for _, name in pairs(names) do stats[name] = 0 end
    end
    for _, mean in pairs(MEANS) do
        for _, name in pairs(mean.stats) do stats[name] = 0 end
    end
    return stats
end

---The dials of the array that hears the faintest signals, each no worse than a bare hull's.
---@param arrays { module: ShipModule, condition: number }[] The working ones
---@return table
local function sensorOf(arrays)
    local best, bare = nil, BareHull.sensor
    for _, array in ipairs(arrays) do
        local sensitivity = array.module.stats.sensitivity * array.condition
        if not best or sensitivity > best.sensitivity then
            local stats = array.module.stats
            best = { sensitivity = sensitivity, resolution = stats.resolution / array.condition,
                heatBand = stats.heatBand, power = stats.power * array.condition }
        end
    end
    if not best then
        return { sensitivity = bare.sensitivity, resolution = bare.resolution, heatBand = bare.heatBand,
            power = bare.power }
    end
    best.sensitivity = math.max(best.sensitivity, bare.sensitivity)
    best.resolution = math.min(best.resolution, bare.resolution)
    best.power = math.max(best.power, bare.power)
    return best
end

---The bays as one: the first one's drones and timing, room for what they all still hold.
---@param bays { module: ShipModule, condition: number }[] The working ones
---@return FittedDroneBay|nil
local function droneBayOf(bays)
    local capacity = 0
    for _, bay in ipairs(bays) do capacity = capacity + math.floor(bay.module.stats.capacity * bay.condition) end
    if capacity < 1 then return nil end
    local stats = bays[1].module.stats
    return { kind = stats.drones, capacity = capacity, rangeM = stats.rangeM, launchS = stats.launchS,
        quietS = stats.quietS, rebuildS = stats.rebuildS }
end

---Adds a working module's stats that add up or average.
---@param stats table
---@param module ShipModule
---@param condition number
---@param slotCount table<string, integer> How many slots there are of each type
local function add(stats, module, condition, slotCount)
    for from, to in pairs(SUMS[module.type] or {}) do
        stats[to] = stats[to] + module.stats[from] * condition
    end
    local mean = MEANS[module.type]
    if not mean then return end
    local share = condition / slotCount[mean.slot]
    for from, to in pairs(mean.stats) do stats[to] = stats[to] + module.stats[from] * share end
    -- What boost adds is a share of the thrust: summed as thrust here, and divided by it in the end.
    if module.type == "engine" then stats.boost = stats.boost + module.stats.boost * module.stats.thrust * share end
end

---Adds a working module whose stats neither add up nor average: the best or the first of its type counts.
---@param stats table
---@param module ShipModule
---@param condition number
---@param working table<string, { module: ShipModule, condition: number }[]> By module type
local function addOther(stats, module, condition, working)
    local list = working[module.type]
    if list then
        list[#list + 1] = { module = module, condition = condition }
    elseif module.type == "computer" then
        stats.scanTime = math.min(stats.scanTime, module.stats.scanTime / condition)
    elseif module.type == "mining-laser" then
        stats.lasers, stats.laserModel = stats.lasers + 1, stats.laserModel or module.stats.model
    end
end

---@param slots SlotsComponent
---@return FittedStats
function StatFold.of(slots)
    local stats, slotCount = empty(), {}
    local working = { ["sensor-array"] = {}, ["drone-bay"] = {} }
    for _, slot in ipairs(slots:getSlots()) do slotCount[slot.type] = (slotCount[slot.type] or 0) + 1 end
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        local condition = module and ShipModule.condition(module) or 0
        if module then stats.mass = stats.mass + module.mass end
        if module and condition > 0 then
            add(stats, module, condition, slotCount)
            addOther(stats, module, condition, working)
        end
    end
    stats.boost = stats.thrust > 0 and stats.boost / stats.thrust or 0
    stats.sensor, stats.droneBay = sensorOf(working["sensor-array"]), droneBayOf(working["drone-bay"])
    return stats
end

return StatFold
