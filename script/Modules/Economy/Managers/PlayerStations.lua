local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")

--- The player's own stations: outposts deployed from a kit at an orbital
--- slot or on an asteroid belt.
---
--- Each is a record here, not an entity: the entities go with their system
--- on a jump and are built again from these records when the player comes
--- back (Meridian:spawnPlayerStations), as the generated stations are
--- built again from their system's seed. A record keeps where the station
--- stands (its position, saved, so nothing about it depends on the slot
--- arithmetic staying the same), what kind it is, and what it has earned.
---
--- Everything else of the player's at an outpost is filed under its key,
--- `p:<id>`, like a generated station's: the hangar and the lines
--- (PlayerFactories), the orders (MarketSystem). What an outpost changes is
--- who the market and the lines belong to:
---
---   * the lines are the owner's own -- as many as the kind has, any recipe of
---     its specialisation, and no fee (PlayerFactories asks here);
---   * the market is the owner's orders and nothing else. NPCs that are not
---     hostile to the player come and trade on it: miners sell into the
---     owner's bids, traders buy the owner's listings. The owner pays no
---     broker fee or sales tax there, and the tax an NPC pays on a sale is the
---     owner's (MarketSystem).
--- What a game saves of the player's outposts.
---@class (exact) PlayerStationsSave
---@field stations PlayerStation[]
---@field nextId integer

---@class (exact) PlayerStationActivity
---@field tradeVolume number rolling verified local trade volume
---@field exportVolume number rolling verified wholesale export volume
---@field completedRuns integer completed production runs since last economy tick

---@class (exact) PlayerStations
---@field stations table<integer, PlayerStation>
---@field nextId integer
---@field _economyTimer number
---@field _activity table<integer, PlayerStationActivity>
---@field keyOf fun(id: integer): string
---@field isOwnedKey fun(key: string|nil): boolean
---@field kindOf fun(kind: string): { name?: string, kit?: string, lines?: integer, classes?: string[], isHideout?: boolean, description?: string }|nil
---@field kitOf fun(kind: string): ItemDefinition|nil
---@field upkeepFor fun(kind: string): number
local PlayerStations = {
    ---@type table<integer, PlayerStation>
    stations = {},
    nextId = 1,
    --- In-memory economy tick accumulator (seconds); intentionally not serialized
    _economyTimer = 0,
    ---@type table<integer, PlayerStationActivity> in-memory recent activity by station id
    _activity = {},
}

---@class (exact) PlayerStation
---@field id integer
---@field kind string a key of Config.game.outposts.kinds
---@field defense? { hull?: number, shield?: number, destroyed?: boolean }
---@field name string
---@field systemId integer
---@field anchorId string the slot it was deployed at ("o:2:3", "b:1:5")
---@field position { x: number, y: number, z: number }
---@field income { taxes: number, sales: number, purchases: number } credits, all told

--- The key everything of the player's at an outpost is filed under.
---@param id integer
---@return string
function PlayerStations.keyOf(id)
    return "p:" .. tostring(id)
end

--- Whether a station key is an outpost's.
---@param key string|nil
---@return boolean
function PlayerStations.isOwnedKey(key)
    return type(key) == "string" and key:sub(1, 2) == "p:"
end

---@type table<string, ProductionDefinition[]>
local recipesByKindCache = {}

---@type ProductionDefinition[]
local EMPTY_RECIPES = {}

--- A new game: none.
function PlayerStations:reset()
    self.stations = {}
    self.nextId = 1
    self._economyTimer = 0
    self._activity = {}
    recipesByKindCache = {}
end

---@param key string|nil
---@return PlayerStation|nil
function PlayerStations:byKey(key)
    if not key or not PlayerStations.isOwnedKey(key) then return nil end
    return self.stations[tonumber(key:sub(3))]
end

