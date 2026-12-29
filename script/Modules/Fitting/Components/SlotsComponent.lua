local Component = require("Core.ECS.Component")

---A hull's slots (`SlotLayout`) and the module fitted in each: the weapon mounts, the engine slots and
---the internal slots, its size class and its length. Sits beside `ShipDataComponent` on a ship, and on
---a station. What may go in a slot is the fit rules' (`FitRules`); this holds what is there.
---Design: doc/script/fitting.md
---@class SlotsComponent: Component
---@field private _sizeClass integer
---@field private _lengthM number
---@field private _slots HullSlot[]
---@field private _byId table<string, HullSlot>
---@field private _modules table<string, ShipModule> Slot id -> the module in it
---@field private _built FittedStats|nil
---@field private _stats FittedStats|nil
---@field private _mended number
---@field private _power ShipPower|nil
---@field private _cargoMass number
---@overload fun(self: SlotsComponent, layout: HullSlotLayout): SlotsComponent subclass internal
---@overload fun(layout: HullSlotLayout): SlotsComponent subclass external
local SlotsComponent = Subclass("SlotsComponent", Component, function(self, layout)
    self:setComponentName("Slots")
    self._sizeClass = layout.sizeClass
    self._lengthM = layout.lengthM
    self._slots = layout.slots
    self._byId = {}
    for _, slot in ipairs(layout.slots) do self._byId[slot.id] = slot end
    self._modules = {}
    self._mended, self._cargoMass = 0, 0
end)

---@return integer
function SlotsComponent:getSizeClass() return self._sizeClass end

---Its hull's length in metres (`SlotLayout.lengthM`).
---@return number
function SlotsComponent:getLengthM() return self._lengthM end

---Every slot: mounts, then engines, then internal slots.
---@return HullSlot[]
function SlotsComponent:getSlots() return self._slots end

---@param id string
---@return HullSlot|nil
function SlotsComponent:getSlot(id) return self._byId[id] end

---The module in a slot, nil when it is empty.
---@param id string
---@return ShipModule|nil
function SlotsComponent:getModule(id) return self._modules[id] end

---Puts `module` in the slot `id` (nil empties it). It is on, whatever the one before it was.
---@param id string
---@param module ShipModule|nil
function SlotsComponent:setModule(id, module)
    assert(self._byId[id], "no slot " .. tostring(id))
    self._modules[id] = module
    if self._power then self._power:forget(id) end
end

---The same slots with the same modules in them, to see what a change would come to: this one stays as it
---is when the copy's modules are changed for others. The slots and modules themselves are shared, and the
---copy has no power of its own yet (`ShipPower:copyFor`).
---@return SlotsComponent
function SlotsComponent:copy()
    local like = SlotsComponent({ sizeClass = self._sizeClass, lengthM = self._lengthM, slots = self._slots })
    for id, module in pairs(self._modules) do like._modules[id] = module end
    like._built, like._stats, like._cargoMass = self._built, self._stats, self._cargoMass
    return like
end

---How its modules share its reactor's output; nil for a hull built without a loadout, whose modules run on
---all they ask for.
---@return ShipPower|nil
function SlotsComponent:getPower() return self._power end

---@param power ShipPower
function SlotsComponent:setPower(power) self._power = power end

---What its loadout of the starting designs comes to, which its ship class's numbers stand for
---(`Loadouts.classStats`); nil for a hull built without a loadout.
---@return FittedStats|nil
function SlotsComponent:getBuilt() return self._built end

---@param stats FittedStats
function SlotsComponent:setBuilt(stats) self._built = stats end

---What its modules came to when its ship was last given it (`ShipFit.refresh`).
---@return FittedStats|nil
function SlotsComponent:getStats() return self._stats end

---@param stats FittedStats
function SlotsComponent:setStats(stats) self._stats, self._mended = stats, 0 end

---Counts health its modules got back that isn't in what the ship was last given (`getStats`).
---@param share number Of a module's whole health
---@return number mended All of it since then
function SlotsComponent:addMended(share)
    self._mended = self._mended + share
    return self._mended
end

---The cargo its ship's mass counts, kg.
---@return number
function SlotsComponent:getCargoMass() return self._cargoMass end

---@param mass number kg
function SlotsComponent:setCargoMass(mass) self._cargoMass = mass end

return SlotsComponent
