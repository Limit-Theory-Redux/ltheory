local ColonyInfo = require("Modules.Colonies.ColonyInfo")
local Constructs = require("Modules.Constructs.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local Docking = require("Modules.Docking.Components")
local DockingSystem = require("Modules.Docking.Systems.DockingSystem")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerStations = require("Modules.Player.Managers.PlayerStations")
local SpawnerSystem = require("Modules.Spawning.Systems.SpawnerSystem")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local Items = require("Shared.Registries.Items")

-- Design: doc/script/docked-screens.md

--- What the player can know of a station, for the UI: what it is, how its owner stands to them, what it
--- makes and needs, its past, and the ships in its ports. Read off what the game keeps; a fact there is
--- nothing of is nil.
local StationInfo = {}

-- The most goods a list names.
local MOST_GOODS = 3
-- The most goods of its stock the player's own station names.
local MOST_STOCK = 5

-- The words for how a faction stands to the player (`PlayerFaction:stanceOf`).
local STANCES = { own = "Yours", liege = "Your liege", hostile = "Hostile", friendly = "Friendly", neutral = "Neutral" }

---@class StationShip
---@field ship Entity
---@field name string
---@field kind string|nil what it is ("Hauler"), when known
---@field owner string its faction's name, or "Independent"
---@field about string what it is and whose, without what its name says already
---@field own boolean the player's: the one they fly or one of their fleet's
---@field flown boolean the one they fly
---@field phase DockingPhase

---@param station Entity
---@return table|nil definition its kind's `StationEconomyDefs` entry
local function definitionOf(station)
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        if entry.entity.id == station.id then return StationEconomies[entry.kind] end
    end
    return nil
end

---What it is, in a line: its kind when its name doesn't say it, and its kind's own words. Nil when its
---name says it all.
---@param station Entity
---@param name string
---@return string|nil
function StationInfo.describe(station, name)
    local definition = definitionOf(station)
    local parts = {}
    if definition then
        if definition.about then
            parts[1] = definition.about
        elseif not name:lower():find(definition.name:lower(), 1, true) then
            parts[1] = definition.name
        end
    end
    if station:get(Constructs.AsteroidBase) then
        parts[#parts + 1] = #parts > 0 and "built into an asteroid" or "Built into an asteroid"
    end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

---A good's name as it stands in a sentence ("ShipHull,Large" is "large ship hull").
---@param id integer
---@return string
local function goodName(id)
    return (Items:displayName(id):gsub("^(.-), (.*)$", "%2 %1"):lower())
end

---The goods of a flow by name, at most `MOST_GOODS`: the largest `weight` first, then by name.
---@param flow table<integer, integer> item id -> units
---@param weight fun(id: integer, count: integer): number
---@return string|nil
local function goods(flow, weight)
    local list = {}
    for id, count in pairs(flow) do
        list[#list + 1] = { name = goodName(id), weight = weight(id, count) }
    end
    if #list == 0 then return nil end
    table.sort(list, function(a, b)
        if a.weight ~= b.weight then return a.weight > b.weight end
        return a.name < b.name
    end)
    local names = {}
    for i = 1, math.min(MOST_GOODS, #list) do names[i] = list[i].name end
    return table.concat(names, ", ") .. (#list > MOST_GOODS and " and more" or "")
end

---What it makes, the most first, and what it takes in and doesn't make, the shortest of stock first.
---@param station Entity
---@return string|nil makes, string|nil needs
function StationInfo.goods(station)
    local production = station:get(Economy.Production)
    if not production then return nil, nil end
    local inventory, definition = station:get(Economy.Inventory), definitionOf(station)
    local inputs, outputs = production:getFlows()
    local bought = {}
    for id, count in pairs(inputs) do
        if not outputs[id] then bought[id] = count end
    end
    local makes = definition and definition.makes or goods(outputs, function(_, count) return count end)
    return makes, goods(bought, function(id, count)
        return -(inventory and InventoryManager:count(inventory, id) or 0) / math.max(count, 1)
    end)
end

---How its owner stands to the player: the word, which stance it is, and what the player owes its law.
---@param station Entity
---@return string|nil word, string|nil stance
function StationInfo.stance(station)
    local faction = FactionManager:factionOf(station)
    if not faction then return nil, nil end
    local stance = PlayerFaction:stanceOf(faction)
    local word = STANCES[stance]
    local status, row = Reputation:statusAt(faction)
    if status == "fined" then
        word = string.format("%s, fined %d", word, row.fine)
    elseif status == "wanted" or status == "hunted" then
        word = string.format("%s, %s for %d", word, status, math.floor(row.bounty))
    end
    return word, stance
end

---When its owner's faction was founded and by whom, from the history.
---@param station Entity
---@return string|nil
local function ownersPast(station)
    local faction = FactionManager:factionOf(station)
    local history = require("Modules.Strategy.Systems.LiveHistorySystem")
    local model = history:model()
    local id = faction and history.factionOf[faction.id]
    local past = id and model and model.factions[id]
    -- (A history opens in its year 0 with the factions there were: they are older than it knows.)
    if not (past and past.founded) or past.founded <= 0 then return nil end
    local event = past.foundingEvent and model.events[past.foundingEvent]
    local founder = event and event.figures and model.figures[event.figures[1]]
    local text = string.format("founded in year %d", math.floor(past.founded))
    return founder and string.format("%s by %s %s", text, founder.given, founder.family) or text
end

-- What a production line that doesn't run waits for (`ProductionLine.waiting`), in words.
local WAITS = { stocked = "stocked up, nobody buys", starved = "short of goods", blocked = "no room" }

---How the player's own station works: its modules and what each does now, its stock, the largest
---first, and what guards it.
---@param station Entity
---@param add fun(label: string, text: string|nil)
local function ownFacts(station, add)
    local lines = {}
    for _, line in ipairs(station:get(Economy.Production):getLines()) do
        lines[#lines + 1] = string.format("%s%s: %s", line.recipe.name, line.size > 1 and ", size " .. line.size or "",
            line.running and "running" or WAITS[line.waiting] or "starting")
    end
    add("Modules", #lines > 0 and table.concat(lines, "; ") or nil)
    -- In its hold, and in its own offers on its market.
    local stock, inventory = {}, station:get(Economy.Inventory)
    local _, items = station:get(Economy.Production):getFlows()
    for id in pairs(inventory:getInventory()) do items[id] = true end
    for id in pairs(items) do
        local count = InventoryManager:count(inventory, id) + MarketplaceSystem:goodsHeldBy(station, station, id)
        if count > 0 then stock[#stock + 1] = { count = count, name = goodName(id) } end
    end
    table.sort(stock, function(a, b)
        if a.count ~= b.count then return a.count > b.count end
        return a.name < b.name
    end)
    local parts = {}
    for i = 1, math.min(MOST_STOCK, #stock) do parts[i] = string.format("%d %s", stock[i].count, stock[i].name) end
    add("Stock", #parts > 0 and table.concat(parts, ", ") .. (#stock > MOST_STOCK and " and more" or "") or "empty")
    local d = PlayerStations.defence(station)
    local hired = not PlayerStations.hiresGuards(station) and "" or d.setAside > 0
        and string.format(", %d cr set aside for more", math.floor(d.setAside)) or ""
    add("Guards", string.format("%d %s, %d %s, %d %s on patrol%s", d.guns, d.guns == 1 and "gun" or "guns", d.drones,
        d.drones == 1 and "drone" or "drones", d.guards, d.guards == 1 and "ship" or "ships", hired))
end

---The facts of a station, in the order they are told; none left out has something to say. The player's own tells how
---it works, too.
---@param station Entity
---@return { label: string, text: string }[]
function StationInfo.facts(station)
    local facts = {}
    local function add(label, text)
        if text then facts[#facts + 1] = { label = label, text = text } end
    end
    local makes, needs = StationInfo.goods(station)
    add("Makes", makes)
    add("Needs", needs)
    if PlayerStations.isOwn(station) then ownFacts(station, add) end
    local colony = ColonyInfo.of(station)
    if colony then
        add("People", ColonyInfo.people(colony.people))
        add("Settled", colony.founded > 0 and string.format("in year %d", math.floor(colony.founded)) or nil)
    end
    add("Owner", ownersPast(station))
    return facts
end

---What a ship is, as the spawner made it ("Bulk Freighter"); nil for one it didn't.
---@param ship Entity
---@return string|nil
local function kindOf(ship)
    local agent = PeopleManager:commandOf(ship, Economy.EconomyAgent)
    local kind = agent and agent:getKind()
    if not kind then
        for _, entry in ipairs(SpawnerSystem:getAgents()) do
            if entry.entity == ship then kind = entry.kind break end
        end
    end
    return kind and (kind:gsub("(%l)(%u)", "%1 %2"))
end

---The ships that hold its ports, docked or on their way in or out: the player's first, then by name.
---@param station Entity
---@return StationShip[] ships, integer ports how many ports it has
function StationInfo.ships(station)
    local ports = station:get(Docking.DockingPorts)
    if not ports then return {}, 0 end
    local ships = {}
    for _, held in ipairs(DockingSystem:shipsAt(station)) do
        local ship = held.ship
        local faction = FactionManager:factionOf(ship)
        local flown, named = ship == PlayerManager:getShip(), ship:get(NameComponent)
        local kind, own = kindOf(ship), flown or Reputation:isPlayers(ship)
        local name = named and named:getOwnName() or (flown and "Your ship" or kind or "Unknown ship")
        local owner = faction and faction:get(Factions.Faction):getName() or "Independent"
        local about = {}
        if kind and not name:find(kind, 1, true) then about[1] = kind end
        if name ~= "Your ship" then about[#about + 1] = flown and "You fly it" or (own and "Yours" or owner) end
        ships[#ships + 1] = {
            ship = ship, name = name, kind = kind, phase = held.phase, owner = owner, own = own, flown = flown,
            about = table.concat(about, " · "),
        }
    end
    table.sort(ships, function(a, b)
        if a.flown ~= b.flown then return a.flown end
        if a.own ~= b.own then return a.own end
        if a.name ~= b.name then return a.name < b.name end
        return a.ship.id < b.ship.id
    end)
    return ships, #ports:getPorts()
end

return StationInfo
