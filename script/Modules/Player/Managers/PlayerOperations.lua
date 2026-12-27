local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectConditions = require("Modules.Projects.Managers.ProjectConditions")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local ConstructionSites = require("Modules.Construction.Managers.ConstructionSites")
local ConstructionSite = require("Modules.Construction.Components").ConstructionSite
local ConstructionConfig = require("Config.Economy.ConstructionConfig")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ProductionModules = require("Shared.Definitions.ProductionModuleDefs")
local Recipes = require("Shared.Definitions.RecipeDefs")
local PlayerStations = require("Modules.Player.Managers.PlayerStations")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerContracts = require("Modules.Player.Managers.PlayerContracts")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local EntityName = require("Shared.Helpers.EntityName")

-- Design: doc/script/player.md

---@param id integer|nil
---@return string
local function nameOf(id)
    return EntityName.within(id, "?")
end

---@param itemId integer|nil
---@return string
local function itemName(itemId)
    return require("Modules.Player.Managers.PlayerTrade"):itemName(itemId)
end

---@param entity Entity
---@param itemId integer
---@return integer
local function held(entity, itemId)
    local inventory = entity:get(Economy.Inventory)
    return inventory and InventoryManager:count(inventory, itemId) or 0
end

---The player's operations: tasks (project specs the player keeps in a library), operations (named
---chains of tasks, run once or in a loop from a step) and their runs. Running an operation makes each
---step a project of the player's (`PlayerContracts:create`) with its own money in, held in escrow;
---when a step's project is done the next step starts, after the last one the loop starts again from
---its step, and a step that fails or is called off ends the run. The ships a step names are assigned
---to its project while it runs, and freed when it ends. A run keeps copies of the tasks as
---they were when it started, so the library can be edited while it runs. `update` follows the runs.
---@class PlayerOperations
local PlayerOperations = Class("PlayerOperations", function(self)
    self:clear()
end)

---@class PlayerTask
---@field id integer
---@field kind string A `ProjectDefs` id
---@field station integer|nil The station it is about (Supply, Secure, Guard)
---@field item integer|nil The item (Supply)
---@field amount integer How many more the station should hold (Supply), ships to keep (Fleet), or
---minutes of escort (Escort)
---@field role string|nil A ship kind (Build ship, Fleet)
---@field entity integer|nil The ship (Destroy)
---@field stationKind string|nil A `StationEconomyDefs` kind (Build station)
---@field recipe string|nil What the new module runs, a `RecipeDefs` key (Extend station; `station` is the one it extends)
---@field place integer|string|PlayerSpot|nil What it is built by (Build station): a station's or planet's id, or
---"field:" and a field's number (`places`); or the spot it is built at
---@field takers string Who may take its contracts (`ProjectDefs.Takers`)
---@field budget integer Money in: what a run of it holds in escrow, out of the player's account
---@field giveUpS number|nil It fails this long after it starts; nil never
---@field ships integer[] The player's ships assigned to its project while it runs (`PlayerFleet:assign`)
---@field runIf string|nil "notDone": its step is skipped when its done condition already holds as its turn comes

---@class PlayerSpot A free spot in a system, chosen on the map
---@field system integer|nil The galaxy's id of the system
---@field at Position

---@class PlayerOperation
---@field id integer
---@field code string Its short code, "OP-0001"
---@field steps integer[] Its tasks' ids, in order
---@field loop boolean After the last step, it starts again from `loopFrom`
---@field loopFrom integer
---@field loopCycles integer|nil How many rounds the loop makes; nil or 0 for ever
---@field flow table<integer, PlayerStepFlow> A step's own next, by step number (none: the one below it)
---@field run PlayerRun|nil The run going on
---@field econ PlayerEcon|nil Its money: funds put in at the start, the float kept, income rules, money waiting
---@field draft boolean|nil A chain still being put together: it can't run until it is formed (`form`)

---@class PlayerEcon
---@field funds integer Set aside from the player's account into the pool when a run starts
---@field float integer What the pool keeps before a round's net profit is shared out
---@field rules { to: string|integer, pct: integer }[] Shares of a round's net profit: "me" or an operation's id
---@field reserve integer Money other operations sent while it wasn't running: its next run's pool starts with it

---@class PlayerPool
---@field balance number Set aside for the run now
---@field put number Put in from the player's account
---@field got number Sent by other operations (and transfers in)
---@field earned number What the run's ships earned while working on its steps
---@field costs number What its steps paid out of their escrow
---@field paid number Given back to the player (income rules, transfers out to the player)
---@field routed number Sent on to other operations and transfers out
---@field lastNet number|nil The latest round's net profit

---@class PlayerStepFlow
---@field next integer|string The step to go on with (a number), or "stop"
---@field cycles integer|nil For a step that goes back: how many times it does; nil or 0 for ever

---@class PlayerRun
---@field id integer
---@field operation PlayerOperation
---@field name string The operation's name when the run started
---@field steps PlayerTask[] Copies of the operation's tasks as they were when the run started
---@field loop boolean
---@field loopFrom integer
---@field step integer The step running now
---@field round integer How many times it has come round (1: the first time)
---@field flow table<integer, PlayerStepFlow> The operation's step flow as it was when the run started
---@field loopCycles integer|nil
---@field backs table<integer, integer> How many times each step has gone back, for its cycles
---@field pool PlayerPool Its money, set aside out of the player's account (an earmark: the credits stay there)
---@field project Entity|nil The step's project
---@field founding boolean|nil Its step's station is being founded: the project is on its way
---@field away { system: integer, drawn: number|nil, stopped: boolean|nil }|nil Its step's project is kept with a system the player left (`leave`)
---@field projects table<integer, integer> Each of its projects' step, by project id
---@field status string "running", "done", "failed" or "stopped"
---@field startedAt number Economy seconds
---@field log { time: number, text: string }[] What happened, the oldest first

-- The kinds a task can be, in the order they are offered (`unavailable`: why a kind can't run for the
-- player in the code yet; `built`: `ConstructionSites` founds it and says what it costs).
PlayerOperations.Kinds = {
    { id = "Supply", name = "Supply", group = "industry" },
    { id = "BuildStation", name = "Build station", group = "industry", built = true },
    { id = "ExpandStation", name = "Extend station", group = "industry", built = true },
    { id = "BuildShip", name = "Build ship", group = "industry" },
    { id = "Fleet", name = "Fleet", group = "industry" },
    { id = "Secure", name = "Secure", group = "security" },
    { id = "Guard", name = "Guard", group = "security" },
    { id = "Escort", name = "Escort", group = "security" },
    { id = "Destroy", name = "Destroy", group = "security" },
}

-- How the kinds' methods work, for the task editor.
PlayerOperations.MethodText = {
    Haul = "A haul contract on the job board: a fee a unit delivered to the station's bid, out of the money in, up to a fifth of the item's start price.",
    OrderAtShipyard = "Buy a hull at a shipyard out of the money in.",
    SupplyParts = "When no hull is to be had soon: supply the shipyard's parts for one.",
    BuildEach = "One Build ship at a time while short of the count.",
    BuildWithDrones = "Haul contracts bring the goods made here, the rest comes from outside; your drones nearby build, or a hired ship does.",
    HireSecurity = "A patrol contract while the station is threatened, paid by threat out of the money in.",
    HireGuards = "Guards at the station, 50 a job, topped up from your account while no Secure project covers it.",
    HireEscort = "An escort contract: escorts fly with your ship for the time asked, paid out of the money in.",
    Bounty = "A bounty: the money in goes to whoever hit the target last before it was destroyed.",
    OwnFighters = "Your own armed ships take the patrol while the station is threatened, paid out of the money in.",
    Produce = "A station of yours makes it from its inputs.",
    Mine = "Miners of yours mine it, where it is mined, and bring it in.",
    Steal = "Raiders take it off others' haulers: only for owners whose character allows it.",
    Scout = "A scout flies the region until it has been seen.",
}

-- Give-up choices: seconds (nil: never) and their names.
PlayerOperations.GiveUp = {
    { nil, "Never" }, { 1800, "After 30 min" }, { 7200, "After 2 h" }, { 86400, "After a day" },
}

