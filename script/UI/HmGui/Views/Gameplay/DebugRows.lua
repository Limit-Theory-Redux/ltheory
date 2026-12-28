local DevTools         = require("Shared.Tools.DevTools")
local DevSpawner       = require("Shared.Tools.DevSpawner")
local DevThings        = require("Shared.Tools.DevThings")
local DevCheats        = require("Shared.Tools.DevCheats")
local DevRealms        = require("Shared.Tools.DevRealms")
local DevWorld         = require("Shared.Tools.DevWorld")
local DevBuild         = require("Shared.Tools.DevBuild")
local DevEvents        = require("Shared.Tools.DevEvents")
local DevOrders        = require("Shared.Tools.DevOrders")
local DevSwitches      = require("Shared.Tools.DevSwitches")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local StandingDefs     = require("Shared.Definitions.StandingDefs")
local HullClasses      = require("Shared.Economy.HullClasses")
local Items            = require("Shared.Registries.Items")
local Celestial        = require("Modules.CelestialObjects.Components")
require("Shared.Definitions.ItemDefs") -- (the goods, in the registry before they are listed)

-- The rows of the Debug screen's tabs (`Views/Gameplay/Debug`).
-- What a row does is in `Shared/Tools/Dev*`.

---@class DebugRows
---@field travel MenuRow[]
---@field ships MenuRow[]
---@field things MenuRow[]
---@field build MenuRow[]
---@field events MenuRow[]
---@field me MenuRow[]
---@field world MenuRow[]
---@field display MenuRow[]
---@field files MenuRow[]
---@field said string|nil What was done last, or why it wasn't; nil: what `DevSpawner` says
local DebugRows = { said = nil }

---Runs `action` and goes back to the game, unless it could not be done: it returned false, and why, which is shown.
---@param action fun(): any, string|nil
---@return fun()
local function andPlay(action)
    return function()
        local done, why = action()
        if done ~= false then return LimitTheoryRedux:closePauseMenu() end
        if why then DebugRows.said = why:sub(1, 1):upper() .. why:sub(2) end
    end
end

---Runs what `DevSpawner` makes; its own report is shown.
---@param action fun(): any
---@return fun(): any
local function making(action)
    return function()
        DebugRows.said = nil
        return action()
    end
end

---Runs `action` and shows what it says.
---@param action fun(): string
---@return fun()
local function saying(action)
    return function() DebugRows.said = action() end
end

---Runs `action`, shows what it says and goes back to the game, unless it could not be done.
---@param action fun(): boolean, string
---@return fun()
local function sayAndPlay(action)
    return function()
        local done, says = action()
        DebugRows.said = says
        if done then LimitTheoryRedux:closePauseMenu() end
    end
end

---A switch that shows what it is set to.
---@param label string
---@param get fun(): boolean
---@param set fun(on: boolean)
---@param help string|fun(): string
---@param enabled (fun(): boolean)|nil
---@return MenuRow
local function switch(label, get, set, help, enabled)
    return { kind = "toggle", label = label, get = get, set = set, help = help, enabled = enabled }
end

---@param label string
---@param title string
---@param run fun()
---@param help string|fun(): string
---@param enabled (fun(): boolean)|nil
---@return MenuRow
local function button(label, title, run, help, enabled)
    return { kind = "button", label = label, title = title, run = run, help = help, enabled = enabled }
end

---@param label string
---@return MenuRow
local function section(label)
    return { kind = "section", label = label }
end

---A choice that keeps what is picked in `state[key]`, an index.
---@param label string
---@param state table
---@param key string
---@param options string[]|fun(): string[]
---@param help string|fun(): string
---@return MenuRow
local function choice(label, state, key, options, help)
    return { kind = "choice", label = label, options = options, help = help,
        get = function() return state[key] end, set = function(index) state[key] = index end }
end

