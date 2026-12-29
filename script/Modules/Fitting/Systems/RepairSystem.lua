local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Constructs = require("Modules.Constructs.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local CoreComponents = require("Modules.Core.Components")
local Docking = require("Modules.Docking.Components")
local Economy = require("Modules.Economy.Components")
local Fitting = require("Modules.Fitting.Components")
local ShipFit = require("Modules.Fitting.ShipFit")
local ShipPower = require("Modules.Fitting.ShipPower")
local Defs = require("Shared.Definitions.ModuleDamageDefs").repair
local Stagger = require("Shared.Helpers.Stagger")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")

---Runs the ships' repair modules (`RepairWorkComponent`). Each ship that has one has its turn every `everyS`, spread
---over the steps: it is given the health its modules restored since the last one, and looks for what is left to
---mend. As long as there is something, they work at full power (`ShipPower`). They mend their own ship first, its
---modules in order (`MendingOrder`) and then its armor; once that is whole, the other ships of its owner within
---`rangeM`, the most worn first. They leave hulls alone, and ships that lie docked.
---Design: doc/script/fitting.md
---@class RepairSystem
---@overload fun(self: RepairSystem): RepairSystem class internal
---@overload fun(): RepairSystem class external
local RepairSystem = Class("RepairSystem", function(self)
    -- Simulated seconds.
    self.now = 0
    self.range = ScaleConfig:toGameUnits(Defs.rangeM, "starSystem")
    ---@type Entity[] The ships whose turn it is, during `update`
    self.due = {}
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

-- More than the radius of any ship, in metres.
local LARGEST_M = 3000
local LARGEST = ScaleConfig:toGameUnits(LARGEST_M, "starSystem")
-- The most a ship has left while anything on it lacks health, if only by a rounding error.
local NOT_WHOLE = 1 - 1e-9

---@param ship Entity
---@return integer|nil
local function ownerOf(ship)
    local ownership = ship:get(Economy.Ownership)
    return ownership and ownership:getOwner()
end

---Whether repair modules can work on a ship, or aboard it: it was built with a loadout, lives and flies. A dock has
---its own ways to mend one that lies in it.
---@param ship Entity
---@return boolean
local function isInFlight(ship)
    local slots, health = ship:get(Fitting.Slots), ship:get(CoreComponents.Health)
    if not (slots and slots:getBuilt()) or health and health:isDestroyed() then return false end
    local docking = ship:get(Docking.Docking)
    return not (docking and docking:getPhase() == Enums.DockingPhase.Docked)
end

---What a ship has left of its modules' health and its armor together.
---@param ship Entity
---@return number share 1 only when there is nothing at all to mend
local function conditionOf(ship)
    local slots, defense = ship:get(Fitting.Slots), ship:get(Constructs.Defense)
    local most = defense and defense:getMaxArmor() or 0
    -- What is lacking is added up, not what is left: a rounding error would be lost in that sum, and the module or
    -- the armor that has it would never be whole.
    local lacks = defense and most - defense:getArmor() or 0
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        local health = module and module.health
        if health then lacks, most = lacks + (health.max - health.current), most + health.max end
    end
    return lacks > 0 and math.min(1 - lacks / most, NOT_WHOLE) or 1
end

---Gives a ship's modules, and then its armor, `points` of health.
---@param ship Entity
---@param points number
---@return number left What it had no need of
local function restore(ship, points)
    points = ShipFit.mendModules(ship, points)
    local defense = ship:get(Constructs.Defense)
    if points <= 0 or not defense then return points end
    local lacks = defense:getMaxArmor() - defense:getArmor()
    if points < lacks then
        defense:repairArmor(points)
        return 0
    end
    defense:setCurrentArmor(defense:getMaxArmor())
    return points - lacks
end

---The other ships of its owner within reach, hull to hull, that have something to mend: the most worn first.
---@param ship Entity
---@return { ship: Entity, share: number }[]
function RepairSystem:wornNear(ship)
    local worn, own, owner = {}, ContactIndex:get(ship.id), ownerOf(ship)
    if not (own and owner) then return worn end
    local reach = self.range + own.radius
    local rows, d2s, count = ContactIndex:near(own.position, reach + LARGEST)
    for i = 1, count do
        local row = rows[i]
        local within, other = reach + row.radius, row.entity
        if row.id ~= ship.id and d2s[i] <= within * within and ownerOf(other) == owner and isInFlight(other) then
            local share = conditionOf(other)
            if share < 1 then worn[#worn + 1] = { ship = other, share = share } end
        end
    end
    table.sort(worn, function(a, b)
        if a.share ~= b.share then return a.share < b.share end
        return a.ship.id < b.ship.id
    end)
    return worn
end

---Mends with `points` of health what a ship's repair modules reach.
---@param ship Entity
---@param points number 0 to only look
---@return boolean more Whether there is more to mend
function RepairSystem:mend(ship, points)
    if not isInFlight(ship) then return false end
    points = restore(ship, points)
    if conditionOf(ship) < 1 then return true end
    for _, entry in ipairs(self:wornNear(ship)) do
        points = restore(entry.ship, points)
        if conditionOf(entry.ship) < 1 then return true end
    end
    return false
end

---A ship's turn.
---@param ship Entity
---@param work RepairWorkComponent
function RepairSystem:turn(ship, work)
    local seconds = self.now - (work.turnAt or self.now)
    work.nextAt = Stagger.next(work.nextAt, self.now, Defs.everyS, ship.id)
    work.turnAt = self.now
    work.working = self:mend(ship, work.working and work.rate * seconds or 0)
    ShipPower.report(ship, "repair-module", work.working and 1 or 0)
end

---@param dt number
function RepairSystem:update(dt)
    if dt <= 0 then return end
    self.now = self.now + dt
    -- Listed first: mending a repair module gives its ship this component, or takes it away.
    local due, count = self.due, 0
    for ship, work in Registry:view(Fitting.RepairWork) do
        work.nextAt = work.nextAt or Stagger.next(nil, self.now, Defs.everyS, ship.id)
        if self.now >= work.nextAt then
            count = count + 1
            due[count] = ship
        end
    end
    for i = 1, count do
        local ship = due[i]
        due[i] = nil
        local work = ship:get(Fitting.RepairWork)
        if work then self:turn(ship, work) end
    end
end

---@param e EventData
function RepairSystem:onPreSim(e)
    local t = Engine:getTime()
    self:update(e:deltaTime())
    SubscriberProfile:mark("repair modules", t)
end

return RepairSystem()
