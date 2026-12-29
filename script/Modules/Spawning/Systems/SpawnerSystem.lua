local Registry            = require("Core.ECS.Registry")
local QuickProfiler       = require("Shared.Tools.QuickProfiler")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local PhysicsComponents   = require("Modules.Physics.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local NameComponent       = require("Modules.Core.Components.NameComponent")
local Items               = require("Shared.Registries.Items")
local StationEconomies    = require("Shared.Definitions.StationEconomyDefs")
local ShipKinds           = require("Shared.Definitions.ShipKindDefs")
local HullClasses         = require("Shared.Economy.HullClasses")
local ArmamentRecipes     = require("Shared.Definitions.ArmamentRecipeDefs")
local HullStyles          = require("Shared.Definitions.HullStyleDefs")
local OreField            = require("Shared.Helpers.OreField")
local SaveKeys            = require("Core.Save.SaveKeys")
local SaveArchetypes      = require("Core.Save.SaveArchetypes")
local FrameScheduler      = require("Shared.Tools.FrameScheduler")
local Economy             = require("Modules.Economy.Components")
local EconomySetup        = require("Modules.Economy.Managers.EconomySetup")
local AccountManager      = require("Modules.Economy.Managers.AccountManager")
local Factions            = require("Modules.Factions.Components")
local FactionManager      = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager    = require("Modules.Factions.Managers.TerritoryManager")
local SpawningComponents  = require("Modules.Spawning.Components")
-- Required for their event subscriptions: they run the economy, the dockings and the factions.
local EconomySystems      = require("Modules.Economy.Systems")
local DockingSystem       = require("Modules.Docking.Systems.DockingSystem")
local _                   = require("Modules.Factions.Systems")
local LawlessnessSystem   = require("Modules.Factions.Systems.LawlessnessSystem")
local Lawlessness         = require("Shared.Law.Lawlessness")
local LawlessnessConfig   = require("Config.Economy.LawlessnessConfig")
local _                   = require("Modules.Projects") -- projects run where the economy does
local Construction        = require("Modules.Construction") -- and what is being built is built
local CoreComponents      = require("Modules.Core.Components")
local InventoryManager    = require("Modules.Economy.Managers.InventoryManager")
local WreckSystem         = require("Modules.Salvage.Systems.WreckSystem")
local DestructionSystem   = require("Modules.Salvage.Systems.DestructionSystem")
local Salvage             = require("Modules.Salvage.Components")
local Travel              = require("Modules.Travel.Components")
local Drones              = require("Modules.Drones")
local PeopleManager       = require("Modules.People.Managers.PeopleManager")
local SpawnNames          = require("Modules.Spawning.Managers.SpawnNames")
local ShipRemoval         = require("Modules.Spawning.Managers.ShipRemoval")
local LossRecords         = require("Modules.Salvage.Managers.LossRecords")
local ColonyPorts         = require("Modules.Colonies.Systems.ColonyPortSystem")
local AsteroidBaseGenerator = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
local AsteroidBaseSystem  = require("Modules.Constructs.Systems.AsteroidBaseSystem")
local DensePlaces         = require("Modules.Spawning.Managers.DensePlaces")
local DenseFields         = require("Modules.CelestialObjects.Managers.DenseFields")
local WorldEvents         = require("Shared.Helpers.WorldEvents")
local _                   = require("Modules.People.Systems")

-- Design: doc/script/spawning.md

---@class SpawnHooks
---@field onSpawned fun(entity: Entity, label: string|nil, kind: string)|nil Told of what it spawns
---@field weaponCombat WeaponCombatSystem|nil The scene's weapons: armed ships are built with turrets when there is one

local function homeFleets() return require("Modules.Factions.Systems.HomeFleetSystem") end

---@class SpawnedStation
---@field entity Entity
---@field handle table The ConstructManager handle
---@field name string
---@field kind string A key of `StationEconomyDefs`

---@class SpawnedShip
---@field entity Entity
---@field handle table The ConstructManager handle
---@field name string
---@field kind string A key of `ShipKindDefs`
---@field battery WeaponBattery|nil Its weapons, when it is armed
---@field seed integer Its hull design

---@class SpawnedFaction
---@field entity Entity
---@field leader Entity The player that owns its stations and ships, and pays for them
---@field stations Entity[]
---@field history integer|nil The history's faction it is (`Seeder` plans), when it came from one
---@field defenseShare number|nil The share of its earnings its defense budget is
---@field homeShips Entity[]|nil Its home fleet's ships, just built (`HomeFleetSystem`)
---@field warships Entity[]|nil The war fleet it came into the system with
---@field visiting boolean|nil A faction from beyond the system (a war front's attacker): it keeps no fleet here
---@field warFooting boolean|nil At war on a front here (`WarFrontSystem`): its battle group needs no budget
---@field warChestPaid boolean|nil Its war chest was paid, once (`WarFrontSystem`): kept through a save

---Spawns what lives in a star system's economy: stations of an economic kind, ore fields, factions,
---and AI ships of a kind (`ShipKindDefs`: a hauler, a miner, an armed fighter), whose AI chooses its
---jobs by the equipment it carries. It is the one place that does: scenarios, testbeds and the debug
---console call it directly (`spawnStation`, `spawnOreField`, `spawnAgent`), and `populate` builds a
---star system's planned economy (`EconomyLayoutComponent`) through it. It keeps the factions' fleets
---going: every `fleetIntervalS` a faction buys the kind of ship the most valuable unfilled work on the
---job board calls for, at `shipCost`, from its leader's account.
---Stations and ships are made by the scene's `ConstructManager` (armed ones through
---`ArmedShipBuilder`, run by the scene's weapons) and rocks by `OreField`; the spawner keeps them, so
---`clear` takes them all down with the scene. A new ship becomes an agent after the next physics step
---(at PostSim), when its body is in the query index navigation reads. A ship whose hull is destroyed
---is taken out of the scene `wreckS` later, and not before its death is over (`DestructionSystem`:
---its last seconds and final blast, taken from its body): its jobs end, its weapons and construct go,
---its crew are left without a post (`CrewSystem`), and its wreck stays (`WreckSystem`), with the
---debris field it broke into if it broke up.
---@class SpawnerSystem
local SpawnerSystem = Class("SpawnerSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function SpawnerSystem:registerVars()
    self.profiler = QuickProfiler("SpawnerSystem", false, false)
    self.rng = require("Shared.Helpers.SimRandom").get("SpawnerSystem")
    -- The drone bay a faction's station carries (`DroneBayComponent` spec); nil for none.
    self.stationDrones = { kind = "Strike", capacity = 3, rangeM = 25000 }
    -- A station's hull strength: a frigate's is 10000 and a fighter's 600, so the stray shots of the
    -- fights round it chip at a station but only a siege destroys it.
    self.stationHullHealth = 250000
    -- A station's shield: its capacity by its size (`base`, and `perKm` more per kilometre of radius),
    -- recharging `regenShare` of it a second after a few seconds without a hit (`ShieldSystem`).
    self.stationShield = { base = 15000, perKm = 40000, regenShare = 0.01 }
    -- Whether a faction's station mounts its style's warship guns on its hardpoints (`ArmamentRecipes.Station`).
    self.stationTurrets = true
    -- The level of an asteroid base's rock that collides (`AsteroidBaseConstruct.create`; nil: the one
    -- its kit was placed on).
    self.baseCollisionLod = nil
    self.fleetIntervalS = 30
    self.shipCost = 4000
    -- What a realm or a captain keeps for each of its working (unarmed) ships before it pays for another ship
    -- or fighter, so those it has can still buy cargo.
    self.reservePerShip = 2000
    -- The share of what a realm's station holds above its starting money that it pays the realm a minute.
    self.surplusPerMinute = 0.02
    -- The unfilled work, in credits, that makes a faction buy a ship for it, by the kind of work
    -- (`JobBoardSystem:unfilledValue`): trade is counted by its margin, mining by the ore's whole price,
    -- so trade's is lower. And the most ships of a kind a faction runs.
    self.fleetDemand = { trade = 500, mining = 1500 }
    self.maxFleetPerKind = 8
    -- Big working ships (a kind's `big`): a faction that runs `bigAfterLight` light ships for trade buys a
    -- big one instead when the largest open trade fills `bigFill` of its hold, at most `maxBigPerKind` of
    -- a kind, each taking a shipyard hull of its class (`HullClasses`).
    self.bigAfterLight = 3
    self.bigFill = 0.3
    self.maxBigPerKind = 2
    -- Faction defense: a faction (not marauders) sets the share of what it earns aside that it expects to
    -- lose to raiders (its entry's `defenseShare`, seeded by its history), for its fighters, each costing
    -- `fighterUpkeepPerHour` from its treasury, and keeps as many as that pays for (at most
    -- `maxFleetPerKind`); it buys them before ships for other work.
    self.fighterUpkeepPerHour = 1500
    -- Whatever the budget pays for, a faction keeps a fighter for every this many of its unarmed ships
    -- (haulers, miners): their escorts, which a fleet sized by earnings alone leaves no fighter free for.
    self.unarmedPerFighter = 3
    -- A faction whose defense budget pays for a battle group's upkeep (`BattleGroupDefs`, each ship's
    -- `upkeep` in fighters') keeps one at its best earning station, the first of these it can pay for (the
    -- largest first), its fighters drawn from its fighter fleet; it gives the group up when the budget falls
    -- under half of that.
    self.battleGroups = { "Line", "Cruiser" }
    -- A faction's patrols: of every so many fighters' worth, two are one corvette, which hunts what they can't.
    self.fightersPerCorvette = 4
    -- The hull designs a faction builds a kind of ship in.
    self.designsPerKind = 3
    -- How long a destroyed ship stays in the scene, in simulated seconds.
    self.wreckS = 1
    self:reset()
end

---Forgets the scene (what `attach` and the spawns set up), without destroying anything.
function SpawnerSystem:reset()
    self.world, self.constructs, self.hooks = nil, nil, {}
    ---@type SpawnedStation[]
    self.stations = {}
    -- The new stations being built (`spawnSite`): hulls that are no stations yet.
    ---@type SpawnedStation[]
    self.sites = {}
    ---@type SpawnedStation[] The building depots beside the sites (`Depots`)
    self.depots = {}
    ---@type table[] The construct handles of the stations that were lost: their hulks stay as long as the scene
    self.hulks = {}
    ---@type SpawnedShip[]
    self.agents = {}
    ---@type Entity[]
    self.rocks = {}
    -- The specs of its ore fields, in the order they were made (`spawnOreField`).
    self.fields = {}
    ---@type { spec: DenseFieldSpec, entity: Entity }[] The dense fields of rocks it made (`spawnDenseField`)
    self.denseFields = {}
    ---@type SpawnedFaction[]
    self.factions = {}
    self.pending = {}
    -- What the factions' fleet buying came to (`upkeepFleets`), for the economy's samples: the ships unfilled
    -- work called for, those bought (from outside a system with a shipyard, `imported`), and why the others
    -- weren't (at the kind's cap, or too little in the leader's account).
    self.fleetStats = { wanted = 0, bought = 0, capped = 0, noMoney = 0, imported = 0, byKind = {} }
    self.counts = {}
    ---@type table<string, boolean>|nil The words that name something here (`SpawnNames`)
    self.namesTaken = nil
    self.nextFleetAt = nil
    ---@type Entity[] The people who man the ships it spawned, while they live
    self.people = {}
    self.known = {}
    -- The hull design of each faction's ships of a kind: a seed, keyed "<faction leader id>:<kind>".
    self.designs = {}
    -- The seed of the design of each kind of ship that is for hire (`hireDesign`).
    self.hireDesigns = {}
    -- Their hulls, made ahead of their first ship and held while the scene lasts (`prepareDesigns`),
    -- by the same key.
    self.designHulls = {}
end

---The seed of the hull a faction builds a ship of a kind on: one of its few designs of the kind (drawn
---at its first ship of the kind and kept), so its haulers are one family, its fighters another (and each
---design's mesh and collision shape are made once, `ShipGenerator`'s cache). A ship without an owner
---gets a hull of its own.
---@param owner Entity|nil
---@param kind ShipKindDefinition
---@param rng RNG|nil Draws a new design (the spawner's own by default)
---@return integer seed
function SpawnerSystem:designSeed(owner, kind, rng)
    rng = rng or self.rng
    if not owner then return rng:get31() end
    local designs = self:designsOf(owner, kind, rng)
    return designs[math.floor(rng:getUniform() * #designs) + 1]
end

---The seeds of a faction's few designs of a kind (`designsPerKind`, drawn at the first ask and kept):
---a fleet of one family, not of clones, each design's hull made once. And their hulls, by design, once
---they are being made (`prepareDesigns`).
---@param owner Entity
---@param kind ShipKindDefinition
---@param rng RNG|nil Draws the designs (the spawner's own by default)
---@return integer[] seeds
---@return Mesh[]|nil hulls
function SpawnerSystem:designsOf(owner, kind, rng)
    local key = owner.id .. ":" .. kind.name
    local designs = self.designs[key]
    if not designs then
        rng = rng or self.rng
        designs = {}
        for i = 1, self.designsPerKind do designs[i] = rng:get31() end
        self.designs[key] = designs
    end
    return designs, self.designHulls[key]
end

---The ship type and hull config a design's hull is made with: its kind's armament recipe's (over the
---ship's own config), else a fighter's type and the ship's config.
---@param kind ShipKindDefinition
---@param seed integer
---@param config table The hull config of a ship of the kind (`hullConfigOf`)
---@return integer shipType
---@return table config
function SpawnerSystem.designShape(kind, seed, config)
    local recipe = kind.armed and ArmamentRecipes[kind.armament or "Fighter"]
    local ok, made = pcall(function() return recipe and recipe(seed, config) end)
    if not (ok and made and made.ship) then return Enums.ShipType.Fighter, config end
    local hullConfig = {}
    for k, v in pairs(made.ship.config or {}) do hullConfig[k] = v end
    for k, v in pairs(config) do hullConfig[k] = v end
    return made.ship.shipType, hullConfig
end

---Makes the hulls of a faction's designs of a kind (`designSeed`) ahead of their first ships, as a
---task over frames, and holds them while the scene lasts. Made when its first ship of a design is
---built, a hull's generation, occlusion bake and collision shape stalled that frame for most of a
---second, mid-fight; and with its last ship gone the hull went too, and the next of the design
---made it again. Each design's hull is made as its ship's would be (the kind's armament recipe gives
---its ship type and config, under the ship's own config), so the ship finds it made.
---@param owner Entity
---@param kind ShipKindDefinition
---@param config table The hull config of a ship of the kind (`buildHull`'s)
function SpawnerSystem:prepareDesigns(owner, kind, config)
    local key = owner.id .. ":" .. kind.name
    local seeds = self.designs[key]
    if seeds then self:makeHulls(key, seeds, kind, config) end
end

---Makes the hulls of `seeds` as a task over frames, each with its collision shape, and holds them under `key`
---(`designHulls`) while the scene lasts; asked again, it does nothing. A hull that can't be made is held as false,
---and its ship's own build says why.
---@param key string
---@param seeds integer[]
---@param kind ShipKindDefinition
---@param config table The hull config of a ship of the kind
function SpawnerSystem:makeHulls(key, seeds, kind, config)
    if self.designHulls[key] then return end
    local held = {}
    self.designHulls[key] = held
    local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
    for i, seed in ipairs(seeds) do
        FrameScheduler:spawn("ship designs", function()
            local ok, made = pcall(function()
                return ShipGenerator:prepare(seed, SpawnerSystem.designShape(kind, seed, config))
            end)
            held[i] = ok and made or false
        end)
    end
end

---Whether a ship of `kind` can be built for `owner` without making its hull in the same frame: true once the hulls
---of its designs (or of the design `seed`) are made. The first ask starts them, so whoever brings a ship into a
---running game asks, and tries again later while it is false.
---@param owner Entity|nil
---@param kindName string A `ShipKindDefs` key
---@param seed integer|nil The design it will be built on; any of the owner's by default
---@return boolean
function SpawnerSystem:designsReady(owner, kindName, seed)
    local kind = ShipKinds[kindName]
    if not owner or not kind then return true end
    local key, seeds = owner.id .. ":" .. kind.name, self:designsOf(owner, kind)
    if seed then
        local known = false
        for _, s in ipairs(seeds) do known = known or s == seed end
        if not known then key, seeds = key .. ":" .. seed, { seed } end
    end
    self:makeHulls(key, seeds, kind, SpawnerSystem.hullConfigOf(kind, { owner = owner }))
    local held = self.designHulls[key]
    for i = 1, #seeds do
        if held[i] == nil then return false end
    end
    return true
end

---The design the ships of a kind that are for hire here are built on, one a system, or nil while its hull is being
---made (the first ask starts it): whoever hires one asks again later.
---@param kindName string A `ShipKindDefs` key
---@return integer|nil seed
function SpawnerSystem:hireDesign(kindName)
    local kind, key = ShipKinds[kindName], "hire:" .. kindName
    local seed = self.hireDesigns[kindName] or self.rng:get31()
    self.hireDesigns[kindName] = seed
    self:makeHulls(key, { seed }, kind, SpawnerSystem.hullConfigOf(kind, {}))
    if self.designHulls[key][1] == nil then return nil end
    return seed
end

function SpawnerSystem:registerEvents()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end

---Gives the spawner the scene to spawn into. One scene at a time.
---@param world Physics
---@param constructs ConstructManager The scene's, which makes and destroys the stations and ships
---@param hooks SpawnHooks|nil
function SpawnerSystem:attach(world, constructs, hooks)
    assert(not self.world, "SpawnerSystem:attach: a scene is attached already (clear it first)")
    self.world, self.constructs, self.hooks = world, constructs, hooks or {}
    WreckSystem:attach(constructs)
    require("Modules.Presence").DormantShips:attach(world, self.hooks.weaponCombat)
    self:offerShipyard()
end

---What an owner can pay for a ship: its balance less `reservePerShip` for each of its working ships. The
---player keeps nothing back.
---@param owner Entity
---@return number
function SpawnerSystem:shipMoneyOf(owner)
    local balance = AccountManager:balanceOf(owner)
    if require("Modules.Factions.Managers.Reputation"):isPlayers(owner) then return balance end
    local working = 0
    for _, ship in ipairs(self.agents) do
        local ownership = Registry:hasEntity(ship.entity) and ship.entity:get(Economy.Ownership)
        if ownership and ownership:getOwner() == owner.id and not (ShipKinds[ship.kind] or {}).armed then
            working = working + 1
        end
    end
    return math.max(0, balance - working * self.reservePerShip)
end

---A realm's stations pay it part of what they hold above their starting money (`surplusPerMinute`). It is no
---earning of the realm's: its defense budget counts what its ships sell.
---@param entry SpawnedFaction
function SpawnerSystem:paySurplus(entry)
    local to = AccountManager:accountOf(entry.leader)
    for _, station in ipairs(self.stations) do
        local entity = station.entity
        local ownership = Registry:hasEntity(entity) and entity:get(Economy.Ownership)
        local account = ownership and ownership:getOwner() == entry.leader.id and entity:get(Economy.PlayerBankAccount)
        if account then
            local over = account:getAccountBalance() - EconomySetup.startCredits(entity, StationEconomies[station.kind])
            local due = math.floor(over * self.surplusPerMinute * self.fleetIntervalS / 60)
            if due >= 1 then AccountManager:transfer(account, to, due, "surplus") end
        end
    end
end

---Lets projects buy ships (`ProjectMethods.setShipyard`): a ship of a kind takes a hull of its class
---(`HullClasses`) at a shipyard at its asking price, or `shipCost` times the class's weight where the
---system has no shipyard, plus its parts, as the player pays (`ShipPrices`): the parts of the owner's
---design it is built on, drawn once per project. It is paid out of the project's escrow, topped up from
---the owner when the parts cost more than the budget (`estimate`, a rough figure for them), as far as it
---can spend on a ship (`shipMoneyOf`; a home fleet's order brings its own war money). The ship
---is spawned beside the owner's faction's first station (an owner with none, the player, beside the
---shipyard, or the system's first station). It also tells whether a kind's hulls are on hand, and what
---parts they take at a shipyard, for projects that supply them. A shipyard sells its warships to those its
---realm trusts (`ShipTrust`).
function SpawnerSystem:offerShipyard()
    local spawner = self
    local ShipPrices = require("Modules.Spawning.Managers.ShipPrices")
    local ShipTrust = require("Modules.Factions.Managers.ShipTrust")
    -- The shipyards that sell an owner a kind. The player's orders began while one did (`PlayerOperations:problem`),
    -- and stay good at any of them when their standing falls.
    local function yardsFor(role, buyer)
        local open, refusing = ShipTrust.yards(buyer, role)
        if #open == 0 and buyer and require("Modules.Factions.Managers.Reputation"):isPlayers(buyer) then
            return refusing
        end
        return open
    end
    -- A shipyard with a hull for a ship of the kind: its hulls are on sale on its market (escrowed out
    -- of its stock), so the sale is taken back first, as `buyHull` does.
    local function yardWithHull(role, buyer)
        local hullId = HullClasses:itemOf(role)
        local Marketplace = EconomySystems.Marketplace
        for _, yard in ipairs(yardsFor(role, buyer)) do
            local inventory = yard:get(Economy.Inventory)
            if inventory then
                for _, order in ipairs(Marketplace:getOrdersOf(yard, yard)) do
                    if order:get(Economy.Item):getItem() == hullId then Marketplace:cancelOrder(yard, order) end
                end
                if InventoryManager:count(inventory, hullId) >= 1 then return yard, inventory end
            end
        end
        return nil
    end
    local function anyYard()
        for _, station in ipairs(spawner.stations) do
            if station.kind == "Shipyard" and Registry:hasEntity(station.entity) then return station.entity end
        end
        return nil
    end
    require("Modules.Projects.Managers.ProjectMethods").setShipyard({
        -- What an owner can spend on a ship (`shipMoneyOf`), and what it keeps back.
        spendable = function(ownerId)
            local owner = Registry:getEntityById(ownerId)
            if not owner then return 0, 0 end
            local money = spawner:shipMoneyOf(owner)
            return money, AccountManager:balanceOf(owner) - money
        end,
        -- The hull a ship of the kind takes, built and on hand at a shipyard that sells it to the owner now.
        ready = function(role, ownerId) return yardWithHull(role, Registry:alive(ownerId)) ~= nil end,
        -- A shipyard that sells the owner the kind and what its hull takes there (its class's drydock inputs),
        -- for supplying the parts.
        parts = function(role, ownerId)
            local yard, recipe = yardsFor(role, Registry:alive(ownerId))[1], HullClasses:recipeOf(role)
            if not yard or not recipe then return nil end
            local parts = {}
            for _, input in ipairs(recipe.inputs) do
                parts[#parts + 1] = { item = input.item.id, count = input.count }
            end
            return yard, parts
        end,
        estimate = function(role)
            local yard = anyYard()
            local parts = ShipKinds[role or ""] and ShipPrices.estimate(ShipKinds[role], yard) or 0
            local hull = yard and EconomySystems.Marketplace:getSuggestedAskPrice(yard, HullClasses:itemOf(role))
            if hull then return hull + parts end
            return spawner.shipCost * HullClasses:weightOf(role) + parts
        end,
        count = function(ownerId, role)
            local n = 0
            for _, ship in ipairs(spawner.agents) do
                local ownership = Registry:hasEntity(ship.entity) and ship.entity:get(Economy.Ownership)
                if ship.kind == role and ownership and ownership:getOwner() == ownerId
                    and not ship.entity:get(Factions.HomeFleet) then
                    n = n + 1
                end
            end
            -- And those away with a convoy from here.
            local leader = Registry:getEntityById(ownerId)
            local entry = leader and spawner:factionEntryOf(leader)
            if entry and entry.history then
                local ConvoySystem = require("Modules.Convoys.Systems.ConvoySystem")
                for _, away in ipairs(ConvoySystem:shipsAway(ConvoySystem:here())) do
                    if away.faction == entry.history and away.kind == role then n = n + 1 end
                end
            end
            return n
        end,
        order = function(project, data)
            local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
            local leader = Registry:getEntityById(data.ownerId)
            local entry = leader and spawner:factionEntryOf(leader)
            local home = nil
            for _, station in ipairs(entry and entry.stations or {}) do
                if Registry:hasEntity(station) then home = station break end
            end
            local paid
            local role = data.target.role
            -- Pricing a design and building its ship take its hull: made over frames, the order waits for it.
            if not spawner:designsReady(leader, role, data.design) then return false end
            -- Its price, the hull's and its parts' (at `market`, priced when the design is first drawn), the
            -- escrow topped up from the owner when it falls short: false when it still does.
            local function afford(hullPrice, market)
                if not data.design then
                    data.design, data.partsPrice = ShipPrices.designFor(leader, ShipKinds[role], market)
                end
                local price = hullPrice + data.partsPrice
                if data.escrow < price then
                    local short = price - data.escrow
                    if leader and not data.target.homeGroup then
                        short = math.min(short, spawner:shipMoneyOf(leader))
                    end
                    ProjectManager:fund(project, short)
                end
                return data.escrow >= price and price
            end
            if spawner:hasShipyard() then
                local yard, inventory = yardWithHull(role, leader)
                if not yard then return false end
                -- An owner with no faction home (the player) gets its ship beside the shipyard.
                home = home or yard
                local hullId = HullClasses:itemOf(role)
                local price = afford(EconomySystems.Marketplace:getSuggestedAskPrice(yard, hullId), yard)
                if not price then return false end
                paid = ProjectManager:pay(project, yard, price, "ships")
                InventoryManager:remove(inventory, hullId, 1)
            else
                -- From afar, but not to an enemy of the realm that holds the system.
                local holder = require("Modules.Factions.Managers.TerritoryManager"):systemGovernor()
                if not require("Modules.Factions.Managers.Reputation"):isPlayers(leader)
                    and ShipTrust.short(leader, role, holder) then
                    return false
                end
                -- With no shipyard, a ship for an owner with no faction home comes by the first station.
                home = home or (spawner.stations[1] and spawner.stations[1].entity)
                if not home or not Registry:hasEntity(home) then return false end
                local price = afford(spawner.shipCost * HullClasses:weightOf(role))
                if not price then return false end
                paid = ProjectManager:spend(project, price)
                if paid <= 0 then return false end
            end
            -- Bought for a project that keeps its ships (a battle group): its captain is assigned to it.
            local parent = data.parentId and Registry:getEntityById(data.parentId)
            local parentData = parent and ProjectManager:dataOf(parent)
            local parentDef = parentData and require("Shared.Definitions.ProjectDefs").get(parentData.kind)
            local ship = spawner:spawnAgent({ kind = data.target.role, seed = data.design,
                position = spawner:besideStation(home, #spawner.agents + 1), owner = leader,
                projectId = parentDef and parentDef.keepsShips and parent.id or nil,
                awaitsOrders = data.target.homeGroup ~= nil })
            if data.target.homeGroup then homeFleets():enlist(ship, leader, data.target.homeGroup, role) end
            Log.Debug("[Spawner] %s's project bought %s for %d", tostring(entry and entry.entity or leader), tostring(ship), paid)
            return true
        end,
    })
end

---@return boolean
function SpawnerSystem:isAttached()
    return self.world ~= nil
end

---Destroys everything the spawner made in the scene and forgets the scene. Call it after
---`Nav.detach`, while the bodies are still in the physics world.
function SpawnerSystem:clear()
    if not self.world then return end
    -- Its ships' bodies back in the physics world first, which the teardown takes them out of.
    require("Modules.Presence").DormantShips:clear()
    -- What is being built is given up while its stations and owners are still there.
    Construction.Managers.ConstructionSites.clear()
    WreckSystem:clear()
    require("Modules.Salvage.Systems.CanisterSystem"):clear()
    require("Modules.Colonies.Systems.ColonyPortSystem"):clear()
    require("Modules.Drones.Systems.DroneSystem"):clear()
    for _, ship in ipairs(self.agents) do
        if ship.battery and self.hooks.weaponCombat then self.hooks.weaponCombat:removeBattery(ship.battery) end
        self.constructs:destroy(ship.handle)
    end
    for _, station in ipairs(self.stations) do
        if station.battery and self.hooks.weaponCombat then self.hooks.weaponCombat:removeBattery(station.battery) end
        self.constructs:destroy(station.handle)
    end
    for _, site in ipairs(self.sites) do self.constructs:destroy(site.handle) end
    for _, depot in ipairs(self.depots) do self.constructs:destroy(depot.handle) end
    for _, handle in ipairs(self.hulks) do self.constructs:destroy(handle) end
    require("Modules.Economy.Systems.MiningEffectsSystem"):clear()
    for _, rock in ipairs(self.rocks) do
        if Registry:hasEntity(rock) then
            local rbCmp = rock:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then self.world:removeRigidBody(rbCmp:getRigidBody()) end
            Registry:destroyEntity(rock)
        end
    end
    for _, field in ipairs(self.denseFields) do DenseFields.remove(field.entity, self.world) end
    for _, faction in ipairs(self.factions) do
        for _, entity in ipairs({ faction.leader, faction.entity }) do
            if Registry:hasEntity(entity) then Registry:destroyEntity(entity) end
        end
    end
    for _, person in ipairs(self.people) do
        if Registry:hasEntity(person) then Registry:destroyEntity(person) end
    end
    self:reset()
end

---@param entity Entity
---@param label string|nil
---@param kind string
function SpawnerSystem:announce(entity, label, kind)
    if self.hooks.onSpawned then self.hooks.onSpawned(entity, label, kind) end
end

---@param prefix string
---@return string name `prefix n`, numbered per prefix
function SpawnerSystem:nextName(prefix)
    self.counts[prefix] = (self.counts[prefix] or 0) + 1
    return string.format("%s %d", prefix, self.counts[prefix])
end

-- Spawns ---------------------------------------------------------------------------------------------

---A faction with a leader, the player that owns what the faction spawns and pays for it.
---@param spec { type: integer, name: string|nil, seed: integer|nil, credits: number|nil }
---@return Entity faction, Entity leader
function SpawnerSystem:spawnFaction(spec)
    local faction = FactionManager:create({ type = spec.type, name = spec.name, seed = spec.seed, treasury = 0 })
    local name = faction:get(Factions.Faction):getName()
    local leader = FactionManager:createMember(faction, name .. " Command", spec.credits or 60000)
    self.factions[#self.factions + 1] = { entity = faction, leader = leader, stations = {} }
    return faction, leader
end

---@param leader Entity
---@return SpawnedFaction|nil
function SpawnerSystem:factionEntryOf(leader)
    for _, entry in ipairs(self.factions) do
        if entry.leader.id == leader.id then return entry end
    end
    return nil
end

---A station's radius, in metres, of an economic kind (`StationEconomyDefs`): within its kind's range,
---the same for the same seed, so a station saved and loaded again is as large as before.
---@param kind string
---@param seed integer
---@return number metres
function SpawnerSystem:stationRadiusM(kind, seed)
    local range = StationEconomies[kind].radiusM
    return range[1] + (range[2] - range[1]) * RNG.Create(seed):getUniform()
end

---A station of an economic kind, with its production, market, credits and stock. In a task (New
---Game's), the frames are drawn between the steps of its build (`FrameScheduler:checkpoint`).
---@param spec { kind: string, position: Position, name: string|nil, seed: integer|nil, radiusM: number|nil, owner: Entity|nil, hullHealth: number|nil, recipes: table<string, string>|nil, size: integer|nil }
---`recipes`: alternate recipes its modules run (its faction's, `LayoutFaction.recipes`); `size`: how
---many times its template's size it starts at (`LayoutStation.size`)
---@return Entity station
function SpawnerSystem:spawnStation(spec)
    assert(self.world, "SpawnerSystem:spawnStation: no scene attached")
    local definition = assert(StationEconomies[spec.kind], "SpawnerSystem: no station economy " .. tostring(spec.kind))
    local seed = spec.seed or self.rng:get31()
    local handle = self:buildStationHull(spec, seed)
    local numbered = spec.name or self:nextName(definition.name)
    local name = spec.name or SpawnNames.station(self, numbered, definition.name, spec.owner)
    EconomySetup.equipStation(handle.root, definition, name, spec.recipes, spec.size)
    SpawnNames.give(handle.root, numbered, name)
    if spec.owner then handle.root:add(Economy.Ownership(spec.owner.id)) end
    self:commissionStation({ entity = handle.root, handle = handle, name = name, kind = spec.kind }, spec)
    self:announce(handle.root, name, "station")
    return handle.root
end

---The style an owner's stations are built in, as its ships are (`HullStyleDefs`).
---@param owner Entity|nil
---@return HullStyle
local function styleOf(owner)
    local faction = owner and FactionManager:factionOf(owner)
    return HullStyles.forFactionType(faction and faction:get(Factions.Faction):getType())
end

---Builds a station's hull in its owner's style: no more than a body with ports.
---@param spec table `spawnStation`'s
---@param seed integer
---@param style HullStyle|nil Its owner's without one
---@return table handle The `ConstructManager` handle
function SpawnerSystem:buildStationHull(spec, seed, style)
    style = style or styleOf(spec.owner)
    -- `spec.base` ({ type, hostSeed, archetype, rotation }, all but its type optional) builds it into a
    -- carved rock (`buildBase`), as large as its rock.
    if spec.base then return self:buildBase(spec, seed, style) end
    local radius = ScaleConfig:toGameUnits(spec.radiusM or self:stationRadiusM(spec.kind, seed), "starSystem")
    local handle = self.constructs:createStation({
        seed = seed,
        config = { position = spec.position, rotation = spec.rotation, scale = radius, isKinematic = true,
            generation = HullStyles.stationGenerationOf(style, spec.kind) },
    })
    -- The generator scales a mesh of its own size: the body is rescaled to the radius asked for.
    FrameScheduler:checkpoint()
    local body = handle.rigidBody
    body:setScale(body:getScale() * radius / body:getBoundingRadius())
    FrameScheduler:checkpoint()
    return handle
end

---Makes a hull whose economy is in place (`EconomySetup.equipStation`) and whose owner is known a working
---station of the scene: its strength, its shield, its owner's drones and turrets, and its place in the books.
---@param station SpawnedStation
---@param spec table `spawnStation`'s (`owner`, `hullHealth`)
function SpawnerSystem:commissionStation(station, spec)
    local root, handle = station.entity, station.handle
    local radius = handle.rigidBody:getBoundingRadius()
    local health = root:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(spec.hullHealth or self.stationHullHealth)
        health:setCurrentHealth(spec.hullHealth or self.stationHullHealth)
    end
    if spec.legend then root:add(require("Modules.History.Components").NamedFor(spec.legend)) end
    self:shieldStation(root, radius)
    if spec.owner then
        FactionManager:enlist(root)
        station.battery = self:defendStation(handle, { seed = handle.seed, kind = station.kind,
            style = styleOf(spec.owner), name = station.name, owner = spec.owner, radius = radius })
        local entry = self:factionEntryOf(spec.owner)
        if entry then entry.stations[#entry.stations + 1] = root end
    end
    self.stations[#self.stations + 1] = station
    -- A save rebuilds it from its seed, kind and owner's style (`Modules/Spawning/Save.lua`).
    SaveArchetypes.mark(root, "spawner.station")
end

---Builds the hull of a station to be built (doc/script/construction.md), over several frames in a task. It is
---no site yet: `spawnSite` makes it one, `dropHull` takes it away again.
---@param spec { kind: string, position: Position, owner: Entity, seed: integer|nil }
---@return table handle The `ConstructManager` handle
function SpawnerSystem:buildSiteHull(spec)
    assert(self.world, "SpawnerSystem:buildSiteHull: no scene attached")
    assert(StationEconomies[spec.kind], "SpawnerSystem: no station economy " .. tostring(spec.kind))
    return self:buildStationHull(spec, spec.seed or self.rng:get31())
end

---Builds the hull of a building depot (`Depots`), over several frames in a task: small, with large berths that take a
---hired construction ship and big freighters. `spawnDepot` puts it into use, `dropHull` takes it away again.
---@param spec { position: Position, rotation: Quat|nil, owner: Entity|nil }
---@param seed integer
---@param style HullStyle|nil Its owner's without one
---@return table handle
function SpawnerSystem:buildDepotHull(spec, seed, style)
    local config = require("Config.Economy.ConstructionConfig").depot
    local handle = self:buildStationHull({ kind = config.body, position = spec.position, rotation = spec.rotation,
        radiusM = config.radiusM, owner = spec.owner }, seed, style)
    handle.root:get(require("Modules.Docking.Components").DockingPorts)
        :sizeBerths(config.berthLengthM, config.berthBeamM)
    return handle
end

---Takes a hull away that became neither a site, a depot nor a station.
---@param handle table `buildSiteHull`'s or `buildDepotHull`'s
function SpawnerSystem:dropHull(handle)
    self.constructs:destroy(handle)
end

---Puts the hull of a station to be built into the scene, whole within the frame: it has the ports ships
---dock at and an empty hold and account, but no production, guns or shield, and only `hullShare` of a station's
---strength. `commissionSite` makes it a station, `removeSite` takes it away.
---@param spec { kind: string, owner: Entity, hullShare: number }
---@param handle table Its hull (`buildSiteHull`)
---@return Entity
function SpawnerSystem:spawnSite(spec, handle)
    local definition = StationEconomies[spec.kind]
    local root = handle.root
    local name = SpawnNames.station(self, self:nextName(definition.name), definition.name, spec.owner)
    root:get(NameComponent):setName(name .. " (under construction)")
    local health = root:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(self.stationHullHealth * spec.hullShare)
        health:setCurrentHealth(self.stationHullHealth * spec.hullShare)
    end
    root:add(Economy.PlayerBankAccount(0))
    root:add(Economy.Production())
    root:add(Economy.Ownership(spec.owner.id))
    FactionManager:enlist(root)
    self.sites[#self.sites + 1] = { entity = root, handle = handle, name = name, kind = spec.kind }
    SaveArchetypes.mark(root, "spawner.site")
    self:announce(root, name, "site")
    return root
end

---Puts the hull of a site's depot into the scene as its owner's.
---@param site Entity
---@param handle table Its hull (`buildDepotHull`)
---@return Entity
function SpawnerSystem:spawnDepot(site, handle)
    local root, name = handle.root, "Building Depot"
    for _, entry in ipairs(self.sites) do
        if entry.entity.id == site.id then name = entry.name .. " Depot" end
    end
    root:get(NameComponent):setName(name)
    local health = root:get(CoreComponents.Health)
    if health then
        local most = self.stationHullHealth * require("Config.Economy.ConstructionConfig").depot.hullShare
        health:setMaxHealth(most)
        health:setCurrentHealth(most)
    end
    root:add(Economy.PlayerBankAccount(0))
    root:add(Economy.Ownership(site:get(Economy.Ownership):getOwner()))
    FactionManager:enlist(root)
    self.depots[#self.depots + 1] = { entity = root, handle = handle, name = name }
    SaveArchetypes.mark(root, "spawner.depot")
    self:announce(root, name, "depot")
    return root
end

---Takes a depot out of the scene: ships in its ports are let go first.
---@param entity Entity
function SpawnerSystem:removeDepot(entity)
    for i, depot in ipairs(self.depots) do
        if depot.entity.id == entity.id then
            table.remove(self.depots, i)
            self:vacateStation(entity)
            self.constructs:destroy(depot.handle)
            return
        end
    end
end

---Takes a site out of the list of sites and returns its entry, or nil for an entity that is none.
---@param entity Entity
---@return SpawnedStation|nil
function SpawnerSystem:takeSite(entity)
    for i, site in ipairs(self.sites) do
        if site.entity.id == entity.id then return table.remove(self.sites, i) end
    end
    return nil
end

---A site is finished: it becomes a working station of its kind, running its template's modules. It keeps its
---account and what its hold has; a template's credits and stock are for stations that were always there.
---@param entity Entity
---@param size integer|nil How many times its template's size
---@param recipes table<string, string>|nil Its owner's alternate recipes
---@return boolean
function SpawnerSystem:commissionSite(entity, size, recipes)
    local site = self:takeSite(entity)
    if not site then return false end
    EconomySetup.equipBuilt(entity, StationEconomies[site.kind], site.name, recipes, size)
    self:commissionStation(site, { owner = Registry:alive(entity:get(Economy.Ownership):getOwner()) })
    return true
end

---Takes an unfinished site out of the scene: ships in its ports are let go first.
---@param entity Entity
function SpawnerSystem:removeSite(entity)
    local site = self:takeSite(entity)
    if not site then return end
    WorldEvents:report("SiteLost", { station = entity })
    self:vacateStation(entity)
    self.constructs:destroy(site.handle)
end

---A station's construct built into a carved rock (`AsteroidBaseGenerator`, `ConstructManager:createAsteroidBase`):
---a base of type `spec.base.type` from the station's seed, in its owner's style, as its kind, at
---`spec.position` turned by `spec.base.rotation` (drawn from its seed when none); its rock's seed and
---archetype as `spec.base` has them (a saved base's), else drawn. The belt and ring rocks in its
---clearance go (`AsteroidBaseSystem:clearFields`). In a task, the frames are drawn between its stages; the
---game builds bases only in its tasks (New Game, a jump, a load), and outside one (tests, testbeds) the
---whole build is one frame.
---@param spec table `spawnStation`'s
---@param seed integer
---@param style table Its owner's hull style (`HullStyleDefs`)
---@return table handle
function SpawnerSystem:buildBase(spec, seed, style)
    local b = spec.base
    local base = AsteroidBaseGenerator:generate(seed, b.type, style and style.name, spec.kind,
        { hostSeed = b.hostSeed, archetype = b.archetype })
    FrameScheduler:checkpoint()
    local rotation = b.rotation
    if not rotation then
        local rng = RNG.Create(seed + 0x5bd1)
        local axis = Vec3f(rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1))
        if axis:length() < 1e-3 then axis = Vec3f(0, 1, 0) end
        rotation = Quat.FromAxisAngle(axis:normalize(), rng:getUniformRange(0, 2 * math.pi))
    end
    local handle = self.constructs:createAsteroidBase({ base = base, position = spec.position, rotation = rotation,
        collisionLod = self.baseCollisionLod })
    FrameScheduler:checkpoint()
    AsteroidBaseSystem:clearFields(handle.root)
    return handle
end

---Gives a station its shield (`stationShield`): larger the larger the station.
---@param station Entity
---@param radius number Its radius, in game units
function SpawnerSystem:shieldStation(station, radius)
    local shield = self.stationShield
    local defense = shield and station:get(ConstructComponents.Defense)
    if not defense then return end
    local km = radius / ScaleConfig:toGameUnits(1000, "starSystem")
    local capacity = shield.base + shield.perKm * km
    defense:setMaxShield(capacity)
    defense:setShieldRegen(capacity * shield.regenShare)
end

---Gives a faction's station what it defends itself with: drones (`DroneSystem`; near the camera only) and
---the turrets on its hardpoints, for its owner's team. A load gives them to it again. In a task, its mounts
---are found in a frame of their own.
---@param handle table The station's construct handle
---@param spec { seed: integer, kind: string, style: table, name: string, owner: Entity, radius: number }
---`style`: the hull style it is built in; `radius`: its radius, or its rock's, in game units
---@return WeaponBattery|nil
function SpawnerSystem:defendStation(handle, spec)
    if self.stationDrones then handle.root:add(Drones.Components.DroneBay(self.stationDrones)) end
    FrameScheduler:checkpoint()
    -- A base's turrets are a station's of its kind, however large its rock.
    local turretRadius = handle.base and ScaleConfig:toGameUnits(self:stationRadiusM(spec.kind, spec.seed), "starSystem")
    local hull = { scale = spec.radius, generation = HullStyles.stationGenerationOf(spec.style, spec.kind),
        turretRadius = turretRadius, leastPad = handle.base and AsteroidBaseGenerator.leastPad(handle.base.sockets) }
    local battery = self:armStation(handle, spec.seed, hull, spec.name, FactionManager:teamOf(spec.owner))
    FrameScheduler:checkpoint()
    -- A base's guns fire past its rock as well as its kit.
    if battery and handle.base then battery.hullMesh = handle.generatedMesh end
    return battery
end

---Mounts a station's turrets on its hull's hardpoints (`ArmamentRecipes.Station`) when the scene has
---weapons; its weapons fire for `team`. Nil, and the station unarmed, when its hull has no
---hardpoints (the old station generator's) or the build fails.
---@param handle table The station's construct handle
---@param seed integer
---@param config table Its hull's: `scale` (its radius) and `generation`
---@param name string
---@param team string
---@return WeaponBattery|nil
function SpawnerSystem:armStation(handle, seed, config, name, team)
    local weaponCombat = self.hooks.weaponCombat
    local sockets = handle.structuralSockets
    if not (self.stationTurrets and weaponCombat and sockets and #sockets > 0) then return nil end
    local ok, construction = pcall(function()
        local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
        return ArmedShipBuilder:build(ArmamentRecipes.Station(seed, config),
            { constructManager = self.constructs, shipHandle = handle })
    end)
    if not ok then
        Log.Warn("[Spawner] %s has no turrets: %s", name, tostring(construction))
        return nil
    end
    local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
    local battery = WeaponBattery(construction, { name = name, aiActive = true, team = team })
    -- Its contacts are taken from its middle: its turrets, on its hull, reach that much farther.
    battery.engagementRange = battery.engagementRange + config.scale
    return weaponCombat:addBattery(battery)
end

---Lists an ore field's spec, by which captains know where to look for ore, and gives its rocks their save
---keys: a field is made again from its spec when a save loads, and its rocks get the same keys.
---@param spec { centre: Position, halfExtent: number, count: integer, minRadius: number, maxRadius: number, gap: number, quantity: integer, regrowPerSecond: number|nil }
---@param item ItemDefinition
---@param seed integer What its rocks were made from
---@param rocks Entity[]
function SpawnerSystem:addOreField(spec, item, seed, rocks)
    local field, c = #self.fields + 1, spec.centre
    self.fields[field] = { centre = { c.x, c.y, c.z }, halfExtent = spec.halfExtent, count = spec.count,
        minRadius = spec.minRadius, maxRadius = spec.maxRadius, gap = spec.gap, item = item.id, quantity = spec.quantity,
        regrowPerSecond = spec.regrowPerSecond, seed = seed, name = spec.name, legend = spec.legend,
        keepOut = spec.keepOut, lane = spec.lane }
    for i, rock in ipairs(rocks) do SaveKeys.assign(rock, string.format("ore:%d:%d", field, i)) end
end

---A field of rocks that yield an item (iron ore when none is named). Sizes are in game units.
---@param spec { centre: Position, halfExtent: number, count: integer, minRadius: number, maxRadius: number, gap: number, quantity: integer, regrowPerSecond: number|nil, item: ItemDefinition|nil, seed: integer|nil }
---Its `keepOut` and `lane` keep its middle and a way out from it free (`OreField.layOut`).
---The spec's `name` and `legend`, those of a field named for the history's (`NamedPlaces`), are kept.
---@return Entity[] rocks
function SpawnerSystem:spawnOreField(spec)
    assert(self.world, "SpawnerSystem:spawnOreField: no scene attached")
    local seed = spec.seed or self.rng:get31()
    local item = spec.item or Items.RawMaterials.IronOre
    local rocks = OreField.build(self.world, RNG.Create(seed), {
        centre = spec.centre, halfExtent = spec.halfExtent, count = spec.count,
        minRadius = spec.minRadius, maxRadius = spec.maxRadius, gap = spec.gap, keepOut = spec.keepOut, lane = spec.lane,
        item = item, quantity = spec.quantity, regrowPerSecond = spec.regrowPerSecond,
    })
    self:addOreField(spec, item, seed, rocks)
    for _, rock in ipairs(rocks) do
        self.rocks[#self.rocks + 1] = rock
        self:announce(rock, nil, "rock")
    end
    return rocks
end

---A dense field of rocks (`DenseFields`), which yield nothing. Its spec is saved with the game.
---@param spec DenseFieldSpec
---@return Entity
function SpawnerSystem:spawnDenseField(spec)
    assert(self.world, "SpawnerSystem:spawnDenseField: no scene attached")
    local entity = DenseFields.create(spec)
    self.denseFields[#self.denseFields + 1] = { spec = spec, entity = entity }
    self:announce(entity, nil, "denseField")
    return entity
end

---The hull config of a ship of `kind` built for `spec.owner` (and placed at `spec.position`): its hull
---size (its hull class's, `HullClasses:sizeOf`), flight profile, size class and loadout, in its builder's
---style (the owner's faction's, `HullStyleDefs`). Its scale goes with its seed (`scaleOf`).
---@param kind ShipKindDefinition
---@param spec { owner: Entity|nil, position: Position|nil }
---@return table config
function SpawnerSystem.hullConfigOf(kind, spec)
    local config = {
        hull = HullClasses:sizeOf(kind.name),
        position = spec.position,
        isKinematic = false,
        flightProfile = Enums.FlightProfile[kind.flightProfile or "Solo"],
        sizeClass = kind.sizeClass, loadout = kind.name,
    }
    local faction = spec.owner and FactionManager:factionOf(spec.owner)
    local style = HullStyles.forFactionType(faction and faction:get(Factions.Faction):getType())
    config.generation = HullStyles.generationOf(style, kind.style or kind.name)
    return config
end

---The hull of a ship of a kind, in its owner's faction's style (`HullStyleDefs`): its hull class's size,
---with the turrets of its armament (`ArmamentRecipeDefs`) for an armed kind when the scene has weapons
---and the build works (else it flies unarmed and its AI takes no fighting jobs).
---@param kind ShipKindDefinition
---@param spec table
---@param name string
---@return table handle, WeaponBattery|nil battery, integer seed, table config The hull's (`generation`
---and `hull`: what its wreck is built again from)
function SpawnerSystem:buildHull(kind, spec, name)
    local config = SpawnerSystem.hullConfigOf(kind, spec)
    local seed = spec.seed or self:designSeed(spec.owner, kind)
    config.scale = SpawnerSystem.scaleOf(config, seed)
    if spec.owner and not spec.seed then self:prepareDesigns(spec.owner, kind, config) end
    local team = spec.owner and FactionManager:teamOf(spec.owner) or FactionManager.INDEPENDENT_TEAM
    local handle, battery = self:constructHull(kind, config, seed, name, team)
    return handle, battery, seed, config
end

---A hull's scale (its radius, game units): the size its generator gives the seed, for a generator that
---sizes its hulls (`radiusM`, the freighter's), else its hull size's (`Config.game.shipHulls.scale`).
---@param config table `hull` and `generation`, as `buildHull` makes them
---@param seed integer
---@return number
function SpawnerSystem.scaleOf(config, seed)
    local generation = config.generation
    local params = generation and generation.params
    if params and params.radiusM then
        local generator = require("Modules.Constructs.Managers.Generators.HullGenerators"):get(generation.id)
        if generator and generator.radiusOf then
            return ScaleConfig:toGameUnits(generator.radiusOf(seed, params), "starSystem")
        end
    end
    return Config.game.shipHulls.scale[config.hull or Enums.ShipHulls.Solo]
end

---Gives a ship what its kind has beyond its built hull and its loadout: hull strength and drive strength.
---@param ship Entity
---@param kind ShipKindDefinition
function SpawnerSystem:equip(ship, kind)
    local health = kind.hullHealth and ship:get(CoreComponents.Health)
    if health then
        health:setMaxHealth(kind.hullHealth)
        health:setCurrentHealth(kind.hullHealth)
    end
    local drive = kind.driveStrength and ship:get(ConstructComponents.TravelDrive)
    if drive then drive:setStrength(kind.driveStrength) end
end

---Builds a hull (`buildHull`) from its design: its kind, its config (size, flight profile, style) and
---its seed, which also picks an armed kind's weapons, so every ship of a design has the same; its name
---is for the log. An armed kind's weapons fire for `team`. A styled hull whose mounts don't build falls
---back to the legacy hull (`config.generation` is then nil).
---@param kind ShipKindDefinition
---@param config table
---@param seed integer
---@param name string
---@param team string
---@return table handle, WeaponBattery|nil battery
function SpawnerSystem:constructHull(kind, config, seed, name, team)
    local weaponCombat = self.hooks.weaponCombat
    if kind.armed and weaponCombat then
        local function build()
            local ArmedShipBuilder = require("Modules.Constructs.Managers.ArmedShipBuilder")
            local recipe = assert(ArmamentRecipes[kind.armament or "Fighter"], "no armament " .. tostring(kind.armament))
            return ArmedShipBuilder:build(recipe(seed, config),
                { constructManager = self.constructs, shipConfig = config })
        end
        local ok, construction = pcall(build)
        if not ok and config.generation then
            -- A styled hull whose mounts don't build: the ship type's legacy hull, armed, instead.
            Log.Warn("[Spawner] %s: no mounts on its %s hull, a legacy hull instead: %s", name,
                tostring(config.generation.id), tostring(construction))
            config.generation = nil
            ok, construction = pcall(build)
        end
        if ok and construction then
            local WeaponBattery = require("Modules.Constructs.Systems.WeaponBattery")
            local battery = weaponCombat:addBattery(WeaponBattery(construction, {
                name = name, aiActive = true, team = team,
            }))
            return construction.shipHandle, battery
        end
        Log.Warn("[Spawner] %s flies unarmed: %s", name, tostring(construction))
    end
    return self.constructs:createShip({ seed = seed, shipType = Enums.ShipType.Fighter, config = config }), nil
end

---Notes a person as one of the scene's: they are saved with it and go with it.
---@param person Entity
function SpawnerSystem:keepPerson(person)
    if self.known[person.id] then return end
    self.known[person.id] = true
    self.people[#self.people + 1] = person
end

---Keeps the crew of a ship on the spawner's books (`keepPerson`).
---@param ship Entity
function SpawnerSystem:remember(ship)
    for _, member in ipairs(PeopleManager:membersOf(ship)) do self:keepPerson(member.person) end
end

---Mans a ship with its kind's crew, employed by `owner`: the best for each post of the people on the owner's
---books but on no ship (`PeopleManager:pickFor`), new ones else.
---@param ship Entity
---@param kind ShipKindDefinition
---@param owner Entity
function SpawnerSystem:man(ship, kind, owner)
    PeopleManager:man(ship, {
        roles = kind.crew, rng = self.rng, employer = owner, faction = FactionManager:factionOf(owner),
        hire = function(role)
            return PeopleManager:pickFor(owner, role,
                require("Modules.Factions.Systems.OfficerSystem"):characterOf(owner))
        end,
    })
    self:remember(ship)
end

---An AI ship of a kind (`ShipKindDefs`), manned by a crew of its kind's roles, which becomes an agent
---after the next physics step: its commander then chooses its jobs by what it carries. With an
---`owner` (a faction's leader) the crew are the owner's employees, people it has on its books but on
---no ship first (a lost ship's crew), new ones else. Without one it is an independent: its captain
---owns it, starts with `credits` (its kind's by default) and employs the rest of the crew. With
---`economy = false` it stays crewed and enlisted but never becomes an economic agent: whoever spawned
---it gives it its work (a fighting job, say). With a `projectId` its captain starts assigned to that
---project (`EconomyAgentComponent.projectId`); one that `awaitsOrders` (a war fleet's) starts under the order
---to hold where it is (`AgentCommands`).
---@param spec { kind: string, position: Position, name: string|nil, owner: Entity|nil, seed: integer|nil,
---credits: number|nil, economy: boolean|nil, projectId: integer|nil, awaitsOrders: boolean|nil,
---lead: boolean|nil, title: string|nil }
---`title`: what a ship without a `name` is called with its word or number, its kind's name by default
---@return Entity ship
function SpawnerSystem:spawnAgent(spec)
    assert(self.world, "SpawnerSystem:spawnAgent: no scene attached")
    local kind = assert(ShipKinds[spec.kind], "SpawnerSystem: no ship kind " .. tostring(spec.kind))
    -- A faction's first warship here bears a famous name of its history (unless `lead` is false).
    local entry = kind.armed and spec.lead ~= false and not spec.name and spec.owner
        and self:factionEntryOf(spec.owner)
    local famous = entry and entry.history and require("Modules.History").Flagships:nameFor(entry.history)
    local given, title = spec.name or (famous and famous.name), spec.title or kind.name
    local numbered = given or self:nextName(title)
    -- Small warships, that fly in groups, go by their number.
    local name = (given or kind.armed and kind.sizeClass ~= "large") and numbered
        or SpawnNames.ship(self, numbered, title, spec.owner, kind.armed)
    local handle, battery, seed, hullConfig = self:buildHull(kind, spec, name)
    FrameScheduler:checkpoint()
    local ship = handle.root
    if not ship:get(ConstructComponents.TravelDrive) then ship:add(ConstructComponents.TravelDrive()) end
    if not ship:get(ConstructComponents.ControlInput) then ship:add(ConstructComponents.ControlInput()) end
    ship:add(PhysicsComponents.GravityWell(ConstructComponents.FlightProfile.ProfileOf(ship).linearDrag))
    SpawnNames.give(ship, numbered, name)
    if famous then ship:add(require("Modules.History.Components").NamedFor(famous.id)) end
    local owner = spec.owner
    if owner then
        self:man(ship, kind, owner)
    else
        -- An independent: the captain owns the ship and pays the others.
        owner = PeopleManager:manIndependent(ship, { roles = kind.crew, rng = self.rng, credits = spec.credits or kind.credits })
        self:remember(ship)
    end
    ship:add(Economy.Ownership(owner.id))
    FactionManager:enlist(ship)
    -- Enlisting makes it a target of its team; its kind says how large a one.
    local targetable = ship:get(ConstructComponents.Targetable)
    if targetable and kind.sizeClass then targetable:setSizeClass(kind.sizeClass) end
    -- A kind with its own way of fighting (a bomber) has its tactics from the start.
    if kind.doctrine then
        -- Kept apart from the tactics, which end with each fight: the next fight's are by it too.
        ship:add(Factions.Doctrine(kind.doctrine))
        ship:add(Factions.CombatTactics(kind.doctrine))
    end
    self:equip(ship, kind)
    if kind.wormholeDrive then ship:add(Travel.WormholeDrive(kind.wormholeDrive == "slow")) end
    self.agents[#self.agents + 1] = { entity = ship, handle = handle, name = name, kind = spec.kind, battery = battery, seed = seed,
        generation = hullConfig.generation, hull = hullConfig.hull }
    -- A save rebuilds its hull from its kind, seed, owner's style and name (`Modules/Spawning/Save.lua`).
    SaveArchetypes.mark(ship, "spawner.ship")
    if spec.economy ~= false then
        self.pending[#self.pending + 1] = { entity = ship, kind = spec.kind, name = name, owner = owner,
            projectId = spec.projectId, awaitsOrders = spec.awaitsOrders }
    end
    self:announce(ship, name, "ship")
    return ship
end

---A ship is about to change hands: it keeps the look its faction built it with, also when a save makes it
---again (`builtBy` of its entry, false for an independent's).
---@param ship Entity
function SpawnerSystem:keepStyle(ship)
    for _, entry in ipairs(self.agents) do
        if entry.entity.id == ship.id then
            if entry.builtBy == nil then
                local faction = FactionManager:factionOf(ship)
                entry.builtBy = faction and faction:get(Factions.Faction):getType() or false
            end
            return
        end
    end
end

---Ships of each kind in a ring around a station, beyond its hull.
---@param station Entity
---@param counts table<string, integer> Ship kind -> how many
---@param owner Entity|nil
---@return Entity[] ships
function SpawnerSystem:spawnAgentsAround(station, counts, owner)
    local ships = {}
    local index = 0
    for _, kind in ipairs({ "Hauler", "Miner", "Fighter" }) do
        for _ = 1, counts[kind] or 0 do
            index = index + 1
            ships[#ships + 1] = self:spawnAgent({ kind = kind, position = self:besideStation(station, index), owner = owner })
        end
    end
    return ships
end

---@return SpawnedStation[]
function SpawnerSystem:getStations()
    return self.stations
end

---@return SpawnedShip[]
function SpawnerSystem:getAgents()
    return self.agents
end

---@return SpawnedFaction[]
function SpawnerSystem:getFactions()
    return self.factions
end

---A place in a ring round a station, beyond its hull.
---@param station Entity
---@param index integer
---@return Position
function SpawnerSystem:besideStation(station, index)
    local body = station:get(PhysicsComponents.RigidBody):getRigidBody()
    local home, radius = body:getPos(), body:getBoundingRadius()
    local angle = index * 2.4
    return Position(home.x + math.cos(angle) * radius * 6, home.y + radius * 2, home.z + math.sin(angle) * radius * 6)
end

---@param data EventData
function SpawnerSystem:onPostSim(data)
    self:loseStations()
    self:removeWrecks(data:deltaTime())
    self:startPending()
    self:upkeepFleets()
end

-- The ships looked over for a destroyed hull each frame: a share of them, in turn, at least this many.
local WRECK_SCAN_SHARE, WRECK_SCAN_MIN = 8, 32

---Takes the ships whose hull was destroyed out of the scene, `wreckS` after it was: their jobs end
---(a fight, an economic job, a docking), their weapons and construct are destroyed, and they leave
---the spawner's ships. The ships are looked over in turn (a wreck is kept seconds anyway); only the
---wrecks found are timed every frame.
---@param dt number
function SpawnerSystem:removeWrecks(dt)
    local agents, wrecks = self.agents, self.wrecks
    if not wrecks then
        wrecks = {}
        self.wrecks = wrecks
    end
    local n, gone = #agents, false
    if n > 0 then
        local scan = self.wreckScan or 0
        for _ = 1, math.min(n, math.max(WRECK_SCAN_MIN, math.ceil(n / WRECK_SCAN_SHARE))) do
            scan = scan % n + 1
            local ship = agents[scan]
            local entity = ship.entity
            if not Registry:hasEntity(entity) then
                ship.gone, gone = true, true
            elseif not ship.wreckFor then
                local health = entity:get(CoreComponents.Health)
                if health and health:isDestroyed() then
                    ship.wreckFor = 0
                    wrecks[#wrecks + 1] = ship
                end
            end
        end
        self.wreckScan = scan
    end
    for i = #wrecks, 1, -1 do
        local ship = wrecks[i]
        local health = not ship.gone and Registry:hasEntity(ship.entity) and ship.entity:get(CoreComponents.Health)
        if ship.gone or not Registry:hasEntity(ship.entity) then
            ship.gone, gone = true, true
            table.remove(wrecks, i)
        elseif not (health and health:isDestroyed()) then
            -- Whole again (repaired): no wreck after all.
            ship.wreckFor = nil
            table.remove(wrecks, i)
        else
            ship.wreckFor = ship.wreckFor + dt
            -- Not before its death is over (its last seconds and final blast, `DestructionSystem`).
            if ship.wreckFor >= self.wreckS and not DestructionSystem:isDying(ship.entity) then
                self:removeShip(ship)
                ship.gone, gone = true, true
                table.remove(wrecks, i)
            end
        end
    end
    if gone then
        local kept = {}
        for _, ship in ipairs(agents) do
            if not ship.gone then kept[#kept + 1] = ship end
        end
        self.agents = kept
    end
end

---Takes the stations whose hull was destroyed (its health at none, or burnt out) out of the economy
---(`loseStation`); their hulks stay in the scene.
function SpawnerSystem:loseStations()
    self.stations = self:loseDestroyed(self.stations)
    self.sites = self:loseDestroyed(self.sites)
    self.depots = self:loseDestroyed(self.depots)
end

---Loses the destroyed stations (or sites) of a list; returns those that are left, the list itself when all are.
---@param stations SpawnedStation[]
---@return SpawnedStation[]
function SpawnerSystem:loseDestroyed(stations)
    local kept, lost = {}, false
    for _, station in ipairs(stations) do
        local entity = station.entity
        local alive = Registry:hasEntity(entity)
        local health = alive and entity:get(CoreComponents.Health)
        if alive and ((health and health:isDestroyed()) or entity:get(Salvage.Burnt)) then
            self:loseStation(station)
            lost = true
        else
            kept[#kept + 1] = station
        end
    end
    return lost and kept or stations
end

---Takes a destroyed station out of the economy: the ships docked or docking there are let go and its
---ports go, every order on its market is cancelled (escrow back to who placed it), the jobs bound
---for it end, its projects and those at it fail, its market, production and fence go, and it leaves
---its faction's stations. Nothing trades, docks or plans with it after; its hull stays a hulk.
---@param station table A station entry of the spawner's
function SpawnerSystem:loseStation(station)
    local entity = station.entity
    Log.Debug("[Spawner] station %s was destroyed", station.name)
    self.hulks[#self.hulks + 1] = station.handle
    -- Its death plays out on its hull (it burns out), whatever destroyed it; once only. Its turrets
    -- fall silent.
    DestructionSystem:begin(entity)
    if station.battery and self.hooks.weaponCombat then self.hooks.weaponCombat:removeBattery(station.battery) end
    station.battery = nil
    local DockingComponents = require("Modules.Docking.Components")
    local Site = Construction.Components.ConstructionSite
    if entity:get(Site) then
        -- No station is lost yet.
        Construction.Managers.ConstructionSites.lose(entity)
        entity:remove(Site)
        WorldEvents:report("SiteLost", { station = entity })
    elseif entity:get(Construction.Components.Depot) then
        Construction.Managers.ConstructionSites.loseDepot(entity)
    else
        WorldEvents:report("StationLost", { station = entity, faction = FactionManager:factionOf(entity) })
    end
    self:vacateStation(entity)
    for _, component in ipairs({ Economy.Marketplace, Economy.MarketMaker, Economy.Production, Economy.Fence,
        DockingComponents.DockingPorts }) do
        if entity:get(component) then entity:remove(component) end
    end
    for _, faction in ipairs(self.factions) do
        local kept = {}
        for _, own in ipairs(faction.stations) do
            if own.id ~= entity.id then kept[#kept + 1] = own end
        end
        faction.stations = kept
    end
end

---Ends everything that is under way at a station that goes: its dockings, the jobs that trade there, the orders
---on its market and the projects it owns or is the target of.
---@param entity Entity
function SpawnerSystem:vacateStation(entity)
    local DockingComponents = require("Modules.Docking.Components")
    -- Collected first: releasing a docking removes the component the view walks.
    local docked = {}
    for ship, docking in Registry:view(DockingComponents.Docking) do
        if docking:getStation() == entity.id then docked[#docked + 1] = ship end
    end
    for _, ship in ipairs(docked) do DockingSystem:release(ship) end
    for commander, agent in Registry:view(Economy.EconomyAgent) do
        local job = agent.job
        if job and (job.source == entity.id or job.destination == entity.id) then
            -- A ship on a fighting job (a guard, a patrol) also leaves the combat agents, unpaid: else it
            -- keeps flying the lost station's patrol, and its next fight reuses that combat agent.
            local ship = PeopleManager:postOf(commander)
            if ship and Registry:hasEntity(ship) then
                require("Modules.Factions.Systems.CombatAgentSystem"):release(ship)
            end
            EconomySystems.EconomyAgent:endJob(agent)
        end
    end
    local marketplace = entity:get(Economy.Marketplace)
    if marketplace then
        local orders = {}
        for _, set in ipairs({ marketplace:getBids(), marketplace:getAsks() }) do
            for _, order in ipairs(set) do orders[#orders + 1] = order end
        end
        for _, order in ipairs(orders) do EconomySystems.Marketplace:cancelOrder(entity, order) end
    end
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        local target = data and data.target
        if data and data:isOpen() and (data.ownerId == entity.id or (target and target.station == entity.id)) then
            ProjectManager:finish(project, "failed")
        end
    end
end

---Tells of a ship's loss once: who destroyed it gets the credit, and what it was is written down (`LossRecords`).
---@param ship SpawnedShip
---@param killerId integer|nil Whose attack it was; the one its crew was last hit by, by default
---@return table record
function SpawnerSystem:tellLoss(ship, killerId)
    local entity = ship.entity
    local CrewSystem = require("Modules.People.Systems.CrewSystem")
    if killerId then CrewSystem.lastAttacker[entity.id] = killerId end
    -- Read before the kill is credited (which forgets the attacker) and the job ended.
    local record = LossRecords.of(entity, ship.name, ship.kind, CrewSystem.lastAttacker[entity.id])
    CrewSystem:creditKill(entity)
    WorldEvents:report("ShipLost", { ship = entity, record = record })
    return record
end

---Leaves the wreck of a destroyed ship, with its cargo, where it is and drifting on as it moved. The ship itself
---stays, to be taken out next (`ShipRemoval`).
---@param ship SpawnedShip
---@param record table Of its loss (`tellLoss`): the wreck's log
function SpawnerSystem:leaveWreck(ship, record)
    local entity = ship.entity
    local body = entity:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, v = body:getPos(), body:getVelocity()
    local burning = entity:get(Salvage.Burning)
    WreckSystem:wreck({ kind = ship.kind, seed = ship.seed, generation = ship.generation, hull = ship.hull,
        burnUntil = burning and burning:getUntil(),
        name = ship.name, position = Position(p.x, p.y, p.z),
        velocity = Vec3d(v.x, v.y, v.z), rotation = body:getRot(), cargo = record.cargo,
        field = DestructionSystem:takeField(entity), record = record })
end

---Ends a ship's jobs and destroys it, leaving its wreck. The loss is told before the wreck is made, the order they
---happen in.
---@param ship SpawnedShip
function SpawnerSystem:removeShip(ship)
    require("Modules.Presence").DormantShips:wake(ship.entity)
    Log.Debug("[Spawner] %s was destroyed", ship.name)
    self:leaveWreck(ship, self:tellLoss(ship))
    ShipRemoval.takeOut(self, ship)
end

---Makes the ships spawned before this physics step agents, with the equipment of their kind.
function SpawnerSystem:startPending()
    if #self.pending == 0 then return end
    for _, ship in ipairs(self.pending) do
        if Registry:hasEntity(ship.entity) then
            local kind = ShipKinds[ship.kind]
            EconomySetup.equipAgent(ship.entity, {
                kind = ship.kind, capacity = kind.capacity, accepts = kind.accepts, miningLaser = kind.miningLaser,
                lasers = kind.lasers, refineLines = kind.refineLines, name = ship.name,
                owner = ship.owner, credits = not ship.owner and kind.credits or nil,
            })
            local agent = PeopleManager:commandOf(ship.entity, Economy.EconomyAgent)
            if agent and ship.projectId then agent.projectId = ship.projectId end
            if agent and ship.awaitsOrders then
                require("Modules.Economy.Managers.AgentCommands"):issue(ship.entity, agent, "hold")
            end
        end
    end
    self.pending = {}
end

-- Population ---------------------------------------------------------------------------------------

---The planets by their distance from the system's centre, nearest first: the order the layout's
---planet indices count in (the generator gives planets growing orbits).
---@param planets Entity[]
---@return Entity[]
local function byOrbit(planets)
    local sorted = {}
    for _, planet in ipairs(planets) do sorted[#sorted + 1] = planet end
    local function distance(planet)
        local p = planet:get(PhysicsComponents.Transform):getPos()
        return p.x * p.x + p.y * p.y + p.z * p.z
    end
    table.sort(sorted, function(a, b) return distance(a) < distance(b) end)
    return sorted
end

---Where a layout place is in the scene.
---@param planets Entity[] By orbit
---@param place LayoutPlace
---@return Position
local function positionOf(planets, place)
    local planet = planets[math.min(place.planet, #planets)]
    local transform = planet:get(PhysicsComponents.Transform)
    local centre = transform:getPos()
    local rbCmp = planet:get(PhysicsComponents.RigidBody)
    local radius = rbCmp and rbCmp:getRigidBody() and rbCmp:getRigidBody():getBoundingRadius() or transform:getScale()
    local angle = math.rad(place.angleDeg)
    return Position(centre.x + math.cos(angle) * place.radii * radius, centre.y + place.heightRadii * radius,
        centre.z + math.sin(angle) * place.radii * radius)
end

---@param count integer
---@param density number
---@return integer
local function scaled(count, density)
    if density <= 0 then return 0 end
    return math.max(count > 0 and 1 or 0, math.floor(count * density + 0.5))
end

---Starts making a hull that `populate` will need, as a task beside the others, so that what it goes into waits less
---for it: the workers cut one hull while the shadows of another are baked. Outside a task a hull is made with the
---station or ship it is for. One that can't be made is left to it too, whose own build says why.
---@param make fun(): Mesh
function SpawnerSystem:makeAhead(make)
    if not FrameScheduler:inTask() then return end
    local held = self.layoutHulls
    FrameScheduler:spawn("system hulls", function()
        local ok, mesh = pcall(make)
        if ok then held[#held + 1] = mesh end
    end)
end

---Starts making the hulls of a layout's stations, but those in a rock (`dense`), which have none.
---@param layout table `EconomyLayoutComponent`'s
---@param dense DensePlan|nil
function SpawnerSystem:makeStationsAhead(layout, dense)
    local StationGenerator = require("Modules.Constructs.Managers.Generators.StationGenerator")
    for i, plan in ipairs(layout.factions) do
        -- (The seeds `populate` gives them.)
        local rng, style = RNG.Create(plan.seed), HullStyles.forFactionType(plan.type)
        for n, place in ipairs(plan.stations) do
            local seed, generation = rng:get31(), HullStyles.stationGenerationOf(style, place.kind)
            if not (dense and DensePlaces.baseType(dense, i, n)) then
                self:makeAhead(function() return StationGenerator:prepare(seed, generation) end)
            end
        end
    end
end

---The ships of `kinds` ({ name, count } each) a planned faction has, one after another, each on one of its designs,
---whose hulls it starts making.
---@param leader Entity
---@param kinds table[]
---@param density number
---@param rng RNG The plan's
---@return { kind: string, seed: integer }[]
function SpawnerSystem:planShips(leader, kinds, density, rng)
    local ShipGenerator = require("Modules.Constructs.Managers.Generators.ShipGenerator")
    local ships, asked = {}, {}
    for _, planned in ipairs(kinds) do
        local kind = ShipKinds[planned[1]]
        for _ = 1, scaled(planned[2] or 0, density) do
            local seed = self:designSeed(leader, kind, rng)
            ships[#ships + 1] = { kind = planned[1], seed = seed }
            local key = planned[1] .. ":" .. seed
            if not asked[key] then
                asked[key] = true
                local config = SpawnerSystem.hullConfigOf(kind, { owner = leader })
                self:makeAhead(function()
                    return ShipGenerator:prepare(seed, SpawnerSystem.designShape(kind, seed, config))
                end)
            end
        end
    end
    return ships
end

---Builds the star system's planned economy (`EconomyLayoutComponent`, from its generation) into the
---scene: the factions, each with a leader that owns its stations and ships, and their relations to
---each other where the plan has them (a history's), the stations, the ore fields, and the ships, their
---numbers scaled by `density` (1 as planned, 0 none). Run in a task (New Game's), it lets the frames
---be drawn between one station or ship and the next (`FrameScheduler:checkpoint`).
---@param planets Entity[] The system's planets
---@param density number|nil
---@return boolean populated False without a layout, planets or density
function SpawnerSystem:populate(planets, density)
    assert(self.world, "SpawnerSystem:populate: no scene attached")
    density = density or 1
    local layoutCmp
    for _, cmp in Registry:view(SpawningComponents.EconomyLayout) do layoutCmp = cmp break end
    if not layoutCmp or #planets == 0 or density <= 0 then return false end
    local layout = layoutCmp:getLayout()
    planets = byOrbit(planets)

    -- The hulls made ahead, until what they are for stands.
    self.layoutHulls = {}
    -- What of it sits in rocks, in a world whose rules have that (`GenConfig.spaceVersion`).
    local densePlan = (GameState.gen.spaceVersion or 0) >= 1 and DensePlaces.plan(layout, #planets) or nil
    self:makeStationsAhead(layout, densePlan)
    local dense = densePlan and require("Modules.Spawning.Managers.DenseScene")(self, layout, densePlan, planets,
        function(place) return positionOf(planets, place) end)
    local planned = {}
    -- Who governs what (`TerritoryManager`): the system's governor, and per planet each planned
    -- faction's stations there.
    TerritoryManager:clear()
    local atPlanet = {}
    for i, plan in ipairs(layout.factions) do
        local rng = RNG.Create(plan.seed)
        local faction, leader = self:spawnFaction({ type = plan.type, name = plan.name, seed = plan.seed, credits = plan.credits })
        self.factions[#self.factions].history = plan.history
        self.factions[#self.factions].defenseShare = plan.defenseShare
        planned[i] = faction
        local seeds = {}
        for n = 1, #plan.stations do seeds[n] = rng:get31() end
        local corvettes, fighters = self:patrolOf(plan.fighters or 0)
        local kinds = { { "Hauler", plan.haulers }, { "Miner", plan.miners }, { "Corvette", corvettes },
            { "Fighter", fighters } }
        -- Its big haulers, by kind in name order
        local big = {}
        for name in pairs(plan.bigShips or {}) do
            if ShipKinds[name] then big[#big + 1] = name end
        end
        table.sort(big)
        for _, name in ipairs(big) do kinds[#kinds + 1] = { name, plan.bigShips[name] } end
        local war = {}
        for n, ships in ipairs(plan.warships or {}) do war[n] = { ships.kind, ships.count } end
        -- (A faction with neither a station nor a place of its own has nowhere to keep ships.)
        local home = #plan.stations > 0 or plan.place ~= nil
        local fleet = home and self:planShips(leader, kinds, density, rng) or {}
        local warships = home and self:planShips(leader, war, density, rng) or {}
        -- Its home fleet, ship for ship as the history has it.
        local groups = {}
        for n, group in ipairs(#plan.stations > 0 and plan.groups or {}) do
            local kinds = {}
            for k, ships in ipairs(group.ships) do kinds[k] = { ships.kind, ships.count } end
            groups[n] = { id = group.id, slot = group.slot, ships = self:planShips(leader, kinds, 1, rng) }
        end
        local stations = {}
        for n, place in ipairs(plan.stations) do
            -- A colony's station is its planet's port (`ColonyPortSystem`), named after it; a history's
            -- colony's at the planet its world is.
            local port = place.kind == ColonyPorts.PORT_KIND
            if port and place.colony then
                place = DeepClone(place)
                place.planet = ColonyPorts.planetForWorld(planets, place.colony.world)
            end
            local inRock = dense and dense:stationAt(i, n)
            local planet = planets[math.min(inRock and inRock.planet or place.planet, #planets)]
            if port then place = ColonyPorts.portPlace(place, planet) end
            local station = self:spawnStation({ kind = place.kind, base = inRock and inRock.base,
                position = inRock and inRock.position or positionOf(planets, place),
                owner = leader, seed = seeds[n], recipes = plan.recipes, size = place.size,
                name = place.name or (port and ColonyPorts:portName(planet)) or nil, legend = place.legend })
            stations[#stations + 1] = station
            if inRock then dense:built(i, n, station) end
            if station and port and planet then ColonyPorts:link(station, planet) end
            if station and port and place.colony then ColonyPorts:settle(station, place.colony) end
            if station and planet then
                TerritoryManager:place(station, planet)
                local counts = atPlanet[planet] or {}
                atPlanet[planet] = counts
                counts[i] = (counts[i] or 0) + 1
            end
            FrameScheduler:checkpoint()
        end
        -- A faction without stations gathers its ships at its place, round it.
        local gather = #stations == 0 and plan.place and positionOf(planets, plan.place)
        local spread = ScaleConfig:toGameUnits(8e3, "starSystem")
        local index = 0
        for _, ship in ipairs(fleet) do
            index = index + 1
            local position
            if gather then
                local angle = index * 2.39996
                position = Position(gather.x + math.cos(angle) * spread, gather.y, gather.z + math.sin(angle) * spread)
            else
                position = self:besideStation(stations[(index - 1) % #stations + 1], index)
            end
            -- With a war fleet the lead warship is that one's largest.
            self:spawnAgent({ kind = ship.kind, position = position, owner = leader, seed = ship.seed,
                lead = #warships == 0 and #groups == 0 })
            FrameScheduler:checkpoint()
        end
        if #groups > 0 then
            homeFleets():settle(self:factionEntryOf(leader), groups, function() FrameScheduler:checkpoint() end)
        end
        -- Its war fleet takes no jobs: its admiral leads it (`AdmiralSystem`).
        local around = gather or (stations[1] and require("Shared.Helpers.EntityPosition").Get(stations[1]))
        for _, planned in ipairs(warships) do
            index = index + 1
            local angle = index * 2.39996
            local ship = self:spawnAgent({ kind = planned.kind, owner = leader, awaitsOrders = true,
                position = Position(around.x + math.cos(angle) * spread, around.y, around.z + math.sin(angle) * spread),
                seed = planned.seed })
            local entry = self:factionEntryOf(leader)
            entry.warships = entry.warships or {}
            entry.warships[#entry.warships + 1] = ship
            FrameScheduler:checkpoint()
        end
    end
    -- Allegiances (a history's): a liege here by its live faction, else by name.
    for i, plan in ipairs(layout.factions) do
        if plan.loyalty and planned[i] then
            local liege = plan.liege and planned[plan.liege]
            planned[i]:add(Factions.Allegiance(liege and liege.id or nil, plan.liegeName, plan.loyalty))
        end
    end
    -- The system's governor, and each planet's: the planned faction with the most stations there, the
    -- earlier on a tie, when that is not the system's governor.
    local governor = layout.governor and planned[layout.governor]
    TerritoryManager:setSystemGovernor(governor)
    for planet, counts in pairs(atPlanet) do
        local best, bestCount = nil, 0
        for i = 1, #layout.factions do
            if (counts[i] or 0) > bestCount then best, bestCount = i, counts[i] end
        end
        local holder = best and planned[best]
        if holder and holder ~= governor then TerritoryManager:setPlanetGovernor(planet, holder) end
    end
    -- Relations between the planned factions (a history's), both ways; the rest stay as made.
    for _, r in ipairs(layout.relations or {}) do
        local a, b = planned[r.a], planned[r.b]
        if a and b then
            FactionManager:setBaseline(a, b, r.baseline or r.disposition)
            FactionManager:setRelation(a, b, r.disposition)
        end
    end
    for k, field in ipairs(layout.oreFields) do
        local spec = {
            centre = positionOf(planets, field), halfExtent = 1.0, count = field.count,
            minRadius = 0.06, maxRadius = 0.1, gap = 0.25, quantity = 400, regrowPerSecond = 0.5, item = field.item,
            seed = field.seed,
        }
        if dense then dense:layOre(k, spec) end
        self:spawnOreField(spec)
        FrameScheduler:checkpoint()
        if dense then dense:roundOre(k, spec) end
    end
    if layout.marauders then
        local plan = layout.marauders
        local _, boss = self:spawnFaction({ type = Enums.FactionType.Marauders, credits = 20000 })
        local den = positionOf(planets, plan.place)
        -- Their den, a black market by their gathering place, where they sell their loot.
        -- Its seed is the boss's id, so the den takes nothing from the plan's draws after it; one in a rock has
        -- its plan's, so its rock is the same on every visit.
        local above = ScaleConfig:toGameUnits(5e3, "starSystem")
        local denSeed = densePlan and densePlan.marauderDen
        local station = self:spawnStation({ kind = "Den", owner = boss, seed = denSeed or boss.id,
            base = denSeed and { type = "den" }, position = Position(den.x, den.y + above, den.z) })
        if denSeed then dense:roundDen(station) end
        local spread = ScaleConfig:toGameUnits(20e3, "starSystem")
        for i = 1, scaled(plan.pirates, density) do
            local angle = i * 2 * math.pi / plan.pirates
            self:spawnAgent({ kind = "Fighter", owner = boss,
                position = Position(den.x + math.cos(angle) * spread, den.y, den.z + math.sin(angle) * spread) })
            FrameScheduler:checkpoint()
        end
    end
    if dense then dense:buildPlaces() end
    -- Independents start by the stations in turn.
    local index = 0
    for _, independent in ipairs(layout.independents or {}) do
        if #self.stations > 0 then
            index = index + 1
            local station = self.stations[(index - 1) % #self.stations + 1].entity
            self:spawnAgent({ kind = independent.kind, position = self:besideStation(station, 20 + index), seed = independent.seed })
            FrameScheduler:checkpoint()
        end
    end
    self.layoutHulls = nil
    return true
end

-- Fleets ---------------------------------------------------------------------------------------------

-- The kind of ship each kind of work calls for.
local KIND_FOR_WORK = { trade = "Hauler", mining = "Miner", patrol = "Fighter" }
-- The big kinds that take on work too large for a light hold, the largest first (those a faction buys:
-- not `buys = false`). An industry ship mines and refines: its work is a material bid for in bulk whose
-- ore the fields hold (`JobBoardSystem:largestRefineLoad`).
local BIG_FOR_WORK = { trade = { "BulkFreighter", "ContainerShip", "Freighter" }, mining = { "IndustryShip" } }
-- The work whose unfilled value buys ships: fighters come from the defense Fleet project instead.
local DEMAND_WORK = { "trade", "mining" }

---Takes the hull a ship of `kind` is built from (its class's, `HullClasses`) from a shipyard that has
---one built (its asks for that hull on its own market taken back): the faction's leader pays the
---shipyard its asking price and the hull is used up, so lost ships drain the production chain. Nil when
---no shipyard has one, or the leader can't pay for it.
---@param leader Entity
---@param kind string|nil A `ShipKindDefs` key (a solo hull's kind when nil)
---@param most number|nil What the leader spends on it at most
---@return number|nil price
function SpawnerSystem:buyHull(leader, kind, most)
    local Marketplace = EconomySystems.Marketplace
    local hullId = HullClasses:itemOf(kind)
    for _, station in ipairs(self.stations) do
        local yard = station.entity
        if station.kind == "Shipyard" and Registry:hasEntity(yard) then
            for _, order in ipairs(Marketplace:getOrdersOf(yard, yard)) do
                if order:get(Economy.Item):getItem() == hullId then Marketplace:cancelOrder(yard, order) end
            end
            local inventory = yard:get(Economy.Inventory)
            if inventory and InventoryManager:count(inventory, hullId) >= 1 then
                local price = Marketplace:getSuggestedAskPrice(yard, hullId)
                local from, to = AccountManager:accountOf(leader), AccountManager:accountOf(yard)
                if price <= (most or price) and AccountManager:transfer(from, to, price, "ships") then
                    InventoryManager:remove(inventory, hullId, 1)
                    return price
                end
                return nil
            end
        end
    end
    return nil
end

---Whether a shipyard of the system has the hull a ship of `kind` is built from on hand.
---@param kind string|nil A `ShipKindDefs` key (a solo hull's kind when nil)
---@return boolean
function SpawnerSystem:hullInStock(kind)
    local hullId = HullClasses:itemOf(kind)
    for _, station in ipairs(self.stations) do
        if station.kind == "Shipyard" and Registry:hasEntity(station.entity) then
            local inventory = station.entity:get(Economy.Inventory)
            if inventory and InventoryManager:count(inventory, hullId) >= 1 then return true end
        end
    end
    return false
end

---The shipyard station entry of an entity, or nil.
---@param entity Entity
---@return SpawnedStation|nil
function SpawnerSystem:shipyardEntryOf(entity)
    for _, station in ipairs(self.stations) do
        if station.entity == entity and station.kind == "Shipyard" then return station end
    end
    return nil
end

---Whether a shipyard stands in the system: its factions' ships then come from its hulls only.
---@return boolean
function SpawnerSystem:hasShipyard()
    for _, station in ipairs(self.stations) do
        if station.kind == "Shipyard" and Registry:hasEntity(station.entity) then return true end
    end
    return false
end

---The share of its earnings a faction's defense budget is: its history's to begin with, else what its
---stations' lawlessness calls for (`Lawlessness.defenseFor`), as its governor here sees it.
---@param leader Entity
---@return number
function SpawnerSystem:defenseShareOf(leader)
    local entry = self:factionEntryOf(leader)
    local share = entry and entry.defenseShare
        or Lawlessness.defenseFor(LawlessnessSystem:levelAmong(entry and entry.stations or {}))
    return share * require("Modules.Factions.Systems.OfficerSystem"):guardFactor(leader)
end

---Moves a faction's defense budget a step toward what its stations' lawlessness calls for now.
---@param entry SpawnedFaction
function SpawnerSystem:weighDefense(entry)
    local want = Lawlessness.defenseFor(LawlessnessSystem:levelAmong(entry.stations))
    local share = entry.defenseShare or want
    entry.defenseShare = share + (want - share) * LawlessnessConfig.defenseStep
end

---How many fighters a faction keeps: what its defense budget pays for (`defenseShareOf` what its
---leader's account earns an hour over the upkeep of one), and at least one for every
---`unarmedPerFighter` of its unarmed ships; at most `maxFleetPerKind`.
---@param leader Entity
---@param unarmed integer|nil Its unarmed ships
---@return integer
function SpawnerSystem:defenseFleetOf(leader, unarmed)
    local budget = AccountManager:earningRate(leader) * 3600 * self:defenseShareOf(leader)
    local paid = math.floor(budget / self.fighterUpkeepPerHour)
    local escorts = math.ceil((unarmed or 0) / self.unarmedPerFighter)
    return math.min(self.maxFleetPerKind, math.max(paid, escorts))
end

---The ships that patrol for a faction, for so many fighters' worth: a corvette in place of two of every
---`fightersPerCorvette`, as much worth and upkeep.
---@param worth integer In fighters
---@return integer corvettes, integer fighters
function SpawnerSystem:patrolOf(worth)
    local corvettes = math.floor(worth / self.fightersPerCorvette)
    return corvettes, worth - corvettes * (ShipKinds.Corvette.upkeep or 1)
end

---A battle group's defense upkeep, in fighters' (its ships' `upkeep`).
---@param def BattleGroupDefinition
---@return number
local function groupUpkeep(def)
    local upkeep = 0
    for _, ships in ipairs(def.ships) do
        upkeep = upkeep + ships.count * ((ShipKinds[ships.kind] or {}).upkeep or 1)
    end
    return upkeep
end

---The defense upkeep of the largest battle group a faction keeps (`battleGroups`), in fighters'; 0 without one.
---@return number
function SpawnerSystem:battleGroupUpkeep()
    local def = require("Shared.Definitions.BattleGroupDefs")[self.battleGroups[1] or ""]
    return def and groupUpkeep(def) or 0
end

---Keeps a faction leader's standing battle group (one of `battleGroups`) at its naval base while
---its defense budget (`defenseFleetOf`'s, in fighters' upkeep) pays for the group: opens the largest the
---budget pays the whole upkeep of, in place of a lesser one it has; gives it up (its ships free for other
---work) when the budget falls under half of that. Returns the fighters' worth its patrols are: with a group,
---what the rest of the budget pays for; else `fighters`.
---@param leader Entity
---@param fighters integer What the budget keeps without a group
---@param budget number The budget, in fighters' upkeep
---@return integer fighters
---@return BattleGroupDefinition|nil group The one it keeps
function SpawnerSystem:keepBattleGroup(leader, fighters, budget)
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
    local BattleGroups = require("Shared.Definitions.BattleGroupDefs")
    local open = ProjectManager:openOf(leader.id, "BattleGroup")[1]
    local def = open and BattleGroups[ProjectManager:dataOf(open).target.group or ""]
    local upkeep = def and groupUpkeep(def) or 0
    -- A home fleet of the history's is its battle group here, once its ships are.
    local entry = self:factionEntryOf(leader)
    local kept = entry and homeFleets():homeOf(entry)
    local home = kept ~= nil and not kept.awaited
    if home and not open then return fighters end
    if open and (home or budget < upkeep * 0.5) then
        ProjectMethods.disband(open, "cancelled")
        Log.Debug("[Spawner] %s gives its battle group up: its budget keeps %.1f of %.1f", tostring(leader), budget, upkeep)
        return fighters
    end
    local larger = nil
    for _, id in ipairs(self.battleGroups) do
        local other = BattleGroups[id]
        if budget >= groupUpkeep(other) then
            if groupUpkeep(other) > upkeep then larger = other end
            break
        end
    end
    local base = larger and entry and homeFleets():baseOf(entry)
    if larger and base then
        if open then ProjectMethods.disband(open, "cancelled") end
        def, upkeep = larger, groupUpkeep(larger)
        open = ProjectManager:create({ kind = "BattleGroup", ownerId = leader.id,
            takers = require("Shared.Definitions.ProjectDefs").Takers.Own,
            target = { station = base.id, group = def.id } })
        Log.Debug("[Spawner] %s keeps a %s at %s", tostring(leader), def.name, tostring(base))
    end
    if not open then return fighters end
    return math.max(0, fighters - upkeep), def
end

---Keeps the ships a faction patrols with, of so many fighters' worth (`patrolOf`), and those its battle group draws
---from them: a standing Fleet project a kind, each counting all the faction's ships of it.
---@param leader Entity
---@param worth integer In fighters
---@param group BattleGroupDefinition|nil
function SpawnerSystem:keepPatrols(leader, worth, group)
    local corvettes, fighters = self:patrolOf(worth)
    for _, ships in ipairs(group and group.ships or {}) do
        if ships.kind == "Corvette" then corvettes = corvettes + ships.count end
        if ships.kind == "Fighter" then fighters = fighters + ships.count end
    end
    self:keepFleetProject(leader, "Corvette", corvettes)
    self:keepFleetProject(leader, "Fighter", fighters)
end

---Keeps a faction leader's standing Fleet project for a role at `count` ships, opening it when it has
---none and calls for a ship.
---@param leader Entity
---@param role string
---@param count integer
function SpawnerSystem:keepFleetProject(leader, role, count)
    local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
    for _, project in ipairs(ProjectManager:openOf(leader.id, "Fleet")) do
        local data = ProjectManager:dataOf(project)
        if data.target.role == role then
            data.target.count = count
            return
        end
    end
    if count <= 0 then return end
    ProjectManager:create({ kind = "Fleet", ownerId = leader.id, target = { role = role, count = count } })
end

---Each faction's ships by kind, by the faction's id, without its home fleet (the realm pays for that one, wherever
---it is: `CivHomeFleetProcess`).
---@return table<integer, table<string, integer>>
function SpawnerSystem:countFleets()
    local fleets = {}
    for _, ship in ipairs(self.agents) do
        local entity = ship.entity
        local faction = Registry:hasEntity(entity) and not entity:get(Factions.HomeFleet)
            and FactionManager:factionOf(entity)
        if faction then
            local fleet = fleets[faction.id]
            if not fleet then
                fleet = {}
                fleets[faction.id] = fleet
            end
            fleet[ship.kind] = (fleet[ship.kind] or 0) + 1
        end
    end
    return fleets
end

---Buys ships for the factions the spawner made, where there is work for them: for the unfilled work of
---the job board (trade, mining) furthest over its `fleetDemand`, a ship of the kind it calls for, of the
---kinds the faction has fewer than `maxFleetPerKind` of, when it can pay: a hull from the system's
---shipyard at its asking price when one is built (`buyHull`), else a ship from outside at `shipCost`.
---Marauders buy a fighter only out of loot to spare (twice its cost), while there is twice as much prey
---as their raiders are worth in fighters; they don't buy from shipyards. Lost ships are replaced the same
---way. A faction's defense fleet is a standing Fleet project kept at what its defense budget pays for and
---its unarmed ships call for (`defenseFleetOf`, `keepPatrols`), which orders the fighters and corvettes; the
---faction pays their upkeep here.
function SpawnerSystem:upkeepFleets()
    if #self.factions == 0 then return end
    local now = EconomySystems.Marketplace:now()
    if not self.nextFleetAt then self.nextFleetAt = now + self.fleetIntervalS return end
    if now < self.nextFleetAt then return end
    self.nextFleetAt = now + self.fleetIntervalS

    local agentSystem, board = EconomySystems.EconomyAgent, EconomySystems.JobBoard
    local claimed = function(key) return agentSystem:claimed(key) end
    local demand = {}
    for _, work in ipairs(DEMAND_WORK) do demand[work] = board:unfilledValue(work, claimed) end

    local yards, fleets = self:hasShipyard(), self:countFleets()
    for _, entry in ipairs(self.factions) do
        -- A visiting faction (a war front's attacker) keeps no fleet in a system it holds nothing of.
        if entry.visiting then goto continue end
        local fleet = fleets[entry.entity.id] or {}
        local marauders = entry.entity:get(Factions.Faction):getType() == Enums.FactionType.Marauders
        if not marauders then self:paySurplus(entry) end
        local work = nil
        if not marauders then
            -- The armed fleet's upkeep for the interval (each kind's `upkeep` in fighters'), as far as
            -- the treasury holds it.
            local armed = 0
            for kind, count in pairs(fleet) do
                local def = ShipKinds[kind] or {}
                if def.armed then armed = armed + count * (def.upkeep or 1) end
            end
            local upkeep = math.min(armed * self.fighterUpkeepPerHour * self.fleetIntervalS / 3600,
                AccountManager:balanceOf(entry.leader))
            if upkeep >= 1 then AccountManager:withdraw(AccountManager:accountOf(entry.leader), math.floor(upkeep), "defense") end
        end
        if not marauders then
            -- Its defense fleet is a standing Fleet project (doc/script/projects.md), kept at what its
            -- defense budget pays for; the project orders the ships. A budget that pays for a battle
            -- group keeps one too (`keepBattleGroup`), its capital ships' upkeep out of the fighters'.
            local unarmed = 0
            for kind, count in pairs(fleet) do
                if not (ShipKinds[kind] or {}).armed then unarmed = unarmed + count end
            end
            self:weighDefense(entry)
            local budget = AccountManager:earningRate(entry.leader) * 3600 * self:defenseShareOf(entry.leader)
                / self.fighterUpkeepPerHour
            -- A faction at war on a front here keeps its battle group out of its war effort, not its earnings.
            if entry.warFooting then budget = math.max(budget, self:battleGroupUpkeep()) end
            local worth, group = self:keepBattleGroup(entry.leader, self:defenseFleetOf(entry.leader, unarmed), budget)
            self:keepPatrols(entry.leader, worth, group)
        end
        if marauders then
            -- Marauders buy a raider only out of loot to spare, while there is prey for more of them (a corvette
            -- is as many fighters as its upkeep is).
            local raiders = (fleet.Fighter or 0) + (fleet.Corvette or 0) * (ShipKinds.Corvette.upkeep or 1)
            local prey = board:countRaidTargets(entry.entity)
            local balance = AccountManager:balanceOf(entry.leader)
            if prey >= 2 * (raiders + 1) and balance >= 2 * self.shipCost then work = "patrol" end
        else
            -- The work most over its threshold, of a kind the faction has fewer than `maxFleetPerKind` of.
            local best, capped = 1, false
            for _, kindOfWork in ipairs(DEMAND_WORK) do
                local share = demand[kindOfWork] / self.fleetDemand[kindOfWork]
                if share >= 1 and (fleet[KIND_FOR_WORK[kindOfWork]] or 0) >= self.maxFleetPerKind then
                    capped = true
                elseif share >= best then
                    work, best = kindOfWork, share
                end
            end
            if capped and not work then self.fleetStats.capped = self.fleetStats.capped + 1 end
        end
        local kind = work and KIND_FOR_WORK[work]
        -- A big ship in place of a light one, for a faction that runs enough light ones for the work, when
        -- the largest open job fills enough of its hold
        if kind and not marauders and (fleet[kind] or 0) >= self.bigAfterLight and BIG_FOR_WORK[work] then
            local load = work == "mining" and board:largestRefineLoad(claimed) or board:largestTradeLoad(claimed)
            for _, name in ipairs(BIG_FOR_WORK[work]) do
                local def = ShipKinds[name]
                -- A hauler's hold fills on a trade; an industry ship refines many loads of its own ore
                -- into one, so a bid for more than a light hold's worth of the material is its work.
                local need = work == "mining" and ShipKinds.Hauler.capacity or def and def.capacity * self.bigFill
                if def and def.buys ~= false and load >= need
                    and (fleet[name] or 0) < self.maxBigPerKind then
                    kind = name
                    break
                end
            end
        end
        local home = nil
        for _, station in ipairs(entry.stations) do
            if Registry:hasEntity(station) then home = station break end
        end
        local origin = home and self:besideStation(home, #self.agents + 1)
        if not origin and marauders then
            for _, ship in ipairs(self.agents) do
                if Registry:hasEntity(ship.entity) and FactionManager:factionOf(ship.entity) == entry.entity then
                    local p = ship.entity:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
                    origin = Position(p.x, p.y + 0.3, p.z)
                    break
                end
            end
        end
        -- The hull of the kind it would buy is made first; it buys in a later round.
        if kind and origin and not self:designsReady(entry.leader, kind) then goto continue end
        local paid = nil
        local stats = not marauders and kind and origin and self.fleetStats
        local byKind = stats and stats.byKind
        if stats then
            stats.wanted = stats.wanted + 1
            byKind[kind] = byKind[kind] or { wanted = 0, bought = 0 }
            byKind[kind].wanted = byKind[kind].wanted + 1
        end
        -- The big kind, else the light one when its hull can't be had or paid for. A hull of the kind's
        -- class built at the system's shipyard first; with none built (or no shipyard), a light ship from
        -- outside at `shipCost` (times its class's weight): a shipyard starved of the ore its miners bring
        -- would otherwise never see the miners that feed it. A big one comes only from the shipyard, where
        -- the system has one.
        local light = work and KIND_FOR_WORK[work]
        local tried = false
        for _, choice in ipairs(kind ~= light and { kind, light } or { kind }) do
            if choice and origin and (fleet[choice] or 0) < self.maxFleetPerKind
                and self:designsReady(entry.leader, choice) then
                tried = true
                local hulls = HullClasses:weightOf(choice)
                if not marauders and yards and self:hullInStock(choice) then
                    paid = self:buyHull(entry.leader, choice, marauders and math.huge or self:shipMoneyOf(entry.leader))
                elseif not (yards and choice ~= light)
                    and (marauders or self.shipCost * hulls <= self:shipMoneyOf(entry.leader))
                    and AccountManager:withdraw(AccountManager:accountOf(entry.leader), self.shipCost * hulls, "ships") then
                    paid = self.shipCost * hulls
                    if stats and yards then stats.imported = stats.imported + 1 end
                end
            end
            if paid then
                kind = choice
                break
            end
        end
        if stats and tried and not paid then stats.noMoney = stats.noMoney + 1 end
        if stats and paid then
            stats.bought = stats.bought + 1
            byKind[kind] = byKind[kind] or { wanted = 0, bought = 0 }
            byKind[kind].bought = byKind[kind].bought + 1
        end
        if paid then
            local ship = self:spawnAgent({ kind = kind, position = origin, owner = entry.leader })
            Log.Debug("[Spawner] %s bought %s for %d", tostring(entry.entity), tostring(ship), paid)
            if work and demand[work] then demand[work] = demand[work] - self.fleetDemand[work] end
        end
        ::continue::
    end
end

return SpawnerSystem()