---@param list any[]
---@param words fun(value: any): string
---@return string[]
local function named(list, words)
    local names = {}
    for i, value in ipairs(list) do names[i] = words(value) end
    return names
end

------------------------------------------------------------------------------
-- Travel

local jump = { list = 1, system = 1, wanted = 1 }
---@type { name: string, systems: { id: integer, name: string }[], names: string[] }[]
local systemLists, systemListNames = {}, {}

---@return boolean
local function hasSystems() return #systemLists > 0 end

---Goes to what `find` returns and back to the game; without one the menu says `none`.
---@param find fun(): Entity|nil
---@param none string
---@param go (fun(self: DevTools, entity: Entity): boolean, string|nil)|nil How: `DevTools.teleportTo` when nil
---@return fun()
local function goTo(find, none, go)
    return andPlay(function()
        local entity = find()
        if not entity then return false, none end
        return (go or DevTools.teleportTo)(DevTools, entity)
    end)
end

---@param component table
---@param none string
---@return fun()
local function toNearest(component, none)
    return goTo(function() return DevTools:nearest(component) end, none)
end

---@return Entity|nil
local function nextGate() return (DevTools:nextGate()) end

local NO_GATE = "There is no gate here that can be crossed"

DebugRows.travel = {
    section("Teleport"),
    button("Nearest station", "Go there", toNearest(require("Modules.Economy.Components").Marketplace,
        "There is no station here"), "Puts the ship next to the nearest station, at rest."),
    button("Nearest planet", "Go there", toNearest(Celestial.Planet, "There is no planet here"),
        "Puts the ship next to the nearest planet, at rest."),
    button("Nearest asteroid", "Go there", toNearest(Celestial.Asteroid, "There is no asteroid near you"),
        "Puts the ship next to the nearest asteroid, at rest."),
    button("Next gate", "Go there", goTo(nextGate, NO_GATE, DevTools.teleportToGate),
        "Puts the ship in front of a gate's mouth, facing it."),
    button("My target", "Go there", goTo(function()
        return require("Modules.Player.Managers.PlayerAim"):getPicked()
    end, "You have no target"), "Puts the ship next to what you have targeted."),
    button("Nearest moon", "Go there", toNearest(Celestial.Moon, "There is no moon here"),
        "Puts the ship next to the nearest moon, at rest."),
    button("Star", "Go there", toNearest(Celestial.Star, "There is no star here"),
        "Puts the ship next to the nearest star, at rest and outside its heat."),
    button("Nearest ore field", "Go there", andPlay(DevWorld.toField),
        "Puts the ship next to a rock of the nearest field with ore."),
    button("Nearest building site", "Go there", goTo(function()
        return (select(2, DevBuild.nearestSite()))
    end, "Nothing is being built here"), "Puts the ship next to the nearest station that is being built or extended.",
        function() return DevBuild.nearestSite() ~= nil end),

    section("Another system"),
    { kind = "choice", label = "Names", options = function() return systemListNames end,
        get = function() return jump.list end, enabled = hasSystems,
        set = function(index) jump.list, jump.system = index, 1 end, help = "The galaxy's systems, by name." },
    { kind = "choice", label = "System",
        options = function() return hasSystems() and systemLists[jump.list].names or {} end,
        get = function() return jump.system end, set = function(index) jump.system = index end, enabled = hasSystems,
        help = "The number is the system's own, as the map and the log have it." },
    button("Jump to that system", "Jump", sayAndPlay(function()
        return DevWorld.jumpTo(systemLists[jump.list].systems[jump.system].id)
    end), "Jumps straight there, without a gate.", hasSystems),
    choice("Nearest system with", jump, "wanted", named(DevWorld.Wanted, function(w) return w.name end),
        "Counted in gates from here; the system you are in is left out."),
    button("Jump to the nearest one", "Jump", sayAndPlay(function() return DevWorld.jumpToNearest(jump.wanted) end),
        "Jumps straight there, without a gate.", hasSystems),

    section("Gates"),
    button("Jump through next gate", "Jump", goTo(nextGate, NO_GATE, DevTools.jumpThrough),
        "Puts the ship in front of a gate and has the autopilot fly it through: the jump a player makes."),
    button("Jump to nearest war front", "Jump", andPlay(function()
        local id = DevTools:nearestFront()
        if not id then return false, "No war front is known" end
        return DevTools:jumpTo(id)
    end), "Jumps straight to the nearest system on a war front, without a gate."),
    button("Gate chain x3", "Start", andPlay(function() DevTools:startChain(3) end),
        "Jumps through three gates in a row, each to a system not visited yet."),
    button("Gate chain x10", "Start", andPlay(function() DevTools:startChain(10) end),
        "Jumps through ten gates in a row, each to a system not visited yet."),
    button("Stop gate chain", "Stop", function() DevTools:stopChain() end,
        "Stops the gate chain after the jump under way.", function() return DevTools.chain ~= nil end),
}

