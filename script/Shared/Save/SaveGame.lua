local ffi = require("ffi")
local SaveCodec = require("Shared.Save.SaveCodec")
local SaveFile = require("Shared.Save.SaveFile")
local SaveError = require("Shared.Save.SaveError")
local Reputation = require("Modules.NPC.Reputation")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local MarketIntel = require("Modules.Economy.Managers.MarketIntel")
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
local PlayerFleet = require("Modules.Constructs.Managers.PlayerFleet")
local StockComponent = require("Modules.Economy.Components.StockComponent")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")
local PlayerForces = require("Modules.Economy.Managers.PlayerForces")

--- What a saved game holds, and putting it back.
---
--- A game is mostly made again rather than read back: the galaxy and every
--- star system in it are generated from the game's seed, the NPC ships from
--- each system's hostility. So a save keeps what cannot be generated -- what
--- the player has done and owns -- and the seed that makes the rest:
---
---   game        the scenario, the seed, the system, the clock, the course,
---               the factions the player chose to turn against
---   player      where the ship is (and the station it is docked at)
---   wallet, cargo, fleet, reputation
---   factories   every hangar and leased line, by station key
---   orders      the player's market orders, by station key, escrow and all
---   intel       what is known of the markets within reach
---   stations    the stock of the stations in the system the player is in
---   structures  the player's own stations (PlayerStations, when present)
---   forces      the player's drones and mercenaries (PlayerForces)
---
--- Loading runs the game's own paths rather than a third way of building a
--- world: a new game from the saved seed and scenario, with the persistent
--- state put back between its reset and its first build (so the ship is
--- built in the saved hull), and then, for a save in another system, the
--- rebuild a jump does, into that system.
---
--- `schema` is the version of this layout. A save of any other schema is
--- refused, and so is one missing a section: there are no upgrades from
--- older layouts. Bump SCHEMA whenever the layout changes: CI holds the code
--- that writes and reads the layout to a fingerprint (Shared/Save/schema.lock,
--- tools/ci/save_schema.py), so a change to it with no bump fails the check.
---@class (exact) SaveGame
---@field SCHEMA integer
---@field SECTIONS string[]
---@field SLOTS string[]
---@field cached SaveSlotEntry[]|nil
---@field lastProblem string|nil
---@field nameOf fun(slot: string): string
---@field copy fun<T>(value: T, path?: string|nil): T
---@field packSeed fun(seed: GameSeed): PackedSeed
---@field unpackSeed fun(packed: PackedSeed): GameSeed
---@field capture fun(game: Meridian): SaveGameState|SaveDataTable
---@field summary fun(game: Meridian, slot: string): SaveMeta|SaveDataTable
---@field check fun(state: SaveGameState|table<string, SaveDataValue>): boolean, string|nil, SaveErrorCode|nil
---@field restoreManagers fun(game: Meridian, state: SaveGameState)
---@field directory fun(): string
---@field path fun(slot: string): string
---@field pollAsync fun(): string|nil, SaveErrorCode|nil
---@field flushAsync fun(timeoutMs?: integer|nil): boolean, string|nil, SaveErrorCode|nil
---@field stopWorker fun()
---@field saveAsync fun(game: Meridian, slot: string): boolean, string|nil, SaveErrorCode|nil
---@field save fun(game: Meridian, slot: string): boolean, string|nil, SaveErrorCode|nil
---@field read fun(slot: string): SaveMeta|nil, SaveGameState|string|nil, boolean|nil, SaveErrorCode|nil
---@field isCompatible fun(meta: SaveGameMeta|SaveMeta|nil): boolean
---@field list fun(): SaveSlotEntry[]
---@field listCached fun(): SaveSlotEntry[]
---@field invalidate fun()
---@field freeSlot fun(): string|nil
---@field remove fun(slot: string)
---@field latest fun(): string|nil
---@field describeLines fun(meta: SaveMeta|nil): string, string
---@field launchFacts fun(meta: SaveMeta|nil): string[]
---@field describe fun(meta: SaveMeta|nil): string
local SaveGame = {}

SaveGame.SCHEMA = 39

--- The sections every save has (each a table).
SaveGame.SECTIONS = { "game", "player", "wallet", "cargo", "fleet", "reputation", "polities", "factories",
    "orders", "intel", "galaxyEconomy", "stations", "structures", "forces", "bounties", "factionRanks",
    "contracts", "marketEvents", "gateRaids", "navigators", "tornRifts", "wanted", "priceHistory", "blueprints", "salvageSites", "resourceZones",
    "unstableAnomalies", "professions", "asteroids", "salvageBattles" }

--- The slots, in the order the screens list them: one character each. A
--- character's slot is written by the game alone (autosave: docking, jumps,
--- a death, leaving), never by choice, and loading it resumes that
--- character where it was. There is no going back to an earlier save.
SaveGame.SLOTS = { "slot1", "slot2", "slot3", "slot4", "slot5" }

--- What a slot is called on the screens: its pilot's name, or "Empty slot".
---@param slot string
---@return string
function SaveGame.nameOf(slot)
    for _, row in ipairs(SaveGame.listCached()) do
        if row.slot == slot then return row.name end
    end
    return slot
