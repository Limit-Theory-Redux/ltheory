---What a ship's repair modules mend first. Each of its modules gets back to a part of its health (`firstTo`) before
---any is made whole, both times in the order of their types (`ModuleDamageDefs.repair`): what the ship lives by
---before what it can do without. Of one type, the most worn comes first.
---Design: doc/script/fitting.md

local Defs = require("Shared.Definitions.ModuleDamageDefs").repair
local ShipModule = require("Modules.Fitting.ShipModule")

local MendingOrder = {}

-- Module type -> its place in the order. The types it doesn't name share the last one.
local ranks = {}
for rank, moduleType in ipairs(Defs.order) do ranks[moduleType] = rank end
local LAST = #Defs.order + 1

---@param module ShipModule
---@param other ShipModule|nil
---@return boolean Whether `module` is mended before `other`
local function comesBefore(module, other)
    if not other then return true end
    local rank, otherRank = ranks[module.type] or LAST, ranks[other.type] or LAST
    if rank ~= otherRank then return rank < otherRank end
    return ShipModule.condition(module) < ShipModule.condition(other)
end

---The module to mend now, and how far.
---@param slots SlotsComponent
---@return ShipModule|nil module Nil when all are whole
---@return number upTo The share of its health it gets back to before another has its turn
function MendingOrder.next(slots)
    local urgent, worn = nil, nil
    for _, slot in ipairs(slots:getSlots()) do
        local module = slots:getModule(slot.id)
        local health = module and module.health
        if health and health.current < health.max then
            if health.current < health.max * Defs.firstTo and comesBefore(module, urgent) then urgent = module end
            if comesBefore(module, worn) then worn = module end
        end
    end
    if urgent then return urgent, Defs.firstTo end
    return worn, 1
end

---Gives the modules in the slots `points` of health, in the order they are mended in.
---@param slots SlotsComponent
---@param points number
---@return number left What they had no need of
---@return number mended What they got, each as a share of its whole health, added up
---@return boolean reached Whether one works again that was broken, or got as far as it was to be mended
function MendingOrder.spend(slots, points)
    local mended, reached = 0, false
    while points > 0 do
        local module, upTo = MendingOrder.next(slots)
        if not module then break end
        local health = module.health
        local lacks = health.max * upTo - health.current
        local gets = math.min(points, lacks)
        reached = reached or gets == lacks or health.current <= 0
        health.current = gets == lacks and health.max * upTo or health.current + gets
        mended, points = mended + gets / health.max, points - gets
    end
    return points, mended, reached
end

return MendingOrder
