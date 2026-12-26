local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local NameComponent       = require("Modules.Core.Components.NameComponent")
local Economy             = require("Modules.Economy.Components")
local InventoryManager    = require("Modules.Economy.Managers.InventoryManager")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local ShipBrief           = require("Modules.Player.Managers.ShipBrief")
local Salvage             = require("Modules.Salvage.Components")
local WreckLogs           = require("Modules.Salvage.Managers.WreckLogs")
local SensorComponents    = require("Modules.Sensors.Components")
local StartPrices         = require("Shared.Economy.StartPrices")
local Items               = require("Shared.Registries.Items")

---What an aimed scan reads of a ship or a wreck, from what is true of it now: who it is from afar (`Who`),
---and from close by what it carries and a wreck's log (`Full`), unless its black box locks the log. What the
---player's scans have read stays known while the thing is there (`ScanRecord`): who it is as it is now, its
---cargo as it was at the last read.
---@class ScanReads
local ScanReads = {}

-- The sensor tiers a scan reads.
ScanReads.Who, ScanReads.Full = 3, 4

---@class ScanWho
---@field name string|nil
---@field kind string "ship" or "wreck"
---@field hull integer|nil Its hull size (`Enums.ShipHulls`)
---@field faction Entity|nil The faction a ship flies for
---@field captain string|nil Who flies a ship
---@field work string|nil What a ship does

---@class ScanCargo
---@field item integer
---@field units integer

---@class ScanRead
---@field level integer `Who` or `Full`
---@field who ScanWho
---@field cargo ScanCargo[]|nil What it carries, the dearest first; a full scan's
---@field log WreckLogComponent|nil How a wreck's ship was lost, for one whose log is open; a full scan's
---@field locked boolean|nil The wreck's log is locked in its black box (`WreckLogs.isLocked`); a full scan's
---@field at number|nil When it was read, for what is known of it (`known`)

---Whether a scan can read a thing: a ship, or a wreck (not its hulk).
---@param entity Entity|nil
---@return boolean
function ScanReads.reads(entity)
    return entity ~= nil and Registry:hasEntity(entity)
        and (entity:get(ConstructComponents.ShipData) ~= nil or entity:get(Salvage.Wreck) ~= nil)
end

---What a thing carries now.
---@param entity Entity
---@return table<integer, integer> cargo Item id -> units
local function cargoOf(entity)
    local cargo = {}
    local wreck = entity:get(Salvage.Wreck)
    if wreck then
        for itemId, units in pairs(wreck:getCargo()) do
            if units > 0 then cargo[itemId] = units end
        end
        return cargo
    end
    local inventory = entity:get(Economy.Inventory)
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        local units = InventoryManager:count(inventory, itemId)
        if units > 0 then cargo[itemId] = units end
    end
    return cargo
end