------------------------------------------------------------------------------
-- Ships

local Side = DevSpawner.Side
local SIDES = {
    { side = Side.Mine, name = "Mine",
        about = "Yours, for free: it is in your fleet and on the map, is saved with the game, and stays where it "
            .. "appears until you give it an order." },
    { side = Side.Friendly, name = "A friendly realm's",
        about = "Of the realm here that trusts you most. It trades, mines or fights for that realm." },
    { side = Side.Neutral, name = "A neutral captain's",
        about = "Its captain owns it and looks for work here, as any trader or miner does." },
    { side = Side.Pirate, name = "A pirate's",
        about = "It raids traders and fights your fleet. Pirates leave the ship you fly alone until you shoot at "
            .. "them: pick an enemy realm for something that attacks you." },
    { side = Side.Enemy, name = "An enemy realm's",
        about = "It comes for the ship you fly at once. Its realm wants you from then on, with a bounty you can pay "
            .. "off, or end under Me and my target. A ship without weapons only waits." },
}
local COUNTS = { 1, 5, 20 }
local DISTANCES = { 0, 5000, 50000 }
local FAR = { "Beside me", "5 km ahead", "50 km ahead" }

local kinds = DevSpawner.kinds()
local ship = { kind = 1, side = 1, count = 1, distance = 1, differ = true }

---@param fly boolean|nil
---@return boolean started
local function spawnShips(fly)
    return DevSpawner:spawn({ kind = kinds[ship.kind], side = SIDES[ship.side].side, count = COUNTS[ship.count],
        distanceM = DISTANCES[ship.distance], sameDesign = not ship.differ, fly = fly })
end

DebugRows.ships = {
    section("What to spawn"),
    choice("Ship type", ship, "kind", named(kinds, DevSpawner.wordsFor), function()
        return string.format("About %d m long. The list goes from the smallest to the largest.",
            math.floor(HullClasses:lengthOf(kinds[ship.kind]) + 0.5))
    end),
    choice("Whose", ship, "side", named(SIDES, function(s) return s.name end),
        function() return SIDES[ship.side].about end),
    choice("How many", ship, "count", named(COUNTS, tostring),
        "They get room by their size. Twenty of the largest take a while, as each hull is built first."),
    choice("How far away", ship, "distance", FAR,
        "Between your hull and theirs. When there is no room there, another side of your ship is tried."),
    { kind = "toggle", label = "Different designs", help = "On: each ship gets a design of its own. Off: all are "
        .. "built on the same one.", get = function() return ship.differ end,
        set = function(on) ship.differ = on end },

    section("Go"),
    button("Spawn", "Spawn", making(function() spawnShips() end), function() return SIDES[ship.side].about end),
    { kind = "button", label = "Spawn and fly it", title = "Spawn and fly it",
        run = andPlay(making(function() return spawnShips(true) end)),
        visible = function() return SIDES[ship.side].side == Side.Mine end,
        help = "You go over to the first one as soon as it is there, in open space. The ship you fly now joins your "
            .. "fleet and waits where you leave it." },
}

