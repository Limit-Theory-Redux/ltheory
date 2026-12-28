---A ship's power: what each of its modules draws now, and how much its reactor can feed. A module that
---runs draws its idle power, and up to its full power by the work the system behind it asks of it (`ask`:
---the engines by the throttle, a shield generator while it recharges). An engine's power, like its thrust,
---is that of a ship with one in every engine slot: each draws its part of it. While the reactor's output, which
---goes with its health, covers it all, every module gets what it asks for. Past that, the groups of
---modules are fed in the hull design's order (`PowerOrders`): the first ones all they ask, the last ones a
---part, or nothing; a module whose idle draw isn't covered goes offline. `StatFold` turns that into what
---the ship can do. Belongs to a ship built with a loadout (`SlotsComponent:getPower`).
---Design: doc/script/power.md

local Fitting = require("Modules.Fitting.Components")
local PowerDefs = require("Shared.Definitions.PowerDefs")
local PowerOrders = require("Modules.Fitting.PowerOrders")
local ShipModule = require("Modules.Fitting.ShipModule")

-- MW a load may pass the output by before it counts: the sums' rounding.
local SLACK = 1e-6

---@alias ModulePowerState
---| "off" The pilot switched it off
---| "offline" It is broken, or the reactor doesn't cover its idle draw
---| "resetting" It starts up after it was off or offline: it draws its idle power and does nothing yet
---| "idle"
---| "working"

---@class PowerGroupNow What a group asks for and gets
---@field id string
---@field name string
---@field asked number MW its modules ask for, their idle draw included
---@field drawn number MW they draw
---@field supply number The share it gets of the work it asks for

---@class ShipPower
---@field private slots SlotsComponent
---@field private tables PowerOrderTables
---@field private order string[]
---@field private asked table<string, number> Module type -> the work asked of its modules, 0 to 1
---@field private boost number The boost asked of the reactor, 0 to 1
---@field private storedBoost number The boost that the ship's capacitor feeds, 0 to 1: no load on the reactor
---@field private off table<string, boolean> Slot id -> the pilot switched its module off
---@field private down table<string, boolean> Slot id -> its module's idle draw isn't covered
---@field private resets table<string, number> Slot id -> the seconds until its module works again
---@field private enginePart number The part of its power that each engine draws
---@field private ranges table<string, number> Module type -> MW its running modules draw at full work past idle
---@field private fitted string[] The module types in `ranges`
---@field private boostRange number MW full boost draws on top of the engines' full power
---@field private output number
---@field private idle number MW that everything draws at rest
---@field private supply table<string, number> Group -> the share it gets, 0 to 1
---@field private recovery table<string, { least: number, waited: number }> Group -> its shortage easing
---@field private short boolean Whether a group gets less than it asks for
---@field private changed boolean Whether an ask has changed since the last balance
---@field private flown boolean Whether a system balances it every step; else what it gets changes at once
---@overload fun(self: ShipPower, slots: SlotsComponent, blueprint: string|nil): ShipPower class internal
---@overload fun(slots: SlotsComponent, blueprint: string|nil): ShipPower class external
local ShipPower = Class("ShipPower", function(self, slots, blueprint)
    self.slots = slots
    self.tables = PowerOrders.get()
    self.order = PowerOrders.of(blueprint)
    self.asked, self.boost, self.storedBoost = {}, 0, 0
    self.off, self.down, self.resets = {}, {}, {}
    local engines = 0
    for _, slot in ipairs(slots:getSlots()) do engines = engines + (slot.type == "engine" and 1 or 0) end
    self.enginePart = 1 / math.max(1, engines)
    self.ranges, self.fitted, self.boostRange = {}, {}, 0
    self.output, self.idle = 0, 0
    self.supply, self.recovery = {}, {}
    for _, group in ipairs(self.order) do self.supply[group] = 1 end
    self.short, self.changed, self.flown = false, true, false
end)

---A ship's power; nil for one built without a loadout.
---@param ship Entity
---@return ShipPower|nil
function ShipPower.of(ship)
    local slots = ship:get(Fitting.Slots)
    return slots and slots:getPower()
end

