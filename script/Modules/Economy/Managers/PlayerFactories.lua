local Factions = require("Modules.NPC.Factions")
local StockComponent = require("Modules.Economy.Components.StockComponent")
local Economy = require("Modules.Economy.Components")
local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")
local ProductionDefinition = require("Shared.Types.ProductionDefinition")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local Reputation = require("Modules.NPC.Reputation")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local Copy = require("Shared.Copy")

--- The player's own industry: a hangar at every station they have used, and
--- the production lines they have rented there.
---
--- A station rents out `Config.game.factory.rentableLines` of its lines. A
--- rented line runs the recipe the player chose, taking its inputs from the
--- player's hangar at that station and putting the outputs back in it, and
--- the station takes a cut of each finished run (`rentShare` of what the run
--- is worth, at least `rentMinFee`). Holding a lease costs nothing: an unfed
--- line just sits there.
---
--- A rented line needs hands like any other, out of the station's
--- `Workforce`, and the station's own lines claim first
--- (`ProductionSystem:update` runs before this). So a lawless system with no
--- workers has nothing running, the player's line included.
---
--- This lives beside `PlayerWallet` and `PlayerCargo` rather than on the
--- station entities: stations are destroyed and rebuilt when a system is
--- generated again, and a hangar has to outlive that. Everything is keyed by
--- a station key (`system id:station index`), which is stable because a
--- system's stations are built from the system's own seed.
---@class (exact) PlayerFactoryLease
---@field id integer
---@field progress number
---@field running boolean
---@field crewed? boolean
---@field runs? integer
---@field isCopy? boolean
---@field auto? boolean

---@class (exact) PlayerFactoryStation
---@field hangar StockComponent
---@field leases PlayerFactoryLease[]
---@field lastTick? number
---@field rentableLines? integer

---@class (exact) PlayerFactoryEvent
---@field text string
---@field good? boolean
---@field kind? string
---@field alert? string

---@class (exact) ReprocessPreview
---@field batches integer
---@field consumed integer
---@field oreUsed? integer
---@field outputs { item: ItemDefinition, count: integer }[]
---@field tax integer
---@field yield number

---@class (exact) ReprocessableOreRow
---@field item ItemDefinition
---@field inHangar integer
---@field inHold integer
---@field total integer
---@field orePerBatch integer
---@field preview ReprocessPreview|nil

---@class (exact) PlayerFactoryLeaseStatus
---@field index integer
---@field recipe ProductionDefinition
---@field running boolean
---@field progress number
---@field crewed boolean
---@field fee integer
---@field waiting boolean
---@field runs integer|nil
---@field hangarFull boolean

---@class (exact) PlayerFactories
---@field stations table<string, PlayerFactoryStation>
---@field pool StockComponent|nil
---@field isRentable fun(recipe: ProductionDefinition|nil): boolean
local PlayerFactories = {
    ---@type table<string, PlayerFactoryStation>
    stations = {},
    --- Pooled Storage (SovereignResearch): the one store every station of
    --- the player's own shares, once researched
    ---@type StockComponent|nil
    pool = nil,
}

--- The faction's research, required late (it requires this).
---@return SovereignResearch
local function research() return require("Modules.NPC.SovereignResearch") end

--- The Foremen at the player's own stations, required late (it requires this).
---@return Logistics
local function logistics() return require("Modules.Economy.Managers.Logistics") end

---@type ProductionDefinition[]|nil
local offeredCache = nil

local reprocessOresCache = {
    valid = false,
    ---@type Entity|nil
    station = nil,
    ---@type string|nil
    key = nil,
    ---@type StockComponent|nil
    hangar = nil,
    hangarVersion = -1,
    ---@type StockComponent|nil
    hold = nil,
    holdVersion = -1,
    yield = -1,
    taxRate = -1,
    ---@type ReprocessableOreRow[]
    rows = {},
}

local reprocessCountCache = {
    valid = false,
    ---@type string|nil
    key = nil,
    ---@type StockComponent|nil
    hangar = nil,
    hangarVersion = -1,
    ---@type StockComponent|nil
    hold = nil,
    holdVersion = -1,
    count = 0,
}

--- A new game: no hangars, no leases, starter blueprints only.
function PlayerFactories:reset()
    self.stations = {}
    self.pool = nil
    offeredCache = nil
    reprocessOresCache.valid = false
    reprocessOresCache.station = nil
    reprocessOresCache.key = nil
    reprocessOresCache.hangar = nil
    reprocessOresCache.hold = nil
    reprocessOresCache.rows = {}
    reprocessCountCache.valid = false
    reprocessCountCache.key = nil
    reprocessCountCache.hangar = nil
    reprocessCountCache.hold = nil
    reprocessCountCache.count = 0
    PlayerBlueprints:reset()
