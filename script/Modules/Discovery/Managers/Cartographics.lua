local Entity = require("Core.ECS.Entity")
local Registry = require("Core.ECS.Registry")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local NamedPlaces = require("Modules.Discovery.Managers.NamedPlaces")

local Level, Prices = DiscoveryDefs.Level, DiscoveryDefs.Prices

-- Design: doc/script/discovery.md

---A station's cartographic agency: it buys the data the player gathered (surveyed and mapped things,
---not data bought or told, each level once, a first discovery for more), in the live system and in
---the others the atlas keeps, and sells charts of the live system (its bodies and stations located,
---or surveyed), the outlines of the systems linked to one the player knows, and star charts of the
---systems linked to the live one (`Atlas:chart`: their bodies and stations known before arriving).
---@class Cartographics
local Cartographics = {}

---@class CartographicsRow
---@field space KnowledgeSpace|"atlas"
---@field key integer|string
---@field record KnowledgeRecord
---@field what string
---@field name string
---@field level integer The level whose data it is
---@field first boolean
---@field price number

local GATHERED = { passive = true, scan = true, resolve = true, survey = true, docked = true, examined = true }

---What one record's data pays (0 when there is nothing new to sell): the price of its level less what
---its sold level already paid.
---@param record KnowledgeRecord
---@return number
function Cartographics.priceOf(record)
    local prices = GATHERED[record.how] and Prices[record.what]
    if not prices then return 0 end
    local best, paid = 0, 0
    for level, price in pairs(prices) do
        if level <= record.level and price > best then best = price end
        if record.sold and level <= record.sold and price > paid then paid = price end
    end
    local price = math.max(0, best - paid)
    return record.first and math.floor(price * DiscoveryDefs.FirstBonus) or price
end

local function systemName(id)
    local Genesis = require("Modules.History").Genesis.last
    local civ = Genesis and Genesis.model and Genesis.model.systems[id]
    return civ and civ.name or ("System " .. id)
end

local function nameOf(space, key, record)
    if space == "system" then return systemName(key) end
    if space == "field" then return NamedPlaces.fieldName(key) or ("Ore field " .. key) end
    local entity = Entity(key)
    if not Registry:hasEntity(entity) then return DiscoveryThings.kindName(record.what) end
    return DiscoveryThings.shownName(entity, DiscoveryThings.fullName(record.what, entity))
        or DiscoveryThings.kindName(record.what, entity)
end

---Every record the player holds, as (space, key, record, name): the live system's and the galaxy's
---(`Knowledge`), and the other systems' the atlas keeps (space "atlas", named by kind and system).
---@param each fun(space: string, key: any, record: KnowledgeRecord, name: fun(): string)
local function eachRecord(each)
    for _, space in ipairs({ "entity", "field", "system" }) do
        for key, record in pairs(Knowledge:all(space)) do
            each(space, key, record, function() return nameOf(space, key, record) end)
        end
    end
    for _, e in ipairs(Atlas:elsewhere()) do
        each("atlas", e.key, e.record, function()
            return string.format("%s, %s", DiscoveryThings.kindName(e.record.what), systemName(e.system))
        end)
    end
end

---The data the player can sell, the best paying first.
---@return CartographicsRow[]
function Cartographics.sellable()
    local rows = {}
    if not Knowledge:enabled() then return rows end
    eachRecord(function(space, key, record, name)
        local price = Cartographics.priceOf(record)
        if price > 0 then
            rows[#rows + 1] = {
                space = space, key = key, record = record, what = record.what, name = name(), level = record.level,
                first = record.first == true, price = price,
            }
        end
    end)
    table.sort(rows, function(a, b)
        if a.price ~= b.price then return a.price > b.price end
        return a.name < b.name
    end)
    return rows
end

local function account()
    local AccountManager = require("Modules.Economy.Managers.AccountManager")
    return AccountManager, AccountManager:accountOf(PlayerManager:getPlayer())
