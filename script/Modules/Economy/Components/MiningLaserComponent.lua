local Component = require("Core.ECS.Component")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---A mining laser on a ship: the ship can take mining jobs (`MiningSystem` runs them), and a laser
---fired by hand (`MiningSystem:beginManual`) works by its model's stats (`Config.game.mining.lasers`):
---its reach, the units of ore a second it takes on a vein, and its capacitor, which empties in
---`burnS` seconds of firing and refills in `rechargeS`. Without a model, or with one the config
---doesn't have, it is the first of them.
---@class MiningLaserComponent: Component
---@field model string The model's key in `Config.game.mining.lasers`
---@field count integer How many of them the ship fires at once, for a captain and by hand (an industry ship's several)
---@field supply number The share its capacitor refills at, by the power it gets (`ShipPower`)
---@overload fun(self: MiningLaserComponent, model: string|nil, count: integer|nil): MiningLaserComponent subclass internal
---@overload fun(model: string|nil, count: integer|nil): MiningLaserComponent subclass external
local MiningLaserComponent = Subclass("MiningLaserComponent", Component, function(self, model, count)
    self:setComponentName("EconomyMiningLaser")
    self.model = model or Config.game.mining.lasers[1].model
    self.count = math.max(1, count or 1)
    self.supply = 1
end)

---@return integer
function MiningLaserComponent:getCount()
    return self.count or 1
end

---@param count integer At least one
function MiningLaserComponent:setCount(count)
    self.count = math.max(1, count)
end

---@return number
function MiningLaserComponent:getSupply() return self.supply end

---@param supply number 0 to 1
function MiningLaserComponent:setSupply(supply) self.supply = supply end

---The config's entry of a model: `{ model, name, price, rangeM, rate, burnS, rechargeS }`; nil for
---one it doesn't have.
---@param model string
---@return table|nil
function MiningLaserComponent.modelOf(model)
    for _, entry in ipairs(Config.game.mining.lasers) do
        if entry.model == model then return entry end
    end
    return nil
end

---Its model's stats.
---@return table
function MiningLaserComponent:getStats()
    return MiningLaserComponent.modelOf(self.model) or Config.game.mining.lasers[1]
end

---@return string
function MiningLaserComponent:getModel()
    return self:getStats().model
end

---@param model string A key in `Config.game.mining.lasers`
function MiningLaserComponent:setModel(model)
    self.model = model
end

---@return gameunit
function MiningLaserComponent:getRange()
    return (ScaleConfig:toGameUnits(self:getStats().rangeM, "starSystem"))
end

---@return number units A second, on a vein
function MiningLaserComponent:getRate()
    return self:getStats().rate
end

---@return number seconds Of firing a full capacitor holds
function MiningLaserComponent:getBurnS()
    return self:getStats().burnS
end

---@return number seconds An empty capacitor takes to refill with all the power it asks for
function MiningLaserComponent:getRechargeS()
    return self:getStats().rechargeS
end

return MiningLaserComponent