--- The outposts in one star system, by id.
---@param systemId integer
---@return PlayerStation[]
function PlayerStations:inSystem(systemId)
    ---@type PlayerStation[]
    local list = {}
    for _, station in pairs(self.stations) do
        if station.systemId == systemId then list[#list + 1] = station end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

--- All of them, by id.
---@return PlayerStation[]
function PlayerStations:all()
    ---@type PlayerStation[]
    local list = {}
    for _, station in pairs(self.stations) do list[#list + 1] = station end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

------------------------------------------------------------------------------
-- Kinds
------------------------------------------------------------------------------

--- A kind's configuration.
---@param kind string
---@return { name?: string, kit?: string, lines?: integer, classes?: string[], isHideout?: boolean, description?: string }|nil
function PlayerStations.kindOf(kind)
    return Config.game.outposts.kinds[kind]
end

--- The kit item a kind is deployed from.
---@param kind string
---@return ItemDefinition|nil
function PlayerStations.kitOf(kind)
    local cfg = PlayerStations.kindOf(kind)
    return cfg and Items:getByName(cfg.kit) or nil
end

--- How many production lines the outpost at `key` has (0: not an outpost).
---@param key string
---@return integer
function PlayerStations:lines(key)
    local station = self:byKey(key)
    local cfg = station and PlayerStations.kindOf(station.kind)
    return cfg and cfg.lines or 0
end

--- What the outpost at `key` can make: every recipe of its specialisation
--- that has inputs (a solar array's free energy needs no outpost), by id.
---@param key string
---@return ProductionDefinition[]
function PlayerStations:recipes(key)
    local station = self:byKey(key)
    local cfg = station and PlayerStations.kindOf(station.kind)
    if not station or not cfg then return EMPTY_RECIPES end
    local cached = recipesByKindCache[station.kind]
    if cached then return cached end
    ---@type table<string, boolean>
    local classes = {}
    for _, class in ipairs(cfg.classes or {}) do classes[class] = true end
    ---@type ProductionDefinition[]
    local list = {}
    for _, recipe in ipairs(Productions:getAll()) do
        if classes[recipe.class] and #recipe.inputs > 0 then list[#list + 1] = recipe end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    recipesByKindCache[station.kind] = list
    return list
end

------------------------------------------------------------------------------
-- Deploying
------------------------------------------------------------------------------

---@class (exact) OutpostAnchor
---@field id string
---@field kind? "orbit"|"belt"
---@field parent? Entity
---@field parentIndex? integer
---@field position Position|{ x: number, y: number, z: number }
---@field label? string
---@field free? boolean

--- Record a new outpost. The caller has spent the kit and builds the entity.
---@param kind string
---@param systemId integer
---@param anchor OutpostAnchor
---@param systemName string|nil for its name
---@return PlayerStation|nil
function PlayerStations:deploy(kind, systemId, anchor, systemName)
    local cfg = PlayerStations.kindOf(kind)
    if not cfg then return nil end
    local id = self.nextId
    self.nextId = id + 1
    local p = anchor.position
    local station = {
        id = id,
        kind = kind,
        name = string.format("%s %s", systemName or "System", cfg.name),
        systemId = systemId,
        anchorId = anchor.id,
        position = { x = p.x, y = p.y, z = p.z },
        income = { taxes = 0, sales = 0, purchases = 0 },
    }
    -- Two of a kind in one system are told apart by number
    local same = 0
    for _, other in pairs(self.stations) do
        if other.systemId == systemId and other.kind == kind then same = same + 1 end
    end
    if same > 0 then station.name = string.format("%s %d", station.name, same + 1) end
    self.stations[id] = station
    return station
end

--- Return (creating if needed) the in-memory activity window for a station.
---@param stationId integer
---@return PlayerStationActivity
function PlayerStations:_activityFor(stationId)
    local act = self._activity[stationId]
    if not act then
        act = { tradeVolume = 0, exportVolume = 0, completedRuns = 0 }
        self._activity[stationId] = act
    end
    return act
end

--- Note what the owner earned or spent at an outpost's market.
---@param key string
---@param kind string "taxes", "sales" or "purchases"
---@param amount number
function PlayerStations:recordIncome(key, kind, amount)
    local station = self:byKey(key)
    if not station or not amount or amount == 0 then return end
    station.income = station.income or { taxes = 0, sales = 0, purchases = 0 }
    station.income[kind] = (station.income[kind] or 0) + amount
    if amount > 0 and (kind == "sales" or kind == "purchases" or kind == "taxes") then
        local act = self:_activityFor(station.id)
        act.tradeVolume = act.tradeVolume + amount
    end
end

--- Note verified regional wholesale export throughput at an owned outpost for
--- throughput-linked export brokerage rebates (without double-counting in
--- local `tradeVolume`).
---@param key string
---@param amount number
function PlayerStations:recordExport(key, amount)
    local station = self:byKey(key)
    if not station or not amount or amount <= 0 then return end
    station.income = station.income or { taxes = 0, sales = 0, purchases = 0 }
    station.income.sales = (station.income.sales or 0) + amount
    local act = self:_activityFor(station.id)
    act.exportVolume = act.exportVolume + amount
end

--- Note completed production runs at an owned outpost for activity-linked
--- docking bonuses.
---@param key string
---@param runs integer|nil
function PlayerStations:recordProduction(key, runs)
    local station = self:byKey(key)
    if not station then return end
    local n = runs or 1
    if n <= 0 then return end
    local act = self:_activityFor(station.id)
    act.completedRuns = act.completedRuns + n
end

--- Hourly operating upkeep for one outpost kind.
---@param kind string
---@return number
function PlayerStations.upkeepFor(kind)
    local up = Config.game.outposts and Config.game.outposts.upkeepPerHour
    return (up and up[kind]) or 0
end

--- Tick recurring outpost operating upkeep and activity-linked docking bonuses
--- on the configured interval (60s). Deducts upkeep without driving PlayerWallet
--- negative (pausing docking bonuses if unpaid), grants zero public docking
--- bonus to concealed hideouts (`isHideout = true`), and applies diminishing
--- returns plus a global hourly cap across all outposts.
---@param dt number real seconds
---@return integer totalBonus, integer totalUpkeep
function PlayerStations:updateEconomy(dt)
    local cfg = Config.game.outposts and Config.game.outposts.dockingBonus
    if not cfg or not cfg.interval or cfg.interval <= 0 or not dt or dt <= 0 then
        return 0, 0
    end
    local stations = self:all()
    if #stations == 0 then
        self._economyTimer = 0
        return 0, 0
    end
    self._economyTimer = (self._economyTimer or 0) + dt
    if self._economyTimer < cfg.interval then
        return 0, 0
    end
    local ticks = math.floor(self._economyTimer / cfg.interval)
    self._economyTimer = self._economyTimer - ticks * cfg.interval
    local dtTick = ticks * cfg.interval
    local hours = dtTick / 3600

    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
    local windowSec = math.max(cfg.interval, cfg.rollingWindowSec or cfg.interval)
    local windowShare = math.min(1.0, dtTick / windowSec)
    local decayKeep = 1.0 - windowShare

    local totalUpkeep = 0
    ---@type { station: PlayerStation, raw: number }[]
    local eligible = {}

    for _, station in ipairs(stations) do
        local act = self._activity[station.id]
        local tradePool = act and act.tradeVolume or 0
        local exportPool = act and act.exportVolume or 0
        local smoothedTrade = tradePool * windowShare
        local smoothedExport = exportPool * windowShare
        if act then
            act.tradeVolume = tradePool * decayKeep
            if act.tradeVolume < 1e-6 then act.tradeVolume = 0 end
            act.exportVolume = exportPool * decayKeep
            if act.exportVolume < 1e-6 then act.exportVolume = 0 end
            act.completedRuns = 0
        end

        local upkeepRate = PlayerStations.upkeepFor(station.kind)
        local upkeepBill = math.floor(upkeepRate * hours + 0.5)
        local upkeepPaid = true
        if upkeepBill > 0 then
            if PlayerWallet:remove(upkeepBill, station.name .. " upkeep") then
                totalUpkeep = totalUpkeep + upkeepBill
            else
                upkeepPaid = false
            end
        end

        local kindCfg = PlayerStations.kindOf(station.kind)
        local isHideout = kindCfg and kindCfg.isHideout == true
        local maxHour = (cfg.maxPerOutpostHour and cfg.maxPerOutpostHour[station.kind]) or 0
        if upkeepPaid and not isHideout and maxHour > 0 then
            local tradeBonus = smoothedTrade * (cfg.tradeRate or 0)
            local exportRebate = smoothedExport * (cfg.exportRebateRate or 0)
            local raw = math.min(maxHour * hours, tradeBonus + exportRebate)
            if raw > 0 then
                eligible[#eligible + 1] = { station = station, raw = raw }
            end
        end
    end

    -- Diminishing returns per additional active outpost (largest raw bonus first)
    table.sort(eligible, function(a, b)
        if a.raw ~= b.raw then return a.raw > b.raw end
        return a.station.id < b.station.id
    end)
    local decay = cfg.diminishingDecay or 1.0
    ---@type number
    local decayedTotal = 0
    for rank, item in ipairs(eligible) do
        item.raw = item.raw * (decay ^ (rank - 1))
        decayedTotal = decayedTotal + item.raw
    end

    -- Global hourly cap across all outposts combined
    ---@type number
    local globalCap = (cfg.globalHourlyCap or 0) * hours
    ---@type number
    local scale = (globalCap > 0 and decayedTotal > globalCap) and (globalCap / decayedTotal) or 1.0

    local totalBonus = 0
    for _, item in ipairs(eligible) do
        local earned = math.floor(item.raw * scale + 0.5)
        if earned > 0 then
            local station = item.station
            PlayerWallet:add(earned, station.name .. " docking bonus")
            station.income = station.income or { taxes = 0, sales = 0, purchases = 0 }
            station.income.taxes = (station.income.taxes or 0) + earned
            totalBonus = totalBonus + earned
        end
    end

    return totalBonus, totalUpkeep
end

------------------------------------------------------------------------------
-- Where they may stand
------------------------------------------------------------------------------

---@param entity Entity
---@return Position|nil pos, number radius
local function placeOf(entity)
    if not entity or not entity:isValid() then return nil, 0 end
    local PhysicsComponents = require("Modules.Physics.Components")
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() end
    local transform = entity:get(PhysicsComponents.Transform)
    if transform then return transform:getPos(), transform:getScale() end
    return nil, 0
end

---@param a Position|{ x: number, y: number, z: number }
---@param b Position|{ x: number, y: number, z: number }
---@return number
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- The slots an outpost may be deployed at in the system the game is in:
--- `orbitSlots` around each planet on the ring the generated stations use,
--- and `beltSlots` along each asteroid belt. A slot within `minSpacing` of a
--- station, an outpost or a gate is taken. Each has a stable id (the planet's
--- or the belt's place and the slot's number): a system is generated the
--- same every time.
---@param game Meridian
---@return OutpostAnchor[]
function PlayerStations:anchors(game)
    local cfg = Config.game.outposts
    local sceneCfg = game.cfg or {}
    ---@type OutpostAnchor[]
    local anchors = {}

    -- What a slot must keep clear of
    ---@type ({ x: number, y: number, z: number }|Position)[]
    local occupied = {}
    for _, station in ipairs(game.stations or {}) do
        local pos = placeOf(station)
        if pos then occupied[#occupied + 1] = pos end
    end
    for _, record in pairs(self.stations) do
        if record.systemId == game.currentSystemId then occupied[#occupied + 1] = record.position end
    end
    for _, gate in ipairs(game.jumpGates or {}) do
        if gate.position then occupied[#occupied + 1] = gate.position end
    end
    ---@param pos { x: number, y: number, z: number }|Position
    ---@return boolean
    local function free(pos)
        for _, other in ipairs(occupied) do
            if distance(pos, other) < cfg.minSpacing then return false end
        end
        return true
    end

    -- Around each planet, on the generated stations' ring
    local orbitMult = sceneCfg.stationOrbitMult or 2.5
    for planetIndex, planet in ipairs(game.planets or {}) do
        local center, radius = placeOf(planet)
        if center then
            local ring = radius * orbitMult
            for slot = 1, cfg.orbitSlots do
                -- Offset half a step from the generated stations' angles
                local angle = (slot - 0.5) * 2 * math.pi / cfg.orbitSlots
                local pos = { x = center.x + math.cos(angle) * ring, y = center.y,
                              z = center.z + math.sin(angle) * ring }
                anchors[#anchors + 1] = {
                    id = string.format("o:%d:%d", planetIndex, slot),
                    kind = "orbit", parent = planet, parentIndex = planetIndex,
                    position = pos, free = free(pos),
                }
            end
        end
    end

    -- Along each belt, around the star
    ---@type { x: number, y: number, z: number }|Position
    local starPos = placeOf(game.starEntity) or { x = 0, y = 0, z = 0 }
    local sx, sy, sz = starPos.x --[[@as number]], starPos.y --[[@as number]], starPos.z --[[@as number]]
    local CelestialComponents = require("Modules.CelestialObjects.Components")
    for beltIndex, belt in ipairs(game.beltEntities or {}) do
        local beltCmp = belt:isValid() and belt:get(CelestialComponents.AsteroidBelt)
        local ring = beltCmp and (beltCmp:getOrbitRadius() --[[@as number|nil]])
        if ring and ring > 0 then
            for slot = 1, cfg.beltSlots do
                local angle = (slot - 1) * 2 * math.pi / cfg.beltSlots
                local pos = { x = sx + math.cos(angle) * ring, y = sy,
                              z = sz + math.sin(angle) * ring }
                anchors[#anchors + 1] = {
                    id = string.format("b:%d:%d", beltIndex, slot),
                    kind = "belt", parent = belt, parentIndex = beltIndex,
                    position = pos, free = free(pos),
                }
            end
        end
    end
    return anchors
end

--- The nearest free slot of one planet or belt to a position.
---@param game Meridian
---@param parent Entity the planet or belt
---@param from Position|{ x: number, y: number, z: number } position
---@return OutpostAnchor|nil anchor
function PlayerStations:nearestFreeAnchor(game, parent, from)
    local best, bestDistance = nil, math.huge
    for _, anchor in ipairs(self:anchors(game)) do
        if anchor.free and anchor.parent and parent and anchor.parent.id == parent.id then
            local d = distance(anchor.position, from)
            if d < bestDistance then best, bestDistance = anchor, d end
        end
    end
    return best
end

------------------------------------------------------------------------------
-- Saving
------------------------------------------------------------------------------

---@return PlayerStationsSave
function PlayerStations:snapshot()
    ---@type PlayerStation[]
    local stations = {}
    for id, station in pairs(self.stations) do
        stations[#stations + 1] = { ---@type PlayerStation
            id = id, kind = station.kind, name = station.name, systemId = station.systemId,
            anchorId = station.anchorId,
            position = { x = station.position.x, y = station.position.y, z = station.position.z },
            income = { taxes = station.income.taxes or 0, sales = station.income.sales or 0,
                       purchases = station.income.purchases or 0 },
            defense = station.defense and {
                hull = station.defense.hull, shield = station.defense.shield,
                destroyed = station.defense.destroyed,
            } or nil,
        }
    end
    table.sort(stations, function(a, b) return a.id < b.id end)
    return { stations = stations, nextId = self.nextId }
end

---@param saved PlayerStationsSave
function PlayerStations:restore(saved)
    self:reset()
    for _, station in ipairs(saved.stations) do
        assert(PlayerStations.kindOf(station.kind), "a saved outpost of an unknown kind: " .. tostring(station.kind))
        self.stations[station.id] = station
    end
    self.nextId = saved.nextId
end

return PlayerStations