---The same power for a copy of its slots (`SlotsComponent:copy`): what is asked of its modules and which are
---switched off stay, and it settles at once. `measure` has to follow.
---@param slots SlotsComponent
---@return ShipPower
function ShipPower:copyFor(slots)
    local like = ShipPower(slots)
    like.order, like.asked, like.boost = self.order, ShallowClone(self.asked), self.boost
    like.off, like.supply = ShallowClone(self.off), {}
    for _, group in ipairs(like.order) do like.supply[group] = 1 end
    return like
end

---Sets how hard the ship's modules of a type work, if it has power of its own (`ask`).
---@param ship Entity
---@param moduleType string
---@param level number 0 to 1
function ShipPower.report(ship, moduleType, level)
    local power = ShipPower.of(ship)
    if power then power:ask(moduleType, level) end
end

---Sets how hard the modules of a type are asked to work, until it is set again.
---@param moduleType string
---@param level number 0 to 1
function ShipPower:ask(moduleType, level)
    if self.asked[moduleType] == level then return end
    self.asked[moduleType], self.changed = level, true
end

---Sets how much boost is asked of the engines, until it is set again.
---@param level number 0 to 1
---@param stored boolean|nil Whether the ship's capacitor feeds it, so that the reactor doesn't
function ShipPower:askBoost(level, stored)
    local fromReactor = stored and 0 or level
    self.storedBoost = stored and level or 0
    if self.boost == fromReactor then return end
    self.boost, self.changed = fromReactor, true
end

---@return boolean Whether a boost was last asked of the reactor, also when it is too short to feed it
function ShipPower:asksBoost() return self.boost > 0 end

---How hard the modules of a type are asked to work.
---@param moduleType string
---@return number 0 to 1
function ShipPower:askedOf(moduleType) return self.asked[moduleType] or 0 end

---Forgets what was asked: each system that still runs its modules asks again at its next step.
function ShipPower:clearAsks()
    self.asked, self.boost, self.storedBoost, self.changed = {}, 0, 0, true
end

-- Switching ---------------------------------------------------------------------------------------

---@param id string A slot's
---@return boolean Whether its module can be switched off: it draws power
function ShipPower:canSwitch(id)
    local module = self.slots:getModule(id)
    return module ~= nil and self.tables.groupOf[module.type] ~= nil and module.power.full > 0
end

---Whether the pilot switched the module in a slot off.
---@param id string
---@return boolean
function ShipPower:isOff(id) return self.off[id] == true end

---Lets a module that was down work again: after its reset while the ship is flown, else at once.
---@param id string
function ShipPower:start(id)
    self.resets[id] = self.flown and PowerDefs.resetS or nil
end

---Switches the module in a slot off or on. `measure` has to follow.
---@param id string
---@param off boolean
function ShipPower:setOff(id, off)
    if self:isOff(id) == off then return end
    self.off[id] = off or nil
    if off then self.down[id], self.resets[id] = nil, nil else self:start(id) end
end

---Forgets the state of a slot, whose module has gone. `measure` has to follow.
---@param id string
function ShipPower:forget(id)
    self.off[id], self.down[id], self.resets[id] = nil, nil, nil
end

---Whether the module in a slot does its work: neither off, offline for want of power nor resetting. Its
---health is not counted.
---@param id string
---@return boolean
function ShipPower:runs(id)
    return not (self.off[id] or self.down[id] or self.resets[id])
end

-- Sharing -----------------------------------------------------------------------------------------