end

--- What one station's storage holds: more at the player's own once
--- Storage Expansion is researched.
---@param key string
---@return number
function PlayerFactories:capacityFor(key)
    local cap = Config.game.factory.hangarCapacity
    if research().isOwnKey(key) then cap = cap * research():scale("storage") end
    return cap
end

--- The pooled store's size: half again the storage of the player's
--- stations put together.
---@return number
function PlayerFactories:poolCapacity()
    local per = Config.game.factory.hangarCapacity * research():scale("storage")
    return per * math.max(1, research().ownStationCount()) * Config.game.sovereignGear.poolFactor
end

--- Move everything from one store into the pool, room or not (it was
--- held before; hot goods stay hot).
---@param pool StockComponent
---@param from StockComponent
local function merge(pool, from)
    local cap = pool:getCapacity()
    pool:setCapacity(nil)
    for _, row in ipairs(from:list()) do from:moveTo(pool, row.item.id, row.units, 0) end
    pool:setCapacity(cap)
end

--- Pooled Storage researched: every station of the player's own takes its
--- storage into one shared store.
function PlayerFactories:poolStorage()
    if self.pool then return end
    local pool = StockComponent(self:poolCapacity())
    pool:setBerths(true)
    for key, record in pairs(self.stations) do
        if research().isOwnKey(key) then
            merge(pool, record.hangar)
            record.hangar = pool
        end
    end
    self.pool = pool
end

--- The player's things at one station, made on demand.
---@param key string
---@return PlayerFactoryStation
function PlayerFactories:at(key)
    local record = self.stations[key]
    if not record then
        record = {
            hangar = StockComponent(self:capacityFor(key)),
            leases = {},
        }
        -- Hulls bought or built here wait in berths beside the hangar
        record.hangar:setBerths(true)
        self.stations[key] = record
    end
    if research().isOwnKey(key) then
        local pool = self.pool
        if pool then
            -- A station that became the player's after pooling joins it
            if record.hangar ~= pool then
                merge(pool, record.hangar)
                record.hangar = pool
            end
            pool:setCapacity(self:poolCapacity())
        else
            record.hangar:setCapacity(self:capacityFor(key))
        end
    end
    return record
end

--- The player's hangar at a station.
---@param key string
---@return StockComponent
function PlayerFactories:hangar(key)
    return self:at(key).hangar
end

--- The lines the player is renting there: `{ id, progress, running, crewed }`.
---@param key string
---@return PlayerFactoryLease[]
function PlayerFactories:leases(key)
    return self:at(key).leases
end