-- What a Secure task asks for: calm below this threat for this long (as the factions' own).
local SECURE_LEVEL, SECURE_CALM_S = 1, 30
-- How many ended runs are kept for listings.
local KEEP_RUNS = 20
-- How many log lines a run keeps.
local KEEP_LOG = 40

---Forgets every task, operation and run (a new player).
function PlayerOperations:clear()
    ---@type PlayerTask[]
    self.tasks = {}
    ---@type PlayerOperation[]
    self.operations = {}
    ---@type PlayerRun[] The runs, the oldest first: those going on and the latest ended ones
    self.runList = {}
    self.nextId = 1
    self.nextCode = 1
    ---@type integer|nil The player the library is of
    self.of = nil
    ---@type boolean Whether the example operation was offered to this player (`seed`)
    self.seeded = false
end

---Keeps the library on the current player: a new player starts with an empty one.
---@return Entity|nil player
function PlayerOperations:player()
    local player = PlayerManager:getPlayer()
    local id = player and player.id or nil
    if id ~= self.of then
        self:clear()
        self.of = id
    end
    return player
end

---@return integer
function PlayerOperations:newId()
    local id = self.nextId
    self.nextId = id + 1
    return id
end

---@param id string
---@return table|nil
function PlayerOperations:kindInfo(id)
    for _, kind in ipairs(self.Kinds) do
        if kind.id == id then return kind end
    end
    return nil
end

------------------------------------------------------------------------------
-- What there is to choose from

---The stations with a market, by name.
---@return Entity[]
function PlayerOperations:stations()
    local list = {}
    for station in Registry:view(Economy.Marketplace) do list[#list + 1] = station end
    table.sort(list, function(a, b) return nameOf(a.id) < nameOf(b.id) end)
    return list
end

---The items a station bids for (what deliveries to it can sell), by name.
---@param stationId integer|nil
---@return integer[]
function PlayerOperations:itemsWanted(stationId)
    local station = Registry:alive(stationId)
    local market = station and station:get(Economy.Marketplace)
    local seen, list = {}, {}
    for _, order in ipairs(market and market:getBids() or {}) do
        if Registry:hasEntity(order) then
            local itemId = order:get(Economy.Item):getItem()
            if not seen[itemId] then seen[itemId], list[#list + 1] = true, itemId end
        end
    end
    table.sort(list, function(a, b) return itemName(a) < itemName(b) end)
    return list
end

---The ships hostile to the player (marauders, and the enemies of the realm they serve), by name: what a bounty can
---be put on.
---@return Entity[]
function PlayerOperations:hostileShips()
    local list = {}
    for _, agent in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        local ship = agent.entity
        if Registry:hasEntity(ship)
            and FactionManager:isHostile(FactionManager:served(), FactionManager:factionOf(ship)) then
            list[#list + 1] = ship
        end
    end
    table.sort(list, function(a, b) return nameOf(a.id) < nameOf(b.id) end)
    return list
end

---The ship kinds a Build ship or Fleet task can ask for, by name: not the big working ships (`big`), nor a
---kind that isn't bought yet.
---@return string[]
function PlayerOperations:roles()
    local list = {}
    for id, def in pairs(ShipKinds) do
        if not def.big and def.buys ~= false then list[#list + 1] = id end
    end
    table.sort(list)
    return list
end

---Why no one here sells the player a ship of a kind, or nil when they can order one (`ShipTrust`).
---@param role string|nil
---@return string|nil reason, string|nil level The standing it takes
function PlayerOperations:roleBarred(role)
    if not role then return nil, nil end
    local ShipTrust = require("Modules.Factions.Managers.ShipTrust")
    local level, seller = ShipTrust.shortHere(PlayerManager:getPlayer(), role)
    if not level then return nil, nil end
    return ShipTrust.reason(level, seller), level
end

-- A task's `place` for a field: this and its number in `SpawnerSystem.fields`.
local FIELD = "field:"

---The galaxy's id of the system the player is in, or nil without a galaxy.
---@return integer|nil
local function systemHere()
    local game = require("Modules.Player.Managers.FarAssets").game
    return game and game.galaxySystem
end

---Whether a task's `place` is a spot chosen on the map.
---@param place integer|string|PlayerSpot|nil
---@return boolean
local function isSpot(place)
    return rawtype(place) == "table"
end

---What a place reads as, as far as the player knows it; nil for one they don't, or that is gone.
---@param place integer|string|PlayerSpot|nil A task's `place`
---@return string|nil
local function placeName(place)
    if isSpot(place) then
        if place.system ~= systemHere() then return "a spot in another system" end
        local planet = ConstructionSites.planetAt(place.at)
        local name = planet and placeName(planet.id)
        return name and "a spot by " .. name or "a spot in open space"
    end
    if rawtype(place) == "string" then
        local number = tonumber(place:sub(#FIELD + 1))
        local field = require("Modules.Spawning.Systems.SpawnerSystem").fields[number]
        if not field or not require("Modules.Discovery.Managers.Knowledge"):knows("field", number, "Located") then
            return nil
        end
        return string.format("%s field", field.item and itemName(field.item) or "Ore")
    end
    local entity = place and Registry:alive(place)
    return entity and require("Modules.Discovery.Managers.DiscoveryThings").shownName(entity, nameOf(place)) or nil
end

---What a station can be built by, as far as the player knows it: the stations, the planets and the ore and
---gas fields, each by name.
---@return { [1]: integer|string, [2]: string }[] places A task's `place` and its name
function PlayerOperations:places()
    local list = {}
    local function add(place)
        local name = placeName(place)
        if name then list[#list + 1] = { place, name } end
    end
    local spawner = require("Modules.Spawning.Systems.SpawnerSystem")
    for _, station in ipairs(spawner:getStations()) do add(station.entity.id) end
    for planet in Registry:view(require("Modules.CelestialObjects.Components").Planet) do add(planet.id) end
    for i in ipairs(spawner.fields) do add(FIELD .. i) end
    table.sort(list, function(a, b)
        if a[2] ~= b[2] then return a[2] < b[2] end
        return tostring(a[1]) < tostring(b[1])
    end)
    return list
end

---The places a task can choose from, by name: `places`, and first the spot it is built at, when it has one.
---@param task PlayerTask
---@param known { [1]: integer|string, [2]: string }[]|nil `places`' list, when it is at hand
---@return { [1]: integer|string|PlayerSpot, [2]: string }[]
function PlayerOperations:placesFor(task, known)
    known = known or self:places()
    if not isSpot(task.place) then return known end
    local list = { { task.place, placeName(task.place) } }
    for _, place in ipairs(known) do list[#list + 1] = place end
    return list
end

---Where a task's station is built, for `ConstructionSites`: `beside` a place, or at the `position` of a spot; nil
---when that is gone, in another system or not chosen.
---@param task PlayerTask
---@return { beside: ConstructionPlace|nil, position: Position|nil }|nil
function PlayerOperations:placeOf(task)
    local place, beside = task.place, nil
    if isSpot(place) then
        return place.system == systemHere() and { position = place.at } or nil
    elseif rawtype(place) == "string" then
        beside = require("Modules.Spawning.Systems.SpawnerSystem").fields[tonumber(place:sub(#FIELD + 1))]
    else
        beside = place and Registry:alive(place)
    end
    return beside and { beside = beside } or nil
end

---What a building task would cost now, and what keeps it from starting; nil while its target is incomplete.
---@param task PlayerTask
---@return ConstructionQuote|nil
function PlayerOperations:quoteOf(task)
    local player, place = PlayerManager:getPlayer(), self:placeOf(task)
    if task.kind == "ExpandStation" then
        local station, recipe = Registry:alive(task.station), Recipes[task.recipe or ""]
        if not player or not recipe or not PlayerStations.isOwn(station) then return nil end
        local quote = ConstructionSites.quote({ owner = player, station = station,
            module = ProductionModules.forRecipe(recipe) })
        local _, full = ConstructionSites.lineFor(station, recipe)
        quote.why = full or quote.why
        return quote
    end
    if not player or not place or not task.stationKind then return nil end
    return ConstructionSites.quote({ owner = player, kind = task.stationKind, beside = place.beside,
        position = place.position })
end

-- What keeps a building from starting (a quote's `why`), in words.
local HINDRANCE = {
    ["building already"] = "You are building already: one building at a time in a system.",
    ["no room"] = "There is no clear place there.",
    gone = "The place is gone.",
    full = "The station has no room for another module.",
    failed = "The site could not be set up.",
}

---@param why string|nil
---@param quote ConstructionQuote|nil
---@return string|nil
local function hindranceText(why, quote)
    if not why then return nil end
    if why == "permission" then
        return string.format("%s lets you build in its space once your standing with it is %s.",
            quote and quote.holder and nameOf(quote.holder.id) or "The realm there", ConstructionConfig.permit.level)
    elseif why == "funds" then
        return quote and string.format("It takes %d credits in all: you don't have that much.", quote.total)
            or "You don't have the credits it takes."
    end
    return HINDRANCE[why] or why
end

------------------------------------------------------------------------------
-- Tasks

---Makes a task of a kind, its target filled in with the first choices there are, and adds it to the
---library.
---@param kind string|nil Supply by default
---@return PlayerTask
function PlayerOperations:newTask(kind)
    self:player()
    local task = { id = self:newId(), kind = kind or "Supply", amount = 50, takers = ProjectDefs.Takers.Anyone,
        budget = 1000, giveUpS = nil, ships = {} }
    self:fillTarget(task)
    self.tasks[#self.tasks + 1] = task
    return task
end

---Gives a task the first choices its kind has for whatever of its target is missing.
---@param task PlayerTask
function PlayerOperations:fillTarget(task)
    if task.kind == "Supply" or task.kind == "Secure" or task.kind == "Guard" then
        if not Registry:alive(task.station) then
            -- A station that wants something, for a Supply task.
            for _, station in ipairs(self:stations()) do
                if task.kind ~= "Supply" or #self:itemsWanted(station.id) > 0 then
                    task.station = station.id
                    break
                end
            end
        end
        if task.kind == "Supply" then
            local wanted = self:itemsWanted(task.station)
            local found = false
            for _, itemId in ipairs(wanted) do found = found or itemId == task.item end
            if not found then task.item = wanted[1] end
        end
    elseif task.kind == "Destroy" then
        if not Registry:alive(task.entity) then
            local ships = self:hostileShips()
            task.entity = ships[1] and ships[1].id or nil
        end
    elseif task.kind == "BuildStation" then
        task.stationKind = task.stationKind or "Outpost"
        if not self:placeOf(task) and not isSpot(task.place) then
            local first = self:places()[1]
            task.place = first and first[1] or nil
        end
    elseif task.kind == "ExpandStation" then
        local station = Registry:alive(task.station)
        if not PlayerStations.isOwn(station) then station = PlayerStations.here()[1] end
        task.station = station and station.id or nil
        local options = station and ConstructionSites.extensions(station) or {}
        local fits = false
        for _, option in ipairs(options) do fits = fits or option.recipe == task.recipe end
        if not fits then task.recipe = options[1] and options[1].recipe or nil end
    elseif task.kind == "BuildShip" or task.kind == "Fleet" then
        task.role = task.role or "Fighter"
        if task.kind == "Fleet" and task.amount < 1 then task.amount = 1 end
    elseif task.kind == "Escort" then
        task.amount = math.max(1, math.min(task.amount, 120))
    end
end

---A task's name: what it is for, in a few words.
---@param task PlayerTask
---@return string
function PlayerOperations:taskName(task)
    local kind = task.kind
    if kind == "Supply" then
        return string.format("Supply %d %s to %s", task.amount, task.item and itemName(task.item) or "?", nameOf(task.station))
    elseif kind == "Secure" then
        return "Secure " .. nameOf(task.station)
    elseif kind == "Guard" then
        return "Guard " .. nameOf(task.station)
    elseif kind == "Destroy" then
        return "Bounty on " .. (task.entity and nameOf(task.entity) or "?")
    elseif kind == "BuildStation" then
        return string.format("Build %s at %s", task.stationKind and StationEconomies[task.stationKind].name or "?",
            placeName(task.place) or "?")
    elseif kind == "ExpandStation" then
        return string.format("Extend %s: %s", nameOf(task.station), task.recipe and Recipes[task.recipe].name or "?")
    elseif kind == "BuildShip" then
        return "Buy a " .. (task.role or "ship")
    elseif kind == "Fleet" then
        return string.format("Keep %d %s", task.amount, task.role or "ships")
    elseif kind == "Escort" then
        return string.format("Escort your ship for %d min", task.amount)
    end
    return kind
end

---When a task is done, in words.
---@param task PlayerTask
---@return string
function PlayerOperations:doneText(task)
    local kind = task.kind
    if kind == "Supply" then
        return string.format("%s holds %d more %s than when the step started", nameOf(task.station), task.amount,
            task.item and itemName(task.item) or "?")
    elseif kind == "Secure" then
        return string.format("%s stays calm for %d s", nameOf(task.station), SECURE_CALM_S)
    elseif kind == "Destroy" then
        return "The target is destroyed"
    elseif kind == "Guard" or kind == "Fleet" then
        return "Never by itself: it keeps going until stopped"
    elseif kind == "BuildStation" then
        return "The station works"
    elseif kind == "ExpandStation" then
        return "The module works"
    elseif kind == "BuildShip" then
        return "The ship is built"
    elseif kind == "Escort" then
        return string.format("%d minutes after the step starts", task.amount)
    end
    return ""
end

---The project spec a task makes when a run starts it, its target worked out now (a Supply task's
---quantity is the station's stock now and the amount more).
---@param task PlayerTask
---@return table
function PlayerOperations:specOf(task)
    local target = {}
    if task.kind == "Supply" then
        local station = Registry:alive(task.station)
        target = { station = task.station, item = task.item,
            quantity = (station and task.item and held(station, task.item) or 0) + task.amount }
    elseif task.kind == "Secure" then
        target = { station = task.station, level = SECURE_LEVEL, calmS = SECURE_CALM_S }
    elseif task.kind == "Guard" then
        target = { station = task.station }
    elseif task.kind == "Destroy" then
        target = { entity = task.entity }
    elseif task.kind == "BuildShip" then
        target = { role = task.role }
    elseif task.kind == "Fleet" then
        target = { role = task.role, count = task.amount }
    end
    local now = MarketplaceSystem:now()
    if task.kind == "Escort" then
        -- The same spec as `escortMe`: it fails when the ship is lost.
        local spec = PlayerContracts:escortSpec(task.amount * 60, task.budget, task.takers,
            task.giveUpS and now + task.giveUpS or nil)
        if spec then return spec end
        target = { untilTime = now + task.amount * 60 }
    end
    return { kind = task.kind, target = target, budget = task.budget, takers = task.takers,
        failIf = task.giveUpS and { "After", time = now + task.giveUpS } or nil }
end

-- A condition's fields that name an entity, and those kept for its own bookkeeping (not shown).
local ENTITY_FIELDS = { station = true, entity = true, ward = true, owner = true }
local HIDDEN_FIELDS = { calmSince = true, target = true }

---A project condition in the project manager's terms, readable: its predicate and fields, entities
---and items by name, numbers rounded (`ProjectConditions`).
---@param condition table|nil
---@return string
function PlayerOperations:describeCondition(condition)
    if not condition then return "(none: standing, or ended by its method)" end
    local name = condition[1]
    if name == "Not" then return "Not " .. self:describeCondition(condition[2]) end
    if name == "All" or name == "Any" then
        local parts = {}
        for i = 2, #condition do parts[#parts + 1] = self:describeCondition(condition[i]) end
        return table.concat(parts, name == "All" and " and " or " or ")
    end
    local parts = {}
    for k, v in pairs(condition) do
        if k ~= 1 and not HIDDEN_FIELDS[k] then
            local text
            if ENTITY_FIELDS[k] then
                text = EntityName.of(v, "?")
            elseif k == "item" then
                text = itemName(v)
            elseif type(v) == "number" then
                text = string.format("%d", math.floor(v + 0.5))
            else
                text = tostring(v)
            end
            parts[#parts + 1] = tostring(k) .. "=" .. text
        end
    end
    table.sort(parts)
    return tostring(name) .. "(" .. table.concat(parts, ", ") .. ")"
end

---The condition a task's project would be done by, as the project manager writes it.
---@param task PlayerTask
---@return string
function PlayerOperations:conditionText(task)
    local def = ProjectDefs.get(task.kind)
    return self:describeCondition(def and def.done(self:specOf(task).target))
end

---Why a task can't start now, or nil when it can.
---@param task PlayerTask
---@return string|nil
function PlayerOperations:problem(task)
    local kind = self:kindInfo(task.kind)
    if kind and kind.unavailable then return kind.unavailable end
    if task.kind == "Supply" or task.kind == "Secure" or task.kind == "Guard" then
        if not Registry:alive(task.station) then return "Choose a station." end
    end
    if task.kind == "Supply" then
        if not task.item then return "The station buys nothing a delivery could sell to it." end
        local wanted = false
        for _, itemId in ipairs(self:itemsWanted(task.station)) do wanted = wanted or itemId == task.item end
        if not wanted then return "The station doesn't buy it now: no one can deliver." end
        if task.amount < 1 then return "Ask for at least one." end
    end
    if kind and kind.built then
        local quote = self:quoteOf(task)
        if not quote then
            if task.kind == "ExpandStation" then
                if #PlayerStations.here() == 0 then return "You have no station in this system." end
                local station = Registry:alive(task.station)
                -- `fillTarget` leaves no recipe only where there is none to choose.
                if PlayerStations.isOwn(station) and not task.recipe then return HINDRANCE.full end
            end
            if task.kind == "BuildStation" and isSpot(task.place) then
                return "Its spot is in another system: go there, or choose a place here."
            end
            return "Choose what to build and where."
        end
        return hindranceText(quote.why, quote)
    end
    if task.kind == "Destroy" and not Registry:alive(task.entity) then return "Choose a target that is still there." end
    if task.kind == "BuildShip" or task.kind == "Fleet" then
        local barred = self:roleBarred(task.role)
        if barred then return barred end
    end
    if task.budget <= 0 and task.kind ~= "Guard" then return "Put money in: its contract pays out of it." end
    if task.budget > PlayerManager:credits() then return "You don't have that much money to put in." end
    return nil
end

---The operations whose steps use a task.
---@param task PlayerTask
---@return PlayerOperation[]
function PlayerOperations:usersOf(task)
    local list = {}
    for _, op in ipairs(self.operations) do
        for _, id in ipairs(op.steps) do
            if id == task.id then
                list[#list + 1] = op
                break
            end
        end
    end
    return list
end

---Whether a task is a step of an operation that is running.
---@param task PlayerTask
---@return boolean
function PlayerOperations:taskActive(task)
    for _, op in ipairs(self:usersOf(task)) do
        if op.run then return true end
    end
    return false
end

---The operation with the id, or nil.
---@param id string|integer|nil
---@return PlayerOperation|nil
function PlayerOperations:operation(id)
    for _, op in ipairs(self.operations) do
        if op.id == id then return op end
    end
    return nil
end

---@param id integer
---@return PlayerTask|nil
function PlayerOperations:task(id)
    for _, task in ipairs(self.tasks) do
        if task.id == id then return task end
    end
    return nil
end

---A copy of a task's fields (its ships' list too).
---@param task PlayerTask
---@return PlayerTask
function PlayerOperations:copyOf(task)
    local copy = {}
    for k, v in pairs(task) do copy[k] = v end
    copy.ships = {}
    for i, id in ipairs(task.ships or {}) do copy.ships[i] = id end
    return copy
end

---Assigns a ship of the player's to a task's project while it runs, or takes it off.
---@param task PlayerTask
---@param ship Entity
function PlayerOperations:toggleShip(task, ship)
    task.ships = task.ships or {}
    for i, id in ipairs(task.ships) do
        if id == ship.id then
            table.remove(task.ships, i)
            return
        end
    end
    task.ships[#task.ships + 1] = ship.id
end

---Whether a task names the ship.
---@param task PlayerTask
---@param ship Entity
---@return boolean
function PlayerOperations:hasShip(task, ship)
    for _, id in ipairs(task.ships or {}) do
        if id == ship.id then return true end
    end
    return false
end

---A copy of a task, added to the library.
---@param task PlayerTask
---@return PlayerTask
function PlayerOperations:copyTask(task)
    local copy = self:copyOf(task)
    copy.id = self:newId()
    self.tasks[#self.tasks + 1] = copy
    return copy
end

---Takes a task out of the library, when no operation uses it.
---@param task PlayerTask
---@return boolean
function PlayerOperations:deleteTask(task)
    if #self:usersOf(task) > 0 then return false end
    for i, t in ipairs(self.tasks) do
        if t == task then
            table.remove(self.tasks, i)
            return true
        end
    end
    return false
end

------------------------------------------------------------------------------
-- Operations

---Makes an operation (with a task to start from, when given) and adds it to the library.
---@param task PlayerTask|nil
---@return PlayerOperation
function PlayerOperations:newOperation(task)
    self:player()
    local op = { id = self:newId(), code = string.format("OP-%04d", self.nextCode), steps = {}, loop = false, loopFrom = 1, flow = {} }
    self.nextCode = self.nextCode + 1
    if task then op.steps[1] = task.id end
    self.operations[#self.operations + 1] = op
    return op
end

---An operation's name: its first step's, with how many more follow.
---@param op PlayerOperation
---@return string
function PlayerOperations:operationName(op)
    local first = op.steps[1] and self:task(op.steps[1])
    if not first then return "Empty operation" end
    local name = self:taskName(first)
    if #op.steps > 1 then name = string.format("%s, then %d more", name, #op.steps - 1) end
    return name
end

---A copy of an operation (not running), added to the library.
---@param op PlayerOperation
---@return PlayerOperation
function PlayerOperations:copyOperation(op)
    local copy = self:newOperation()
    for i, id in ipairs(op.steps) do copy.steps[i] = id end
    copy.loop, copy.loopFrom, copy.loopCycles = op.loop, op.loopFrom, op.loopCycles
    for i, f in pairs(op.flow or {}) do copy.flow[i] = { next = f.next, cycles = f.cycles } end
    return copy
end

---Takes an operation out of the library, when it isn't running.
---@param op PlayerOperation
---@return boolean
function PlayerOperations:deleteOperation(op)
    if op.run then return false end
    for i, o in ipairs(self.operations) do
        if o == op then
            table.remove(self.operations, i)
            return true
        end
    end
    return false
end

---Why an operation can't start now, or nil when it can.
---@param op PlayerOperation
---@return string|nil
function PlayerOperations:operationProblem(op)
    if op.run then return "It is running." end
    if op.draft then return "Form the project first." end
    if #op.steps == 0 then return "Add a step." end
    local first = self:task(op.steps[1])
    local problem = first and self:problem(first)
    if problem then return "Step 1: " .. problem end
    return nil
end

------------------------------------------------------------------------------
-- An operation's steps and their flow (BFett: a THEN for each step, loops that come round a set number
-- of times). Change steps through these, so each step's own next keeps pointing at the same step.

---A step's own next: the step it goes on with ("stop" ends the run) and, going back, how many times.
---Nil when it goes on with the one below it (after the last, the operation's loop).
---@param op PlayerOperation|PlayerRun
---@param i integer
---@return PlayerStepFlow|nil
function PlayerOperations:flowOf(op, i)
    return op.flow and op.flow[i] or nil
end

---Sets a step's own next (nil: the one below it) and, for a step going back, its cycles.
---@param op PlayerOperation
---@param i integer
---@param nextStep integer|string|nil
---@param cycles integer|nil
function PlayerOperations:setNext(op, i, nextStep, cycles)
    op.flow = op.flow or {}
    if nextStep == nil or nextStep == i + 1 then op.flow[i] = nil return end
    op.flow[i] = { next = nextStep, cycles = (type(nextStep) == "number" and nextStep <= i) and cycles or nil }
end

---Renumbers the flow after steps moved: `map[old] = new` (nil: the step is gone).
---@param op PlayerOperation
---@param map table<integer, integer|nil>
local function renumber(op, map)
    local flow = {}
    for i, f in pairs(op.flow or {}) do
        local at = map[i]
        if at then
            local target = f.next
            if type(target) == "number" then target = map[target] end
            if target ~= nil then flow[at] = { next = target, cycles = f.cycles } end
        end
    end
    op.flow = flow
    if op.loopFrom and map[op.loopFrom] then op.loopFrom = map[op.loopFrom] end
    op.loopFrom = math.max(1, math.min(op.loopFrom or 1, math.max(1, #op.steps)))
end

---Puts a task in as step `at` (at the end when nil).
---@param op PlayerOperation
---@param taskId integer
---@param at integer|nil
---@return integer at
function PlayerOperations:insertStep(op, taskId, at)
    local n = #op.steps
    at = math.max(1, math.min(at or n + 1, n + 1))
    local map = {}
    for i = 1, n do map[i] = i >= at and i + 1 or i end
    table.insert(op.steps, at, taskId)
    renumber(op, map)
    return at
end

---Takes steps out (their numbers, any order).
---@param op PlayerOperation
---@param numbers integer[]
function PlayerOperations:removeSteps(op, numbers)
    local gone = {}
    for _, i in ipairs(numbers) do gone[i] = true end
    local map, kept = {}, {}
    for i, id in ipairs(op.steps) do
        if not gone[i] then
            kept[#kept + 1] = id
            map[i] = #kept
        end
    end
    op.steps = kept
    renumber(op, map)
end

---Swaps two steps.
---@param op PlayerOperation
---@param a integer
---@param b integer
function PlayerOperations:swapSteps(op, a, b)
    op.steps[a], op.steps[b] = op.steps[b], op.steps[a]
    local map = {}
    for i = 1, #op.steps do map[i] = i end
    map[a], map[b] = b, a
    renumber(op, map)
end

---Where a run goes after step `i` is done (or skipped): the step's own next, else the one below it,
---else the loop. A step going back counts its cycles: when they are made, it goes on below instead.
---Returns the step, or nil to end the run; and whether it came round (went back).
---@param run PlayerRun
---@param i integer
---@return integer|nil, boolean
function PlayerOperations:nextStep(run, i)
    local n, f = #run.steps, run.flow and run.flow[i]
    local target, cycles
    if f then
        target, cycles = f.next, f.cycles
    elseif i < n then
        target = i + 1
    elseif run.loop then
        target, cycles = run.loopFrom, run.loopCycles
    else
        target = "stop"
    end
    if target == "stop" or type(target) ~= "number" or target > n then return nil, false end
    if target > i then return target, false end
    run.backs[i] = (run.backs[i] or 0) + 1
    if cycles and cycles > 0 and run.backs[i] >= cycles then
        run.backs[i] = 0
        if i < n then return i + 1, false end
        return nil, false
    end
    return target, true
end

---Whether a task's step would be done as it stands: its kind's done condition, judged now.
---@param task PlayerTask
---@return boolean
function PlayerOperations:alreadyDone(task)
    if self:problem(task) then return false end
    local def = ProjectDefs.get(task.kind)
    local spec = self:specOf(task)
    local condition = def and def.done and spec.target and def.done(spec.target)
    return condition ~= nil and ProjectConditions.holds(condition)
end

---Adds a line to a run's log.
---@param run PlayerRun
---@param text string
local function note(run, text)
    run.log[#run.log + 1] = { time = MarketplaceSystem:now(), text = text }
    if #run.log > KEEP_LOG then table.remove(run.log, 1) end
end

---Starts a new chain to put together in the builder: an operation that is a draft until `form`.
---@return PlayerOperation
function PlayerOperations:newDraft()
    local op = self:newOperation()
    op.draft = true
    return op
end

---Forms a project from a chain: a draft becomes an operation of the library; a formed operation
---gives a copy of itself. Returns the formed one, or nil for a chain without steps.
---@param op PlayerOperation
---@return PlayerOperation|nil
function PlayerOperations:form(op)
    if #op.steps == 0 then return nil end
    if op.draft then
        op.draft = nil
        return op
    end
    return self:copyOperation(op)
end

---The player's ships an operation's steps name, by id, in the order first named.
---@param op PlayerOperation
---@return integer[]
function PlayerOperations:shipsOf(op)
    local seen, list = {}, {}
    for _, id in ipairs(op.steps) do
        local task = self:task(id)
        for _, shipId in ipairs(task and task.ships or {}) do
            if not seen[shipId] then seen[shipId], list[#list + 1] = true, shipId end
        end
    end
    return list
end

---The run one of the player's ships works for now (through the project it is assigned to), or nil.
---@param ship Entity
---@return PlayerRun|nil
function PlayerOperations:runOfShip(ship)
    local projectId = PlayerFleet:assignedTo(ship)
    if not projectId then return nil end
    for _, run in ipairs(self.runList) do
        if run.status == "running" and run.projects[projectId] then return run end
    end
    return nil
end

---Assigns one of the player's ships to an operation: every step names it (the running run's copies
---too, so it joins the step running now), and the operation starts when it isn't running. Returns the
---run, or nil when it can't start (`operationProblem`).
---@param op PlayerOperation
---@param ship Entity
---@return PlayerRun|nil
function PlayerOperations:assignOperation(op, ship)
    local function name(task)
        if task and not self:hasShip(task, ship) then self:toggleShip(task, ship) end
    end
    for _, id in ipairs(op.steps) do name(self:task(id)) end
    if op.run then
        for _, task in ipairs(op.run.steps) do name(task) end
        self:assignShips(op.run)
        note(op.run, "A ship of yours joined")
        return op.run
    end
    return self:start(op)
end

---Takes one of the player's ships off an operation: no step names it any more (nor the running run's
---copies), and it leaves the step's project it works for. The run goes on.
---@param op PlayerOperation
---@param ship Entity
function PlayerOperations:unassignShip(op, ship)
    local function drop(task)
        if task and self:hasShip(task, ship) then self:toggleShip(task, ship) end
    end
    for _, id in ipairs(op.steps) do drop(self:task(id)) end
    local run = op.run
    if run then
        for _, task in ipairs(run.steps) do drop(task) end
        if run.project and PlayerFleet:assignedTo(ship) == run.project.id then PlayerFleet:assign(ship, nil) end
        note(run, "A ship of yours left")
    end
end

------------------------------------------------------------------------------
-- Runs


---Starts the run's current step: its project, funded from the player's account. False (the run
---failed) when the step can't start.
---@param run PlayerRun
---@return boolean
function PlayerOperations:startStep(run)
    -- Steps that run only when not done yet, and are: skipped, at most once round the whole chain.
    for _ = 1, #run.steps do
        local task = run.steps[run.step]
        if not (task and task.runIf == "notDone" and self:alreadyDone(task)) then break end
        note(run, string.format("Step %d skipped: %s is done already", run.step, self:taskName(task)))
        local nextStep, cameRound = self:nextStep(run, run.step)
        if not nextStep then
            self:closeRound(run)
            note(run, "Finished")
            self:endRun(run, "done")
            return false
        end
        if cameRound then
            self:closeRound(run)
            run.round = run.round + 1
        end
        run.step = nextStep
    end
    local task = run.steps[run.step]
    local problem = self:problem(task)
    local info = self:kindInfo(task.kind)
    if not problem and task.kind == "ExpandStation" then
        local site, why = ConstructionSites.expand({ station = Registry:alive(task.station), recipe = Recipes[task.recipe],
            owner = PlayerManager:getPlayer() })
        if site then
            self:follow(run, Registry:alive(site:get(ConstructionSite).projectId))
            return true
        end
        problem = hindranceText(why)
    elseif not problem and info and info.built then
        self:foundStep(run, task)
        return true
    end
    local project = not problem and PlayerContracts:create(self:specOf(task))
    if not project then
        note(run, string.format("Step %d can't start: %s", run.step, problem or "the project wasn't made"))
        self:endRun(run, "failed")
        return false
    end
    self:follow(run, project)
    return true
end

---Founds what the run's step builds (`ConstructionSites`), which takes some frames, then follows its project. A run
---stopped meanwhile gives the site up.
---@param run PlayerRun
---@param task PlayerTask
function PlayerOperations:foundStep(run, task)
    run.founding, run.project = true, nil
    note(run, string.format("Step %d: setting up the site", run.step))
    FrameScheduler:spawn("player's building", function()
        local followed, place = false, self:placeOf(task)
        local site, why = nil, "gone"
        if place then
            site, why = ConstructionSites.found({ owner = PlayerManager:getPlayer(), kind = task.stationKind,
                beside = place.beside, position = place.position, founded = function(_, project)
                    run.founding = nil
                    followed = run.status == "running"
                    if followed then self:follow(run, project) end
                end })
        end
        run.founding = nil
        if followed then return end
        if site then
            ConstructionSites.abandon(site)
        elseif run.status == "running" then
            note(run, string.format("Step %d can't start: %s", run.step, hindranceText(why)))
            self:endRun(run, "failed")
        end
    end)
end

---Follows a project as the run's step: its escrow out of the pool, the step's ships assigned to it.
---@param run PlayerRun
---@param project Entity
function PlayerOperations:follow(run, project)
    local task = run.steps[run.step]
    run.project = project
    run.projects[project.id] = run.step
    local data = ProjectManager:dataOf(project)
    self:drawEscrow(run, project, data)
    note(run, string.format("Step %d: %s, %d in escrow", run.step, self:taskName(task), data and data.escrow or 0))
    local assigned = self:assignShips(run)
    if assigned > 0 then note(run, string.format("%d of your ships assigned", assigned)) end
end

---The player leaves a system: a run whose step builds there waits until they are back. The building is kept with the
---system (`FarAssets`) and goes on without them.
---@param systemId integer
function PlayerOperations:leave(systemId)
    for _, run in ipairs(self.runList) do
        local data = run.status == "running" and run.project and ProjectManager:dataOf(run.project)
        local info = data and data:isOpen() and self:kindInfo(data.kind)
        if info and info.built then
            local drawn = run.pool and run.pool.drawn
            run.away = { system = systemId, drawn = drawn and drawn[run.project.id] }
            if drawn then drawn[run.project.id] = nil end
            run.project = nil
            note(run, "You left the system: the building goes on without you")
        end
    end
end

-- The most projects a notice names.
local NAMED = 5

---The projects kept with a building that goes on without the player (`ConstructionSites.packUp`), by id: a
---site's own and those under it.
---@return table<integer, boolean>
local function keptProjects()
    local kept = {}
    local function keep(id)
        local data = ProjectManager:dataOf(Registry:alive(id))
        if not data then return end
        kept[id] = true
        for _, child in ipairs(data.children) do keep(child) end
    end
    for _, site in Registry:view(ConstructionSite) do
        if site.kept then keep(site.projectId) end
    end
    return kept
end

---The player leaves a system, what stays of theirs written down (`FarAssets:leave`): their other open
---projects end with it, what each still holds going back to them, and the runs that followed them stop. A
---notice names the projects and what came back.
---@return integer count The projects called off
function PlayerOperations:callOffLeftBehind()
    local player = self:player()
    if not player then return 0 end
    local kept, names, before = keptProjects(), {}, PlayerManager:credits()
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        local parent = data.parentId and ProjectManager:dataOf(Registry:alive(data.parentId))
        -- One under another of theirs ends with that one.
        local under = parent and parent:isOpen() and parent.ownerId == player.id
        if data.ownerId == player.id and data:isOpen() and not kept[project.id] and not under then
            local run = self:runOf(project)
            if run and run.project ~= project then run = nil end
            if run then
                self:collectIncome(run)
                self:freeShips(run)
            end
            local had = PlayerManager:credits()
            local name = self:projectName(data)
            PlayerContracts:cancel(project)
            local back = PlayerManager:credits() - had
            names[#names + 1] = back > 0 and string.format("%s (%d)", name, back) or name
            if run then
                self:settleEscrow(run, project, data)
                note(run, string.format("Called off, you left the system: %s", name))
                self:endRun(run, "stopped")
            end
        end
    end
    local count = #names
    if count > NAMED then
        names[NAMED + 1] = string.format("and %d more", count - NAMED)
        for i = #names, NAMED + 2, -1 do names[i] = nil end
    end
    if count > 0 then
        local paid = PlayerManager:credits() - before
        require("Modules.Player.Managers.PlayerFaction"):notify("leftBehind", "LEFT BEHIND",
            paid > 0 and string.format("%d credits paid back", paid) or "Projects called off",
            "Called off as you left: " .. table.concat(names, ", "))
    end
    return count
end

---The player is back in a system: the run that builds there follows its project again (they have one building under
---way there at most).
---@param systemId integer
function PlayerOperations:enter(systemId)
    local player = self:player()
    if not player then return end
    for _, run in ipairs(self.runList) do
        local away = run.away
        if away and away.system == systemId then
            run.away = nil
            for _, info in ipairs(self.Kinds) do
                run.project = run.project or (info.built and ProjectManager:openOf(player.id, info.id)[1]) or nil
            end
            local project = run.project
            if project then
                run.projects[project.id] = run.step
                if run.pool then run.pool.drawn[project.id] = away.drawn end
                note(run, "You are back at the building")
                if away.stopped then
                    PlayerContracts:cancel(project)
                    self:settleEscrow(run, project, ProjectManager:dataOf(project))
                end
            end
        end
    end
end

---Assigns the ships the run's step names to its project (`PlayerFleet:assign`), those not yet: a ship
---just bought has its captain a moment later, and a ship the player gave another project meanwhile
---is left to it.
---@param run PlayerRun
---@return integer assigned How many were assigned now
function PlayerOperations:assignShips(run)
    local task, assigned = run.steps[run.step], 0
    for _, id in ipairs(task and task.ships or {}) do
        local ship = Registry:alive(id)
        local now = ship and PlayerFleet:assignedTo(ship)
        if ship and now == nil and PlayerFleet:assign(ship, run.project) then assigned = assigned + 1 end
    end
    return assigned
end

---Frees the ships the run's step assigned to its project.
---@param run PlayerRun
function PlayerOperations:freeShips(run)
    local task = run.steps[run.step]
    for _, id in ipairs(task and task.ships or {}) do
        local ship = Registry:alive(id)
        local now = ship and PlayerFleet:assignedTo(ship)
        -- Not a ship the player has since given another open project.
        if ship and run.project and (now == nil or now == run.project.id) then PlayerFleet:assign(ship, nil) end
    end
end

---@param run PlayerRun
---@param status string
function PlayerOperations:endRun(run, status)
    local pool = run.pool
    if pool and pool.balance > 0 then
        note(run, string.format("Its pool, %d, is yours again", math.floor(pool.balance)))
        pool.paid, pool.balance = pool.paid + pool.balance, 0
    end
    run.status = status
    if run.operation.run == run then run.operation.run = nil end
end

---Starts an operation: a run with copies of its tasks, its first step's project made now. Nil when
---it can't start (`operationProblem`).
---@param op PlayerOperation
---@return PlayerRun|nil
function PlayerOperations:start(op)
    if not self:player() or self:operationProblem(op) then return nil end
    local steps = {}
    for i, id in ipairs(op.steps) do
        steps[i] = self:copyOf(self:task(id))
    end
    local flow = {}
    for i, f in pairs(op.flow or {}) do flow[i] = { next = f.next, cycles = f.cycles } end
    local run = { id = self:newId(), operation = op, name = self:operationName(op), steps = steps, loop = op.loop,
        loopFrom = math.max(1, math.min(op.loopFrom, #steps)), loopCycles = op.loopCycles, flow = flow, backs = {},
        step = 1, round = 1, projects = {}, status = "running", startedAt = MarketplaceSystem:now(), log = {} }
    self:openPool(op, run)
    op.run = run
    self.runList[#self.runList + 1] = run
    note(run, string.format("Started; its pool holds %d", math.floor(run.pool.balance)))
    self:startStep(run)
    -- Keep the latest ended runs only, and those stopped from afar until their building is given up (`enter`).
    while #self.runList > KEEP_RUNS do
        local oldest = nil
        for i, r in ipairs(self.runList) do
            if r.status ~= "running" and not r.away then oldest = i break end
        end
        if not oldest then break end
        table.remove(self.runList, oldest)
    end
    return run
end

---Stops a run: its step's project is called off (its escrow comes back).
---@param run PlayerRun
function PlayerOperations:stop(run)
    if run.status ~= "running" then return end
    self:freeShips(run)
    if run.project then PlayerContracts:cancel(run.project) end
    -- A building in a system the player left is given up when they are back.
    if run.away then run.away.stopped = true end
    note(run, "Stopped")
    self:endRun(run, "stopped")
end

---The runs, the oldest first.
---@return PlayerRun[]
function PlayerOperations:runs()
    self:player()
    return self.runList
end

---The run a project of the player's belongs to, and its step there.
---@param project Entity
---@return PlayerRun|nil run, integer|nil step
function PlayerOperations:runOf(project)
    for _, run in ipairs(self.runList) do
        local step = run.projects[project.id]
        if step then return run, step end
    end
    return nil, nil
end

---Follows the runs: a step whose project is done starts the next one (or the loop's), a step that
---failed or was called off ends its run.
function PlayerOperations:update()
    if not self:player() then return end
    for _, run in ipairs(self.runList) do
        -- A loop adds a project each round: forget those the project manager has forgotten.
        for projectId in pairs(run.projects) do
            if not Registry:alive(projectId) then run.projects[projectId] = nil end
        end
        local waits = run.founding or run.away
        local data = run.status == "running" and run.project and ProjectManager:dataOf(run.project)
        if data and data:isOpen() then
            self:assignShips(run)
            self:collectIncome(run)
        end
        if run.status == "running" and not waits and (not data or not data:isOpen()) then
            local status = data and data.status or "cancelled"
            local task = run.steps[run.step]
            self:collectIncome(run)
            self:freeShips(run)
            if data then self:settleEscrow(run, run.project, data) end
            if status == "done" then
                note(run, string.format("Done: %s (paid out %d)", self:taskName(task), data.spent))
                local nextStep, cameRound = self:nextStep(run, run.step)
                if not nextStep then
                    self:closeRound(run)
                    note(run, "Finished")
                    self:endRun(run, "done")
                else
                    if cameRound then
                        self:closeRound(run)
                        run.round = run.round + 1
                        note(run, string.format("Round %d, from step %d", run.round, nextStep))
                    end
                    run.step = nextStep
                    self:startStep(run)
                end
            elseif status == "failed" then
                note(run, string.format("Gave up: %s", self:taskName(task)))
                self:endRun(run, "failed")
            else
                note(run, string.format("Called off: %s", self:taskName(task)))
                self:endRun(run, "stopped")
            end
        end
    end
end

------------------------------------------------------------------------------
-- Projects, for listings

---A project's name, from its kind and target, for any owner's project.
---@param data ProjectComponent
---@return string
function PlayerOperations:projectName(data)
    local t, kind = data.target, data.kind
    if kind == "Supply" then
        return string.format("Supply %s to %s", itemName(t.item), nameOf(t.station))
    elseif kind == "Secure" then
        local threats = require("Modules.Factions.Systems.ThreatSystem")
        if t.spot then return string.format("Secure hotspot %d", threats.numberOf(t.spot)) end
        return "Secure " .. nameOf(t.station)
    elseif kind == "Guard" then
        return "Guard " .. nameOf(t.station)
    elseif kind == "Destroy" then
        return "Bounty on " .. nameOf(t.entity)
    elseif kind == "BuildStation" then
        return "Build " .. nameOf(t.station):gsub(" %(under construction%)$", "")
    elseif kind == "ExpandStation" then
        return "Extend " .. nameOf(t.station)
    elseif kind == "MendGate" then
        return "Build the gate to " .. require("Modules.Player.Managers.FarAssets"):systemName(t.toward)
    elseif kind == "HireShip" then
        return "Hire a ship for " .. nameOf(t.station):gsub(" %(under construction%)$", "")
    elseif kind == "BuildShip" then
        return "Buy a " .. tostring(t.role)
    elseif kind == "Fleet" then
        return string.format("Keep %d %s", t.count or 0, tostring(t.role))
    elseif kind == "Escort" then
        return "Escort " .. nameOf(t.ward)
    elseif kind == "Commission" then
        local player = PlayerManager:getPlayer()
        return player and player.id == t.person and "Your commission" or "Commission of " .. nameOf(t.person)
    end
    return kind
end

---Who a project is for: "You" for the player's, the owner's faction for a faction's leader, else the
---owner's name.
---@param data ProjectComponent
---@return string
function PlayerOperations:ownerName(data)
    local player = PlayerManager:getPlayer()
    if player and data.ownerId == player.id then return "You" end
    local owner = Registry:alive(data.ownerId)
    local faction = owner and FactionManager:factionOf(owner)
    if faction and faction ~= owner then
        local Factions = require("Modules.Factions.Components")
        local f = faction:get(Factions.Faction)
        if f then return f:getName() end
    end
    return nameOf(data.ownerId)
end

---How far a project is: a short text and, where it has one, a fraction done. A Supply step of the
---player's counts what came in since it started; anyone else's, the station's stock against its
---target.
---@param data ProjectComponent
---@param project Entity|nil
---@return string text, number|nil fraction
function PlayerOperations:progress(data, project)
    local t = data.target
    if data.kind == "Supply" then
        local station = Registry:alive(t.station)
        local have = station and held(station, t.item) or 0
        local want = t.quantity or 0
        local run, step = nil, nil
        if project then run, step = self:runOf(project) end
        local task = run and run.steps[step]
        if task and task.kind == "Supply" then
            local came = math.max(0, have - (want - task.amount))
            return string.format("%d of %d in", math.min(came, task.amount), task.amount), math.min(1, came / task.amount)
        end
        return string.format("%d of %d", have, want), want > 0 and math.min(1, have / want) or nil
    elseif data.kind == "Secure" then
        local threats = require("Modules.Factions.Systems.ThreatSystem")
        local danger
        if t.spot then
            local spot = threats:getHotspot(t.spot)
            danger = spot and spot.danger or 0
        else
            local station = Registry:alive(t.station)
            danger = station and threats:threatOf(station) or 0
        end
        local calm = data.condition and data.condition.calmSince
        if danger < (t.level or 1) and calm then
            local forS = t.calmS or 0
            local fraction = forS > 0 and math.min(1, (MarketplaceSystem:now() - calm) / forS) or 1
            return string.format("calm, danger %.1f", danger), fraction
        end
        return string.format("danger %.1f, calm below %s", danger, tostring(t.level or 1)), nil
    elseif data.kind == "Destroy" then
        return Registry:alive(t.entity) and "target still out there" or "target gone", nil
    elseif data.kind == "BuildStation" or data.kind == "ExpandStation" then
        local share = t.built and 1 or ConstructionSites.shareOf(data)
        return data.note or "", share
    elseif data.kind == "MendGate" then
        return data.note or "", t.built and 1 or t.share
    end
    return data.note or "", nil
end

---Whether a project wants the player's eye: it failed, or it is open with nothing left to pay its
---contract with, or still finding a way after a while.
---@param data ProjectComponent
---@return boolean
function PlayerOperations:needsAttention(data)
    if data.status == "failed" then return true end
    if not data:isOpen() then return false end
    local def = ProjectDefs.get(data.kind)
    if data.contract and data.escrow <= 0 and not (def and def.standing) then return true end
    return data.status == "planning" and MarketplaceSystem:now() - (data.createdAt or 0) > 10
end

---The contract a project has on the job board, in words, or nil.
---@param data ProjectComponent
---@return string|nil
function PlayerOperations:contractText(data)
    local c = data.contract
    if not c then return nil end
    if c.kind == "haul" then
        return string.format("Haul: %d a unit for %s delivered to %s", c.fee or 0, itemName(c.item), nameOf(c.station))
    elseif c.kind == "patrol" then
        return string.format("Patrol at %s: %d a ship, %d slots", nameOf(c.station), c.payout or 0, c.slots or 0)
    elseif c.kind == "sweep" then
        local number = require("Modules.Factions.Systems.ThreatSystem").numberOf(c.spot)
        return string.format("%s at hotspot %d: %d a ship", c.defense and "Defense" or "Sweep", number, c.payout or 0)
    elseif c.kind == "escort" then
        return string.format("Escort %s: %d", nameOf(c.ward), c.payout or 0)
    elseif c.kind == "rescue" then
        return string.format("Rescue of %s: %d", nameOf(c.ward), c.payout or 0)
    elseif c.kind == "bounty" then
        return string.format("Bounty on %s: %d", nameOf(c.entity), c.payout or 0)
    end
    return c.kind
end

---What a Supply task's money in pays a unit, at most (the haul fee's cap), for the editor.
---@param task PlayerTask
---@return integer
function PlayerOperations:haulFeeFor(task)
    if not task.item or task.amount < 1 then return 0 end
    local cap = ProjectMethods.feeCap(task.item, task.station)
    return math.floor(math.min(cap, task.budget / task.amount))
end

---Gives a new player an example to start from, once: a Supply task for a station that wants
---something, and an operation with it (not running). It waits until some station bids for an item.
function PlayerOperations:seed()
    if not self:player() or self.seeded then return end
    local wanted = false
    for _, station in ipairs(self:stations()) do
        if #self:itemsWanted(station.id) > 0 then
            wanted = true
            break
        end
    end
    if not wanted then return end
    self.seeded = true
    if #self.tasks > 0 or #self.operations > 0 then return end
    local task = self:newTask("Supply")
    if task.station and task.item then self:newOperation(task) end
end

------------------------------------------------------------------------------
-- Money (BFett, on the economy mock): each run has a pool, set aside out of the player's account when
-- it starts (the operation's funds, and what other operations sent it meanwhile). A step's escrow is
-- drawn from the pool first; what the step didn't spend comes back to it. What the run's ships earn
-- while they work on its steps counts as its income. Each round (and at the end) its net profit, income
-- less costs, is shared out by the operation's income rules, above the float it keeps: to the player,
-- or into another operation's pool (or its reserve, when it isn't running). When the run ends, what is
-- left is the player's again.
--
-- A pool is an earmark: the credits stay in the player's account, as do escrow refunds and the ships'
-- earnings, so no money is made or lost; the pools say what is set aside for what.

---An operation's money settings (made the first time they are asked for).
---@param op PlayerOperation
---@return PlayerEcon
function PlayerOperations:econOf(op)
    op.econ = op.econ or { funds = 0, float = 0, rules = {}, reserve = 0 }
    return op.econ
end

---What the pools of running operations and the operations' reserves set aside, all told.
---@return number
function PlayerOperations:setAside()
    local total = 0
    for _, run in ipairs(self.runList) do
        if run.status == "running" and run.pool then total = total + run.pool.balance end
    end
    for _, op in ipairs(self.operations) do total = total + (op.econ and op.econ.reserve or 0) end
    return total
end

---The player's credits not set aside in a pool or a reserve.
---@return number
function PlayerOperations:freeCredits()
    return math.max(0, PlayerManager:credits() - self:setAside())
end

---Opens a run's pool: the operation's funds (as far as the free credits go) and its reserve.
---@param op PlayerOperation
---@param run PlayerRun
function PlayerOperations:openPool(op, run)
    local econ = self:econOf(op)
    local put = math.max(0, math.min(econ.funds or 0, math.floor(self:freeCredits())))
    run.pool = { balance = put + econ.reserve, put = put, got = econ.reserve, earned = 0, costs = 0, paid = 0, routed = 0,
        roundIn = 0, roundCost = 0, lastNet = nil, drawn = {}, seen = {} }
    econ.reserve = 0
end

---A step's escrow comes out of the player's account; as far as the pool holds, it is the pool's money.
---@param run PlayerRun
---@param project Entity
---@param data ProjectComponent|nil
function PlayerOperations:drawEscrow(run, project, data)
    local pool = run.pool
    if not pool or not data then return end
    local drawn = math.min(pool.balance, data.escrow or 0)
    pool.balance, pool.drawn[project.id] = pool.balance - drawn, drawn
end

---A step ended: what it spent is the run's cost; what the pool put in and wasn't spent comes back to it.
---@param run PlayerRun
---@param project Entity
---@param data ProjectComponent
function PlayerOperations:settleEscrow(run, project, data)
    local pool = run.pool
    if not pool or pool.drawn[project.id] == nil then return end
    local drawn, spent = pool.drawn[project.id], data.spent or 0
    pool.drawn[project.id] = nil
    pool.balance = pool.balance + math.max(0, drawn - spent)
    pool.costs, pool.roundCost = pool.costs + spent, pool.roundCost + spent
end

---Counts what the run's ships earned since last looked at, while working on its step, as its income.
---@param run PlayerRun
function PlayerOperations:collectIncome(run)
    local pool, task = run.pool, run.steps[run.step]
    if not pool or not task or not run.project then return end
    local named = {}
    for _, id in ipairs(task.ships or {}) do named[id] = true end
    for _, row in ipairs(PlayerFleet:ships()) do
        local id = row.ship.id
        if named[id] and row.projectId == run.project.id then
            local seen = pool.seen[id]
            if seen and row.earned > seen then
                local income = row.earned - seen
                pool.balance, pool.earned, pool.roundIn = pool.balance + income, pool.earned + income, pool.roundIn + income
            end
            pool.seen[id] = row.earned
        else
            pool.seen[id] = nil
        end
    end
end

---Moves `amount` from a pool to where a rule or a transfer sends it: "me" (the player), a running
---operation's pool, or an operation's reserve.
---@param self PlayerOperations
---@param amount number
---@param to string|PlayerOperation
local function send(self, amount, to)
    if to == "me" then return end
    if to.run and to.run.status == "running" and to.run.pool then
        to.run.pool.balance, to.run.pool.got = to.run.pool.balance + amount, to.run.pool.got + amount
    else
        local econ = self:econOf(to)
        econ.reserve = econ.reserve + amount
    end
end


---Closes a round: its net profit (income less costs) shared out by the income rules, above the float.
---@param run PlayerRun
function PlayerOperations:closeRound(run)
    local pool, econ = run.pool, self:econOf(run.operation)
    if not pool then return end
    local net = math.floor(pool.roundIn - pool.roundCost)
    pool.lastNet, pool.roundIn, pool.roundCost = net, 0, 0
    if net <= 0 or #econ.rules == 0 then return end
    local pot = math.max(0, math.min(net, math.floor(pool.balance - (econ.float or 0))))
    local sent = {}
    for _, rule in ipairs(econ.rules) do
        local amount = math.floor(pot * math.min(rule.pct, 100) / 100)
        local to = rule.to == "me" and "me" or self:operation(rule.to)
        if amount > 0 and amount <= pool.balance and to then
            pool.balance = pool.balance - amount
            if to == "me" then
                pool.paid = pool.paid + amount
                sent[#sent + 1] = string.format("%d to you", amount)
            else
                pool.routed = pool.routed + amount
                send(self, amount, to)
                sent[#sent + 1] = string.format("%d to %s", amount, to.code)
            end
        end
    end
    if #sent > 0 then note(run, string.format("Round %d: net profit %d; %s", run.round, net, table.concat(sent, ", "))) end
end

---An operation of the library that does one thing at a station and no more, made when there is none: what a button
---on the station's own page opens.
---@param kind string A `Kinds` id whose tasks name a `station`
---@param station Entity
---@return PlayerOperation op, PlayerTask task
function PlayerOperations:operationAt(kind, station)
    self:player()
    for _, op in ipairs(self.operations) do
        local task = #op.steps == 1 and self:task(op.steps[1])
        if task and task.kind == kind and task.station == station.id then return op, task end
    end
    local task = self:newTask(kind)
    task.station = station.id
    self:fillTarget(task)
    return self:newOperation(task), task
end

---An operation that builds a station of a kind at a free spot of this system, chosen on the map, and no more. One
---that isn't running and has a spot so near that only one of the two stations could stand there is taken, moved to
---this spot; without one it is made.
---@param stationKind string A `StationEconomyDefs` kind
---@param at Position
---@return PlayerOperation op, PlayerTask task
function PlayerOperations:buildAt(stationKind, at)
    self:player()
    local spot = { system = systemHere(), at = Position(at.x, at.y, at.z) }
    local near = ScaleConfig:toGameUnits(ConstructionConfig.clearM, "starSystem")
    for _, op in ipairs(self.operations) do
        local task = #op.steps == 1 and not op.run and not op.draft and self:task(op.steps[1])
        local place = task and task.kind == "BuildStation" and task.stationKind == stationKind and task.place
        if isSpot(place) and place.system == spot.system and place.at:distance(spot.at) < near then
            task.place = spot
            return op, task
        end
    end
    local task = self:newTask("BuildStation")
    task.stationKind, task.place = stationKind, spot
    return self:newOperation(task), task
end

---Moves money set aside: from the player's free credits ("me") or a running operation's pool, to the
---player, a running operation's pool, or an operation that isn't running (its reserve). Returns what
---moved: no more than the source holds.
---@param from string|PlayerOperation "me" or an operation (its run's pool)
---@param to string|PlayerOperation "me" or an operation
---@param amount number
---@return number moved
function PlayerOperations:transfer(from, to, amount)
    if from == to then return 0 end
    local fromPool = from ~= "me" and from.run and from.run.status == "running" and from.run.pool or nil
    if from ~= "me" and not fromPool then return 0 end
    local available = fromPool and fromPool.balance or self:freeCredits()
    amount = math.floor(math.max(0, math.min(amount, available)))
    if amount <= 0 then return 0 end
    if fromPool then
        fromPool.balance = fromPool.balance - amount
        if to == "me" then fromPool.paid = fromPool.paid + amount else fromPool.routed = fromPool.routed + amount end
        note(from.run, string.format("%d moved to %s", amount, to == "me" and "you" or to.code))
    end
    if to ~= "me" then
        if from == "me" and to.run and to.run.status == "running" and to.run.pool then
            to.run.pool.balance, to.run.pool.put = to.run.pool.balance + amount, to.run.pool.put + amount
        else
            send(self, amount, to)
        end
    end
    return amount
end

return PlayerOperations()
