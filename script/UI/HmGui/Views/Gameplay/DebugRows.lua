local DevTools         = require("Shared.Tools.DevTools")
local DevSpawner       = require("Shared.Tools.DevSpawner")
local DevThings        = require("Shared.Tools.DevThings")
local DevCheats        = require("Shared.Tools.DevCheats")
local DevRealms        = require("Shared.Tools.DevRealms")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local StandingDefs     = require("Shared.Definitions.StandingDefs")
local HullClasses      = require("Shared.Economy.HullClasses")
local Items            = require("Shared.Registries.Items")
local Celestial        = require("Modules.CelestialObjects.Components")
require("Shared.Definitions.ItemDefs") -- (the goods, in the registry before they are listed)

-- The rows of the Debug screen's tabs (`Views/Gameplay/Debug`): `travel`, `ships`, `things`, `me` and `world`.
-- What a row does is in `Shared/Tools/Dev*`.

---@class DebugRows
---@field travel MenuRow[]
---@field ships MenuRow[]
---@field things MenuRow[]
---@field me MenuRow[]
---@field world MenuRow[]
---@field said string|nil What was done last, or why it wasn't; nil: what `DevSpawner` says
local DebugRows = { said = nil }

---Runs `action` and goes back to the game, unless it could not be done (it returned false).
---@param action fun(): any
---@return fun()
local function andPlay(action)
    return function()
        if action() ~= false then LimitTheoryRedux:closePauseMenu() end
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
-- Travel and render

---@param component table
---@return fun(): boolean
local function toNearest(component)
    return function()
        local entity = DevTools:nearest(component)
        return entity ~= nil and DevTools:teleportTo(entity)
    end
end

DebugRows.travel = {
    section("Teleport"),
    button("Nearest station", "Go there", andPlay(toNearest(require("Modules.Economy.Components").Marketplace)),
        "Puts the ship next to the nearest station, at rest."),
    button("Nearest planet", "Go there", andPlay(toNearest(Celestial.Planet)),
        "Puts the ship next to the nearest planet, at rest."),
    button("Nearest asteroid", "Go there", andPlay(toNearest(Celestial.Asteroid)),
        "Puts the ship next to the nearest asteroid, at rest."),
    button("Next gate", "Go there", andPlay(function()
        local gate = DevTools:nextGate()
        return gate ~= nil and DevTools:teleportToGate(gate)
    end), "Puts the ship in front of a gate's mouth, facing it."),

    section("Gates"),
    button("Jump through next gate", "Jump", andPlay(function()
        local gate = DevTools:nextGate()
        return gate ~= nil and (DevTools:jumpThrough(gate))
    end), "Puts the ship in front of a gate and has the autopilot fly it through: the jump a player makes."),
    button("Jump to nearest war front", "Jump", andPlay(function()
        local id = DevTools:nearestFront()
        return id ~= nil and (DevTools:jumpTo(id))
    end), "Jumps straight to the nearest system on a war front, without a gate."),
    button("Gate chain x3", "Start", andPlay(function() DevTools:startChain(3) end),
        "Jumps through three gates in a row, each to a system not visited yet."),
    button("Gate chain x10", "Start", andPlay(function() DevTools:startChain(10) end),
        "Jumps through ten gates in a row, each to a system not visited yet."),
    button("Stop gate chain", "Stop", function() DevTools:stopChain() end,
        "Stops the gate chain after the jump under way.", function() return DevTools.chain ~= nil end),

    section("Render"),
    button("Render info", "Show or hide", function() require("Shared.Tools.RenderInfoOverlay"):toggle() end,
        "Shows or hides the renderer's statistics (Ctrl+Shift+F3)."),
    button("Reload shaders", "Reload", function()
        Cache.ReloadShaders()
        require("Shared.Rendering.Material").ReloadAll()
    end, "Compiles the shaders again from res/shader (F5)."),
    button("Regenerate system", "Build again", andPlay(function()
        (DevTools.game or LimitTheoryRedux):regenerateScenario()
    end), "Builds the star system again (B)."),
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
-- Me and my target

local MONEY = { 10000, 100000, 1000000 }
local MONEY_NAMES = { "10,000", "100,000", "1,000,000" }
local ADD_UNITS, ADD_NAMES = { 10, 100, 1000 }, { "10", "100", "1,000", "As much as fits" }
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
    button("Repair my ship", "Repair", saying(function() return DevCheats.repair(myShip()) end),
        "Fills its hull, armor and shield.", function() return DevCheats.hasHull(myShip()) end),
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
        onTarget("Fills the hull, armor and shield of %s."), hasTarget),
    button("Damage the target", "Damage", saying(function() return DevCheats.damage(target(), 0.25) end),
        onTarget("Takes a quarter of all %s can take, through its shield and armor as a hit does."), hasTarget),
    button("Destroy the target", "Destroy", saying(function() return DevCheats.damage(target(), 2) end),
        onTarget("Destroys %s. It breaks up when the game runs on."), hasTarget),
}

------------------------------------------------------------------------------
-- World

DebugRows.world = {
    section("Map"),
    button("Show the whole system", "Show", saying(DevCheats.revealSystem),
        "Puts every planet, station, ore field and signal of this system on the map, as if you had surveyed them. "
        .. "In a game without exploring, the map shows them already.", DevCheats.canReveal),
}

---Reads what is in the system now: the realms to pick from. The page calls it as a tab opens.
function DebugRows.refresh()
    local last = realm()
    realms = DevRealms.here()
    realmNames = named(realms, DevRealms.nameOf)
    me.realm = 1
    for i, entry in ipairs(realms) do
        if entry == last then me.realm = i end
    end
end

return DebugRows