---Every module that draws power and isn't off or broken, group by group in the order.
---@return { id: string, module: ShipModule }[]
function ShipPower:drawing()
    local list = {}
    for _, group in ipairs(self.order) do
        for _, slot in ipairs(self.slots:getSlots()) do
            local module = self.slots:getModule(slot.id)
            if module and self.tables.groupOf[module.type] == group and not self.off[slot.id]
                and ShipModule.condition(module) > 0 then
                list[#list + 1] = { id = slot.id, module = module }
            end
        end
    end
    return list
end

---What a module draws idle, and what full work adds to that.
---@param module ShipModule
---@return number idle MW
---@return number range MW
function ShipPower:drawsOf(module)
    local part = module.type == "engine" and self.enginePart or 1
    return module.power.idle * part, (module.power.full - module.power.idle) * part
end

---What the reactors give, by their health.
---@return number MW
function ShipPower:reactorOutput()
    local output = 0
    for _, slot in ipairs(self.slots:getSlots()) do
        local module = self.slots:getModule(slot.id)
        if module and module.type == "reactor" then
            output = output + module.stats.output * ShipModule.condition(module)
        end
    end
    return output
end

---Counts the modules again, after one of them has changed: the output, what they draw idle and at work,
---and which of them the output doesn't even keep idle.
function ShipPower:measure()
    self.output, self.idle, self.changed = self:reactorOutput(), 0, true
    self.ranges, self.fitted, self.boostRange = {}, {}, 0
    for _, entry in ipairs(self:drawing()) do
        local id, module = entry.id, entry.module
        local idle, range = self:drawsOf(module)
        if self.idle + idle > self.output + SLACK then
            self.down[id], self.resets[id] = true, nil
        else
            self.idle = self.idle + idle
            if self.down[id] then
                self.down[id] = nil
                self:start(id)
            end
            if not self.resets[id] then self:addWork(module, range) end
        end
    end
end

---Counts what a running module can draw past its idle power, and an engine's boost: as many times that as
---it adds thrust.
---@param module ShipModule
---@param range number MW
function ShipPower:addWork(module, range)
    if not self.ranges[module.type] then self.fitted[#self.fitted + 1] = module.type end
    self.ranges[module.type] = (self.ranges[module.type] or 0) + range
    if module.type == "engine" then self.boostRange = self.boostRange + range * module.stats.boost end
end

---What a group's modules ask for past their idle draw.
---@param group string
---@return number MW
function ShipPower:workAsked(group)
    local asked = group == self.tables.boostGroup and self.boostRange * self.boost or 0
    for _, moduleType in ipairs(self.fitted) do
        if self.tables.groupOf[moduleType] == group then
            asked = asked + self.ranges[moduleType] * (self.asked[moduleType] or 0)
        end
    end
    return asked
end

---What everything asks for.
---@return number MW
function ShipPower:getAsked()
    local asked = self.idle + self.boostRange * self.boost
    for _, moduleType in ipairs(self.fitted) do
        asked = asked + self.ranges[moduleType] * (self.asked[moduleType] or 0)
    end
    return asked
end

---The share of `asked` that `free` covers, down to a whole step, and what it leaves. A group that gets a part
---leaves nothing to the ones after it; one that cuts out gets all or nothing, and leaves what it can't use.
---@param group string
---@param asked number MW
---@param free number MW
---@return number share
---@return number left MW
function ShipPower:shareOf(group, asked, free)
    if asked <= free + SLACK then return 1, math.max(0, free - asked) end
    if self.tables.groups[group].cutsOut then return 0, free end
    return math.floor(free / asked / PowerDefs.step) * PowerDefs.step, 0
end

---Gives a group `share` of what it asks for: less at once; more once it could have had it for `recoverS`,
---as much as it could have had all that time.
---@param group string
---@param share number
---@param dt number
---@return boolean changed
function ShipPower:give(group, share, dt)
    local held = self.supply[group]
    if share <= held or not self.flown then
        self.recovery[group] = nil
        self.supply[group] = share
        return share ~= held
    end
    local recovery = self.recovery[group] or { least = share, waited = 0 }
    recovery.least, recovery.waited = math.min(recovery.least, share), recovery.waited + dt
    self.recovery[group] = recovery
    if recovery.waited < PowerDefs.recoverS then return false end
    self.supply[group], self.recovery[group] = recovery.least, nil
    return true
end

---Moves the resets on.
---@param dt number
---@return boolean over Whether one is over
function ShipPower:reset(dt)
    local over = false
    for id, left in pairs(self.resets) do
        self.resets[id] = left > dt and left - dt or nil
        over = over or left <= dt
    end
    if over then self:measure() end
    return over
end

---Shares the output out for what is asked now.
---@param dt number Seconds since the last time
---@return boolean changed Whether what the modules can do has changed
function ShipPower:balance(dt)
    local changed = next(self.resets) ~= nil and self:reset(dt)
    if not (self.changed or self.short) then return changed end
    self.changed = false
    local free = self.output - self.idle
    if not self.short and self:getAsked() <= self.output + SLACK then return changed end
    self.short = false
    for _, group in ipairs(self.order) do
        local share
        share, free = self:shareOf(group, self:workAsked(group), free)
        changed = self:give(group, share, dt) or changed
        self.short = self.short or self.supply[group] < 1
    end
    return changed
end

---Whether a system balances this power every step.
function ShipPower:fly() self.flown = true end

---Leaves the ship under way with nobody to balance it: its engines at full work, everything else idle, and
---nothing resetting.
---@return boolean changed Whether what the modules can do may have changed
function ShipPower:rest()
    local was = self.short or next(self.resets) ~= nil
    self:clearAsks()
    self.flown, self.asked.engine, self.resets = false, 1, {}
    self:measure()
    self:balance(0)
    return was or self.short
end

-- Reading -----------------------------------------------------------------------------------------

---The share a module type gets of the work asked of it.
---@param moduleType string
---@return number
function ShipPower:supplyOf(moduleType)
    local group = self.tables.groupOf[moduleType]
    return group and self.supply[group] or 1
end

---The share the ship gets of the boost it asks of its reactor.
---@return number
function ShipPower:boostSupply() return self.supply[self.tables.boostGroup] end

---The share the ship gets of the boost it last asked for: all of it when its capacitor feeds it.
---@return number
function ShipPower:boostShare() return self.storedBoost > 0 and 1 or self:boostSupply() end

---What the reactors can give now.
---@return number MW
function ShipPower:getOutput() return self.output end

---What everything draws from the reactor now.
---@return number MW
function ShipPower:getLoad()
    local load = self.idle + self.boostRange * self.boost * self:boostSupply()
    for _, moduleType in ipairs(self.fitted) do
        load = load + self.ranges[moduleType] * (self.asked[moduleType] or 0) * self:supplyOf(moduleType)
    end
    return load
end

---Whether a group gets less than it asks for, or did a moment ago.
---@return boolean
function ShipPower:isShort() return self.short end

---How hard the module in a slot works: 0 idle, 1 all it can.
---@param id string
---@return number
function ShipPower:levelOf(id)
    local module = self.slots:getModule(id)
    if not module or not self:runs(id) or ShipModule.condition(module) <= 0 then return 0 end
    return (self.asked[module.type] or 0) * self:supplyOf(module.type)
end

---What everything works on now: what it draws from the reactor, and the boost that the capacitor feeds.
---@return number MW
function ShipPower:getUse() return self:getLoad() + self.boostRange * self.storedBoost end

---What the module in a slot draws from the reactor now.
---@param id string
---@return number MW
function ShipPower:drawOf(id)
    local module = self.slots:getModule(id)
    if not module or self.off[id] or self.down[id] or ShipModule.condition(module) <= 0 then return 0 end
    local idle, range = self:drawsOf(module)
    if self.resets[id] then return idle end
    local level = self:levelOf(id)
    if module.type == "engine" then level = level + module.stats.boost * self.boost * self:boostSupply() end
    return idle + range * level
end

---What the module in a slot works on now: what it draws from the reactor, and for an engine its part of the
---boost that the capacitor feeds.
---@param id string
---@return number MW
function ShipPower:useOf(id)
    local draw, module = self:drawOf(id), self.slots:getModule(id)
    if self.storedBoost <= 0 or not module or module.type ~= "engine" or not self:runs(id)
        or ShipModule.condition(module) <= 0 then return draw end
    local _, range = self:drawsOf(module)
    return draw + range * module.stats.boost * self.storedBoost
end

---The state of the module in a slot; nil for an empty one. One that draws no power works as long as it is
---whole.
---@param id string
---@return ModulePowerState|nil
function ShipPower:stateOf(id)
    local module = self.slots:getModule(id)
    if not module then return nil end
    if self.off[id] then return "off" end
    if self.down[id] or ShipModule.condition(module) <= 0 then return "offline" end
    if self.resets[id] then return "resetting" end
    if not self.tables.groupOf[module.type] then return "working" end
    return self:levelOf(id) > 0 and "working" or "idle"
end

---What each group asks for and gets, the first fed first.
---@return PowerGroupNow[]
function ShipPower:groupsNow()
    local rows, byId = {}, {}
    for i, id in ipairs(self.order) do
        local work, supply = self:workAsked(id), self.supply[id]
        rows[i] = { id = id, name = self.tables.groups[id].name, asked = work, drawn = work * supply, supply = supply }
        byId[id] = rows[i]
    end
    for _, entry in ipairs(self:drawing()) do
        if not self.down[entry.id] then
            local row, idle = byId[self.tables.groupOf[entry.module.type]], self:drawsOf(entry.module)
            row.asked, row.drawn = row.asked + idle, row.drawn + idle
        end
    end
    return rows
end

return ShipPower
