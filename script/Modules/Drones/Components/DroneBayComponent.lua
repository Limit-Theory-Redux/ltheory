local Component = require("Core.ECS.Component")

---A carrier's drone bay: the drones it has aboard and out, and how it launches them. `DroneSystem`
---runs it: it launches its drones one at a time at hostiles within `rangeM` of the carrier, takes
---them back when none has been near for `quietS`, and builds a new drone for each one lost, one every
---`rebuildS`.
---@class DroneBayComponent: Component
---@field kind string A `DroneKindDefs` key
---@field capacity integer The drones it holds
---@field aboard integer The drones in it now
---@field out integer[] Entity ids of its drones in flight
---@field rangeM number Hostiles nearer than this to the carrier (metres) are engaged
---@field launchS number Seconds between two launches
---@field quietS number Seconds without hostiles before it recalls its drones
---@field rebuildS number Seconds to build a drone lost
---@field targets integer[] Entity ids of the hostiles it engages, nearest first
---@field nextThinkAt number
---@field nextLaunchAt number
---@field quietSince number|nil
---@field rebuildAt number|nil
---@field building boolean Whether it builds a lost drone
---@field still boolean|nil Its drones stay aboard, whoever is near
---@field launched integer Drones launched, ever (each one's slot and name)
---@field on boolean Whether it launches drones and builds lost ones
---@field supply number How fast it builds, as a share, by the power it gets
---@overload fun(self: DroneBayComponent, spec: table): DroneBayComponent subclass internal
---@overload fun(spec: table): DroneBayComponent subclass external
local DroneBayComponent = Subclass("DroneBayComponent", Component, function(self, spec)
    self:setComponentName("DroneBay")
    self.kind = spec.kind or "Strike"
    self.capacity = spec.capacity or 4
    self.aboard = spec.aboard or self.capacity
    self.out = {}
    self.rangeM = spec.rangeM or 30000
    self.launchS = spec.launchS or 1.2
    self.quietS = spec.quietS or 10
    self.rebuildS = spec.rebuildS or 45
    self.targets = {}
    self.nextThinkAt = 0
    self.nextLaunchAt = 0
    self.quietSince = nil
    self.rebuildAt = nil
    self.building = false
    self.launched = 0
    self.on, self.supply = spec.on ~= false, spec.supply or 1
end)

---Makes it the bay of `spec` (as it is made with; nil for no bay left), with the drones it has: the ones
---in flight, and those aboard that still have room. Room for more is filled as lost drones are, one by one.
---@param spec table|nil
function DroneBayComponent:resize(spec)
    self.capacity = spec and spec.capacity or 0
    self.aboard = math.max(0, math.min(self.aboard, self.capacity - #self.out))
    if not spec then return end
    self.kind, self.rangeM, self.launchS = spec.kind, spec.rangeM, spec.launchS
    self.quietS, self.rebuildS = spec.quietS, spec.rebuildS
    self.on, self.supply = spec.on ~= false, spec.supply or 1
end

---Puts every drone it has room for aboard, but those in flight.
function DroneBayComponent:refill()
    self.aboard = math.max(0, self.capacity - #self.out)
end

---@return integer aboard, integer out
function DroneBayComponent:count()
    return self.aboard, #self.out
end

return DroneBayComponent