---@param cargo table<integer, integer>
---@return ScanCargo[]
local function dearestFirst(cargo)
    local list, value = {}, {}
    for itemId, units in pairs(cargo) do
        list[#list + 1] = { item = itemId, units = units }
        value[itemId] = units * (StartPrices:of(itemId) or 0)
    end
    table.sort(list, function(a, b)
        if value[a.item] ~= value[b.item] then return value[a.item] > value[b.item] end
        return a.item < b.item
    end)
    return list
end

---@param entity Entity
---@return ScanWho
local function whoOf(entity)
    local name, wreck = entity:get(NameComponent), entity:get(Salvage.Wreck)
    if wreck then return { name = name and name:getName(), kind = "wreck", hull = wreck:getHull() } end
    local data = entity:get(ConstructComponents.ShipData)
    local brief = ShipBrief.of(entity, require("Modules.Player.Managers.PlayerManager"):getShip())
    return { name = name and name:getName(), kind = "ship", hull = data and data:getHull(),
        faction = FactionManager:factionOf(entity), captain = brief and brief.captain, work = brief and brief.work }
end

---@param entity Entity
---@param level integer
---@param cargo table<integer, integer>|nil
---@return ScanRead
local function readOf(entity, level, cargo)
    local full = level >= ScanReads.Full
    local locked = full and WreckLogs.isLocked(entity) or nil
    return { level = level, who = whoOf(entity), cargo = full and dearestFirst(cargo or {}) or nil,
        log = full and not locked and entity:get(Salvage.WreckLog) or nil, locked = locked }
end

---What a scan of a ship or a wreck reads now.
---@param entity Entity
---@param level integer `Who` or `Full`
---@return ScanRead|nil Nil for a thing a scan can't read
function ScanReads.read(entity, level)
    if not ScanReads.reads(entity) then return nil end
    return readOf(entity, level, cargoOf(entity))
end

---What the player knows of a ship or a wreck from their scans.
---@param entity Entity
---@return ScanRead|nil Nil for one never scanned
function ScanReads.known(entity)
    if not ScanReads.reads(entity) then return nil end
    local record = entity:get(SensorComponents.ScanRecord)
    if not record then return nil end
    local read = readOf(entity, record:getLevel(), record:getCargo())
    read.at = record:getAt()
    return read
end

---Notes that the player's scan read a thing.
---@param entity Entity
---@param level integer `Who` or `Full`
function ScanReads.keep(entity, level)
    local record = entity:get(SensorComponents.ScanRecord)
    if not record then
        record = SensorComponents.ScanRecord()
        entity:add(record)
    end
    record:set(level, level >= ScanReads.Full and cargoOf(entity) or nil,
        require("Modules.Economy.Systems.MarketplaceSystem"):now())
end

-- In words ------------------------------------------------------------------------------------------------

---@param entity Entity|nil
---@return string|nil
local function nameOf(entity)
    local name = entity and Registry:hasEntity(entity) and entity:get(NameComponent)
    return name and name:getName() or nil
end

---@param seconds number
---@return string
local function agoOf(seconds)
    if seconds < 3600 then return string.format("%d min ago", math.max(1, math.floor(seconds / 60))) end
    if seconds < 2 * 86400 then return string.format("%d h ago", math.floor(seconds / 3600)) end
    return string.format("%d days ago", math.floor(seconds / 86400))
end

-- The most kinds of goods listed; the rest are counted.
local MOST_GOODS = 5

---@param lines string[]
---@param cargo ScanCargo[]
local function addCargo(lines, cargo)
    if #cargo == 0 then lines[#lines + 1] = "CARGO: Empty hold" end
    -- One kind more takes the line that would count it
    local listed = #cargo <= MOST_GOODS + 1 and #cargo or MOST_GOODS
    for i = 1, listed do
        lines[#lines + 1] = string.format("%s%d %s", i == 1 and "CARGO: " or "", cargo[i].units,
            Items:displayName(cargo[i].item))
    end
    if #cargo > listed then lines[#lines + 1] = string.format("and %d more kinds", #cargo - listed) end
end

---The job a lost ship was on.
---@param log WreckLogComponent
---@return string|nil
local function jobWords(log)
    if not log.jobKind then return nil end
    local words = log.jobItem and Items:displayName(log.jobItem) or log.jobKind:sub(1, 1):upper() .. log.jobKind:sub(2)
    local from, to = nameOf(log.jobFrom), nameOf(log.jobTo)
    if from then words = words .. " from " .. from end
    if to then words = words .. (log.jobItem and " to " or " at ") .. to end
    return words
end

---@param lines string[]
---@param log WreckLogComponent
---@param now number
local function addLog(lines, log, now)
    -- One of the history's was lost at no time of the economy's: its last entry tells when (on a card).
    lines[#lines + 1] = log.history and "LOG: Its captain's last entry" or "LOG: Lost " .. agoOf(now - log.lostAt)
    local faction, killer = nameOf(log.faction), log.killerName or nameOf(log.killer)
    if faction then lines[#lines + 1] = "Flew for " .. faction end
    lines[#lines + 1] = jobWords(log)
    if killer then
        local side = nameOf(log.killerFaction)
        lines[#lines + 1] = "Hit by " .. killer .. (side and " (" .. side .. ")" or "")
    end
end

---A read's cargo and log as the target panel lists them: the first line of each named before a colon.
---@param read ScanRead
---@param now number The economy's clock (`MarketplaceSystem:now()`)
---@return string[]|nil Nil for a read without them
function ScanReads.lines(read, now)
    if not read.cargo then return nil end
    local lines = {}
    addCargo(lines, read.cargo)
    if read.locked then lines[#lines + 1] = "LOG: black box, encrypted" end
    if read.log then addLog(lines, read.log, now) end
    return lines
end

return ScanReads