--- Total factory lines available to the player at this station (scaled by
--- station archetype for larger NPC structures, or the outpost's own count).
---@param key string
---@param station Entity|nil
---@return integer
function PlayerFactories:totalLines(key, station)
    if PlayerStations.isOwnedKey(key) then
        return PlayerStations:lines(key)
    end
    local record = key and self.stations[key]
    if station and station.stationArchetype then
        local map = Config.game.production and Config.game.production.archetypes
        local profile = (map and map[station.stationArchetype]) --[[@as { rentableLines?: integer }|nil]]
        if profile and profile.rentableLines then
            if record then record.rentableLines = profile.rentableLines end
            return profile.rentableLines
        end
    end
    if record and record.rentableLines then
        return record.rentableLines
    end
    return Config.game.factory.rentableLines
end

--- How many more lines this station will rent out.
---@param key string
---@param station Entity|nil
---@return integer
function PlayerFactories:freeLines(key, station)
    local lines = self:totalLines(key, station)
    return math.max(0, lines - #self:leases(key))
end

--- Whether a recipe can be rented on an NPC station manufacturing line:
--- non-waste Powerplant, Factory, or Hullworks recipes that take inputs.
---@param recipe ProductionDefinition|nil
---@return boolean
function PlayerFactories.isRentable(recipe)
    if not recipe then return false end
    local Class = ProductionDefinition.Class
    if recipe.class ~= Class.Factory
        and recipe.class ~= Class.Hullworks
        and recipe.class ~= Class.Powerplant then
        return false
    end
    local inputs = recipe.inputs
    if not inputs or #inputs == 0 then return false end
    local isWasteRecycle = recipe.class == Class.Powerplant
        and #inputs == 1
        and inputs[1].item ~= nil
        and inputs[1].item.group == "Waste"
    return not isWasteRecycle
end

--- All manufacturable blueprints available to run at this station.
--- Removes the old 6,000 CR input cap and random 6-recipe restriction: any
--- station with manufacturing lines can run any rentable Powerplant (non-waste,
--- with inputs), Factory, or Hullworks blueprint you have unlocked (or buy the
--- permanent schematic right in the Industry tab).
---@param station Entity
---@param key string|nil the station key (an outpost offers its whole specialisation)
---@return ProductionDefinition[]
function PlayerFactories:offered(station, key)
    if key and station and not PlayerStations.isOwnedKey(key) then
        local record = self:at(key)
        record.rentableLines = self:totalLines(key, station)
    end
    if key and PlayerStations.isOwnedKey(key) then return PlayerStations:recipes(key) end
    if offeredCache then return offeredCache end
    ---@type ProductionDefinition[]
    local offers = {}
    local Class = ProductionDefinition.Class
    for _, recipe in ipairs(Productions:getAll()) do
        if PlayerFactories.isRentable(recipe) then
            offers[#offers + 1] = recipe
        end
    end
    local classOrder = { [Class.Powerplant] = 1, [Class.Factory] = 2, [Class.Hullworks] = 3 }
    table.sort(offers, function(a, b)
        local oa, ob = classOrder[a.class] or 9, classOrder[b.class] or 9
        if oa ~= ob then return oa < ob end
        return a.id < b.id
    end)
    offeredCache = offers
    return offers
end

--- Move any inputs missing from `hangar` for `runs` of `recipe` out of the
--- player's ship hold (`PlayerCargo`) into `hangar` (while docked).
---@param self PlayerFactories
---@param key string
---@param recipe ProductionDefinition
---@param runs integer
local function stageInputsFromHold(self, key, recipe, runs)
    local hold = PlayerCargo and PlayerCargo.get and PlayerCargo:get()
    if not hold then return end
    local hangar = self:hangar(key)
    for _, entry in ipairs(recipe.inputs) do
        local need = entry.count * runs
        local have = hangar:count(entry.item.id)
        local short = math.max(0, need - have)
        if short > 0 then
            local inHold = hold:count(entry.item.id)
            local room = hangar:getRoomFor(entry.item.id)
            local move = math.min(short, inHold, room)
            if move > 0 then
                local removed = hold:remove(entry.item.id, move)
                if removed > 0 then
                    hangar:add(entry.item.id, removed)
                end
            end
        end
    end
end

--- Rent a line to run `recipeId`: `runs` times (a job, which ends when they
--- are done), or over and over until it is given back (nil).
--- Consumes an Overclocked BPC run if the player doesn't own the permanent
--- schematic (or opts into `useCopy`). When `stageFromHold` is true (docked
--- UI), any needed inputs currently in the ship's cargo hold are staged into
--- the station hangar automatically so jobs keep running if you undock.
---@param key string
---@param recipeId integer
---@param runs integer|nil
---@param useCopy boolean|nil
---@param stageFromHold boolean|nil
---@return boolean leased, string|nil reason
function PlayerFactories:lease(key, recipeId, runs, useCopy, stageFromHold)
    local recipe = Productions:getDefinition(recipeId)
    if not recipe then return false, "no such recipe" end
    if self:freeLines(key) <= 0 then return false, "this station has no line free" end
    if runs ~= nil and runs < 1 then return false, "no runs" end

    local outpost = PlayerStations.isOwnedKey(key)
    local isCopy = false
    if not outpost then
        if useCopy or not PlayerBlueprints:owns(recipeId) then
            local availCopies = PlayerBlueprints:copyRuns(recipeId)
            if availCopies <= 0 then
                return false, "learn this recipe first"
            end
            runs = math.min(runs or 1, availCopies)
            for _ = 1, runs do PlayerBlueprints:consumeCopy(recipeId) end
            isCopy = true
        end
    end

    if stageFromHold then
        stageInputsFromHold(self, key, recipe, runs or 1)
    end

    table.insert(self:leases(key), {
        id = recipeId,
        progress = 0,
        running = false,
        runs = runs,
        isCopy = isCopy,
    })
    return true
end

--- How many runs of a recipe the hangar (and optionally the docked ship's
--- cargo hold) holds the inputs for.
---@param key string
---@param recipe ProductionDefinition
---@param includeHold boolean|nil
---@return integer
function PlayerFactories:runsPossible(key, recipe, includeHold)
    local hangar = self:hangar(key)
    local hold = includeHold and PlayerCargo and PlayerCargo.get and PlayerCargo:get() or nil
    ---@type integer|nil
    local runs = nil
    for _, entry in ipairs(recipe.inputs) do
        local have = hangar:count(entry.item.id) + (hold and hold:count(entry.item.id) or 0)
        local canRun = math.floor(have / entry.count)
        if runs == nil or canRun < runs then runs = canRun end
    end
    return runs or 0
end

--- Give a line back. Whatever a run in progress had taken is lost, as it
--- would be.
---@param key string
---@param index integer which lease
---@return boolean released
function PlayerFactories:release(key, index)
    local leases = self:leases(key)
    if not leases[index] then return false end
    table.remove(leases, index)
    return true
end

--- What a finished run is worth, at equilibrium prices: what the station's
--- cut is taken from (excluding Waste-group byproducts).
---@param recipe ProductionDefinition
---@return number
local function outputValue(recipe)
    local value = 0
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.group ~= "Waste" then
            local price = entry.item.startEquilibriumPrice or Config.game.trade.defaultPrice
            value = value + price * entry.count
        end
    end
    return value
end

--- The station's cut of one run (reduced by Mastery; none at the player's own
--- outpost; an Overclocked BPC's by Config.game.progression.copies.fee).
---@param recipe ProductionDefinition
---@param key string|nil
---@param isCopy boolean|nil
---@return integer
function PlayerFactories:feeFor(recipe, key, isCopy)
    if PlayerStations.isOwnedKey(key) then return 0 end
    local cfg = Config.game.factory
    local feeMult = isCopy and PlayerBlueprints.copyBonus().feeMult
        or (PlayerBlueprints:mastery(recipe.id).feeMult or 1.0)
    if feeMult <= 0 then return 0 end
    local raw = outputValue(recipe) * cfg.rentShare * feeMult * ProfessionTracks:discountMultiplier("industrialist")
    return math.max(cfg.rentMinFee, math.ceil(raw))
end

------------------------------------------------------------------------------
-- Direct Ore Reprocessing (miner -> mineral career loop)

---@class (exact) ReprocessEntry
---@field oreItem ItemDefinition
---@field orePerBatch integer
---@field outputs { item: ItemDefinition, count: integer }[]

---@type table<integer, ReprocessEntry>|nil
local reprocessCache = nil

--- Build map: raw ore itemId -> { orePerBatch, outputs = { { item, count } } }
--- derived directly from `Refinery` recipes (excluding Energy Cells & Waste).
---@return table<integer, ReprocessEntry>
local function reprocessTable()
    if reprocessCache then return reprocessCache end
    ---@type table<integer, ReprocessEntry>
    reprocessCache = {}
    for _, recipe in ipairs(Productions:ofClass(ProductionDefinition.Class.Refinery)) do
        local oreEntry = nil
        for _, inp in ipairs(recipe.inputs) do
            if inp.item.group ~= "Consumable" then
                oreEntry = inp
                break
            end
        end
        if oreEntry then
            ---@type { item: ItemDefinition, count: integer }[]
            local outs = {}
            for _, out in ipairs(recipe.outputs) do
                if out.item.group ~= "Waste" then
                    outs[#outs + 1] = { item = out.item, count = out.count }
                end
            end
            if #outs > 0 then
                reprocessCache[oreEntry.item.id] = {
                    oreItem = oreEntry.item,
                    orePerBatch = oreEntry.count,
                    outputs = outs,
                }
            end
        end
    end
    -- Also include waste-recycling Powerplant recipes (e.g. Waste Recycler: Waste -> Energy Cell)
    for _, recipe in ipairs(Productions:ofClass(ProductionDefinition.Class.Powerplant)) do
        if #recipe.inputs == 1 and recipe.inputs[1].item and recipe.inputs[1].item.group == "Waste" then
            local inp = recipe.inputs[1]
            ---@type { item: ItemDefinition, count: integer }[]
            local outs = {}
            for _, out in ipairs(recipe.outputs) do
                if out.item.group ~= "Waste" then
                    outs[#outs + 1] = { item = out.item, count = out.count }
                end
            end
            if #outs > 0 then
                reprocessCache[inp.item.id] = {
                    oreItem = inp.item,
                    orePerBatch = inp.count,
                    outputs = outs,
                }
            end
        end
    end
    return reprocessCache
end

--- Effective reprocessing yield (0..1) at this station.
---@param station Entity|nil
---@param key string|nil
---@return number yield, number taxRate
function PlayerFactories:reprocessRates(station, key)
    local cfg = Config.game.factory
    if PlayerStations.isOwnedKey(key) then
        return math.min(0.98, (cfg.reprocessOutpostYield or 0.88) + research():bonus("reprocessYield")), 0.0
    end
    local yield = cfg.reprocessBaseYield or 0.72
    -- Refinery stations give a +5% bonus
    local prod = station and station:get(Economy.Production)
    for _, recipe in ipairs(prod and prod:getRecipes() or {}) do
        if recipe.class == ProductionDefinition.Class.Refinery then
            yield = yield + 0.05
            break
        end
    end
    -- Positive faction standing adds up to +8%
    local standing = math.max(0, Reputation:get(Factions.here(Config.game.docking.owner or Factions.Security)) or 0)
    yield = math.min(0.92, yield + math.min(0.08, standing * 0.08))
    local taxRate = (cfg.reprocessTax or 0.05) * ProfessionTracks:discountMultiplier("industrialist")
    return yield, taxRate
end

--- Number of distinct reprocessable ore types currently held in the station
--- hangar + active ship hold (cached without building reprocess previews).
---@param key string
---@return integer
function PlayerFactories:reprocessableOreCount(key)
    local hangar = self:hangar(key)
    local hold = PlayerCargo:get()
    local hangarVersion = hangar and (hangar.version or 0) or -1
    local holdVersion = hold and (hold.version or 0) or -1
    if reprocessCountCache.valid
        and reprocessCountCache.key == key
        and reprocessCountCache.hangar == hangar
        and reprocessCountCache.hangarVersion == hangarVersion
        and reprocessCountCache.hold == hold
        and reprocessCountCache.holdVersion == holdVersion
    then
        return reprocessCountCache.count
    end
    local tbl = reprocessTable()
    local count = 0
    for itemId in pairs(tbl) do
        if (hangar and hangar:count(itemId) or 0) + (hold and hold:count(itemId) or 0) > 0 then
            count = count + 1
        end
    end
    reprocessCountCache.valid = true
    reprocessCountCache.key = key
    reprocessCountCache.hangar = hangar
    reprocessCountCache.hangarVersion = hangarVersion
    reprocessCountCache.hold = hold
    reprocessCountCache.holdVersion = holdVersion
    reprocessCountCache.count = count
    return count
end

--- All reprocessable ores currently held in the station hangar + active ship hold.
---@param station Entity|nil
---@param key string
---@return ReprocessableOreRow[]
function PlayerFactories:reprocessableOres(station, key)
    local hangar = self:hangar(key)
    local hold = PlayerCargo:get()
    local hangarVersion = hangar and (hangar.version or 0) or -1
    local holdVersion = hold and (hold.version or 0) or -1
    local yield, taxRate = self:reprocessRates(station, key)
    if reprocessOresCache.valid
        and reprocessOresCache.station == station
        and reprocessOresCache.key == key
        and reprocessOresCache.hangar == hangar
        and reprocessOresCache.hangarVersion == hangarVersion
        and reprocessOresCache.hold == hold
        and reprocessOresCache.holdVersion == holdVersion
        and reprocessOresCache.yield == yield
        and reprocessOresCache.taxRate == taxRate
    then
        return reprocessOresCache.rows
    end
    local tbl = reprocessTable()
    ---@type ReprocessableOreRow[]
    local rows = {}
    for itemId, info in pairs(tbl) do
        local inHangar = hangar:count(itemId)
        local inHold = hold:count(itemId)
        local total = inHangar + inHold
        if total > 0 then
            local preview = self:reprocessPreview(station, key, itemId, total)
            rows[#rows + 1] = {
                item = info.oreItem,
                inHangar = inHangar,
                inHold = inHold,
                total = total,
                orePerBatch = info.orePerBatch,
                preview = preview,
            }
        end
    end
    table.sort(rows, function(a, b) return a.item.id < b.item.id end)
    reprocessOresCache.valid = true
    reprocessOresCache.station = station
    reprocessOresCache.key = key
    reprocessOresCache.hangar = hangar
    reprocessOresCache.hangarVersion = hangarVersion
    reprocessOresCache.hold = hold
    reprocessOresCache.holdVersion = holdVersion
    reprocessOresCache.yield = yield
    reprocessOresCache.taxRate = taxRate
    reprocessOresCache.rows = rows
    return rows
end

--- Preview reprocessing `units` of `itemId`.
---@param station Entity|nil
---@param key string
---@param itemId integer
---@param units integer
---@return ReprocessPreview|nil
function PlayerFactories:reprocessPreview(station, key, itemId, units)
    local info = reprocessTable()[itemId]
    if not info then return nil end
    local yield, taxRate = self:reprocessRates(station, key)
    local batches = math.floor((units or 0) / info.orePerBatch)
    if batches <= 0 then
        return { batches = 0, consumed = 0, outputs = {}, tax = 0, yield = yield }
    end
    ---@type { item: ItemDefinition, count: integer }[]
    local outs = {}
    local outVal = 0
    for _, o in ipairs(info.outputs) do
        local qty = math.max(1, math.floor(o.count * batches * yield + 0.0001))
        outs[#outs + 1] = { item = o.item, count = qty }
        outVal = outVal + qty * (o.item.startEquilibriumPrice or Config.game.trade.defaultPrice)
    end
    local tax = taxRate > 0 and math.max(1, math.floor(outVal * taxRate + 0.5)) or 0
    return {
        batches = batches,
        consumed = batches * info.orePerBatch,
        outputs = outs,
        tax = tax,
        yield = yield,
    }
end

--- Instantly reprocess `units` of `itemId` (drawing from hangar first, then
--- ship hold) and deposit the refined minerals into the station hangar.
---@param station Entity|nil
---@param key string
---@param itemId integer
---@param units integer
---@return boolean ok, string message
function PlayerFactories:reprocess(station, key, itemId, units)
    local preview = self:reprocessPreview(station, key, itemId, units)
    if not preview or preview.batches <= 0 then
        return false, "not enough ore for a batch"
    end
    if preview.tax > 0 and not PlayerWallet:has(preview.tax) then
        return false, string.format("need %s for reprocessing fee", PlayerWallet.format(preview.tax))
    end
    local hangar = self:hangar(key)
    local hold = PlayerCargo:get()
    local available = hangar:count(itemId) + hold:count(itemId)
    if available < preview.consumed then
        return false, "not enough ore on hand"
    end

    -- Check hangar room for outputs (by volume)
    local addedVol = 0
    for _, o in ipairs(preview.outputs) do
        addedVol = addedVol + o.count * (o.item.volume or o.item.mass or 1)
    end
    local takenFromHangar = math.min(hangar:count(itemId), preview.consumed)
    local srcDef = Items:getDefinition(itemId)
    local freedVol = takenFromHangar * ((srcDef and (srcDef.volume or srcDef.mass)) or 1)
    if hangar:getFreeVolume() + freedVol < addedVol then
        return false, "not enough storage space for refined minerals"
    end

    if preview.tax > 0 then
        PlayerWallet:remove(preview.tax, "Reprocessing fee")
    end
    local rem = preview.consumed
    if takenFromHangar > 0 then
        hangar:remove(itemId, takenFromHangar)
        rem = rem - takenFromHangar
    end
    if rem > 0 then
        hold:remove(itemId, rem)
    end

    ---@type string[]
    local parts = {}
    for _, o in ipairs(preview.outputs) do
        hangar:add(o.item.id, o.count)
        parts[#parts + 1] = string.format("%d %s", o.count, o.item.displayName)
    end
    require("Modules.Progression.Academy"):note("reprocess")
    ProfessionTracks:addXp("industrialist", math.max(1, preview.batches * 2), Meridian)
    return true, string.format("Reprocessed %d ore → %s", preview.consumed, table.concat(parts, ", "))
end

---@param hangar StockComponent
---@param recipe ProductionDefinition
---@return boolean
local function hasInputs(hangar, recipe)
    for _, entry in ipairs(recipe.inputs) do
        if hangar:count(entry.item.id) < entry.count then return false end
    end
    return true
end

---@param hangar StockComponent
---@param recipe ProductionDefinition
---@return boolean taken
local function takeInputs(hangar, recipe)
    if not hasInputs(hangar, recipe) then return false end
    for _, entry in ipairs(recipe.inputs) do
        hangar:remove(entry.item.id, entry.count)
    end
    return true
end

---@param hangar StockComponent
---@param recipe ProductionDefinition
---@return boolean
local function hasRoomForOutputs(hangar, recipe)
    for _, entry in ipairs(recipe.outputs) do
        -- (Waste never holds a run up: what does not fit goes to the station)
        if entry.item.group ~= "Waste" and hangar:getRoomFor(entry.item.id) < entry.count then return false end
    end
    return true
end

--- Move the player's lines on at one station. At a generated station, call
--- it after `ProductionSystem:update`, which claims the station's crew for
--- its own lines first. The player's own outposts need no entity (their
--- lines are always crewed): `runOutposts` moves them on wherever the
--- player is.
---@param station Entity|nil the station entity, for its crew and its cut (nil: an outpost)
---@param key string the station key
---@param dt number real seconds
---@return PlayerFactoryEvent[] events for the player to be told about
function PlayerFactories:update(station, key, dt)
    ---@type PlayerFactoryEvent[]
    local events = {}
    local record = self.stations[key]
    if not record or #record.leases == 0 then return events end
    local cfg = Config.game.production
    local scaled = dt * cfg.timeScale
    if scaled <= 0 then return events end

    local hangar = record.hangar
    local workforce = station and station:get(Economy.Workforce)
    local needed = cfg.workersPerLine

    local index = 1
    while index <= #record.leases do
        local lease = record.leases[index]
        local recipe = Productions:getDefinition(lease.id)
        local released = false
        if recipe then
            lease.crewed = not workforce or workforce:claim(needed)
            local mastery = PlayerBlueprints:mastery(recipe.id)
            local factoryCfg = Config.game.factory
            local speedMult = (lease.isCopy and PlayerBlueprints.copyBonus().speedMult or (mastery.speedMult or 1.0))
                * (factoryCfg.playerSpeedBonus or 1.0)
            -- (faster at the player's own stations with Assembly Lines)
            if research().isOwnKey(key) then speedMult = speedMult * research():scale("industrySpeed") end
            -- (its role's lines, and seasoned Foremen's, faster)
            if PlayerStations.isOwnedKey(key) then speedMult = speedMult * logistics():speedFor(key, recipe, lease.auto) end
            local left = lease.crewed and (scaled * speedMult) or 0
            -- A long step (coming back to a system) can finish several runs
            while left > 0 do
                if not lease.running then
                    if hasRoomForOutputs(hangar, recipe) and takeInputs(hangar, recipe) then
                        if PlayerStations.isOwnedKey(key) then logistics():used(key, recipe) end
                        lease.running = true
                        lease.progress = 0
                    else
                        break
                    end
                end
                local remaining = recipe.duration - lease.progress
                if left < remaining then
                    lease.progress = lease.progress + left
                    left = 0
                else
                    left = left - remaining
                    lease.running = false
                    lease.progress = 0
                    -- The station takes its cut of the run; if the credits
                    -- are not there it keeps the goods and the lease ends
                    local fee = self:feeFor(recipe, key, lease.isCopy)
                    if fee == 0 or PlayerWallet:remove(fee, "Factory fee: " .. recipe.displayName) then
                        PlayerBlueprints:recordCompletion(recipe.id)
                        if PlayerStations.isOwnedKey(key) then PlayerStations:recordProduction(key, 1) end
                        require("Modules.Progression.Academy"):note("factoryRun")
                        ProfessionTracks:addXp("industrialist", math.max(2, math.floor(outputValue(recipe) / 500)), Meridian)
                        local bonusChance = (factoryCfg.playerBonusChance or 0) + (mastery.bonusChance or 0)
                        local bonusUnit = bonusChance > 0 and math.random() < bonusChance
                        for idx, entry in ipairs(recipe.outputs) do
                            local qty = entry.count + ((idx == 1 and bonusUnit) and 1 or 0)
                            local added = hangar:add(entry.item.id, qty)
                            if added > 0 and hangar:isBerthed(entry.item.id) then
                                events[#events + 1] = {
                                    text = string.format("%s ready at the station that built it: %s tab, FIT OUT.",
                                        entry.item.displayName, Copy.stationTabLabel("hangar")),
                                    good = true,
                                }
                            end
                            if added < qty and station then
                                StationTradeSystem:deliver(station, entry.item.id, qty - added)
                                events[#events + 1] = {
                                    text = string.format("Storage full: %d %s went to the station",
                                        qty - added, entry.item.displayName),
                                }
                            elseif added < qty then
                                -- (an outpost's own: kept, over the top)
                                hangar:restore(entry.item.id, qty - added)
                            end
                        end
                        -- A job of so many runs ends with its last
                        if lease.runs then
                            lease.runs = lease.runs - 1
                            if lease.runs <= 0 then
                                table.remove(record.leases, index)
                                released = true
                                events[#events + 1] = {
                                    kind = "job_done",
                                    text = string.format("Job done: %s", recipe.displayName),
                                }
                                break
                            end
                        end
                    else
                        for _, entry in ipairs(recipe.outputs) do
                            if station then StationTradeSystem:deliver(station, entry.item.id, entry.count) end
                        end
                        table.remove(record.leases, index)
                        released = true
                        events[#events + 1] = {
                            text = string.format("%s: the fee of %s went unpaid; the lease is up.",
                                recipe.displayName, PlayerWallet.format(fee)),
                        }
                        break
                    end
                end
            end
        else
            table.remove(record.leases, index)
            released = true
        end
        if not released then index = index + 1 end
    end
    return events
end

--- Credit the time the player was away from a generated station's system
--- (the station is not simulated meanwhile): a lease keeps working while they are
--- out of the system, up to `Config.game.factory.offlineCatchUpMax` seconds
--- of it. Called when a system is populated again.
---@param station Entity
---@param key string
---@param now number the game's running clock, in seconds
---@return PlayerFactoryEvent[] events
function PlayerFactories:catchUp(station, key, now)
    local record = self.stations[key]
    if not record then return {} end
    -- (the player's own outposts never stop: `runOutposts`)
    if PlayerStations.isOwnedKey(key) then return {} end
    local last = record.lastTick
    record.lastTick = now
    if not last then return {} end
    local away = math.min(now - last, Config.game.factory.offlineCatchUpMax)
    if away <= 0 then return {} end
    if #record.leases == 0 then return {} end
    local workforce = station:get(Economy.Workforce)
    if workforce then workforce:beginTick() end
    return self:update(station, key, away / Config.game.production.timeScale)
end

--- Every outpost of the player's, wherever the player is: the Foremen's
--- wages and plans, then the lines. Nothing about an outpost waits for the
--- player to come back.
---@param dt number game seconds
---@return PlayerFactoryEvent[] events
function PlayerFactories:runOutposts(dt)
    ---@type PlayerFactoryEvent[]
    local events = {}
    for _, outpost in ipairs(PlayerStations:all()) do
        local key = PlayerStations.keyOf(outpost.id)
        logistics():tick(key, dt, events)
        for _, event in ipairs(self:update(nil, key, dt)) do events[#events + 1] = event end
    end
    return events
end

--- Note that this station is being ticked live, so `catchUp` does not credit
--- the same time twice.
---@param key string
---@param now number
function PlayerFactories:mark(key, now)
    local record = self.stations[key]
    if record then record.lastTick = now end
end

--- The leases at a station, for the docked screen: `{ index, recipe, running,
--- progress, crewed, fee, waiting }`.
---@param key string
---@return PlayerFactoryLeaseStatus[]
function PlayerFactories:status(key)
    ---@type PlayerFactoryLeaseStatus[]
    local rows = {}
    for index, lease in ipairs(self:leases(key)) do
        local recipe = Productions:getDefinition(lease.id)
        if recipe then
            local hangar = self:hangar(key)
            rows[#rows + 1] = {
                index = index,
                recipe = recipe,
                running = lease.running,
                progress = recipe.duration > 0 and math.min(1, lease.progress / recipe.duration) or 0,
                crewed = lease.crewed ~= false,
                fee = self:feeFor(recipe, key),
                waiting = not lease.running and not hasInputs(hangar, recipe),
                runs = lease.runs, -- left to make (nil: until stopped)
                hangarFull = not lease.running and not hasRoomForOutputs(hangar, recipe),
            }
        end
    end
    return rows
end

--- What is missing from the hangar for one run of a recipe, in words
--- ("Siderite x4, Energy Cell x2"), or nil when everything is there.
---@param key string
---@param recipe ProductionDefinition
---@return string|nil
function PlayerFactories:missingFor(key, recipe)
    local hangar = self:hangar(key)
    ---@type string[]
    local parts = {}
    for _, entry in ipairs(recipe.inputs) do
        local short = entry.count - hangar:count(entry.item.id)
        if short > 0 then
            parts[#parts + 1] = string.format("%s ×%d", entry.item.displayName, short)
        end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, ", ")
end

--- Everything the player has in hangars, for a count on the HUD.
---@return integer stations, integer units
function PlayerFactories:totals()
    local count, units = 0, 0
    ---@type table<StockComponent, boolean>
    local seen = {}
    for _, record in pairs(self.stations) do
        -- (the pooled store once, however many stations share it)
        local total = seen[record.hangar] and 0 or record.hangar:getTotalUnits()
        seen[record.hangar] = true
        if total > 0 or #record.leases > 0 then
            count = count + 1
            units = units + total
        end
    end
    return count, units
end

return PlayerFactories