end

---Sells every row of `sellable` at `station`: paid into the player's account, each record's level
---marked sold. Reports `DataSold`. Returns the credits paid and the rows sold.
---@param station Entity|nil
---@return number credits, integer count
function Cartographics.sellAll(station)
    local rows = Cartographics.sellable()
    local total = 0
    for _, row in ipairs(rows) do
        total = total + row.price
        row.record.sold = row.level
    end
    if total <= 0 then return 0, 0 end
    local accounts, acct = account()
    accounts:deposit(acct, total, "exploration")
    Knowledge.version = Knowledge.version + 1
    WorldEvents:report("DataSold", { station = station, credits = total, count = #rows })
    return total, #rows
end

---What a chart of `kind` would teach: the things it raises, as { space, key, what, level } (none when
---the player knows it all already); for star charts, the systems as { space = "atlas", key = id }.
---@param kind "chart"|"survey"|"outlines"|"starcharts"
---@return table[]
function Cartographics.chartOf(kind)
    local out = {}
    if kind == "starcharts" then
        local graph = require("Modules.Discovery.Systems.DiscoverySystem").galaxy
        local here = Atlas.here
        local system = graph and here and graph.systems[here]
        for _, id in ipairs(system and system.links or {}) do
            local state, charted = Atlas:stateOf(id)
            if state == "unvisited" and not charted then
                out[#out + 1] = { space = "atlas", key = id, what = "system", level = Level.Located }
            end
        end
        return out
    end
    if kind == "outlines" then
        local graph = require("Modules.Discovery.Systems.DiscoverySystem").galaxy
        if not graph then return out end
        local seen = {}
        for id in pairs(Knowledge:all("system")) do
            for _, other in ipairs(graph.systems[id] and graph.systems[id].links or {}) do
                if not seen[other] and Knowledge:levelOf("system", other) < Level.Located then
                    seen[other] = true
                    out[#out + 1] = { space = "system", key = other, what = "system", level = Level.Located }
                end
            end
        end
        return out
    end
    local level = kind == "survey" and Level.Surveyed or Level.Located
    for _, thing in ipairs(DiscoveryThings.list()) do
        local w = thing.what
        if (w == "star" or w == "planet" or w == "moon" or w == "station")
            and Knowledge:levelOf(thing.space, thing.key) < level then
            out[#out + 1] = { space = thing.space, key = thing.key, what = w, level = level, entity = thing.entity }
        end
    end
    return out
end

---What a chart of `kind` costs.
---@param kind string
---@return number
function Cartographics.chartPrice(kind)
    return DiscoveryDefs.ChartPrices[kind] or 0
end

---Buys a chart: its price taken from the player's account, what it teaches learned as "bought" (data
---that never sells). False when there is nothing to learn or the player lacks the credits.
---@param kind "chart"|"survey"|"outlines"|"starcharts"
---@return boolean bought, integer learned
function Cartographics.buy(kind)
    local teaches = Cartographics.chartOf(kind)
    if #teaches == 0 then return false, 0 end
    local accounts, acct = account()
    if not accounts:withdraw(acct, Cartographics.chartPrice(kind), "exploration") then return false, 0 end
    for _, t in ipairs(teaches) do
        if t.space == "atlas" then
            Atlas:chart(t.key, "bought")
        else
            Knowledge:learn(t.space, t.key, t.level, "bought", t.what, { entity = t.entity })
        end
    end
    return true, #teaches
end

---The player's first discoveries, the latest first: { name, what, at }.
---@return table[]
function Cartographics.firsts()
    local out = {}
    eachRecord(function(_, _, record, name)
        if record.first then out[#out + 1] = { name = name(), what = record.what, at = record.at } end
    end)
    table.sort(out, function(a, b)
        if a.at ~= b.at then return a.at > b.at end
        return a.name < b.name
    end)
    return out
end

return Cartographics
