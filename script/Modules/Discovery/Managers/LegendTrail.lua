local Registry = require("Core.ECS.Registry")
local Legends = require("Shared.History.Legends")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local Discovery = require("Modules.Discovery.Components")

-- Design: doc/script/discovery.md (Battle sites of the past)

---The trail from one legend's place to the next (`CivLegend.next`), as the player follows it. In the live
---system the place itself points at the next (`holds.pointsAt`). In another, examining it leaves a lead in the
---atlas (`Atlas:lead`) and teaches where that system lies; once the player is there the place is told.
---@class LegendTrail
local LegendTrail = {}

---The history's legend `id`, or nil.
---@param id integer|nil
---@return CivLegend|nil
function LegendTrail.legendOf(id)
    local last = require("Modules.History").Genesis.last
    local model = last and last.model
    return id and model and model.legends and model.legends[id] or nil
end

---The live system's signal of legend `id`, or nil.
---@param id integer
---@return Entity|nil entity, SignalComponent|nil signal
function LegendTrail.signalOf(id)
    for entity, signal in Registry:view(Discovery.Signal) do
        if signal.legend == id then return entity, signal end
    end
    return nil
end

---Points each of the live system's signals just placed at the next of its trail, where that lies here too.
---@param model CivModel|nil
---@param placed Entity[]
function LegendTrail.link(model, placed)
    local byLegend = {}
    for _, entity in ipairs(placed) do
        local signal = entity:get(Discovery.Signal)
        if signal.legend then byLegend[signal.legend] = entity end
    end
    for _, entity in ipairs(placed) do
        local signal = entity:get(Discovery.Signal)
        local legend = signal.legend and model.legends[signal.legend]
        local onto = legend and legend.next and byLegend[legend.next]
        if onto then signal.holds.pointsAt = onto.id end
    end
end

---What the atlas keeps of a legend's site once examined, whatever its signal is.
---@param id integer
---@return string
local function siteKey(id) return "site:" .. id end

---The next place on from `legend` whose site the player has not examined, or nil.
---@param legend CivLegend
---@return CivLegend|nil
function LegendTrail.onward(legend)
    local onto = LegendTrail.legendOf(legend.next)
    while onto and Atlas:wasExamined(onto.system, siteKey(onto.id)) do onto = LegendTrail.legendOf(onto.next) end
    return onto
end

---The player examined a signal: a legend's place is followed, and where its trail goes on in another system
---is a lead there.
---@param signal SignalComponent
function LegendTrail.examined(signal)
    local legend = LegendTrail.legendOf(signal.legend)
    if not legend then return end
    Atlas:endLead(legend.system, legend.id)
    Atlas:noteExamined(legend.system, siteKey(legend.id))
    local onto = LegendTrail.onward(legend)
    if not onto or onto.system == legend.system then return end
    Atlas:lead(onto.system, onto.id, legend.system)
    Knowledge:learn("system", onto.system, DiscoveryDefs.Level.Located, "told", "system")
end

---The legend a signal just examined stands for when it is the end of a trail the player followed: one of the
---places that lead to it was examined before. Else nil.
---@param signal SignalComponent
---@return CivLegend|nil
function LegendTrail.followed(signal)
    local legend = LegendTrail.legendOf(signal.legend)
    if not legend or not Legends.isTrailEnd(legend) then return nil end
    -- A war's legends are made together, its trail's end last.
    for id = legend.id - 1, 1, -1 do
        local from = LegendTrail.legendOf(id)
        if not from or from.war ~= legend.war then return nil end
        if from.next == legend.id and Atlas:wasExamined(from.system, siteKey(from.id)) then return legend end
    end
    return nil
end

---The player is in a system: the places there that a trail told of are told.
function LegendTrail.arrive()
    local leads = Atlas:leadsOf(Atlas.here)
    if not leads then return end
    local ids = {}
    for id in pairs(leads) do ids[#ids + 1] = id end
    table.sort(ids)
    local SignalSystem = require("Modules.Discovery.Systems.SignalSystem")
    for _, id in ipairs(ids) do
        local entity, signal = LegendTrail.signalOf(id)
        if signal and signal.examined then
            Atlas:endLead(Atlas.here, id)
        elseif entity then
            SignalSystem:tell(entity)
        end
    end
end

return LegendTrail