end

------------------------------------------------------------------------------
-- Plain copies
------------------------------------------------------------------------------

--- A deep copy of plain data. Anything that is not data is left out with a
--- warning rather than poisoning the save (the codec would refuse it).
---@generic T
---@param value T
---@param path string|nil
---@return T
local function copy(value, path)
    local kind = type(value)
    -- An object (a class instance) is not data: it goes through as it is,
    -- and SaveCodec refuses it by name
    if kind ~= "table" or not isPlainTable(value) then
        if kind == "function" or kind == "userdata" or kind == "cdata" or kind == "thread" then
            Log.Warn("SaveGame: %s is a %s; not saved", path or "value", kind)
            return nil
        end
        return value
    end
    ---@type SaveDataTable
    local out = {}
    ---@type SaveKey|nil, SaveDataValue|nil
    local k, v = next(value)
    while k ~= nil do
        out[k] = copy(v, (path or "value") .. "." .. tostring(k))
        k, v = next(value, k)
    end
    return out
end
SaveGame.copy = copy

--- A store as saved: its units by item id, and its stolen lots.
---@class (exact) SavedStock
---@field units table<integer, integer>
---@field capacity number|nil nil: no limit
---@field hot table<integer, { units: integer, cools: number }[]>|nil

---@param stock StockComponent|nil
---@return SavedStock|nil
local function stockOut(stock)
    if not stock then return nil end
    local units = {} ---@type table<integer, integer>
    for itemId, n in pairs(stock.units or {}) do
        if n and n > 0 then units[itemId] = n end
    end
    -- Stolen goods: the hot lots, by item
    ---@type table<integer, { units: integer, cools: number }[]>|nil
    local hot = nil
    if stock.hot then
        for itemId, lots in pairs(stock.hot) do
            if not hot then hot = {} end
            ---@type { units: integer, cools: number }[]
            local list = {}
            for i, lot in ipairs(lots) do list[i] = { units = lot.units, cools = lot.coolsAt } end
            hot[itemId] = list
        end
    end
    return { units = units, capacity = stock.capacity, hot = hot }
end

---@param saved SavedStock
---@return StockComponent
local function stockIn(saved)
    local stock = StockComponent(saved.capacity)
    for itemId, n in pairs(saved.units) do stock.units[itemId] = n end
    for itemId, lots in pairs(saved.hot or {}) do
        for _, lot in ipairs(lots) do
            stock:addHot(math.floor(assert(tonumber(itemId))), math.floor(lot.units), lot.cools)
        end
    end
    return stock
end

------------------------------------------------------------------------------
-- Seeds: 64-bit integers, kept exactly
------------------------------------------------------------------------------

--- A game's seed is a uint64 from the engine's RNG. A double would round
--- anything past 2^53 and generate a different galaxy, so it is kept as its
--- two 32-bit halves. (A seed that is a plain number -- a fixed test seed --
--- is kept as one.)
---@param seed GameSeed
---@return PackedSeed
function SaveGame.packSeed(seed)
    if type(seed) == "number" then return { n = seed } end
    local hi = assert(tonumber(seed / 4294967296ULL))
    local lo = assert(tonumber(seed % 4294967296ULL))
    return { hi = hi, lo = lo }
end

---@param packed PackedSeed
---@return GameSeed seed
function SaveGame.unpackSeed(packed)
    if packed.n then return packed.n end
    return ffi.cast("uint64_t", packed.hi) * 4294967296ULL + ffi.cast("uint64_t", packed.lo)
end

--- A seed as saved: its two 32-bit halves, or a plain number (`n`)
---@class (exact) PackedSeed
---@field hi number|nil the high 32 bits
---@field lo number|nil the low 32 bits
---@field n integer|nil

------------------------------------------------------------------------------
-- Taking a save
------------------------------------------------------------------------------

