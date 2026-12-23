local Items = require("Shared.Registries.Items")

--- What the haulers carry (Config.game.manifests): real cargo, not a loot
--- table's guess.
---
---  * A trader carries freight: an import run in through a gate, an export
---    run out, a run between stations (Freight, Transport).
---  * A pirate merchant carries parts for the pirates' ships -- the mix their
---    rebuild bills call for (Config.game.attrition.losses) -- and unloads it
---    at the hideout (`unload`), where the rebuild orders take what they want.
---  * A miner's hold is its ore (NpcSystem's `cargo`).
---  * A pirate that shot a hauler down carries the plunder home (`plunder`).
---
--- When a ship carrying any of it is destroyed, `survival` of each stack
--- comes through as loot and the rest goes up with the wreck (`survivors`).
---@class (exact) Manifests
---@field plunderBonus fun(station: StationEntity|nil): number, number
---@field roll fun(role: string, rng: RNG, bonusBudget?: number): ItemStack[]|nil
---@field carried fun(record: NpcContact): ItemStack[]
---@field survivors fun(record: NpcRecord, rng: RNG): ItemStack[]
---@field merge fun(into: ItemStack[], stacks: ItemStack[])
---@field unload fun(station: Entity, stacks: ItemStack[]|nil): number
---@field worth fun(stacks: ItemStack[]|nil): number
local Manifests = {}

local function cfg() return Config.game.manifests end

---@param def ItemDefinition
---@return number
local function valueOf(def)
    return def.startEquilibriumPrice or Config.game.trade.defaultPrice
end

