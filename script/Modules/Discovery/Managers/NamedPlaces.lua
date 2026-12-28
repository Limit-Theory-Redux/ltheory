local Registry = require("Core.ECS.Registry")
local Legends = require("Shared.History.Legends")
local Discovery = require("Modules.Discovery.Components")

-- Design: doc/script/history.md (Places named after legends)

---The live system's places that carry a legend's name: an ore field near a remembered battle (its spec's
---`name` and `legend`, saved with it), the first station of a faction that rose here (`NamedForComponent`),
---and the legends' own sites (`SignalComponent.legend`).
---@class NamedPlaces
local NamedPlaces = {}

local function fields() return require("Modules.Spawning.Systems.SpawnerSystem").fields or {} end

---The ore field nearest to a signal of those no legend named yet, or nil.
---@param signal SignalComponent|{ x: number, y: number, z: number }
---@return table|nil spec
local function nearestUnnamed(signal)
    local best, nearest
    for _, spec in ipairs(fields()) do
        if not spec.legend then
            local c = spec.centre
            local d = (c[1] - signal.x) ^ 2 + (c[2] - signal.y) ^ 2 + (c[3] - signal.z) ^ 2
            if not nearest or d < nearest then best, nearest = spec, d end
        end
    end
    return best
end

---Names the live system's ore fields: each battle remembered here and each honour of the player's, in the order
---of the legends, gives its name to the nearest field without one.
---@param model CivModel
---@param placed Entity[] The system's signals
---@param here integer|nil The history's system
function NamedPlaces.nameFields(model, placed, here)
    local signals = {}
    for _, entity in ipairs(placed) do
        local signal = entity:get(Discovery.Signal)
        local legend = signal.legend and model.legends[signal.legend]
        if legend and legend.kind == Legends.Kind.Battle then signals[#signals + 1] = signal end
    end
    for _, legend in ipairs(here and Legends.at(model, here) or {}) do
        if legend.kind == Legends.Kind.Honour and legend.notable and legend.at then
            signals[#signals + 1] = { legend = legend.id, x = legend.at[1], y = legend.at[2], z = legend.at[3] }
        end
    end
    table.sort(signals, function(a, b) return a.legend < b.legend end)
    for _, signal in ipairs(signals) do
        local name = Legends.fieldName(model, model.legends[signal.legend])
        local spec = name and nearestUnnamed(signal)
        if spec then spec.name, spec.legend = name, signal.legend end
    end
end

---The name a legend gave an ore field, or nil.
---@param index integer
---@return string|nil
function NamedPlaces.fieldName(index)
    local spec = fields()[index]
    return spec and spec.name
end

---The legend a thing is named for, or is the site of: an entity's, or the ore field's `index`.
---@param entity Entity|nil
---@param index integer|nil
---@return integer|nil
function NamedPlaces.legendOf(entity, index)
    if index then
        local spec = fields()[index]
        return spec and spec.legend
    end
    if not entity or not Registry:hasEntity(entity) then return nil end
    local named = entity:get(require("Modules.History.Components").NamedFor)
    local signal = not named and entity:get(Discovery.Signal)
    return named and named.legend or signal and signal.legend or nil
end

return NamedPlaces