--- The player's orders: those waiting at stations out of the scene, and
--- copies of those in the books of the stations in it (filed as if waiting,
--- which is how a loaded game finds them).
---@param game Meridian
---@return table<string, MarketOrder[]>
local function ordersOut(game)
    ---@type table<string, MarketOrder[]>
    local orders = copy(MarketSystem.parked) or {}
    local places = game.npcs and game.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.entity and dock.entity:isValid() and dock.key then
            ---@type MarketOrder[]
            local list = orders[dock.key] or {}
            for _, order in ipairs(MarketSystem:playerOrders(dock.entity)) do
                ---@type MarketOrder
                local saved = copy(order)
                saved.id = nil
                saved.state = MarketSystem.OrderState.Parked
                list[#list + 1] = saved
            end
            if #list > 0 then orders[dock.key] = list end
        end
    end
    -- Ids are per book: a loaded book gives fresh ones
    for _, list in pairs(orders) do
        for _, order in ipairs(list) do order.id = nil end
    end
    return orders
end

--- The stock of the stations in the scene, by key.
---@param game Meridian
---@return table<string, SavedStock>
local function stationsOut(game)
    local EconomyComponents = require("Modules.Economy.Components")
    ---@type table<string, SavedStock>
    local out = {}
    local places = game.npcs and game.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        local stock = dock.entity:isValid() and dock.entity:get(EconomyComponents.Stock) or nil
        if stock and dock.key then out[dock.key] = stockOut(stock) end
    end
    return out
end

--- Where the player's ship is, and which way it faces.
---@param game Meridian
---@return SavedPlayer
local function playerOut(game)
    -- Dead: where the pilot comes back (the ship there is the fleet's
    -- active one already)
    local dead = game.playerDead
    if dead then return { docked = dead.dock and dead.dock.key or nil } end
    local out = { docked = game.docked and game.docked.key or nil }
    local ship = game.playerShip
    local PhysicsComponents = require("Modules.Physics.Components")
    local rbCmp = ship and ship:isValid() and ship:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    if body then
        local p = body:getPos()
        local f = body:getRot():getForward()
        out.position = { x = p.x, y = p.y, z = p.z }
        out.forward = { x = f.x, y = f.y, z = f.z }
    end
    return out
end

---@class (exact) SavedHomeStation
---@field key string
---@field systemId integer
---@field name string

---@class (exact) SavedGameSection
---@field scenario string|nil
---@field settings CustomSettings|nil
---@field seed PackedSeed
---@field system integer
---@field time number
---@field course integer[]|nil
---@field hostilityAccepted table<string, boolean>
---@field revealedHideouts table<string, boolean>
---@field homeStation SavedHomeStation|nil
---@field pilotName string|nil

---@class (exact) SavedFleetSection
---@field ships table<integer|string, PlayerShip>
---@field presets table<integer|string, FittingPreset[]>|nil
---@field nextId integer
---@field activeId integer|nil

---@class (exact) SavedFactoryStation
---@field hangar SavedStock|nil
---@field pooled boolean|nil
---@field leases PlayerFactoryLease[]|nil
---@field lastTick number|nil

---@class (exact) SaveSlotEntry
---@field slot string
---@field name string
---@field meta SaveMeta|nil
---@field compatible boolean
---@field incompatibleReason string|nil
---@field problem string|nil
---@field problemCode SaveErrorCode|nil

--- Everything a save keeps of a game: each manager's section is what its
--- own snapshot writes and its restore reads.
---@class (exact) SaveGameState
---@field schema integer
---@field game SavedGameSection
---@field player SavedPlayer
---@field wallet { balance: number }
---@field cargo SavedStock
---@field fleet SavedFleetSection
---@field reputation table<string, number>
---@field reputationCalm table<string, number>|nil
---@field polities PolitiesSave
---@field factories table<string, SavedFactoryStation>
---@field factoryPool SavedStock|nil
---@field orders table<string, MarketOrder[]>
---@field intel table<string, MarketIntelStation>
---@field galaxyEconomy GalaxyEconomySave
---@field stations table<string, SavedStock>
---@field structures PlayerStationsSave
---@field forces PlayerForcesSave
---@field bounties BountyBoardSave
---@field factionRanks FactionRanksSave
---@field contracts ContractBoardSave
---@field marketEvents { events: { id: integer, kind: string, systemId: integer, items: integer[], factor: number, startsAt: number, endsAt: number, title: string, text: string }[], nextId: integer, timer: number|nil, now: number|nil, liveSystem: integer|nil, lastSystemAt: table<integer, number>|nil, lastKindAt: table<string, number>|nil }
---@field gateRaids GateRaidsSave
---@field navigators NavigatorsSave
---@field tornRifts TornRiftsSave
---@field wanted { heat: { system: integer, heat: number }[] }
---@field priceHistory { series: table<string, { id: integer, at: number, values: number[] }[]> }
---@field blueprints { owned: table<string, { runs: integer }>, copies: table<string, integer> }
---@field shoppingList { entries: ShoppingListEntry[] }|nil
---@field salvageSites table<string, SalvageSitePersisted>
---@field resourceZones table<string, { discovered: boolean, remaining: number|nil, spentAt: number|nil, gen: integer|nil, fadesAt: number|nil }>
---@field asteroids table<string, MiningRockSaved>
---@field salvageBattles { seq: integer, list: SalvageBattle[] }
---@field unstableAnomalies UnstableAnomaliesSave|table<string, UnstableAnomalyPersisted>
---@field professions table<string, number>
---@field systemSurvey SystemSurveySave
---@field shipInsurance ShipInsuranceSave
---@field playerFaction PlayerFactionSave
---@field playerArmy PlayerArmySave
---@field sovereignCampaign SovereignCampaignSave|nil
---@field relief ReliefSave
---@field equity StationEquitySave
---@field infamy LadderSave
---@field renown LadderSave
---@field pirateLord PirateLordSave
---@field sovereignResearch SovereignResearchSave
---@field logistics LogisticsSave
---@field marketNews MarketNewsSave
---@field academy AcademySave

--- Everything a save keeps of a game.
---@param game Meridian
---@return SaveGameState state
function SaveGame.capture(game)
    -- The ship's fit as it is now, not as it was last refitted (not a lost
    -- ship's: the active one is the one waiting at the station)
    if game.playerShip and not game.playerDead then PlayerFleet:record(game.playerShip) end

    ---@type table<string, SavedFactoryStation>
    local factories = {}
    local pool = PlayerFactories.pool
    for key, record in pairs(PlayerFactories.stations or {}) do
        local pooled = pool ~= nil and record.hangar == pool
        factories[key] = {
            -- (a station sharing the pooled store keeps none of its own)
            hangar = not pooled and stockOut(record.hangar) or nil,
            pooled = pooled or nil,
            leases = copy(record.leases, "leases"),
            lastTick = record.lastTick,
        }
    end

    ---@type SaveGameState
    local state = {
        schema = SaveGame.SCHEMA,
        game = {
            scenario = game.startScenarioId,
            settings = copy(game.startSettings),
            seed = SaveGame.packSeed(game.seed),
            system = game.currentSystemId or 1,
            time = game.simTime or 0,
            course = copy(game.course),
            hostilityAccepted = copy(game.hostilityAccepted) or {},
            revealedHideouts = copy(game.revealedHideouts) or {},
            homeStation = copy(game.homeStation),
            pilotName = game.pilotName,
        },
        player = playerOut(game),
        wallet = { balance = PlayerWallet.balance },
        cargo = assert(stockOut(PlayerCargo:get())),
        fleet = {
            ships = copy(PlayerFleet.ships, "fleet"),
            presets = copy(PlayerFleet.presets, "fleetPresets"),
            nextId = PlayerFleet.nextId,
            activeId = PlayerFleet.activeId,
        },
        reputation = copy(Reputation.standing),
        reputationCalm = copy(Reputation.calm),
        polities = require("Modules.NPC.Polities"):snapshot(),
        factories = factories,
        factoryPool = PlayerFactories.pool and stockOut(PlayerFactories.pool) or nil,
        orders = ordersOut(game),
        intel = copy(MarketIntel.stations, "intel"),
        galaxyEconomy = copy(GalaxyEconomy:snapshot(), "galaxyEconomy"),
        stations = stationsOut(game),
        structures = PlayerStations:snapshot(),
        forces = PlayerForces:snapshot(),
        bounties = require("Modules.Economy.Managers.BountyBoard"):snapshot(),
        factionRanks = require("Modules.NPC.FactionRanks"):snapshot(),
        contracts = require("Modules.Economy.Managers.ContractBoard"):snapshot(),
        marketEvents = require("Modules.Economy.Managers.MarketEvents"):snapshot(),
        gateRaids = require("Modules.Navigation.Managers.GateRaids").snapshot(),
        navigators = require("Modules.Navigation.Managers.Navigators").snapshot(),
        tornRifts = require("Modules.Exploration.Managers.ResourceZones"):saveTorn(),
        wanted = require("Modules.NPC.Wanted"):snapshot(),
        priceHistory = require("Modules.Economy.Managers.PriceHistory"):snapshot(),
        blueprints = require("Modules.Economy.Managers.PlayerBlueprints"):save(),
        shoppingList = require("Modules.Economy.Managers.ShoppingList"):snapshot(),
        salvageSites = require("Modules.Exploration.Managers.SalvageSites"):save(),
        salvageBattles = require("Modules.Exploration.Managers.SalvageSites"):saveBattles(),
        resourceZones = require("Modules.Exploration.Managers.ResourceZones"):save(),
        asteroids = require("Modules.NPC.Managers.MiningField").save(game.npcs and game.npcs.mining, game.simTime or 0),
        unstableAnomalies = require("Modules.Exploration.Managers.UnstableAnomalies"):save(),
        professions = require("Modules.Progression.ProfessionTracks"):save(),
        systemSurvey = require("Modules.Exploration.Managers.SystemSurveyLog"):snapshot(),
        shipInsurance = require("Modules.Economy.Managers.ShipInsurance"):snapshot(),
        playerFaction = require("Modules.NPC.PlayerFaction"):snapshot(),
        playerArmy = require("Modules.NPC.PlayerArmy"):snapshot(),
        sovereignCampaign = require("Modules.NPC.SovereignCampaign"):snapshot(),
        relief = require("Modules.Economy.Managers.Relief"):snapshot(),
        equity = require("Modules.Economy.Managers.StationEquity"):snapshot(),
        infamy = require("Modules.NPC.Infamy"):snapshot(),
        renown = require("Modules.NPC.Renown"):snapshot(),
        pirateLord = require("Modules.NPC.PirateLord"):snapshot(),
        sovereignResearch = require("Modules.NPC.SovereignResearch"):snapshot(),
        logistics = require("Modules.Economy.Managers.Logistics"):snapshot(),
        marketNews = require("Modules.Economy.Managers.MarketNews"):snapshot(),
        academy = require("Modules.Progression.Academy"):snapshot(),
    }
    return state
end

--- What the list of saves shows of one.
---@param game Meridian
---@param slot string
---@return SaveMeta meta
function SaveGame.summary(game, slot)
    local system = game.galaxy and game.galaxy.systems[game.currentSystemId]
    local ship = PlayerFleet:active()
    return {
        slot = slot,
        name = game.pilotName or "Pilot",
        savedAt = os.time(),
        playTime = math.floor(game.simTime or 0),
        system = system and system.name or "Start system",
        docked = game.docked and game.docked.label or nil,
        credits = PlayerWallet.balance,
        ship = ship and ship.name or nil,
        gameVersion = Config.gameVersion,
        schema = SaveGame.SCHEMA,
    }
end

------------------------------------------------------------------------------
-- Putting one back
------------------------------------------------------------------------------

--- Whether a save's state is this build's layout: its schema, and every
--- section there.
---@param state SaveGameState|table<string, SaveDataValue>
---@return boolean ok
---@return string|nil problem
---@return SaveErrorCode|nil code
function SaveGame.check(state)
    if state.schema ~= SaveGame.SCHEMA then
        return false, string.format("made by another build (schema %s; this build reads schema %d only)",
            tostring(state.schema), SaveGame.SCHEMA), SaveError.Code.IncompatibleSchema
    end
    for _, key in ipairs(SaveGame.SECTIONS) do
        if type(state[key]) ~= "table" then
            return false, "the save has no " .. key, SaveError.Code.MissingSection
        end
    end
    return true
end

--- Put back what the player owns and has done. Runs between a new game's
--- reset (resetGalaxy) and its first build, so everything built after --
--- the ship above all -- is built from it.
---@param game Meridian
---@param state SaveGameState
function SaveGame.restoreManagers(game, state)
    local g = state.game
    game.simTime = g.time
    game.course = copy(g.course)
    game.hostilityAccepted = copy(g.hostilityAccepted)
    game.revealedHideouts = copy(g.revealedHideouts)
    game.homeStation = copy(g.homeStation)
    game.pilotName = g.pilotName

    -- Who holds which system
    require("Modules.NPC.Polities"):restore(state.polities)
    Reputation.standing = copy(state.reputation)
    Reputation.calm = copy(state.reputationCalm or {})
    PlayerWallet.balance = state.wallet.balance
    -- Vouchers, commendations, nemeses
    require("Modules.Economy.Managers.BountyBoard"):restore(state.bounties)
    -- Merit and faction gear handed over
    require("Modules.NPC.FactionRanks"):restore(state.factionRanks)
    -- Station contracts under way
    require("Modules.Economy.Managers.ContractBoard"):restore(state.contracts)
    -- Market events and the price history
    require("Modules.Economy.Managers.MarketEvents"):restore(state.marketEvents)
    require("Modules.Navigation.Managers.GateRaids").restore(state.gateRaids)
    require("Modules.Navigation.Managers.Navigators").restore(state.navigators)
    require("Modules.Economy.Managers.PlayerBlueprints"):restore(state.blueprints)
    require("Modules.Exploration.Managers.SalvageSites"):restore(state.salvageSites)
    require("Modules.Exploration.Managers.SalvageSites"):restoreBattles(state.salvageBattles)
    require("Modules.Exploration.Managers.ResourceZones"):restore(state.resourceZones)
    require("Modules.Exploration.Managers.ResourceZones"):restoreTorn(state.tornRifts)
    require("Modules.NPC.Managers.MiningField").restore(state.asteroids)
    require("Modules.Exploration.Managers.UnstableAnomalies"):restore(state.unstableAnomalies)
    require("Modules.Progression.ProfessionTracks"):restore(state.professions)
    require("Modules.NPC.Wanted"):restore(state.wanted)
    require("Modules.Economy.Managers.PriceHistory"):restore(state.priceHistory)
    PlayerCargo.stock = stockIn(state.cargo)
    PlayerFleet.ships = {}
    for id, ship in pairs(state.fleet.ships) do
        local numId = tonumber(id)
        if numId then
            PlayerFleet.ships[math.floor(numId)] = copy(ship)
        end
    end
    PlayerFleet.presets = {}
    if type(state.fleet.presets) == "table" then
        for hullId, list in pairs(state.fleet.presets) do
            local numHullId = tonumber(hullId)
            if numHullId then
                PlayerFleet.presets[math.floor(numHullId)] = copy(list)
            end
        end
    end
    PlayerFleet.nextId = state.fleet.nextId
    PlayerFleet.activeId = state.fleet.activeId
    PlayerFactories.stations = {}
    PlayerFactories.pool = state.factoryPool and stockIn(state.factoryPool) or nil
    if PlayerFactories.pool then PlayerFactories.pool:setBerths(true) end
    for key, record in pairs(state.factories) do
        local hangar = record.pooled and PlayerFactories.pool or stockIn(record.hangar)
        PlayerFactories.stations[key] = {
            hangar = hangar,
            leases = copy(record.leases or {}),
            lastTick = record.lastTick,
        }
        hangar:setBerths(true)
    end
    MarketSystem.parked = copy(state.orders)
    MarketIntel.stations = copy(state.intel)
    MarketIntel:markDirty()
    GalaxyEconomy:restoreState(copy(state.galaxyEconomy))
    -- The stations of the saved system get their stock back as they are
    -- built (Meridian:applySavedStationStock)
    game.savedStationStock = copy(state.stations)

    PlayerStations:restore(state.structures)
    PlayerForces:restore(state.forces)
    require("Modules.Exploration.Managers.SystemSurveyLog"):restore(state.systemSurvey)
    require("Modules.Economy.Managers.ShipInsurance"):restore(state.shipInsurance)
    require("Modules.NPC.PlayerFaction"):restore(state.playerFaction)
    require("Modules.NPC.PlayerArmy"):restore(state.playerArmy)
    require("Modules.NPC.SovereignCampaign"):restore(state.sovereignCampaign)
    require("Modules.Economy.Managers.Relief"):restore(state.relief)
    require("Modules.Economy.Managers.StationEquity"):restore(state.equity)
    require("Modules.NPC.Infamy"):restore(state.infamy)
    require("Modules.NPC.Renown"):restore(state.renown)
    require("Modules.NPC.PirateLord"):restore(state.pirateLord)
    require("Modules.NPC.SovereignResearch"):restore(state.sovereignResearch)
    require("Modules.Economy.Managers.Logistics"):restore(state.logistics)
    require("Modules.Economy.Managers.MarketNews"):restore(state.marketNews)
    require("Modules.Progression.Academy"):restore(state.academy)
    require("Modules.Economy.Managers.ShoppingList"):restore(state.shoppingList)
end

------------------------------------------------------------------------------
-- Slots on disk
------------------------------------------------------------------------------

---@return string
function SaveGame.directory()
    local dir = (Config.paths and Config.paths.files or "./") .. "saves/"
    if Directory and Directory.Create then Directory.Create(dir) end
    return dir
end

---@param slot string
---@return string
function SaveGame.path(slot)
    return SaveGame.directory() .. slot .. ".ltrsave"
end

------------------------------------------------------------------------------
-- Background save worker
------------------------------------------------------------------------------

local SAVE_WORKER_NAME = "SaveWorker"
local SAVE_WORKER_SCRIPT = "script/Shared/Save/SaveWorker.lua"
local SAVE_FLUSH_TIMEOUT_MS = 10000

---@type integer|nil
local saveWorkerId = nil
---@type boolean
local saveWorkerFailed = false
---@type table<integer, string> taskId -> slot
local pendingSaveTasks = {}
---@type integer
local pendingSaveCount = 0

---@return integer|nil workerId
local function ensureSaveWorker()
    if saveWorkerId ~= nil then return saveWorkerId end
    if saveWorkerFailed then return nil end
    if not TaskQueue or not TaskQueue.startWorker
        or not Payload or not Payload.FromU8Array or not Payload.FromString or not Payload.FromTable
        or not PayloadTable or not PayloadTable.Create then
        return nil
    end
    saveWorkerId = TaskQueue:startWorker(SAVE_WORKER_NAME, SAVE_WORKER_SCRIPT, 1)
    if saveWorkerId == nil then
        saveWorkerFailed = true
        Log.Error("SaveGame: failed to start background save worker; falling back to synchronous writes")
    end
    return saveWorkerId
end

---@param s string
---@return Payload
local function stringToU8Payload(s)
    local len = #s
    if len == 0 then
        return Payload.FromU8Array(ffi.new("uint8_t[1]"), 0)
    end
    return Payload.FromU8Array(ffi.cast("const uint8_t*", s), len)
end

---@param taskId integer
---@param result { ok?: boolean, problem?: string, code?: SaveErrorCode }|boolean|string|nil
---@param err string|nil
---@return string|nil problem
---@return SaveErrorCode|nil code
local function handleWorkerResult(taskId, result, err)
    local slot = pendingSaveTasks[taskId]
    if slot ~= nil then
        pendingSaveTasks[taskId] = nil
        pendingSaveCount = pendingSaveCount - 1
    end
    SaveGame.invalidate()
    if err ~= nil then
        local problem = tostring(err)
        Log.Error("SaveGame: async save to %s failed: %s", tostring(slot or "?"), problem)
        return problem, SaveError.Code.WorkerFailed
    end
    if type(result) == "table" and not result.ok then
        local problem = tostring(result.problem or "unknown save error")
        local code = SaveError.isKnown(result.code) and result.code or SaveError.Code.WorkerFailed
        Log.Error("SaveGame: async save to %s failed (%s): %s", tostring(slot or "?"), code, problem)
        return problem, code
    end
    return nil, nil
end

--- Poll completed background save tasks without blocking.
---@return string|nil problem error from the most recently failed save, if any
---@return SaveErrorCode|nil code
function SaveGame.pollAsync()
    if not saveWorkerId or not TaskQueue or not TaskQueue.nextTaskResult then
        return nil, nil
    end
    ---@type string|nil
    local lastProblem = nil
    ---@type SaveErrorCode|nil
    local lastCode = nil
    while true do
        local taskId, result, err = TaskQueue:nextTaskResult(saveWorkerId)
        if taskId == nil then break end
        local idNum = tonumber(taskId)
        local problem, code = handleWorkerResult(idNum and math.floor(idNum) or 0, result, err)
        if problem then
            lastProblem = problem
            lastCode = code
        end
    end
    return lastProblem, lastCode
end

--- Wait for all queued background save tasks to finish.
---@param timeoutMs integer|nil per-task wait timeout in milliseconds
---@return boolean ok
---@return string|nil problem
---@return SaveErrorCode|nil code
function SaveGame.flushAsync(timeoutMs)
    local lastProblem, lastCode = SaveGame.pollAsync()
    if not saveWorkerId or not TaskQueue or not TaskQueue.waitTaskResult then
        return lastProblem == nil, lastProblem, lastCode
    end
    local waitMs = timeoutMs or SAVE_FLUSH_TIMEOUT_MS
    while pendingSaveCount > 0 do
        local taskId, result, err = TaskQueue:waitTaskResult(saveWorkerId, waitMs)
        if taskId == nil then
            lastProblem = "timed out waiting for background save"
            lastCode = SaveError.Code.AsyncTimeout
            Log.Error("SaveGame: %s (%d pending)", lastProblem, pendingSaveCount)
            break
        end
        local idNum = tonumber(taskId)
        local problem, code = handleWorkerResult(idNum and math.floor(idNum) or 0, result, err)
        if problem then
            lastProblem = problem
            lastCode = code
        end
    end
    return lastProblem == nil, lastProblem, lastCode
end

--- Stop the background save worker (after flushing pending saves).
function SaveGame.stopWorker()
    SaveGame.flushAsync()
    if saveWorkerId and TaskQueue and TaskQueue.stopWorker then
        TaskQueue:stopWorker(saveWorkerId)
    end
    saveWorkerId = nil
    saveWorkerFailed = false
    pendingSaveTasks = {}
    pendingSaveCount = 0
end

--- Capture the game state on the main thread and offload compression, CRC32,
--- and atomic disk writes to the single-threaded SaveWorker. Falls back to
--- synchronous SaveFile.writeEncoded when TaskQueue is unavailable.
---@param game Meridian
---@param slot string
---@return boolean ok
---@return string|nil problem
---@return SaveErrorCode|nil code
function SaveGame.saveAsync(game, slot)
    local okCapture, state = pcall(SaveGame.capture, game)
    if not okCapture then
        return false, "could not gather the game: " .. tostring(state), SaveError.Code.CaptureFailed
    end
    local meta = SaveGame.summary(game, slot)
    local path = SaveGame.path(slot)
    SaveGame.invalidate()

    local okMeta, metaBytes = pcall(SaveCodec.encode, meta or {})
    if not okMeta then return false, tostring(metaBytes), SaveError.Code.EncodeFailed end
    local okRaw, raw = pcall(SaveCodec.encode, state)
    if not okRaw then return false, tostring(raw), SaveError.Code.EncodeFailed end

    local workerId = ensureSaveWorker()
    if workerId then
        local tablePayload = PayloadTable.Create()
        tablePayload:add("path", Payload.FromString(path))
        tablePayload:add("metaBytes", stringToU8Payload(metaBytes))
        tablePayload:add("raw", stringToU8Payload(raw))
        local taskPayload = Payload.FromTable(tablePayload)
        local taskId = TaskQueue:sendTask(workerId, taskPayload)
        if taskId ~= nil then
            pendingSaveTasks[taskId] = slot
            pendingSaveCount = pendingSaveCount + 1
            return true
        end
        Log.Warn("SaveGame: failed to queue async save for %s; falling back to synchronous write", tostring(slot))
    end

    return SaveFile.writeEncoded(path, metaBytes, raw)
end

--- Save the game into a slot.
---@param game Meridian
---@param slot string
---@return boolean ok
---@return string|nil problem
---@return SaveErrorCode|nil code
function SaveGame.save(game, slot)
    SaveGame.flushAsync()
    local okCapture, state = pcall(SaveGame.capture, game)
    if not okCapture then
        return false, "could not gather the game: " .. tostring(state), SaveError.Code.CaptureFailed
    end
    SaveGame.invalidate()
    return SaveFile.write(SaveGame.path(slot), SaveGame.summary(game, slot), state)
end

--- Read a slot.
---@param slot string
---@return SaveMeta|nil meta
---@return SaveGameState|string|nil state or the problem
---@return boolean|nil fromBackup
---@return SaveErrorCode|nil code
function SaveGame.read(slot)
    SaveGame.flushAsync()
    local meta, state, fromBackup, readCode = SaveFile.read(SaveGame.path(slot))
    if not meta or type(state) ~= "table" then
        return nil, type(state) == "string" and state or nil, nil, readCode or SaveError.Code.CorruptPayload
    end
    local ok, problem, checkCode = SaveGame.check(state)
    if not ok then return nil, problem, nil, checkCode end
    -- Checked: this build's schema, every section there
    ---@cast state -SaveDataTable
    return meta, state, fromBackup, nil
end

---@class SaveGameMeta
---@field schema? integer
---@field name? string
---@field gameVersion? string
---@field savedAt? integer
---@field systemName? string
---@field credits? number
---@field [string] SaveDataValue

--- Whether a save's metadata matches this build's schema.
---@param meta SaveGameMeta|SaveMeta|SaveDataTable|nil
---@return boolean
function SaveGame.isCompatible(meta)
    return meta ~= nil and meta.schema == SaveGame.SCHEMA
end

--- Every slot's summary (nil where it is empty), for the screens.
---@return SaveSlotEntry[]
function SaveGame.list()
    SaveGame.flushAsync()
    ---@type SaveSlotEntry[]
    local rows = {}
    for _, slot in ipairs(SaveGame.SLOTS) do
        local meta, problem, code = SaveFile.readMeta(SaveGame.path(slot))
        local compatible = SaveGame.isCompatible(meta)
        local incompatibleReason = nil
        if meta and not compatible then
            incompatibleReason = meta.gameVersion
                and string.format("Incompatible with game version (saved in v%s)", tostring(meta.gameVersion))
                or "Incompatible with game version"
        end
        local unreadable = meta == nil and code ~= SaveError.Code.NotFound
        local problemMessage = nil
        if unreadable then
            Log.Warn("SaveGame: slot %s is unreadable (%s): %s", slot, tostring(code or SaveError.Code.Unknown),
                tostring(problem))
            problemMessage = SaveError.format(code, { action = "slot" })
        end
        rows[#rows + 1] = {
            slot = slot,
            name = meta and meta.name or (unreadable and "Unreadable pilot") or "Empty slot",
            meta = meta,
            compatible = compatible,
            incompatibleReason = incompatibleReason,
            problem = problemMessage,
            problemCode = unreadable and (code or SaveError.Code.Unknown) or nil,
        }
    end
    return rows
end

--- The slot list as the screens show it: read once and kept until a save is
--- written (the screens draw every frame; the disk is read when it changed).
---@type SaveSlotEntry[]|nil
SaveGame.cached = nil

---@return SaveSlotEntry[]
function SaveGame.listCached()
    if not SaveGame.cached then SaveGame.cached = SaveGame.list() end
    return SaveGame.cached
end

--- Forget the cached list (a save was written, or a screen opened).
function SaveGame.invalidate()
    SaveGame.cached = nil
end

--- The first slot with no character in it (an unreadable one counts as
--- taken: it is not overwritten unasked), or nil when all are.
---@return string|nil slot
function SaveGame.freeSlot()
    for _, row in ipairs(SaveGame.listCached()) do
        if not row.meta and not row.problem then return row.slot end
    end
    return nil
end

--- Delete a character: its save and the save's backup.
---@param slot string
function SaveGame.remove(slot)
    SaveGame.flushAsync()
    local path = SaveGame.path(slot)
    os.remove(path)
    os.remove(path .. ".bak")
    SaveGame.invalidate()
end

--- The most recent compatible save in any slot, for Continue.
---@return string|nil slot
function SaveGame.latest()
    local best, bestAt = nil, -1
    for _, row in ipairs(SaveGame.listCached()) do
        if row.meta and row.compatible and (row.meta.savedAt or 0) > bestAt then
            best, bestAt = row.slot, row.meta.savedAt or 0
        end
    end
    return best
end

--- A save's summary in two lines, for the screens: where it was, then
--- what the player had and when.
---@param meta SaveMeta|nil
---@return string where
---@return string what
function SaveGame.describeLines(meta)
    if not meta then return "Empty", "" end
    local where = meta.system or "?"
    if meta.docked then where = where .. "  ·  docked at " .. meta.docked end
    ---@type string[]
    local parts = {}
    if meta.credits then
        local digits = tostring(math.floor(meta.credits)):reverse():gsub("(%d%d%d)", "%1,"):reverse()
        parts[#parts + 1] = (digits:gsub("^,", "")) .. " cr"
    end
    if meta.ship then parts[#parts + 1] = meta.ship end
    local t = meta.playTime or 0
    parts[#parts + 1] = string.format("%dh %02dm played", math.floor(t / 3600), math.floor(t / 60) % 60)
    if meta.savedAt then parts[#parts + 1] = tostring(os.date("%Y-%m-%d %H:%M", meta.savedAt)) end
    return where, table.concat(parts, "  ·  ")
end

--- A pilot's facts for the relaunch screen: where they are, their credits
--- and how long they have flown.
---@param meta SaveMeta|nil
---@return string[]
function SaveGame.launchFacts(meta)
    if not meta then return {} end
    ---@type string[]
    local facts = {}
    if meta.system then facts[#facts + 1] = meta.system end
    if meta.docked then facts[#facts + 1] = "Docked at " .. meta.docked end
    if meta.credits then facts[#facts + 1] = PlayerWallet.format(meta.credits) end
    local t = meta.playTime or 0
    facts[#facts + 1] = string.format("%dh %02dm flown", math.floor(t / 3600), math.floor(t / 60) % 60)
    return facts
end

--- A save's summary in one line.
---@param meta SaveMeta|nil
---@return string
function SaveGame.describe(meta)
    if not meta then return "Empty" end
    local where, what = SaveGame.describeLines(meta)
    return where .. "  ·  " .. what
end

return SaveGame