--- The goods of some groups a hauler may carry: priced, not a bounty prize,
--- and no dearer than `ceiling` a unit.
---@param groups string[]
---@param ceiling number
---@return ItemDefinition[]
local function goodsOf(groups, ceiling)
    ---@type table<string, boolean>
    local want = {}
    ---@type ItemDefinition[]
    local out = {}
    for _, g in ipairs(groups) do want[g] = true end
    for _, def in pairs(Items.byName or {}) do
        local price = def.startEquilibriumPrice
        if want[def.group] and price and price > 0 and price <= ceiling and not def.prize then
            out[#out + 1] = def
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

--- The pirates' parts, in the proportions of their rebuild bills.
---@return table<integer, integer>, number
local function pirateParts()
    local losses = Config.game.attrition and Config.game.attrition.losses or {}
    ---@type table<integer, integer>
    local mix = {}
    local value = 0
    for _, role in ipairs({ "pirate", "pirateScout", "pirateMerchant", "pirateMiner" }) do
        for _, entry in ipairs(losses[role] or {}) do
            local def = Items:getByName(entry[1])
            if def then
                mix[def.id] = (mix[def.id] or 0) + entry[2]
                value = value + valueOf(def) * entry[2]
            end
        end
    end
    return mix, value
end

--- Bonus cargo budget and plunder credits to spend for a pirate merchant
--- supplying `station` from its fenced plunder (`Attrition:fundsAt`).
---@param station StationEntity|nil
---@return number bonusBudget
---@return number subsidy
function Manifests.plunderBonus(station)
    if not station then return 0, 0 end
    local h = Config.game.hideouts
    local scale = h and h.merchantPlunderScale or 0
    local cap = h and h.merchantPlunderCap or 0
    if scale <= 0 or cap <= 0 then return 0, 0 end
    local Attrition = require("Modules.Economy.Managers.Attrition")
    local funds = Attrition:fundsAt(station)
    if funds <= 0 then return 0, 0 end
    local subsidy = math.min(funds, cap / scale)
    return subsidy * scale, subsidy
end

--- A new cargo for a ship of a role, `{ {id, units} }`, or nil for a role that
--- carries none (miners carry their ore in `cargo`). Optional `bonusBudget`
--- adds plunder-funded cargo value on top of the role's baseline range.
---@param role string
---@param rng RNG
---@param bonusBudget? number
---@return ItemStack[]|nil
function Manifests.roll(role, rng, bonusBudget)
    local c = cfg()
    local spec = c and c.roles and c.roles[role]
    if not spec then return nil end
    local budget = spec.value[1] + (spec.value[2] - spec.value[1]) * rng:getUniform()
    if bonusBudget and bonusBudget > 0 then
        budget = budget + bonusBudget
    end
    ---@type ItemStack[]
    local out = {}
    if spec.pirateParts then
        local mix, value = pirateParts()
        if value <= 0 then return nil end
        local scale = budget / value
        ---@type integer[]
        local ids = {}
        for id in pairs(mix) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do
            out[#out + 1] = { id = id, units = math.max(1, math.floor(mix[id] * scale + 0.5)) }
        end
        return out
    end
    local goods = goodsOf(spec.groups, budget)
    if #goods == 0 then return nil end
    local kinds = math.min(#goods, rng:getInt(spec.kinds[1], spec.kinds[2]))
    ---@type table<integer, boolean>
    local chosen = {}
    for _ = 1, kinds do
        ---@type ItemDefinition
        local def
        repeat def = goods[rng:getInt(1, #goods)] until not chosen[def.id]
        chosen[def.id] = true
        local units = math.max(1, math.floor(budget / kinds / valueOf(def)))
        out[#out + 1] = { id = def.id, units = units }
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

--- Everything a ship is carrying: its manifest, its ore and its plunder.
---@param record NpcContact an NPC's or player contact's record
---@return ItemStack[]
function Manifests.carried(record)
    ---@type table<integer, integer>
    local byId = {}
    ---@param id integer|nil
    ---@param units integer|nil
    local function add(id, units)
        if id and units and units > 0 then byId[id] = (byId[id] or 0) + units end
    end
    for _, entry in ipairs(record.manifest or {}) do add(entry.id, entry.units) end
    for _, entry in ipairs(record.plunder or {}) do add(entry.id, entry.units) end
    if record.cargo then add(record.cargo.itemId, record.cargo.count) end
    local out = {} ---@type ItemStack[]
    for id, units in pairs(byId) do out[#out + 1] = { id = id, units = units } end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

--- What comes through a wreck: `survival` of each stack (a fresh share for
--- each), the rest burnt up.
---@param record NpcRecord an NPC's record
---@param rng RNG
---@return ItemStack[]
function Manifests.survivors(record, rng)
    local share = cfg().survival
    local out = {} ---@type ItemStack[]
    for _, entry in ipairs(Manifests.carried(record)) do
        local units = math.floor(entry.units * (share[1] + (share[2] - share[1]) * rng:getUniform()) + 0.5)
        if units > 0 then out[#out + 1] = { id = entry.id, units = units } end
    end
    return out
end

--- Add stacks to a list of stacks, in place.
---@param into ItemStack[]
---@param stacks ItemStack[]
function Manifests.merge(into, stacks)
    for _, entry in ipairs(stacks) do
        local found = false
        for _, have in ipairs(into) do
            if have.id == entry.id then
                have.units = have.units + entry.units
                found = true
                break
            end
        end
        if not found then into[#into + 1] = { id = entry.id, units = entry.units } end
    end
end

--- Unload stacks into a station's stock (a pirate merchant or a pillaging
--- pirate at the hideout). Returns their worth at equilibrium prices.
---@param station Entity
---@param stacks ItemStack[]|nil
---@return number worth
function Manifests.unload(station, stacks)
    if not station or not station:isValid() or not stacks then return 0 end
    local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
    local worth = 0
    for _, entry in ipairs(stacks) do
        local added = StationTradeSystem:deliver(station, entry.id, entry.units)
        local def = Items:getDefinition(entry.id)
        worth = worth + (def and valueOf(def) or 0) * added
    end
    return worth
end

--- The worth of some stacks at equilibrium prices.
---@param stacks ItemStack[]|nil
---@return number
function Manifests.worth(stacks)
    local worth = 0
    for _, entry in ipairs(stacks or {}) do
        local def = Items:getDefinition(entry.id)
        worth = worth + (def and valueOf(def) or 0) * entry.units
    end
    return worth
end

return Manifests
