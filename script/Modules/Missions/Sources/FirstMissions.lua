local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local LaserDesigns = require("Modules.Economy.Managers.LaserDesigns")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local GuideMissions = require("Modules.Missions.Sources.GuideMissions")
local MissionSteps = require("Modules.Missions.Managers.MissionSteps")
local ConstructComponents = require("Modules.Constructs.Components")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local Items = require("Shared.Registries.Items")

-- Design: doc/script/missions.md

-- The guided start's missions, in order: fly to an ore field, scan the system, find an old mining laser in
-- a gutted hauler, mine, bring the ore in, fit the laser and sell the ore, hunt a lone pirate for its
-- bounty. Each finds its things near the player's ship in the system as it is, and a step whose work is
-- done already as the mission is made is left out.

-- How near counts as there, in metres. In a field, that is where a pulse reaches its rocks.
local AT_FIELD = 5e3
local AT_STATION = 20e3
local AT_PIRATE = 20e3
-- How far off a pirate the player had found has got away, in metres.
local LOST_PIRATE = 60e3
-- The ore asked for: some half a minute under a new ship's laser.
local ORE_UNITS = 20
-- A pirate with another pirate or a den this near (metres) is no fair first fight.
local ALONE_M = 30e3
-- Seconds the first fight's pirate must still stay: the undocking and a flight between two planets.
local PIRATE_STAYS_S = 120
-- What a bounty's payer must have for the bounty to be worth posting (`SecurityProjectSystem:postBounty`).
local BOUNTY_FUNDS = 5000

---Whether the player's ship is within `metres` of the role `name` (for a step's `unless`).
---@param name string
---@param metres number
---@return fun(ctx: QueryContext): boolean
local function isAt(name, metres)
    return function(ctx)
        local at = ctx.kinds[name].props.position.get(ctx.roles[name], ctx)
        local here = ctx.kinds.player.props.position.get(ctx.player, ctx)
        return here:distance(at) <= require("Config.Gen.UniverseScaleConfig"):toGameUnits(metres, "starSystem")
    end
end

---The units of an ore field's item to mine: `ORE_UNITS`, or what the hold has room for with what it holds.
---@param ctx QueryContext
---@return integer
local function oreUnits(ctx)
    local item = ctx.kinds.field.props.item.get(ctx.roles.field, ctx)
    local inventory = ctx.player:get(Economy.Inventory)
    if not inventory then return ORE_UNITS end
    local fits = InventoryManager:count(inventory, item) + InventoryManager:getRoomFor(inventory, item)
    return math.max(1, math.min(ORE_UNITS, fits))
end

local function isDocked()
    return require("Modules.Player.Systems.PlayerDockingSystem"):isDocked()
end

-- The ore field nearest the player's ship.
local FIELD = { name = "field", keep = true, select = { kind = "field", near = "player", order = "nearest" } }

-- The nearest one whose ore sells in this system.
local WANTED_FIELD = { name = "field", keep = true, select = { kind = "field", near = "player", order = "nearest",
    where = { { "wanted" } } } }

