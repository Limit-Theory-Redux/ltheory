---What the modules in a hull's slots come to together, each by its health (`ShipModule.condition`): a
---module at half its health gives half of what it is built for, and a broken one nothing. So does one that
---doesn't run (switched off, or without power: `ShipPower`), and of a module short of power, what its power
---does is as much less: a shield generator recharges slower and holds as much. Pure: it reads the slots
---and changes nothing; `ShipFit` gives a ship what it returns.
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
---@field on boolean Whether it launches drones and builds lost ones: one of the bays runs
---@field supply number How fast it builds, as a share, by the power it gets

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
---@field maxArmor number What its plates take while they are whole
---@field charge number The one pool its weapons draw on
---@field recharge number A second, with what its heat sinks add
---@field rechargeGain number What its heat sinks add to its capacitors' recharge, as a share of that
---@field cooling number Heat its sinks carry off a second (`ShipHeat`)
---@field hold number Cargo mass its pods hold
---@field sensor { sensitivity: number, resolution: number, heatBand: boolean, power: number }
---@field scanTime number
---@field comms number How far it reaches by radio, m: the best relay that runs, or the hull's own transmitter
---@field droneBay FittedDroneBay|nil Nil without a bay that holds a drone
---@field lasers integer Mining lasers that work
---@field laserModel string|nil The first one's model
---@field laserSupply number How fast they recharge, as a share, by the power they get
---@field repair number|nil Health its repair modules restore a second, by the power they get; nil while none runs

-- Stats that add up over the modules: module type -> its stat -> the fold's.
local SUMS = {
    ["shield-generator"] = { maxShield = "maxShield", regen = "shieldRegen" },
    ["armor-plating"] = { armor = "maxArmor" },
    capacitor = { capacity = "charge", recharge = "recharge" },
    ["heat-sink"] = { cooling = "cooling", rechargeGain = "rechargeGain" },
    ["cargo-pod"] = { capacity = "hold" },
}

-- The stats of `SUMS` that a module gives by the power it gets, by the fold's name.
local BY_POWER = { shieldRegen = true, recharge = true }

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
    local stats = { mass = 0, boost = 0, lasers = 0, laserSupply = 1, scanTime = BareHull.scanTime,
        comms = BareHull.comms }
    for _, names in pairs(SUMS) do
        for _, name in pairs(names) do stats[name] = 0 end
    end
    for _, mean in pairs(MEANS) do
        for _, name in pairs(mean.stats) do stats[name] = 0 end
    end
    return stats
end

---@class WorkingModule A module as the fold counts it
---@field module ShipModule
---@field condition number Its health, 0 to 1
---@field supply number The share it gets of the power it asks for

---The dials of the array that hears the faintest signals, each no worse than a bare hull's.
---@param arrays WorkingModule[]
---@return table
local function sensorOf(arrays)
    local best, bare = nil, BareHull.sensor
    for _, array in ipairs(arrays) do
        local sensitivity = array.module.stats.sensitivity * array.condition
        if not best or sensitivity > best.sensitivity then
            local stats = array.module.stats
            best = { sensitivity = sensitivity, resolution = stats.resolution / array.condition,
                heatBand = stats.heatBand, power = stats.power * array.condition * array.supply }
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

---The bays as one: the first one's drones and timing, room for what they all still hold. Bays that don't
---run keep their drones.
---@param bays { module: ShipModule, health: number, runs: boolean, supply: number }[] The unbroken ones
---@return FittedDroneBay|nil
local function droneBayOf(bays)
    local capacity, on = 0, false
    for _, bay in ipairs(bays) do
        capacity = capacity + math.floor(bay.module.stats.capacity * bay.health)
        on = on or bay.runs
    end
    if capacity < 1 then return nil end
    local stats = bays[1].module.stats
    return { kind = stats.drones, capacity = capacity, rangeM = stats.rangeM, launchS = stats.launchS,
        quietS = stats.quietS, rebuildS = stats.rebuildS, on = on, supply = bays[1].supply }
end

---Adds a working module's stats that add up or average.
---@param stats table
---@param work WorkingModule
---@param slotCount table<string, integer> How many slots there are of each type
local function add(stats, work, slotCount)
    local module = work.module
    for from, to in pairs(SUMS[module.type] or {}) do
        stats[to] = stats[to] + module.stats[from] * work.condition * (BY_POWER[to] and work.supply or 1)
    end
    local mean = MEANS[module.type]
    if not mean then return end
    local share = work.condition * work.supply / slotCount[mean.slot]
    for from, to in pairs(mean.stats) do stats[to] = stats[to] + module.stats[from] * share end
    -- What boost adds is a share of the thrust: summed as thrust here, and divided by it in the end.
    if module.type == "engine" then stats.boost = stats.boost + module.stats.boost * module.stats.thrust * share end
end

---Adds a working module whose stats neither add up nor average: the best or the first of its type counts.
---@param stats table
---@param work WorkingModule
---@param arrays WorkingModule[] The sensor arrays so far
local function addOther(stats, work, arrays)
    local module = work.module
    if module.type == "sensor-array" then
        arrays[#arrays + 1] = work
    elseif module.type == "computer" then
        stats.scanTime = math.min(stats.scanTime, module.stats.scanTime / (work.condition * work.supply))
    elseif module.type == "comms-relay" then
        stats.comms = math.max(stats.comms, module.stats.range * work.condition)
    elseif module.type == "mining-laser" then
        stats.lasers, stats.laserModel = stats.lasers + 1, stats.laserModel or module.stats.model
        stats.laserSupply = work.supply
    elseif module.type == "repair-module" then
        stats.repair = (stats.repair or 0) + module.stats.rate * work.condition * work.supply
    end
end

---Whether a module runs, and the share it gets of the power it asks for. Without power of their own
---(`SlotsComponent:getPower`), every module runs on all it asks for.
---@param power ShipPower|nil
---@param slot HullSlot
---@param module ShipModule
---@return boolean runs, number supply
local function poweredBy(power, slot, module)
    if not power then return true, 1 end
    return power:runs(slot.id), power:supplyOf(module.type)
end

---@param slots SlotsComponent
---@return FittedStats
function StatFold.of(slots)
    local stats, slotCount, power = empty(), {}, slots:getPower()
    local arrays, bays = {}, {}
    for _, slot in ipairs(slots:getSlots()) do slotCount[slot.type] = (slotCount[slot.type] or 0) + 1 end
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        local health = module and ShipModule.condition(module) or 0
        if module then stats.mass = stats.mass + module.mass end
        if module and health > 0 then
            local runs, supply = poweredBy(power, slot, module)
            if module.type == "drone-bay" then
                bays[#bays + 1] = { module = module, health = health, runs = runs, supply = supply }
            elseif runs then
                local work = { module = module, condition = health, supply = supply }
                add(stats, work, slotCount)
                addOther(stats, work, arrays)
            end
        end
    end
    stats.boost = stats.thrust > 0 and stats.boost / stats.thrust or 0
    -- A share of what the capacitors regain, so a sink does nothing for one that is broken, off or starved.
    stats.recharge = stats.recharge * (1 + stats.rechargeGain)
    stats.sensor, stats.droneBay = sensorOf(arrays), droneBayOf(bays)
    return stats
end

return StatFold
