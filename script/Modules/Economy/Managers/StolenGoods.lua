local Items = require("Shared.Registries.Items")

--- Stolen goods and contraband (Config.game.smuggling).
---
--- What the player takes from a lawful ship -- a cargo demand, the wreck of
--- one they destroyed -- is hot for a while. Hot is kept per unit, with the
--- store the goods are in (StockComponent's hot lots): moving stolen goods
--- from the hold to a hangar takes their heat along, and goods the player
--- came by honestly are never held back with them. No market buys hot
--- units (only clean ones are sold); the pirates' fence does, at a cut.
--- Contraband is always unlawful. A security scan confiscates both from the
--- hold, except what a smuggler's hold hides (the `hiddenCargo` fit stat).
---@class (exact) StolenGoods
---@field isContraband fun(itemId: integer): boolean
---@field isIllicit fun(itemId: integer): boolean
---@field mark fun(stock: StockComponent, itemId: integer, units: integer, now: number)
---@field hot fun(stock: StockComponent|nil, itemId: integer, now: number): integer
---@field coolsAt fun(stock: StockComponent|nil, itemId: integer, now: number): number|nil
---@field sellable fun(stock: StockComponent|nil, itemId: integer, now: number): integer
---@field scan fun(hold: StockComponent, now: number, hidden?: number): { itemId: integer, units: integer, contraband: boolean }[], { id: integer, units: integer }[]
local StolenGoods = {}

local function cfg() return Config.game.smuggling end

--- Whether an item is contraband.
---@param itemId integer
---@return boolean
function StolenGoods.isContraband(itemId)
    local def = Items:getDefinition(itemId)
    return def ~= nil and def.group == cfg().contrabandGroup
end

local Fittings = nil

--- Whether an item is illicit: contraband, or smugglers' gear (a fitting
--- sold on the black market, or one that hides cargo from a scan). No
--- lawful station deals in it; pirate hideouts do.
---@param itemId integer
---@return boolean
function StolenGoods.isIllicit(itemId)
    if StolenGoods.isContraband(itemId) then return true end
    if not Fittings then Fittings = require("Shared.Registries.Fittings") end
    local fit = Fittings:forItem(itemId)
    if not fit then return false end
    local add = fit.effects and fit.effects.add
    return fit.blackMarket == true or (add ~= nil and (add.hiddenCargo or 0) > 0)
end

--- Goods just stolen, now in `stock`: hot from now.
---@param stock StockComponent
---@param itemId integer
---@param units integer
---@param now number the game clock
function StolenGoods.mark(stock, itemId, units, now)
    stock:addHot(itemId, units, now + cfg().hotTime)
end

--- How many units of an item in `stock` are hot now.
---@param stock StockComponent|nil
---@param itemId integer
---@param now number
---@return integer
function StolenGoods.hot(stock, itemId, now)
    return stock and stock:hotCount(itemId, now) or 0
end

--- When the last hot units of an item in `stock` cool (nil: none hot).
---@param stock StockComponent|nil
---@param itemId integer
---@param now number
---@return number|nil
function StolenGoods.coolsAt(stock, itemId, now)
    return stock and stock:hotUntil(itemId, now) or nil
end

--- How many units of an item in `stock` a market will take now: the clean
--- ones (none of contraband).
---@return integer
---@param stock StockComponent|nil
---@param itemId integer
---@param now number the game clock
function StolenGoods.sellable(stock, itemId, now)
    if not stock or StolenGoods.isContraband(itemId) then return 0 end
    return math.max(0, stock:count(itemId) - stock:hotCount(itemId, now))
end

--- What a scan of a hold finds: { itemId, units, contraband } each -- after
--- the smuggler's hold has hidden what it can (`hidden` m3, the goods
--- worth most per m3 first). Second result: how much it hid ({ id, units }).
---@param hold StockComponent
---@param now number
---@param hidden number|nil m3 a scan cannot see
---@return { itemId: integer, units: integer, contraband: boolean }[] found, { id: integer, units: integer }[] concealed
function StolenGoods.scan(hold, now, hidden)
    ---@type { itemId: integer, units: integer, contraband: boolean, volume: number, worth: number }[]
    local illegal = {}
    for _, entry in ipairs(hold:list()) do
        local id = entry.item.id
        local contraband = StolenGoods.isContraband(id)
        local units = contraband and entry.units or math.min(entry.units, hold:hotCount(id, now))
        if units > 0 then
            local volume = math.max(1e-6, entry.item.volume or entry.item.mass or 1)
            illegal[#illegal + 1] = { itemId = id, units = units, contraband = contraband, volume = volume,
                worth = (entry.item.startEquilibriumPrice or 1) / volume }
        end
    end
    table.sort(illegal, function(a, b) return a.worth > b.worth end)
    local room = hidden or 0
    ---@type { itemId: integer, units: integer, contraband: boolean }[]
    local found = {}
    ---@type { id: integer, units: integer }[]
    local concealed = {}
    for _, f in ipairs(illegal) do
        local hide = math.min(f.units, math.floor(room / f.volume + 1e-9))
        if hide > 0 then
            room = room - hide * f.volume
            concealed[#concealed + 1] = { id = f.itemId, units = hide }
        end
        if f.units - hide > 0 then
            found[#found + 1] = { itemId = f.itemId, units = f.units - hide, contraband = f.contraband }
        end
    end
    return found, concealed
end

return StolenGoods