---The nearest station that is not hostile, with `where` holding too: one the player knows, or any (`tells`),
---which the mission then tells the player of.
---@param where table[]|nil
---@param tells boolean|nil
local function stationRole(where, tells)
    local clauses = { { "hostileToPlayer", is = false } }
    for _, clause in ipairs(where or {}) do clauses[#clauses + 1] = clause end
    return { name = "station", keep = true, tells = tells, select = { kind = "station",
        known = not tells and "surveyed" or nil, near = "player", order = "nearest", where = clauses } }
end

---Has the station's owner put a bounty on the pirate, if none is open: the first as the mission is given, and
---another whenever one ran out. It is a contract like any other: whoever helps shoot the pirate down is paid
---their share.
---@param view MissionView
local function keepBounty(view)
    local station, pirate = view.ctx.roles.station, view.ctx.roles.pirate
    if not (station and view.ctx.kinds.station.exists(station)) then return end
    if not (pirate and view.ctx.kinds.pirate.exists(pirate)) then return end
    local Security = require("Modules.Projects.Systems.SecurityProjectSystem")
    if Security:hasBounty(pirate.id) then return end
    local payer = require("Modules.Economy.Managers.AccountManager"):payerOf(station)
    if payer then Security:postBounty(payer, pirate.id) end
end

---A pirate the player hasn't found yet that heads home is let go, as the mark would lead to its base: the
---mission goes cold, and is given again with the next one that lies in wait.
---@param view MissionView
local function keepFight(view)
    local step, pirate = view.data:currentStep(), view.ctx.roles.pirate
    if step and step.kind ~= "Destroy" and pirate and view.ctx.kinds.pirate.exists(pirate) then
        local captain = PeopleManager:commandOf(pirate, Economy.EconomyAgent)
        if captain and (captain.homeward or captain.restUntil) then
            return require("Modules.Missions.Systems.MissionSystem"):finish(view, view.def.lost)
        end
    end
    keepBounty(view)
end

---Whether the player used one of `actions` (a `PlayerUsed` event).
local function used(...)
    local actions = {}
    for _, action in ipairs({ ... }) do actions[action] = true end
    return function(e) return actions[e.action] == true end
end

GuideMissions.add({
    id = "GuideFly", source = "tutorial", title = "First flight",
    text = "{station.realm} has an ore field near here. Fly out to it.",
    roles = { FIELD, stationRole() },
    steps = {
        { kind = "Approach", role = "field", unless = isAt("field", AT_FIELD),
            text = "Fly at the violet mark ({key.ThrustZ} and the mouse)" },
        { kind = "Drive", role = "field", unless = isAt("field", AT_FIELD),
            text = "Engage the travel drive ({key.TravelDrive})" },
        { kind = "Reach", role = "field", within = AT_FIELD, unless = isAt("field", AT_FIELD),
            text = "Reach the ore field" },
    },
}, {
    did = {
        Docked = function(e, ship) return ship ~= nil and e.ship.id == ship.id end,
        PlayerUsed = used("drive", "mined"),
    },
})

GuideMissions.add({
    id = "GuideScan", source = "tutorial", title = "What is out there",
    text = "Ruins, wrecks and lost ships give off signals. A scan hears them.",
    roles = {},
    steps = { { kind = "Scan", text = "Scan the system ({key.SystemScan})" } },
    stepDone = function(view, index)
        if view.data.steps[index].kind ~= "Scan" then return nil end
        if not require("Modules.Discovery.Systems.DiscoverySystem"):canResolve("signal") then return nil end
        return { { kind = "Resolve", count = 1, text = "Point the nose at a signal and hold" } }
    end,
}, {
    -- With discovery off everything is known, and there is nothing to scan for.
    when = function() return require("Modules.Discovery.Managers.Knowledge"):enabled() end,
    did = { SystemScanned = function() return true end },
})

---Tells the player roughly where the mission's signal is, if they haven't heard it.
---@param view MissionView
local function keepHeard(view)
    local signal = view.ctx.roles.signal
    if not (signal and view.ctx.kinds.signal.exists(signal)) then return end
    if require("Modules.Discovery.Managers.Knowledge"):entityLevel(signal) < DiscoveryDefs.Level.Detected then
        require("Modules.Discovery.Systems.SignalSystem"):tell(signal)
    end
end

GuideMissions.add({
    id = "GuideFind", source = "tutorial", title = "An old call",
    text = "Something near an ore field still calls, faint and old.",
    roles = {
        { name = "signal", keep = true, select = { kind = "signal", near = "player", order = "nearest",
            where = { { "key", is = DiscoveryDefs.FirstFind }, { "examined", is = false } } } },
    },
    -- Its system left, the signal is gone.
    needs = { "signal" },
    steps = {
        { kind = "Survey", role = "signal", level = "located",
            text = "Pinpoint it: point the nose at the marked area and hold" },
        { kind = "Survey", role = "signal", level = "mapped", text = "Fly close and stay to survey it" },
    },
    upkeep = keepHeard,
}, {
    when = function() return require("Modules.Discovery.Managers.Knowledge"):enabled() end,
    did = {
        Examined = function(e, ship)
            local signal = e.entity:get(require("Modules.Discovery.Components").Signal)
            return ship ~= nil and e.by.id == ship.id and signal ~= nil and signal.key == DiscoveryDefs.FirstFind
        end,
    },
})

GuideMissions.add({
    id = "GuideMine", source = "tutorial", title = "Ore for {station}",
    text = "{station} buys what the field holds.",
    roles = { WANTED_FIELD, stationRole({ { "buys", item = { role = "field", prop = "item" }, atLeast = 1 } }, true) },
    -- Its system left, the field is gone.
    needs = { "field" },
    steps = {
        { kind = "Reach", role = "field", within = AT_FIELD, unless = isAt("field", AT_FIELD),
            text = "Go to the ore field" },
        { kind = "Use", action = "prospect", text = "Send a pulse to find ore ({key.Prospect})" },
        { kind = "Collect", role = "field", item = { role = "field", prop = "item" }, units = oreUnits,
            text = "Mine a marked rock ({key.Mine}): {units} {item}" },
    },
}, {
    did = { PlayerUsed = used("mined") },
})

GuideMissions.add({
    id = "GuideDock", source = "tutorial", title = "Bring it in",
    text = "{station} pays its market price.",
    -- One that buys something the player carries, when they carry anything.
    roles = { stationRole({ { "buysHeld", exists = { role = "player", prop = "laden" } } }, true) },
    steps = {
        { kind = "Reach", role = "station", within = AT_STATION, unless = isAt("station", AT_STATION),
            text = "Fly to {station}" },
        { kind = "Dock", role = "station", text = "Dock at {station} ({key.Dock})" },
        { kind = "Use", action = "fitLaser", unless = function(ctx) return not LaserDesigns.waitsFor(ctx.player) end,
            text = "Fit the old mining laser in Loadout" },
        { kind = "Deliver", role = "station", item = { role = "station", prop = "buysHeld" }, units = 1,
            unless = function(ctx) return not ctx.kinds.player.props.laden.get(ctx.player, ctx) end,
            text = "Sell the {item} in Commodities" },
    },
    -- A sale at any other station teaches it as well.
    ends = { Traded = function(view, e) return MissionSteps.soldByPlayer(view, e) and "complete" or nil end },
}, {
    did = { PlayerUsed = used("screen:Commodities") },
})

GuideMissions.add({
    id = "GuideFight", source = "tutorial", title = "A pirate nearby",
    text = "{station} has put a bounty on {pirate}.",
    roles = {
        stationRole({ { "funds", atLeast = BOUNTY_FUNDS } }),
        -- One that lies in wait stays where it is long enough to be flown to; one on its way home or after its
        -- prey is faster than a new ship can follow.
        { name = "pirate", keep = true, select = { kind = "ship", near = "player", order = "nearest", where = {
            { "hostileToPlayer", is = true }, { "pirate" }, { "kind", is = "Fighter" }, { "intact" }, { "inWait" },
            { "waitLeftS", atLeast = PIRATE_STAYS_S },
            { "hostilesNear", range = ALONE_M, atMost = 0 },
        } } },
    },
    steps = {
        { kind = "Use", action = "undock", unless = function() return not isDocked() end,
            text = "Undock ({key.Undock})" },
        { kind = "Reach", role = "pirate", within = AT_PIRATE, text = "Find {pirate}" },
        -- One that gets away is to be found again.
        { kind = "Destroy", role = "pirate", within = LOST_PIRATE,
            text = "Target it ({key.LockAhead}), fire ({key.Fire})" },
    },
    -- Its system left, the pirate is gone.
    needs = { "pirate" },
    -- Taken over by another ship it is no pirate to hunt; the player's own capture is paid as a kill.
    ends = { Captured = function(view, e) return MissionSteps.capturedAs(view, "pirate", e) end },
    upkeep = keepFight,
}, {
    -- Not every system has a pirate that lies in wait alone as the guide gets here.
    waits = true,
    did = {
        ShipLost = function(e, ship)
            local killer = e.record and e.record.killer
            return killer ~= nil and ship ~= nil and killer.id == ship.id
                and FactionManager:isHostile(e.record.faction, FactionManager:factionOf(ship))
        end,
    },
})

local function dockmasters() return require("Modules.Comms.Managers.Dockmasters") end

---@param itemId integer
---@return boolean
local function isOre(itemId)
    local definition = Items:getDefinition(itemId)
    return definition ~= nil and Items.RawMaterials[definition.name] == definition
end

-- A dockmaster says what each mission is for, and thanks the player for the first ore they sell.
GuideMissions.onGiven = function(view) dockmasters().brief(view) end

WorldEvents:subscribe("Traded", function(e)
    if not GuideMissions.isRunning() or not isOre(e.item) then return end
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    if not ship or not e.buyer or not e.buyer:get(ConstructComponents.SpaceStation) then return end
    if MissionSteps.soldByPlayer({ ctx = { player = ship } }, e) and GuideMissions.once("told:sale") then
        dockmasters().thank(e.buyer, e.item)
    end
end)

-- How it ends: the ways on side by side, and to follow for now the best paid contract on the board the player can
-- work on, else a signal to look into.
GuideMissions.after = function()
    require("Modules.Missions.Sources.WayMissions").offer()
    return require("Modules.Missions.Sources.ContractMissions").trackBest()
        or require("Modules.Missions.Sources.DiscoveryMissions").offerNearest()
end

return GuideMissions