------------------------------------------------------------------------------
-- Things

---@class DebugGoods
---@field group string
---@field items ItemDefinition[]
---@field names string[]

---The goods by group, in the registry's order: what can lie in a hold.
---@type DebugGoods[]
local goods = {}
for id = 1, Items:getItemCount() do
    local item = Items:getDefinition(id)
    if item and item.mass and item.mass > 0 then
        local group = goods[#goods]
        if not group or group.group ~= item.group then
            group = { group = item.group, items = {}, names = {} }
            goods[#goods + 1] = group
        end
        group.items[#group.items + 1] = item
        group.names[#group.names + 1] = Items:displayName(id)
    end
end
local GROUPS = named(goods, function(g) return (g.group:gsub("(%l)(%u)", "%1 %2")) end)

---The two choices that pick goods, kept in `state.group` and `state.item`.
---@param state table
---@return MenuRow kindRow
---@return MenuRow itemRow
local function goodsRows(state)
    local kindRow = choice("Kind of goods", state, "group", GROUPS, "The groups the markets sort goods in.")
    kindRow.set = function(index)
        if index ~= state.group then state.group, state.item = index, 1 end
    end
    return kindRow, choice("Goods", state, "item", function() return goods[state.group].names end,
        "The goods of the kind picked above.")
end

---@param state table
---@return ItemDefinition
local function itemOf(state) return goods[state.group].items[state.item] end

local thingsFar = { 1000, 5000, 50000 }
local stationKinds, ores = DevThings.stationKinds(), DevThings.ores()
local thing = { distance = 2, station = 1, owner = 1, ore = 1, wreck = 1, group = 1, item = 1, units = 2 }
local UNITS = { 1, 10, 100 }
local thingKind, thingItem = goodsRows(thing)

---@return number metres
local function thingDistance() return thingsFar[thing.distance] end

DebugRows.things = {
    choice("How far away", thing, "distance", { "1 km ahead", "5 km ahead", "50 km ahead" },
        "For everything on this page, between your hull and the thing. When there is no room there, another side of "
        .. "your ship is tried."),

    section("Station"),
    choice("Station type", thing, "station", named(stationKinds, function(k) return StationEconomies[k].name end),
        function() return StationEconomies[stationKinds[thing.station]].about
            or "A working station with its market, its stock and its production." end),
    choice("Whose", thing, "owner", { "Mine", "A realm's" }, "A realm's is the friendliest one's here; a den is "
        .. "the pirates'."),
    button("Place the station", "Place", making(function()
        DevThings:station(stationKinds[thing.station], thing.owner == 1, thingDistance())
    end), "Builds it over a few moments, ready for business."),

    section("Ore field"),
    choice("Ore", thing, "ore", named(ores, function(ore) return Items:displayName(ore.id) end),
        "What its rocks hold."),
    button("Place the ore field", "Place", making(function() DevThings:oreField(ores[thing.ore], thingDistance()) end),
        "A handful of rocks to mine. The ore grows back, as in the game's own fields."),

    section("Wreck"),
    choice("Ship type", thing, "wreck", named(kinds, DevSpawner.wordsFor), "The ship it was."),
    button("Place the wreck", "Place", making(function() DevThings:wreck(kinds[thing.wreck], thingDistance()) end),
        "A whole hull adrift, to salvage or examine."),

    section("Lost cargo"),
    thingKind, thingItem,
    choice("Units", thing, "units", named(UNITS, tostring), "How many the canister holds."),
    button("Place the canister", "Place", making(function()
        DevThings:canister(itemOf(thing), UNITS[thing.units], thingDistance())
    end), "It drifts until a ship takes it aboard."),
}

------------------------------------------------------------------------------
-- Build and economy

local MONEY = { 10000, 100000, 1000000 }
local MONEY_NAMES = { "10,000", "100,000", "1,000,000" }
local ADD_UNITS, ADD_NAMES = { 10, 100, 1000 }, { "10", "100", "1,000", "As much as fits" }
local stock = { group = 1, item = 1, units = 4, money = 2 }
local stockKind, stockItem = goodsRows(stock)

---@return boolean
local function hasSite() return DevBuild.nearestSite() ~= nil end

---@return boolean
local function hasStation() return DevBuild.station() ~= nil end

---@param doing string
---@return fun(): string
local function onStation(doing)
    return function()
        local station = DevBuild.station()
        if not station then return "There is no station in this system." end
        return string.format(doing, DevCheats.nameOf(station)) .. " Target another station to pick that one."
    end
end

---@param doing string
---@return fun(): string
local function onSite(doing)
    return function()
        local _, place = DevBuild.nearestSite()
        if not place then return "Nothing is being built in this system." end
        return string.format(doing, DevCheats.nameOf(place))
    end
end

DebugRows.build = {
    section("What is being built nearest to you"),
    button("Deliver its goods", "Deliver", saying(DevBuild.deliver),
        onSite("Puts all the goods still missing into %s. It goes on being built at its own pace."), hasSite),
    button("Finish it", "Finish", saying(DevBuild.finish),
        onSite("Finishes %s at once, with all its goods: a new station, or an extension of one."), hasSite),

    section("Ships on order"),
    button("Hulls for the ships on order", "Deliver", saying(DevBuild.stockHulls),
        "Gives the shipyard a hull for each ship that you or a realm has on order here. A ship that is paid for "
        .. "leaves the yard soon after."),

    section("A station's stock"),
    stockKind, stockItem,
    choice("Units", stock, "units", ADD_NAMES, "How many to put in; no more than fit."),
    button("Put them in", "Put in", saying(function() return DevBuild.stock(itemOf(stock), ADD_UNITS[stock.units]) end),
        onStation("Puts them into the stock of %s."), hasStation),
    button("Empty the stock", "Empty", saying(DevBuild.empty),
        onStation("Takes everything out of the stock of %s that no order has set aside."), hasStation),
    choice("Credits", stock, "money", MONEY_NAMES, "How many to give the station."),
    button("Give it the credits", "Give", saying(function() return DevBuild.addMoney(MONEY[stock.money]) end),
        onStation("Puts them on the account of %s."), hasStation),
}

------------------------------------------------------------------------------
-- Events

local event = { signal = 1 }

DebugRows.events = {
    section("Fights"),
    button("Raid on a station", "Start", andPlay(making(DevEvents.raidStation)),
        onStation("A war wing of another realm here appears and attacks %s. A realm at peace with it becomes its "
            .. "enemy; in time their relation goes back to what it was."), hasStation),
    button("Raid on a convoy", "Start", andPlay(making(DevEvents.raidConvoy)),
        "Pirate fighters appear and attack the nearest convoy that flies through this system."),
    button("Battle between two realms", "Start", andPlay(making(DevEvents.battle)),
        "Ships of two realms appear near you and fight. Realms at peace become enemies for it; in time their "
        .. "relation goes back to what it was."),
    button("Patrol", "Start", andPlay(making(DevEvents.patrol)),
        onStation("A corvette and fighters of the friendliest realm here fly a patrol round %s."), hasStation),
    button("Bounty hunters after me", "Start", andPlay(making(DevEvents.hunters)),
        "A realm here puts a bounty on you that is worth a hunt, and its hunters come at once. You can end it "
        .. "under Me and my target."),

    section("Signals"),
    choice("Kind of signal", event, "signal", named(DevEvents.Signals, function(s) return s.name end),
        "Each has its place to visit, with its wrecks or ruins. A beacon and a distress call are only heard."),
    button("Place the signal", "Place", making(function() DevEvents.makeSignal(event.signal) end),
        "Some 20 km from you or where there is room, and on your map. It holds something to find, as the game's own "
        .. "do."),

    section("Weather"),
    button("Ion storm round me", "Start", saying(DevEvents.startStorm), "A storm at its full strength."),
    button("End all storms", "End", saying(DevEvents.endStorms), "The weather brings new ones in its own time.",
        function() return DevSwitches.isWeatherOn() end),

    section("Missions"),
    button("Finish the current step", "Finish", saying(DevEvents.finishStep), function()
        local view = DevEvents.mission()
        if not view then return "You follow no mission." end
        return "The step of the mission you follow counts as done, and the next one begins."
    end, function() return DevEvents.mission() ~= nil end),
    button("Skip the guided start", "Skip", saying(DevEvents.skipGuide), "Ends the missions that lead a new player.",
        DevEvents.isGuided),
}

------------------------------------------------------------------------------
-- Me and my target

local me = { money = 2, group = 1, item = 1, units = 4, realm = 1 }
local myKind, myItem = goodsRows(me)
---@type SpawnedFaction[], string[]
local realms, realmNames = {}, {}
local LEVELS = named(StandingDefs.levels, function(level) return level.name end)

---@return SpawnedFaction|nil
local function realm() return realms[me.realm] end

---@return Entity|nil
local function myShip() return require("Modules.Player.Managers.PlayerManager"):getShip() end

---@return Entity|nil
local function target()
    local picked = require("Modules.Player.Managers.PlayerAim"):getPicked()
    return DevCheats.hasHull(picked) and picked or nil
end

---@return boolean
local function hasTarget() return target() ~= nil end

---Whether the target is a ship with a captain to order.
---@return boolean
local function hasCaptain() return DevOrders.hasCaptain(target()) end

---@param doing string
---@return fun(): string
local function onTarget(doing)
    return function()
        local entity = target()
        if not entity then return "You have no target: pick one in flight first." end
        return string.format(doing, DevCheats.nameOf(entity))
    end
end

DebugRows.me = {
    section("Me"),
    { kind = "toggle", label = "No damage to me", get = DevCheats.isSafe,
        set = function(on) DebugRows.said = DevCheats.setSafe(on) end,
        help = "Nothing hurts the ship you fly, whichever that is, until you switch this off or leave the game." },
    switch("Weapons and drive always charged", function() return DevSwitches.fullPower end,
        function(on) DevSwitches.fullPower = on end, "The weapons of the ship you fly never run out of energy, and "
        .. "its travel drive charges at once, until you switch this off or leave the game."),
    button("Repair my ship", "Repair", saying(function() return DevCheats.repair(myShip()) end),
        "Mends its modules and fills its hull, armor and shield.", function() return DevCheats.hasHull(myShip()) end),
    choice("Credits", me, "money", MONEY_NAMES, "How many to add."),
    button("Add the credits", "Add", saying(function() return DevCheats.addMoney(MONEY[me.money]) end),
        "Puts them on your account."),
    myKind, myItem,
    choice("Units", me, "units", ADD_NAMES, "How many to put in your hold; no more than fit."),
    button("Add the goods", "Add", saying(function() return DevCheats.addGoods(itemOf(me), ADD_UNITS[me.units]) end),
        "Puts them in the hold of the ship you fly."),

    section("Trust"),
    { kind = "choice", label = "Realm", options = function() return realmNames end,
        get = function() return me.realm end, set = function(index) me.realm = index end,
        enabled = function() return #realms > 0 end, help = "The realms in this system." },
    { kind = "choice", label = "Its trust in you", options = LEVELS,
        get = function() return realm() and DevCheats.trustOf(realm()) end,
        set = function(rank) DebugRows.said = DevCheats.setTrust(realm(), rank) end,
        enabled = function() return realm() ~= nil and DevCheats.trustOf(realm()) ~= nil end,
        help = "Changes at once. A realm that is only visiting this system keeps no trust in anyone." },
    button("End its bounty on you", "End it", saying(function() return DevCheats.endBounty(realm()) end),
        "The realm no longer wants you, and its ships leave you alone.",
        function() return realm() ~= nil and DevCheats.isWantedBy(realm()) end),

    section("My target"),
    button("Repair the target", "Repair", saying(function() return DevCheats.repair(target()) end),
        onTarget("Mends the modules of %s and fills its hull, armor and shield."), hasTarget),
    button("Damage the target", "Damage", saying(function() return DevCheats.damage(target(), 0.25) end),
        onTarget("Takes a quarter of all %s can take, through its shield and armor as a hit does."), hasTarget),
    button("Destroy the target", "Destroy", saying(function() return DevCheats.damage(target(), 2) end),
        onTarget("Destroys %s. It breaks up when the game runs on."), hasTarget),
    button("Have it attack me", "Attack me", saying(function() return DevOrders.attackMe(target()) end),
        onTarget("%s comes for the ship you fly, and its realm wants you."), hasCaptain),
    switch("It stands still", function() return DevOrders.standsStill(target()) end,
        function(on) DebugRows.said = DevOrders.standStill(target(), on) end,
        onTarget("%s stops where it is and holds its fire. Off: it goes back to its work."), hasCaptain),
    button("Have it surrender", "Surrender", saying(function() return DevOrders.giveUp(target()) end),
        onTarget("%s gives up to you, and the game goes on from there as after a fight."), hasCaptain),
    button("Make it mine", "Take it", saying(function() return DevOrders.makeMine(target()) end),
        onTarget("%s joins your fleet with its crew, and follows you."),
        function() return DevOrders.canBeMine(target()) end),
    button("Bring it here", "Bring it", saying(function() return DevOrders.bringHere(target()) end),
        onTarget("Puts %s beside you, at rest."), hasCaptain),
    switch("Show what it is doing", function() return DevSwitches.watching end, DevSwitches.setWatching,
        function() return DevOrders.describe(target()) .. "\nOn: this shows in flight too." end),
}

------------------------------------------------------------------------------
-- World

local SPEEDS = named(DevSwitches.Speeds, function(n) return n == 1 and "As usual" or n .. " times as fast" end)

DebugRows.world = {
    section("Time"),
    { kind = "choice", label = "Speed of the game", options = SPEEDS, get = DevSwitches.speed,
        set = DevSwitches.setSpeed,
        help = "For the whole game, until you leave it. At the high speeds ships steer less exactly." },

    section("Map"),
    button("Show the whole system", "Show", saying(DevCheats.revealSystem),
        "Puts every planet, station, ore field and signal of this system on the map, as if you had surveyed them. "
        .. "In a game without exploring, the map shows them already.", DevCheats.canReveal),
    button("Show the whole galaxy", "Show", saying(DevWorld.chartGalaxy),
        "Puts every system on the galaxy map, as bought star charts do.", DevCheats.canReveal),

    section("This system"),
    button("Regenerate system", "Build again", andPlay(function()
        (DevTools.game or LimitTheoryRedux):regenerateScenario()
    end), "Builds the star system again (B)."),
}

------------------------------------------------------------------------------
-- Display

local EFFECTS = {
    nebulaClouds = { "Clouds", "Nebula and dust clouds in space." },
    volumetricFog = { "Fog", "The haze that light shines through." },
    godRays = { "Light shafts", "The rays round the star." },
    ambientOcclusion = { "Soft shadows in corners", "The shading where surfaces meet." },
    starShadows = { "Shadows from the star", "What ships and stations cast on themselves and on others." },
}

DebugRows.display = {
    section("Information"),
    switch("Performance panel", DevSwitches.isPanelOn, DevSwitches.setPanel, "Frame times and what takes them."),
    switch("Render info", DevSwitches.isRenderInfoOn, DevSwitches.setRenderInfo,
        "The renderer's statistics (Ctrl+Shift+F3)."),
    switch("Outlines of the physics bodies", DevSwitches.areOutlinesOn, DevSwitches.setOutlines,
        "What things collide with, as lines."),
    switch("Flight display", DevSwitches.isHudOn, DevSwitches.setHud, "Everything drawn over the game in flight."),

    section("What is drawn"),
}
for _, id in ipairs(DevSwitches.Effects) do
    local words = EFFECTS[id]
    DebugRows.display[#DebugRows.display + 1] = switch(words[1], function() return DevSwitches.isEffectOn(id) end,
        function(on) DevSwitches.setEffect(id, on) end, words[2] .. " Back to your settings when you leave the game.")
end
for _, row in ipairs({
    switch("Weather", DevSwitches.isWeatherOn, DevSwitches.setWeather,
        "Ion storms. Off: those there are end, and no new ones form until you leave the game."),

    section("Shaders"),
    button("Reload shaders", "Reload", function()
        Cache.ReloadShaders()
        require("Shared.Rendering.Material").ReloadAll()
    end, "Compiles the shaders again from res/shader (F5)."),
}) do DebugRows.display[#DebugRows.display + 1] = row end

------------------------------------------------------------------------------
-- Files

---Copies a text, and says so.
---@param textOf fun(): string
---@return fun()
local function copying(textOf)
    return function()
        local text = textOf()
        Gui:setClipboardText(text)
        DebugRows.said = "Copied: " .. text
    end
end

local function savesFolder() return require("States.GameSave").dir() end
local function picturesFolder() return Config.paths.files .. "screenshots/" end

DebugRows.files = {
    section("Copy"),
    button("Where I am", "Copy", copying(DevWorld.whereText),
        "The seed of this universe, the system and the position of your ship, to paste into a report."),
    button("Folder of the saved games", "Copy", copying(savesFolder), savesFolder),
    button("Folder of the screenshots", "Copy", copying(picturesFolder), picturesFolder),

    section("Take"),
    button("Screenshot", "Take", andPlay(function()
        local FrameScheduler = require("Shared.Tools.FrameScheduler")
        FrameScheduler:spawn("DebugScreenshot", function()
            -- The menu is off the screen by then.
            for _ = 1, 3 do FrameScheduler:nextFrame() end
            LimitTheoryRedux.doScreenshot = true
        end)
    end), "Of the game, without this menu."),

    section("Lua"),
    button("Reload scripts", "Reload", saying(function()
        local reports, failed = require("Core.Reload.LuaReload"):check(), 0
        for _, report in ipairs(reports) do if not report.ok then failed = failed + 1 end end
        if #reports == 0 then return "No script in use has changed" end
        return failed == 0 and string.format("Reloaded %d scripts", #reports)
            or string.format("%d of %d scripts failed: the log says why", failed, #reports)
    end), "Puts in the scripts that have changed on disk. Only when the game was started with script reloading on.",
        function() return require("Core.Reload.LuaReload").active end),
    button("Free memory now", "Free it", saying(function()
        local before = GC.GetMemory()
        GC.Collect()
        return string.format("Freed %.0f MB; %.0f MB in use", (before - GC.GetMemory()) / 1024, GC.GetMemory() / 1024)
    end), "Collects what Lua no longer uses. The game stands still for a moment."),
}

---Reads what is there now: the realms and the systems to pick from. The page calls it as a tab opens.
function DebugRows.refresh()
    local last = realm()
    realms = DevRealms.here()
    realmNames = named(realms, DevRealms.nameOf)
    me.realm = 1
    for i, entry in ipairs(realms) do
        if entry == last then me.realm = i end
    end
    local before = hasSystems() and systemLists[jump.list]
    systemLists = DevWorld.systemLists()
    systemListNames = named(systemLists, function(list) return list.name end)
    if not before or not systemLists[jump.list] or systemLists[jump.list].name ~= before.name then
        jump.list, jump.system = 1, 1
    end
end

return DebugRows
