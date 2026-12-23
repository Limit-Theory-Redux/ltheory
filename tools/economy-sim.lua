--[[----------------------------------------------------------------------------
  economy-sim: run the game's economy without the game.

  It loads the real `Config.game` (GameConfig.lua), the real item and
  production registries, and the real `StationTradeSystem` and
  `ProductionSystem`, then steps a model of a star system: a few stations
  making things and trading, miners bringing ore in, and optionally a trader
  arbitraging between the stations. Nothing is drawn, no engine is needed, and
  a simulated day takes about a second, so the numbers in
  `Config.game.{trade,production,mining,cargo}` can be tuned by running this
  rather than by flying around.

  What is modelled here instead of run for real: a miner is a delivery every
  so often (its hold, its mining rate and its sell time are the real config
  values, plus a travel time), and the trader is a simple "buy the best
  margin, sell it where it is dearest" loop. Everything about prices, stock,
  production and imports is the game's own code.

  Usage (from the repository root):

      luajit tools/economy-sim.lua
      luajit tools/economy-sim.lua --days 7 --stations 3 --miners 6
      luajit tools/economy-sim.lua --set trade.spread=0.2 --set production.timeScale=5
      luajit tools/economy-sim.lua --systems 3 --trader
      luajit tools/economy-sim.lua --trader --csv /tmp/economy.csv
      luajit tools/economy-sim.lua --watch "Siderite,Iron,Steel,Energy Cell"
      luajit tools/economy-sim.lua --config tools/economy-presets/tuning.lua
      luajit tools/economy-sim.lua --config tools/economy-presets/tuning.lua --days 1

  Options:
      --config FILE      read options from a Lua file returning a table keyed
                         by the option names below, without the dashes
                         ("own-all" may be written own_all): numbers and
                         strings are the value, true is a bare flag, false is
                         left out, and `set` is a list of "path=value" strings
                         or a table of path = value. They go in where --config
                         stands, so options after it win. tools/economy-presets/
                         holds the runs the settings were tuned with.
      --days N           days to simulate (default 2)
      --hours N          hours to simulate (overrides --days)
      --step S           seconds per step (default 2; smaller is slower, no
                         more accurate: production and imports are linear)
      --stations N       stations in each system (default 2)
      --systems N        star systems, linked by gates in a ring (default 1).
                         Each has its own stations, ores (a few of the belt
                         ores each, when more than one), miners and gate
                         haulers; the haulers' exports land at a neighbour's
                         stations, and its imports come out of a neighbour's
                         stock where it has them. The player's ship works
                         from the first system; --trader trades across all
                         of them, each jump --jump seconds
      --offscreen        with --systems, run every system but the first in
                         the background, as the game runs the systems the
                         player is not in (GalaxyEconomy), and report them
      --miners N         miners bringing ore in (default: the Secure
                         hostility level's miner count, Config.game.hostility)
      --workers N        workers docked at each station, on top of its standing
                         crew (default: the Secure level's worker count shared
                         over the stations). A line with no hands does not run.
      --trip S           seconds the player's ship (--trader, --prospector and
                         the like) spends flying per run (default 120)
      --npc-trip S       seconds an NPC spends on one leg: warp charge, the
                         flight and docking (default 60). The NPC miners fly
                         two a run, the gate haulers two a run each way
      --haulers N        traders calling at the system through its gates, each
                         bringing what the stations cannot make and are short
                         of, and taking their surplus out (Config.game.freight;
                         default: the level's trader count)
      --trader           run a trader between the stations and report its profit
      --prospector       run a miner-player (fill the hold, sell it) and report
                         its profit, to compare mining with hauling
      --crafter          rent a line at the first station, buy its inputs
                         there, run it and sell the output back: what the
                         player's own industry pays, and whether the station's
                         cut (factory.rentShare) leaves anything. It picks
                         the best of the schematics a new career owns
      --own-all          ...or of every schematic, as if all were bought
      --combat N         N lawful ships shot down an hour, by role in the mix
                         the Secure level spawns: each opens a rebuild order
                         for its parts at a station (Config.game.attrition),
                         which the station bids for and its lines make.
                         Reports how many were built from parts the system
                         supplied, how long a ship was out, and the parts used
      --level N          the hostility level (Config.game.hostility.levels; 1
                         Secure, 3 Contested, 4 Lawless) whose NPC mix the
                         miners, workers and --combat losses are drawn from
      --hideout          the last station is a pirate hideout: the pirates
                         lost in --combat are rebuilt there, the lawful ships
                         at the other stations
      --merchants N      pirate merchants calling at the hideout, each
                         unloading a cargo of parts (Config.game.manifests;
                         default: the level's count; 0 to see that supply cut)
      --pillage P        the share of the lawful haulers lost (--combat) that
                         pirates shot down and carried the cargo of home to
                         the hideout (default 0.75 with --hideout; 0 to see
                         that supply cut)
      --smart            the prospector picks, for each load, the system's ore with
                         the best bid standing (as a player reading the market
                         would) instead of one ore for the whole run
      --contractor       a player working the stations' contract boards (the
                         game's ContractBoard): of each board it takes the offer
                         paying best per hour -- procure (bought at the best
                         ask), mining (cut with the laser), courier (paid as the
                         game pays, with --jump seconds a jump) or escort (hull
                         damage per ambush, repaired) -- and reports its income
      --hunter           a player hunting the level's pirates (--level): a kill
                         every --hunt seconds while any are in the system, for
                         the bounty (economy.bounties) and the wreck's loot sold
                         to the stations, less the repairs of --damage hull
                         points a kill. The pirates come back as the game sends
                         them (npc.replenishInterval; at a hideout, rebuilt)
      --jump S           seconds a jump takes, for couriers (default 300)
      --hunt S           seconds to find, fight and loot a pirate (default 240)
      --damage P         hull points a fight costs (default 120)
      --repairs P        P hull points an hour repaired at the first station
                         (Repairs: its Gravewrought Plating, else dear): what a point
                         costs, and the plating it uses
      --seed N           the seed everything is drawn from (default 1)
      --seeds N          run N seeds (seed..seed+N-1) and report the spread of
                         the outcomes: income swings by a lot with which
                         recipes a system's stations happen to get
      --set path=value   override a Config.game value, e.g. trade.spread=0.2
      --watch "a,b,c"    the items the per-hour table shows (display names)
      --csv FILE         write the per-hour series as CSV
      --quiet            only the summary
      --recipes          print what every recipe is worth at equilibrium
                         prices (input value, output value, the station's cut,
                         credits an hour) and stop: which lines are worth
                         renting, and which recipes lose money as written
      --reprice [markup] suggest an equilibrium price for every item that has
                         a recipe, so that making it pays: the inputs' value
                         times `markup` (default 1.4), resolved up the chain
                         from the mined goods. Prints the lines to paste into
                         res/data/items.toml, and stops.
      --floor            with --reprice, only raise underpriced items (floor at
                         each item's current price instead of lowering already
                         profitable items)
      --rebalance [markup]
                         suggest input counts for every recipe so that a run
                         pays: inputs worth the outputs divided by `markup`
                         (default 1.4), keeping the inputs in proportion.
                         Legacy's quantities were never balanced against the
                         item prices -- most recipes destroy value as written.
                         Prints the counts for res/data/recipes.toml, and stops.
      --selftest         check the rebuild orders, the contracts they post and
                         the repairs on one station, and stop (exit 1 on a
                         failure)
      --help

  Read the summary for: lines that never ran (starved: their inputs have no
  source), prices pinned at the scarcity bounds (the target or the softness is
  wrong), stock running away (nothing consumes it), and the trader's profit
  per hour (whether hauling is worth the flying).
----------------------------------------------------------------------------]]

------------------------------------------------------------------------------
-- The game's Lua, with the engine stubbed out
------------------------------------------------------------------------------

---@type string
local repoRoot = (function()
    -- Run from anywhere: resolve the repository root from this file's path
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]economy%-sim%.lua$")
    return dir or "."
end)()

package.path = repoRoot .. "/tools/?.lua;" .. package.path
local HeadlessEconomy = require("lib.headless-economy")
local env = HeadlessEconomy.setup({ repoRoot = repoRoot })

local quiet = false
--- The report: always printed (`--quiet` only drops the per-hour table).
---@param fmt string
local function out(fmt, ...)
    print(select('#', ...) > 0 and string.format(fmt, ...) or fmt)
end

local Items = env.Items
local Productions = env.Productions
local SeedStub = env.SeedStub
local StockComponent = env.StockComponent
local ProductionComponent = env.ProductionComponent
local WorkforceComponent = env.WorkforceComponent
local OrderBookComponent = env.OrderBookComponent
local FakeEntity = env.makeEntity

local StationTradeSystem = require("Modules.Economy.Systems.StationTradeSystem")
local ProductionSystem = require("Modules.Economy.Systems.ProductionSystem")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerFactories = require("Modules.Economy.Managers.PlayerFactories")
local MarketSystem = require("Modules.Economy.Systems.MarketSystem")
-- Loaded, the stations want the parts of its rebuild orders (StationTradeSystem
-- looks for it), as in the game
local Attrition = require("Modules.Economy.Managers.Attrition")
local Repairs = require("Modules.Economy.Managers.Repairs")
local Manifests = require("Modules.Economy.Managers.Manifests")
local OreData = require("Shared.Data.OreData")
local Freight = require("Modules.Economy.Managers.Freight")
local Demand = require("Modules.Economy.Managers.Demand")
local HoldAccounting = require("economy-scenarios.hold-accounting")
local ScenarioRegistry = require("economy-scenarios.registry")

------------------------------------------------------------------------------
-- Arguments
------------------------------------------------------------------------------

-- The miner count a system of the level actually spawns (Secure unless
-- --level says), so the default run is the game's own supply of ore rather
-- than a number made up here.
---@param role string
---@param levelIndex? integer
---@return integer|nil
local function levelNpcs(role, levelIndex)
    local levels = Config.game.hostility and Config.game.hostility.levels --[[@as table<integer, { npcs?: table<string, integer> }>|nil]]
    local level = levels and levels[levelIndex or Config.game.hostility.homeLevel or 1]
    return level and level.npcs and level.npcs[role]
end
local defaultLevel = (Config.game.hostility and Config.game.hostility.homeLevel) or 1
local defaultMiners = levelNpcs("miner", defaultLevel) or 2
local defaultWorkers = levelNpcs("worker", defaultLevel) or 2

---@class (exact) SimCliArgs : EconomySimArgs
---@field step number
---@field levelSet boolean
---@field miners integer
---@field minersSet? boolean
---@field workers integer
---@field workersSet? boolean
---@field offscreen? boolean
---@field hideout? boolean
---@field merchants? integer
---@field pillage? number
---@field npcTrip number
---@field haulers? integer
---@field trader boolean
---@field prospector boolean
---@field crafter boolean
---@field ownAll? boolean
---@field combat number
---@field repairs number
---@field contractor boolean
---@field smart boolean
---@field hunter boolean
---@field jump number
---@field hunt number
---@field damage number
---@field recipes boolean
---@field reprice boolean
---@field floor boolean
---@field rebalance boolean
---@field markup number
---@field csv string|nil
---@field watch string|nil
---@field seeds integer

---@type SimCliArgs
local args = {
    hours = 48,
    step = 2,
    dt = 2,
    stations = 2,
    systems = 1,
    level = defaultLevel,
    levelSet = false,
    miners = defaultMiners,
    workers = defaultWorkers,
    trip = 120,
    npcTrip = 60,
    seed = 1,
    seeds = 1,
    trader = false,
    prospector = false,
    crafter = false,
    combat = 0,
    repairs = 0,
    contractor = false,
    smart = false,
    hunter = false,
    jump = 300,
    hunt = 240,
    damage = 120,
    recipes = false,
    reprice = false,
    floor = false,
    rebalance = false,
    markup = 1.4,
    csv = nil,
    watch = nil,
    quiet = false,
    selftest = false,
}
for _, plugin in ipairs(ScenarioRegistry.plugins) do
    args[plugin.argField] = false
end

---@param message string
local function fail(message)
    io.stderr:write("economy-sim: " .. message .. "\n")
    os.exit(1)
end

---@class (exact) SimCliOption
---@field flag string
---@field alias? string
---@field value? string
---@field kind string
---@field field? string
---@field optField? string
---@field apply? fun(v: boolean|number|string)
---@field help string

--- Single CLI option registry: drives flag parsing, --config key validation,
--- and --help text generation so CLI flags and help can never drift.
---@type SimCliOption[]
local OPTION_REGISTRY = {
    { flag = "--config", value = "FILE", kind = "config", help = "read options from a Lua preset file (tools/economy-presets/)" },
    { flag = "--days", value = "N", kind = "number", apply = function(v) args.hours = v * 24 end, help = "days to simulate (default 2)" },
    { flag = "--hours", value = "N", kind = "number", field = "hours", help = "hours to simulate (overrides --days)" },
    { flag = "--step", value = "S", kind = "number", field = "step", help = "reporting step in seconds (default 2; >2s sub-steps internally at <=2s)" },
    { flag = "--stations", value = "N", kind = "number", field = "stations", help = "stations in each system (default 2)" },
    { flag = "--systems", value = "N", kind = "number", field = "systems", help = "star systems linked by gates in a ring (default 1)" },
    { flag = "--offscreen", kind = "flag", field = "offscreen", help = "run non-home systems in background via GalaxyEconomy" },
    { flag = "--miners", value = "N", kind = "number", apply = function(v) args.miners = v --[[@as integer]]; args.minersSet = true end, help = "NPC miners per system (default: hostility level miner count)" },
    { flag = "--workers", value = "N", kind = "number", apply = function(v) args.workers = v --[[@as integer]]; args.workersSet = true end, help = "docked workers shared across stations (default: level worker count)" },
    { flag = "--level", value = "N", kind = "number", apply = function(v) args.level = v --[[@as integer]]; args.levelSet = true end, help = "hostility level (default " .. tostring(defaultLevel) .. ": 1 Secure, 3 Contested, 4 Lawless)" },
    { flag = "--hideout", kind = "flag", field = "hideout", help = "mark the last station in system 1 as a pirate hideout" },
    { flag = "--merchants", value = "N", kind = "number", field = "merchants", help = "pirate merchants calling at the hideout" },
    { flag = "--pillage", value = "P", kind = "number", field = "pillage", help = "share of lost lawful haulers pillaged by pirates (default 0.75)" },
    { flag = "--trip", value = "S", kind = "number", field = "trip", help = "seconds player ship spends flying per run (default 120)" },
    { flag = "--npc-trip", value = "S", kind = "number", field = "npcTrip", help = "seconds an NPC spends per flight leg (default 60)" },
    { flag = "--haulers", value = "N", kind = "number", field = "haulers", help = "gate haulers per system (default: level trader count)" },
    { flag = "--trader", kind = "flag", field = "trader", help = "run a trader arbitraging between stations" },
    { flag = "--prospector", kind = "flag", field = "prospector", help = "run a belt-mining prospector" },
    { flag = "--smart", kind = "flag", field = "smart", help = "prospector picks highest bid/cutTime ore each load" },
    { flag = "--crafter", kind = "flag", field = "crafter", help = "rent a station factory line and craft schematics" },
    { flag = "--own-all", kind = "flag", field = "ownAll", help = "allow --crafter to choose from all schematics" },
    { flag = "--combat", value = "N", kind = "number", field = "combat", help = "N ships lost per hour triggering Attrition rebuild orders" },
    { flag = "--repairs", value = "P", kind = "number", field = "repairs", help = "P hull points per hour repaired at Station 1" },
    { flag = "--contractor", kind = "flag", field = "contractor", help = "run a contract-board player actor (ContractBoard)" },
    { flag = "--hunter", kind = "flag", field = "hunter", help = "run a pirate bounty hunter actor" },
    { flag = "--jump", value = "S", kind = "number", field = "jump", help = "seconds per jump gate transit (default 300)" },
    { flag = "--hunt", value = "S", kind = "number", field = "hunt", help = "seconds per pirate hunt engagement (default 240)" },
    { flag = "--damage", value = "P", kind = "number", field = "damage", help = "hull points lost per combat engagement (default 120)" },
    { flag = "--seed", value = "N", kind = "number", field = "seed", help = "RNG seed (default 1)" },
    { flag = "--seeds", value = "N", kind = "number", field = "seeds", help = "run N seeds (seed..seed+N-1) and print aggregate table" },
    { flag = "--set", value = "path=value", kind = "set", help = "override a Config.game value, e.g. trade.spread=0.2" },
    { flag = "--watch", value = "\"a,b,c\"", kind = "string", field = "watch", help = "comma-separated item display names for per-hour table" },
    { flag = "--csv", value = "FILE", kind = "string", field = "csv", help = "write per-hour series as CSV" },
    { flag = "--quiet", kind = "flag", apply = function() quiet = true end, help = "print summary only (omit per-hour table)" },
    { flag = "--recipes", kind = "flag", field = "recipes", help = "print equilibrium recipe margins/payback and exit" },
    { flag = "--reprice", value = "[markup]", kind = "optional_number", field = "reprice", optField = "markup", help = "suggest equilibrium prices for made items and exit" },
    { flag = "--floor", kind = "flag", field = "floor", help = "with --reprice, only raise underpriced items" },
    { flag = "--rebalance", value = "[markup]", kind = "optional_number", field = "rebalance", optField = "markup", help = "suggest recipe input counts for markup and exit" },
    { flag = "--selftest", kind = "flag", field = "selftest", help = "run economy and scenario plugin self-tests and exit" },
    { flag = "--help", alias = "-h", kind = "help", help = "show this help text and exit" },
}

for _, plugin in ipairs(ScenarioRegistry.plugins) do
    OPTION_REGISTRY[#OPTION_REGISTRY + 1] = {
        flag = plugin.flag,
        kind = "flag",
        field = plugin.argField,
        help = plugin.help,
    }
end

---@type table<string, SimCliOption>
local OPTION_BY_FLAG = {}
for _, opt in ipairs(OPTION_REGISTRY) do
    OPTION_BY_FLAG[opt.flag] = opt
    if opt.alias then
        local alias = opt.alias --[[@as string]]
        OPTION_BY_FLAG[alias] = opt
    end
end

local function printHelp()
    print("economy-sim: headless Meridian economy simulator")
    print("")
    print("Usage (from the repository root):")
    print("    luajit tools/economy-sim.lua [options]")
    print("    luajit tools/economy-sim.lua --config tools/economy-presets/tuning.lua")
    print("")
    print("Options:")
    for _, opt in ipairs(OPTION_REGISTRY) do
        local label = opt.value and (opt.flag .. " " .. opt.value) or opt.flag
        if opt.alias then label = label .. ", " .. opt.alias end
        print(string.format("    %-24s %s", label, opt.help))
    end
end

--- Set `Config.game.a.b = value` from a `a.b=value` string.
---@param assignment string
local function applyOverride(assignment)
    local path, value = assignment:match("^([%w_%.]+)=(.+)$")
    if not path then fail("--set wants path=value, not '" .. assignment .. "'") end
    local target = Config.game --[[@as table<string, boolean|number|string|table<string, boolean|number|string>>]]
    ---@type string[]
    local keys = {}
    for key in (path:gmatch("[^%.]+") --[[@as fun(): string?]]) do
        keys[#keys + 1] = key
    end
    for i = 1, #keys - 1 do
        local nextTarget = target[keys[i]]
        if type(nextTarget) ~= "table" then fail("no such config table: " .. path) end
        target = nextTarget --[[@as table<string, boolean|number|string|table<string, boolean|number|string>>]]
    end
    local last = keys[#keys]
    if target[last] == nil then fail("no such config value: Config.game." .. path) end
    local number = tonumber(value)
    if number then
        target[last] = number
    elseif value == "true" or value == "false" then
        target[last] = value == "true"
    else
        target[last] = value
    end
end

--- Expand `--config FILE` into the options it stands for, in place, so the
--- rest of the parsing (and the child runs of --seeds) sees plain options.
do
    ---@type string[]
    local expanded = {}
    local i = 1
    while i <= #arg do
        if arg[i] == "--config" then
            local file = arg[i + 1]
            if not file then fail("--config wants a file") end
            local chunk, err = loadfile(file)
            if not chunk then fail("--config: " .. tostring(err)) end
            assert(chunk)
            local ok, conf = pcall(chunk)
            if not ok or type(conf) ~= "table" then
                fail("--config: " .. file .. " must return a table" .. (ok and "" or (": " .. tostring(conf))))
            end
            local confTbl = conf --[[@as table<string, boolean|number|string|table<string|integer, string|number|boolean>>]]
            -- In a fixed order, so the same file always means the same run
            ---@type string[]
            local keys = {}
            for key in pairs(confTbl) do
                if type(key) ~= "string" then fail("--config: keys are option names, not " .. tostring(key)) end
                keys[#keys + 1] = key
            end
            table.sort(keys)
            for _, key in ipairs(keys) do
                local value = confTbl[key]
                local flag = "--" .. key:gsub("_", "-")
                if key == "set" then
                    if type(value) ~= "table" then fail("--config: set is a list or a table") end
                    ---@type string[]
                    local sets = {}
                    for k, v in pairs(value --[[@as table<string|integer, string|number|boolean>]]) do
                        sets[#sets + 1] = type(k) == "number" and tostring(v) or (k .. "=" .. tostring(v))
                    end
                    table.sort(sets)
                    for _, assignment in ipairs(sets) do
                        expanded[#expanded + 1] = "--set"
                        expanded[#expanded + 1] = assignment
                    end
                elseif value == true then
                    expanded[#expanded + 1] = flag
                elseif value ~= false then
                    expanded[#expanded + 1] = flag
                    expanded[#expanded + 1] = tostring(value)
                end
            end
            i = i + 2
        else
            expanded[#expanded + 1] = arg[i]
            i = i + 1
        end
    end
    for index = #arg, 1, -1 do rawset(arg, index, nil) end
    for index, value in ipairs(expanded) do rawset(arg, index, value) end
end

---@type string[]
local overrides = {}
do
    local i = 1
    while i <= #arg do
        local a = arg[i]
        local opt = OPTION_BY_FLAG[a]
        if not opt then fail("unknown option " .. a .. " (try --help)") end
        local function nextArg()
            i = i + 1
            if not arg[i] then fail(a .. " wants a value") end
            return arg[i]
        end
        if opt.kind == "help" then
            printHelp()
            os.exit(0)
        elseif opt.kind == "flag" then
            if opt.apply then opt.apply(true) elseif opt.field then args[opt.field] = true end
        elseif opt.kind == "number" then
            local raw = nextArg()
            local num = tonumber(raw)
            if not num then fail(a .. " wants a number, not '" .. tostring(raw) .. "'") end
            if opt.apply then opt.apply(num --[[@as number]]) elseif opt.field then args[opt.field] = num end
        elseif opt.kind == "string" then
            local raw = nextArg()
            if opt.apply then opt.apply(raw) elseif opt.field then args[opt.field] = raw end
        elseif opt.kind == "optional_number" then
            if opt.field then args[opt.field] = true end
            local following = arg[i + 1]
            if following and tonumber(following) and opt.optField then
                args[opt.optField] = tonumber(following)
                i = i + 1
            end
        elseif opt.kind == "set" then
            overrides[#overrides + 1] = nextArg()
        end
        i = i + 1
    end
end
for _, assignment in ipairs(overrides) do applyOverride(assignment) end
if not Config.game.hostility.levels[args.level] then fail("no hostility level " .. tostring(args.level)) end
if args.levelSet then
    if not args.minersSet then args.miners = levelNpcs("miner", args.level) or 0 end
    if not args.workersSet then args.workers = levelNpcs("worker", args.level) or 0 end
end
args.merchants = args.merchants or levelNpcs("pirateMerchant", args.level) or 0
args.haulers = args.haulers or levelNpcs("trader", args.level) or 0
args.pillage = args.pillage or 0.75

------------------------------------------------------------------------------
-- --rebalance: what would a recipe have to eat for making it to pay?
------------------------------------------------------------------------------

if args.rebalance then
    local markup = args.markup
    ---@param entries { item: ItemDefinition, count: integer }[]
    ---@param counts? integer[]
    ---@return number
    local function value(entries, counts)
        local total = 0
        for index, entry in ipairs(entries) do
            local count = counts and counts[index] or entry.count
            total = total + (entry.item.startEquilibriumPrice or Config.game.trade.defaultPrice) * count
        end
        return total
    end
    out("Input counts at a markup of %.2f: what each recipe should eat for a run", markup)
    out("to be worth making at the item prices in items.toml. The inputs keep")
    out("their proportions and never fall below one.")
    out("")
    for _, recipe in ipairs(Productions:getAll()) do
        local outValue = value(recipe.outputs)
        local inValue = value(recipe.inputs)
        if inValue > 0 then
            local target = outValue / markup
            local factor = target / inValue
            ---@type integer[]
            local counts = {}
            local newValue = 0
            for index, entry in ipairs(recipe.inputs) do
                counts[index] = math.max(1, math.floor(entry.count * factor + 0.5))
                newValue = newValue + (entry.item.startEquilibriumPrice
                    or Config.game.trade.defaultPrice) * counts[index]
            end
            ---@type string[]
            local parts = {}
            for index, entry in ipairs(recipe.inputs) do
                parts[#parts + 1] = string.format("%s x%d (was %d)",
                    entry.item.displayName, counts[index], entry.count)
            end
            out("    %-32s out %7d  in %7d -> %7d  (x%.2f)", recipe.displayName,
                outValue, inValue, newValue, outValue / math.max(1, newValue))
            out("        %s", table.concat(parts, ", "))
        else
            out("    %-32s out %7d  in       0  (nothing to scale)", recipe.displayName, outValue)
        end
    end
    os.exit(0)
end

------------------------------------------------------------------------------
-- --reprice: what would each made thing have to be worth for making it to pay?
------------------------------------------------------------------------------

if args.reprice then
    local markup = args.markup
    -- Waste is priced as scrap, not derived: it is an output nobody wants and
    -- an input to the recycler, so deriving it would chase its own tail.
    local fixedGroups = { ["Waste"] = true, ["Ore"] = true, ["Raw Materials"] = true, ["Gases"] = true,
                          ["Consumable"] = true, ["Currency"] = true }
    ---@type table<integer, number>
    local price = {}
    ---@type table<integer, number>
    local basePrice = {}
    for id = 1, 1000 do
        local def = Items:getDefinition(id)
        if def then
            local p = def.startEquilibriumPrice or Config.game.trade.defaultPrice
            price[id] = p
            basePrice[id] = p
        end
    end

    --- The recipe that makes an item, if any (the first one found).
    ---@type table<integer, ProductionDefinition>
    local maker = {}
    for _, recipe in ipairs(Productions:getAll()) do
        for _, entry in ipairs(recipe.outputs) do
            if not fixedGroups[entry.item.group] and not maker[entry.item.id] then
                maker[entry.item.id] = recipe
            end
        end
    end

    -- Several passes, so a chain (silicon -> glassiron -> ship sensor) settles
    for _ = 1, 8 do
        for id, recipe in pairs(maker) do
            ---@type number
            local inputCost = 0
            for _, entry in ipairs(recipe.inputs) do
                inputCost = inputCost + (price[entry.item.id] or 0) * entry.count
            end
            -- What the run's other outputs are already worth comes off the
            -- cost; the rest has to be carried by this one, with the markup
            ---@type number, number
            local others, count = 0, 0
            for _, entry in ipairs(recipe.outputs) do
                if entry.item.id == id then
                    count = entry.count
                else
                    others = others + (price[entry.item.id] or 0) * entry.count
                end
            end
            if count > 0 then
                ---@type number
                local target = (inputCost * (markup --[[@as number]]) - others) / count
                if args.floor then
                    price[id] = math.max(basePrice[id] or 1, math.ceil(target))
                else
                    price[id] = math.max(1, math.ceil(target))
                end
            end
        end
    end

    out("Suggested equilibrium prices at a markup of %.2f%s: what a made thing has",
        markup, args.floor and " (floor-only)" or "")
    out("to be worth for a line that makes it to pay for its inputs, its")
    out("by-products and the station's cut. Paste into res/data/items.toml.")
    out("")
    out("    %-24s %-20s %8s %8s", "item", "group", "now", "suggest")
    ---@type integer[]
    local ids = {}
    for id in pairs(maker) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local def = assert(Items:getDefinition(id))
        local now = def.startEquilibriumPrice or 0
        local suggested = price[id]
        if suggested ~= now then
            out("    %-24s %-20s %8d %8d   <- x%.1f", def.displayName, def.group, now, suggested,
                now > 0 and suggested / now or 0)
        else
            out("    %-24s %-20s %8d %8d", def.displayName, def.group, now, suggested)
        end
    end
    out("")
    out("Mined and raw goods, gases, consumables and waste are left alone: they")
    out("are what the chain starts from, and what nobody wants at the end of it.")
    os.exit(0)
end

------------------------------------------------------------------------------
-- --recipes: is a recipe worth running at all?
------------------------------------------------------------------------------

if args.recipes then
    local cfg = Config.game.factory
    ---@param entries { item: ItemDefinition, count: integer }[]
    ---@return number
    local function value(entries)
        local total = 0
        for _, entry in ipairs(entries) do
            total = total + (entry.item.startEquilibriumPrice or Config.game.trade.defaultPrice) * entry.count
        end
        return total
    end
    out("Every recipe at equilibrium prices. `margin` is what a run adds,")
    out("before the station's cut (`fee`); `cr/h` is the margin less the fee over")
    out("the run's duration, scaled by production.timeScale (%.0fx).",
        Config.game.production.timeScale)
    out("")
    local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
    out("    %-32s %-11s %8s %8s %8s %7s %9s  %-4s %9s %7s", "recipe", "class", "in", "out", "margin", "fee", "cr/h",
        "rent", "licence", "payback")
    ---@type { recipe: ProductionDefinition, inValue: number, outValue: number, margin: number, fee: number, perHour: number }[]
    local rows = {}
    for _, recipe in ipairs(Productions:getAll()) do
        local inValue, outValue = value(recipe.inputs), value(recipe.outputs)
        local fee = math.max(cfg.rentMinFee, math.ceil(outValue * cfg.rentShare))
        local perHour = (outValue - inValue - fee) * 3600
            / (recipe.duration / Config.game.production.timeScale)
        rows[#rows + 1] = {
            recipe = recipe, inValue = inValue, outValue = outValue,
            margin = outValue - inValue, fee = fee, perHour = perHour,
        }
    end
    table.sort(rows, function(a, b) return a.perHour > b.perHour end)
    for _, row in ipairs(rows) do
        local rentable = PlayerFactories.isRentable(row.recipe)
        local licence, payback = "", ""
        if rentable then
            local cost = PlayerBlueprints.licenseCost(row.recipe)
            local net = row.margin - row.fee
            licence = tostring(cost)
            payback = net > 0 and string.format("%.0f runs", cost / net) or "never"
        end
        out("    %-32s %-11s %8d %8d %8d %7d %9.0f  %-4s %9s %7s", row.recipe.displayName, row.recipe.class,
            row.inValue, row.outValue, row.margin, row.fee, row.perHour, rentable and "yes" or "-", licence, payback)
    end
    out("")
    out("`rent`: whether a player can rent a line for it (stations run the rest);")
    out("`licence` what its permanent schematic costs (factory.licence) and `payback`")
    out("the runs it takes to earn that back at these prices.")
    out("A negative margin means the recipe destroys value as written: renting it")
    out("only pays where the scarcity pricing differs enough between what it eats")
    out("and what it makes (buy the input at a glutted station, sell the output")
    out("where it is short).")
    os.exit(0)
end

------------------------------------------------------------------------------
-- --selftest: the rebuild orders, the contracts they post and the repairs,
-- end to end on one station (no engine)
------------------------------------------------------------------------------

if args.selftest then
    local failed = 0
        ---@param cond boolean|nil
        ---@param msg string
        local function check(cond, msg)
            if cond then out("ok    %s", msg) else failed = failed + 1 out("FAIL  %s", msg) end
        end
    rawset(package.loaded, "Modules.NPC.Reputation", { modify = function() end })
    local ContractBoard = require("Modules.Economy.Managers.ContractBoard")

    local rng = RNG.Create(5)
    local station = FakeEntity("S1")
    station:add(StockComponent())
    station:add(WorkforceComponent(3))
    ProductionSystem:assign(station, rng, true, {})
    station:add(OrderBookComponent())
    StationTradeSystem:stock(station, rng, {})
    local stock = station:get(StockComponent)
    assert(stock ~= nil, "station stock component missing")
    local steel = Items:getByName("Steel")
    assert(steel ~= nil, "Steel item missing")
    local plating = Repairs.platingItem()
    assert(plating ~= nil, "Repairs.platingItem() returned nil")
    local turret = Items:getByName("Ember Repeater")
    assert(turret ~= nil, "Ember Repeater item missing")
    check(plating ~= nil, "Repairs.platingItem() resolves an item")

    -- Empty the shelves of the security bill so the order has to wait
    for _, e in ipairs(Attrition.bill("security") or {}) do stock:remove(e.item.id, 1e9) end
    local priceBefore = StationTradeSystem:basePrice(station, turret.id)
    local targetBefore = StationTradeSystem:targetStock(station, turret.id)

    Attrition:reset()
    check(Attrition:lose("pirate", {}) == nil, "a pirate is not rebuilt where there is no hideout")
    local order = Attrition:lose("security", { station }, "Security 1")
    check(order ~= nil, "a lost patrol opens an order")
    assert(order ~= nil)
    check(Attrition:open("security") == 1, "the role has one ship building")
    check(Attrition:wanted(station, turret.id) == 2, "the station wants 2 pulse turrets")
    check(StationTradeSystem:trades(station, turret.id), "the station deals in the parts now")
    check(StationTradeSystem:targetStock(station, turret.id) == targetBefore + 2, "its target rises by what is wanted")
    check(StationTradeSystem:basePrice(station, turret.id) >= priceBefore, "the part is valued at least as high")

    -- Haulers bring what a station is short of and the system cannot make,
    -- but not the parts a rebuild order wants (the order waits for them)
    local _, imports = Freight.importRun({ station }, rng)
    local importsTurret = false
    for _, o in ipairs(imports or {}) do importsTurret = importsTurret or o.id == turret.id end
    check(imports ~= nil and #imports > 0, "a hauler brings an import run")
    check(not importsTurret, "no import of a wanted part")

    -- The board asks for the parts
    local dockRaw = { key = "s1", label = "S1", entity = station, faction = "trader" }
    local dock = dockRaw --[[@as StationDock]]
    local gameRaw = { simTime = 0, currentSystemId = 1 }
    local game = gameRaw --[[@as Meridian]]
    local offer = ContractBoard:draw(game, dock, "procure")
    check(offer and offer.rebuild, "procure offer comes from the rebuild order: " .. tostring(offer and offer.title))
    assert(offer ~= nil and offer.itemId ~= nil and offer.units ~= nil)

    -- Delivering it fills the order
    local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
    PlayerCargo:reset()
    local hold = PlayerCargo:get()
    hold:setCapacity(nil)
    hold:add(offer.itemId, offer.units)
    ContractBoard:reset()
    ContractBoard.contracts = { offer }
    offer.issuerKey = "s1"
    local neededBefore = order.needs[offer.itemId] or 0
    local ok, why = ContractBoard:deliver(game, dock, offer)
    check(ok, "contract delivered" .. (why and (": " .. why) or ""))
    Attrition:update(1)
    -- (A contract is capped at procure.value: it may bring part of the need)
    check((order.needs[offer.itemId] or 0) == math.max(0, neededBefore - offer.units),
        string.format("delivered parts went into the order (%d of %d)", offer.units, neededBefore))

    -- Give it the rest and it builds after buildSeconds
    for _, e in ipairs(Attrition.bill("security") or {}) do stock:add(e.item.id, e.count) end
    Attrition:update(1)
    check(next(order.needs) == nil, "every part taken")
    local done = Attrition:update(Config.game.attrition.buildSeconds + 1)
    check(#done == 1 and not done[1].shippedIn, "built from local parts")
    check(Attrition:open("security") == 0, "the replacement can come")
    check(Attrition:wanted(station, turret.id) == 0, "nothing more wanted")

    -- An order nobody supplies is shipped in after maxWait
    for _, e in ipairs(Attrition.bill("trader") or {}) do stock:remove(e.item.id, 1e9) end
    Attrition:lose("trader", { station })
    done = Attrition:update(Config.game.attrition.maxWait + 1)
    check(#done == 1 and done[1].shippedIn, "an unsupplied order is shipped in at the deadline")

    -- Repairs use plating, and get dear without it
    if plating then
        local perPlate = Config.game.economy.hullPerPlating
        local firstRepair = math.floor(perPlate * 1.2)
        local leftover = 2 * perPlate - firstRepair
        local secondRepair = 2 * perPlate
        stock:remove(plating.id, 1e9)
        stock:add(plating.id, 2)
        stock.platingCredit = 0
        local q = Repairs:quote(station, firstRepair)
        check(q.platedPoints == firstRepair and q.plates == 2 and q.dearPoints == 0,
            string.format("%d points from 2 plates", firstRepair))
        Repairs:apply(station, firstRepair)
        check(stock:count(plating.id) == 0 and stock.platingCredit == leftover,
            string.format("plates used, %d points of credit kept", leftover))
        q = Repairs:quote(station, secondRepair)
        check(q.platedPoints == leftover and q.dearPoints == secondRepair - leftover,
            string.format("credit covers %d, the rest dear", leftover))
        check(q.cost == math.ceil(leftover * q.perPoint + (secondRepair - leftover) * q.dearPerPoint), "cost adds up")
        check(Repairs:affordable(station, 1000, 100) < 1000, "100 credits do not pay for 1000 points")
    end
    -- A hideout: pirates rebuilt there, its parts from the pirate merchants
    local den = FakeEntity("Den")
    den:add(StockComponent())
    den:add(WorkforceComponent(3))
    ProductionSystem:assign(den, rng, false, {})
    den:add(OrderBookComponent())
    StationTradeSystem:stock(den, rng, {})
    den.isHideout = true
    local denStock = den:get(StockComponent)
    assert(denStock ~= nil, "den stock component missing")
    for _, e in ipairs(Attrition.bill("pirate") or {}) do denStock:remove(e.item.id, 1e9) end
    Attrition:reset()
    local pirateOrder = Attrition:lose("pirate", { den })
    check(pirateOrder ~= nil and pirateOrder.station == den, "a lost pirate is rebuilt at the hideout")
    assert(pirateOrder ~= nil)
    check(Attrition:open("pirate") == 1, "its replacement waits")
    check(Freight.importRun({ den }, rng) == nil, "no lawful imports at a hideout")
    local load = Manifests.roll("pirateMerchant", rng)
    ---@type table<integer, integer>
    local carries = {}
    for _, entry in ipairs(load or {}) do carries[entry.id] = entry.units end
    check(load and (carries[turret.id] or 0) >= 1 and (carries[steel.id] or 0) >= 15,
        "a pirate merchant carries the pirates' parts: " .. Manifests.worth(load) .. " credits' worth")
    local worth = Manifests.unload(den, load)
    check(worth > 0, "it unloads them at the hideout")
    Attrition:update(1)
    check(next(pirateOrder.needs) == nil, "the merchant's parts fill the order")

    -- Wrecks: 20-30% of what a ship carried comes through
    local haulerRaw = { manifest = { { id = steel.id, units = 100 } }, cargo = { itemId = turret.id, count = 10 },
                        plunder = { { id = steel.id, units = 100 } } }
    local hauler = haulerRaw --[[@as NpcRecord]]
    local lo, hi = 1e9, 0
    for _ = 1, 50 do
        local survived = Manifests.survivors(hauler, rng)
        local s = 0
        for _, entry in ipairs(survived) do if entry.id == steel.id then s = entry.units end end
        lo, hi = math.min(lo, s), math.max(hi, s)
    end
    check(lo >= 40 and hi <= 60 and hi > lo, string.format("20-30%% of 200 steel survives a wreck (%d-%d)", lo, hi))
    for _, row in ipairs(StationTradeSystem:listing(station)) do stock:add(row.item.id, 1e6) end
    local _, exports = Freight.exportRun({ station }, rng)
    check(exports ~= nil and Manifests.worth(exports) >= Config.game.freight.minExportWorth,
        "a hauler takes a surplus out: " .. Manifests.worth(exports or {}) .. " credits' worth")
    -- The markets beyond fill up with a good, and work through it
    local glutted = exports and exports[1]
    local takes = glutted and Freight.galaxyTakes(glutted.id) or 0
    for _ = 1, 40 do
        local _, run = Freight.exportRun({ station }, rng)
        if run then Freight.arriveAt(nil, run) end
    end
    local shipped = glutted and (Freight.glut[glutted.id] or 0) or 0
    check(glutted ~= nil and shipped <= takes + 1,
        string.format("the markets beyond take no more than %d units of a good (%d)", takes, shipped))
    Freight.update(Config.game.freight.galaxyHours * 3600)
    local after = glutted and (Freight.glut[glutted.id] or 0) or 0
    check(math.abs(after - shipped / 2) < shipped * 0.01 + 1, "and work through half of it in galaxyHours")
    Freight.reset()

    -- Demand: people use the basket, ships their upkeep, builders their bill
    Demand:reset()
    local water = Items:getByName("Water")
    assert(water ~= nil, "Water item missing")
    stock:set(water.id, 1000)
    local site = Demand:site(station)
    Demand:update({ station }, 3600, rng)
    local per = 0
    for _, e in ipairs(Config.game.demand.population.basket) do if e[1] == "Water" then per = e[2] end end
    local used = 1000 - stock:count(water.id)
    check(math.abs(used - per * site.base / 1000) <= 1,
        string.format("%d people use %d water an hour (%d)", site.base, per * site.base / 1000, used))
    check(Demand:targetExtra(station, water.id) > 0 and StationTradeSystem:trades(station, water.id),
        "a station keeps a stock of what its people use")
    stock:set(water.id, 0)
    local before = site.population
    for _ = 1, 10 do Demand:update({ station }, 3600, rng) end
    check(site.population < before, "short of water, people leave")
    local cells = Items:getByName("Energy Cell")
    assert(cells ~= nil, "Energy Cell item missing")
    stock:set(cells.id, 1000)
    Demand:resupply(station, 2, rng)
    check(stock:count(cells.id) < 1000, "a ship docking draws its fuel")
    Demand.nextProject = 0
    Demand:update({ station }, Config.game.demand.tick, rng)
    local project = Demand.projects[1]
    check(project ~= nil and project.station == station, "a station starts an expansion")
    local roomBefore = site.room
    for id in pairs(project and project.needs or {}) do stock:add(id, 1e5) end
    Demand:update({ station }, Config.game.demand.tick, rng)
    check(#Demand.projects == 0 and site.room > roomBefore, "built, it has room for more people")
    Demand:reset()
    local into = { { id = steel.id, units = 5 } }
    Manifests.merge(into, { { id = steel.id, units = 3 }, { id = turret.id, units = 1 } })
    check(#into == 2 and into[1].units == 8, "plunder piles up by item")
    for _, e in ipairs(Attrition.bill("pirate") or {}) do denStock:remove(e.item.id, 1e9) end
    local funded = Attrition:lose("pirate", { den })
    assert(funded ~= nil, "funded pirate order missing")
    Attrition:fund(den, 100000)
    Attrition:update(1)
    check(next(funded.needs) == nil, "fenced plunder buys the parts a rebuild wants")
    check(Attrition:fundsAt(den) < 100000 and Attrition:fundsAt(den) > 90000, "and the rest is put by")
    -- Per-hideout merchant resupply cooldown and plunder-funded cargo scaling
    check(Attrition:canResupply(den, 0), "hideout accepts its first merchant delivery")
    local bonus, subsidy = Manifests.plunderBonus(den)
    check(bonus > 0 and subsidy > 0, "fenced plunder funds a larger merchant load")
    local baseWorth = Manifests.worth(Manifests.roll("pirateMerchant", rng))
    local boostedWorth = Manifests.worth(Manifests.roll("pirateMerchant", rng, bonus))
    check(boostedWorth > baseWorth, "plunder-backed merchant carries more parts than baseline")
    local fundsBeforeSpend = Attrition:fundsAt(den)
    local spent = Attrition:spend(den, subsidy)
    check(spent > 0 and Attrition:fundsAt(den) < fundsBeforeSpend, "plunder subsidy is deducted on delivery")
    Attrition:recordResupply(den, 100)
    check(not Attrition:canResupply(den, 100 + Config.game.hideouts.merchantPlunderCooldown - 1),
        "hideout rejects another delivery during plunder-funded cooldown")
    check(Attrition:canResupply(den, 100 + Config.game.hideouts.merchantPlunderCooldown),
        "plunder funds unlock earlier resupply once plunder cooldown elapses")
    Attrition:spend(den, Attrition:fundsAt(den))
    check(not Attrition:canResupply(den, 100 + Config.game.hideouts.merchantCooldown - 1),
        "without plunder funds, hideout waits the full baseline cooldown")
    check(Attrition:canResupply(den, 100 + Config.game.hideouts.merchantCooldown),
        "hideout accepts again once baseline cooldown elapses")

    -- Hulls wait in berths: a hangar holds them whatever their mass
    local hangar = StockComponent(Config.game.factory.hangarCapacity)
    hangar:setBerths(true)
    local compact = Items:getByName("Griffin Hull")
    assert(compact ~= nil, "Griffin Hull item missing")
    check(StockComponent(Config.game.factory.hangarCapacity):getRoomFor(compact.id) == 0,
        "a hold without berths has no room for a Compact hull")
    check(hangar:add(compact.id, 2) == 2, "a hangar berths two Compact hulls")
    check(hangar:getUsedMass() == 0 and hangar:getRoomFor(steel.id) > 0, "berthed hulls take none of its mass")

    -- Licences pay back according to class and output-value tier
    local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
    local Class = require("Shared.Types.ProductionDefinition").Class
    ---@type ProductionDefinition|nil
    local turretLine
    ---@type ProductionDefinition|nil
    local anchorKit
    ---@type ProductionDefinition|nil
    local cavernBore
    ---@type ProductionDefinition|nil
    local nuclearReactor
    ---@type ProductionDefinition|nil
    local fusionReactor
    ---@type ProductionDefinition|nil
    local solarArray
    ---@type ProductionDefinition|nil
    local wasteRecycler
    for _, r in ipairs(Productions:getAll()) do
        if r.displayName == "Ember Repeater" then turretLine = r end
        if r.displayName == "Hideout Anchor Kit Assembly" then anchorKit = r end
        if r.displayName == "Cavern Bore" then cavernBore = r end
        if r.displayName == "Nuclear Reactor" then nuclearReactor = r end
        if r.displayName == "Fusion Reactor" then fusionReactor = r end
        if r.displayName == "Solar Energy Array" then solarArray = r end
        if r.displayName == "Waste Recycler" then wasteRecycler = r end
    end
    check(turretLine ~= nil, "Ember Repeater recipe exists")
    if turretLine then
        local cost = PlayerBlueprints.licenseCost(turretLine)
        local net = PlayerBlueprints.runMargin(turretLine)
        check(math.abs(cost / net - Config.game.factory.licence.paybackRuns.Factory) < 0.6,
            string.format("the Ember Repeater licence (%d) pays back in %.1f runs", cost, cost / net))
    end
    local licenceCfg = Config.game.factory.licence
    local allTiersHavePowerplant = licenceCfg.paybackTiers ~= nil and #licenceCfg.paybackTiers > 0
    for _, tier in ipairs(licenceCfg.paybackTiers or {}) do
        if not tier.Powerplant then allTiersHavePowerplant = false end
    end
    check(licenceCfg.paybackRuns.Powerplant ~= nil and allTiersHavePowerplant,
        "GameConfig factory.licence defines explicit Powerplant paybackRuns and paybackTiers")

    -- Recipe balance bounds: markup and credit-per-hour ceilings
    -- Ceiling reflects factory.rentShare = 0.03 (raised from 750k at rentShare = 0.05)
    local RECIPE_BALANCE_LIMITS = { maxMarkup = 2.0, maxCrPerHour = 820000 }
    ---@param recipeList ProductionDefinition[]
    ---@param limits { maxMarkup: number, maxCrPerHour: number }
    ---@return string[]
    local function auditRecipeBalance(recipeList, limits)
        local cfg = Config.game.factory
        local ts = Config.game.production.timeScale
        ---@type string[]
        local violations = {}
        ---@param entries { item: ItemDefinition, count: integer }[]|nil
        ---@return number
        local function entriesValue(entries)
            local total = 0
            for _, entry in ipairs(entries or {}) do
                total = total + (entry.item.startEquilibriumPrice or Config.game.trade.defaultPrice) * entry.count
            end
            return total
        end
        for _, recipe in ipairs(recipeList) do
            local inValue = entriesValue(recipe.inputs)
            local outValue = entriesValue(recipe.outputs)
            local fee = math.max(cfg.rentMinFee, math.ceil(outValue * cfg.rentShare))
            local net = outValue - inValue - fee
            local rentable = PlayerFactories.isRentable(recipe)
            if net > 0 then
                if inValue > 0 then
                    local markup = outValue / inValue
                    if markup > limits.maxMarkup then
                        violations[#violations + 1] = string.format(
                            "%s: markup %.2fx exceeds %.2fx", recipe.displayName, markup, limits.maxMarkup)
                    end
                end
                if rentable then
                    local perHour = net * 3600 / (recipe.duration / ts)
                    if perHour > limits.maxCrPerHour then
                        violations[#violations + 1] = string.format(
                            "%s: %.0f cr/h exceeds %.0f cr/h", recipe.displayName, perHour, limits.maxCrPerHour)
                    end
                end
            end
        end
        return violations
    end

    local balanceViolations = auditRecipeBalance(Productions:getAll(), RECIPE_BALANCE_LIMITS)
    check(#balanceViolations == 0,
        #balanceViolations == 0
            and string.format("all recipes within balance bounds (markup <= %.1fx, rentable <= %d cr/h)",
                RECIPE_BALANCE_LIMITS.maxMarkup, RECIPE_BALANCE_LIMITS.maxCrPerHour)
            or ("recipe balance violations: " .. table.concat(balanceViolations, "; ")))

    -- Every recipe returned by PlayerFactories:offered() is covered by PlayerFactories.isRentable()
    local offeredRecipes = PlayerFactories:offered(station, "s1")
    ---@type table<integer, boolean>
    local offeredIds = {}
    ---@type string[]
    local uncoveredOffered = {}
    for _, rec in ipairs(offeredRecipes) do
        offeredIds[rec.id] = true
        if not PlayerFactories.isRentable(rec) then
            uncoveredOffered[#uncoveredOffered + 1] = rec.displayName
        end
    end
    check(#offeredRecipes > 0 and #uncoveredOffered == 0,
        string.format("auditRecipeBalance covers all %d recipes returned by PlayerFactories:offered()", #offeredRecipes))
    check(nuclearReactor ~= nil and offeredIds[nuclearReactor.id] == true,
        "Nuclear Reactor is offered for NPC station rental")
    check(fusionReactor ~= nil and offeredIds[fusionReactor.id] == true,
        "Fusion Reactor is offered for NPC station rental")
    check(solarArray ~= nil and not offeredIds[solarArray.id] and not PlayerFactories.isRentable(solarArray),
        "Solar Energy Array is excluded from NPC station rental")
    check(wasteRecycler ~= nil and not offeredIds[wasteRecycler.id] and not PlayerFactories.isRentable(wasteRecycler),
        "Waste Recycler is excluded from NPC station rental")

    -- High-tier and Powerplant schematic licence payback takes at least 15 real minutes
    ---@param recipe ProductionDefinition
    ---@return number
    local function paybackRealMinutes(recipe)
        local cost = PlayerBlueprints.licenseCost(recipe)
        local net = PlayerBlueprints.runMargin(recipe)
        if net <= 0 then return math.huge end
        local runRealMin = (recipe.duration / Config.game.production.timeScale) / 60
        return (cost / net) * runRealMin
    end
    for _, named in ipairs({
        { "Hideout Anchor Kit Assembly", anchorKit },
        { "Cavern Bore", cavernBore },
        { "Nuclear Reactor", nuclearReactor },
        { "Fusion Reactor", fusionReactor },
    }) do
        local label, rec = named[1], named[2]
        check(rec ~= nil, label .. " recipe exists")
        if rec then
            local mins = paybackRealMinutes(rec)
            check(mins >= 15.0, string.format("%s licence payback %.1f real min (>= 15.0)", label, mins))
        end
    end

    -- Synthetic recipes violating markup or cr/h ceilings must be caught
    local synthMarkupRaw = {
        displayName = "Synthetic Markup Outlier",
        class = Class.Factory,
        duration = 10000,
        inputs = { { item = { startEquilibriumPrice = 100 }, count = 10 } },
        outputs = { { item = { startEquilibriumPrice = 5000 }, count = 1 } },
    }
    local synthMarkup = synthMarkupRaw --[[@as ProductionDefinition]]
    local synthMarkupHits = auditRecipeBalance({ synthMarkup }, RECIPE_BALANCE_LIMITS)
    check(#synthMarkupHits == 1 and synthMarkupHits[1]:find("markup", 1, true) ~= nil,
        "balance audit catches synthetic markup outlier")

    local synthCphRaw = {
        displayName = "Synthetic Cr/h Outlier",
        class = Class.Factory,
        duration = 10,
        inputs = { { item = { startEquilibriumPrice = 1000 }, count = 10 } },
        outputs = { { item = { startEquilibriumPrice = 16000 }, count = 1 } },
    }
    local synthCph = synthCphRaw --[[@as ProductionDefinition]]
    local synthCphHits = auditRecipeBalance({ synthCph }, RECIPE_BALANCE_LIMITS)
    check(#synthCphHits == 1 and synthCphHits[1]:find("cr/h", 1, true) ~= nil,
        "balance audit catches synthetic cr/h outlier")

    local synthPowerCphRaw = {
        displayName = "Synthetic Powerplant Cr/h Outlier",
        class = Class.Powerplant,
        duration = 10,
        inputs = { { item = { startEquilibriumPrice = 1000, group = "Consumable" }, count = 10 } },
        outputs = { { item = { startEquilibriumPrice = 16000 }, count = 1 } },
    }
    local synthPowerCph = synthPowerCphRaw --[[@as ProductionDefinition]]
    local synthPowerCphHits = auditRecipeBalance({ synthPowerCph }, RECIPE_BALANCE_LIMITS)
    check(#synthPowerCphHits == 1 and synthPowerCphHits[1]:find("cr/h", 1, true) ~= nil,
        "balance audit catches synthetic Powerplant cr/h outlier")

    local q = Repairs:quote(nil, 100)
    check(q.cost == math.ceil(100 * Config.game.economy.hullRepairCost * Config.game.economy.noPlatingMarkup), "no station: dear rate")

    -- Modular scenario plugin self-tests (exploration + progression loops)
    local selftestLaser = (function()
        local data = require("Shared.Data.Toml").load("modules.toml") --[[@as { module?: { item?: string, tool?: { cycle: number, units: number } }[] }]]
        for _, m in ipairs(data.module or {}) do
            if m.item == "Mining Laser Mk I" and m.tool then
                return { cycle = m.tool.cycle, units = m.tool.units }
            end
        end
        return { cycle = 5, units = 3 }
    end)()
    ---@type HeadlessSystemOre[]
    local selftestOres = {}
    for _, ore in ipairs(OreData.fallback()) do
        local def = Items:getDefinition(ore.id)
        if def then selftestOres[#selftestOres + 1] = { def = def, weight = ore.weight } end
    end
    station.marketKey = "sim:1"
    station.system = { index = 1, ores = selftestOres, stations = { station }, links = {} }
    MarketSystem:update({ station }, { [station] = station.marketKey }, 1, 1)
    local selftestCtx = {
        args = {
            hours = 2,
            dt = 2,
            stations = 1,
            systems = 1,
            level = args.level,
            seed = args.seed,
            trip = args.trip,
            jump = args.jump,
            quiet = true,
            selftest = true,
        },
        systems = { station.system },
        homeStations = { station },
        stations = { station },
        Items = Items,
        Productions = Productions,
        OreData = OreData,
        StockComponent = StockComponent,
        ProductionComponent = ProductionComponent,
        WorkforceComponent = WorkforceComponent,
        OrderBookComponent = OrderBookComponent,
        SeedStub = SeedStub,
        MarketSystem = MarketSystem,
        StationTradeSystem = StationTradeSystem,
        PlayerWallet = PlayerWallet,
        makeEntity = FakeEntity,
        ---@param s StockComponent|nil
        useStore = function(s)
            local access = { hangar = function() return s end, cargo = function() return s end }
            MarketSystem:setPlayerAccess(access --[[@as MarketPlayerAccess]])
        end,
        ---@param actor EconomySimActor
        ---@param fn fun()
        withWallet = function(actor, fn)
            PlayerWallet.balance = actor.credits or 0
            fn()
            actor.credits = PlayerWallet.balance
        end,
        ---@param itemId integer
        ---@param side string
        ---@return HeadlessEntity|nil, number|nil
        bestQuote = function(itemId, side)
            local qt = MarketSystem:quote(station, itemId)
            local p = side == "ask" and qt.ask or qt.bid
            if p then return station, p end
            return nil, nil
        end,
        ---@param oreId integer
        ---@param units integer
        ---@return number
        cutSeconds = function(oreId, units)
            return units / selftestLaser.units * selftestLaser.cycle * OreData.cutTime(oreId)
        end,
    }
    for _, plugin in ipairs(ScenarioRegistry.plugins) do
        if plugin.selftest then
            local okPlugin, errPlugin = pcall(plugin.selftest, selftestCtx, check)
            if not okPlugin then
                check(false, string.format("plugin %s crashed: %s", plugin.id, tostring(errPlugin)))
            end
        end
    end

    out(failed == 0 and "selftest: all passed" or string.format("selftest: %d FAILED", failed))
    os.exit(failed == 0 and 0 or 1)
end

------------------------------------------------------------------------------
-- Many seeds: run this same tool once per seed and gather the outcomes. What
-- a system's stations happen to make swings the income by a lot, so one seed
-- says little about a setting.
------------------------------------------------------------------------------

if args.seeds > 1 then
    local selfPath = debug.getinfo(1, "S").source:gsub("^@", "")
    -- Everything except --seeds, --csv and --quiet is passed straight on
    ---@type string[]
    local passed = {}
    local skip = false
    for _, value in ipairs(arg) do
        if skip then
            skip = false
        elseif value == "--seeds" or value == "--seed" or value == "--csv" then
            skip = true
        elseif value ~= "--quiet" then
            passed[#passed + 1] = string.format("%q", value)
        end
    end
    ---@type table<string, number>[]
    local rows = {}
    ---@type { seed: integer, exitCode: integer, output: string }[]
    local failures = {}
    -- A few at a time, in parallel: a pipe's process runs from when it is
    -- opened, so open a batch and then read them in turn. Redirect stderr into
    -- stdout and emit a sentinel exit-code line so child crashes are never
    -- silently converted into zeroed rows.
    local parallel = tonumber(os.getenv("ECONOMY_SIM_JOBS") or "") or 4
    local seed = args.seed
    local last = args.seed + args.seeds - 1
    while seed <= last do
        ---@type { seed: integer, pipe: file* }[]
        local batch = {}
        for s = seed, math.min(last, seed + parallel - 1) do
            local command = string.format(
                "%q %q %s --quiet --seed %d 2>&1; printf '\\n__ECONOMY_SIM_EXIT__:%%d\\n' $?",
                arg[-1] or "luajit", selfPath, table.concat(passed, " "), s)
            batch[#batch + 1] = { seed = s, pipe = assert(io.popen(command)) }
        end
        for _, job in ipairs(batch) do
            local raw = (job.pipe:read("*a") or "") --[[@as string]]
            job.pipe:close()
            local exitCode = tonumber(raw:match("\n__ECONOMY_SIM_EXIT__:(%d+)%s*$"))
            local text = raw:gsub("\n__ECONOMY_SIM_EXIT__:%d+%s*$", "")
            if exitCode ~= 0 then
                failures[#failures + 1] = {
                    seed = job.seed,
                    exitCode = math.floor(exitCode or -1),
                    output = text,
                }
            else
                ---@type table<string, number>
                local row = { seed = job.seed }
                row.mining = tonumber(text:match("Prospector:.-%((%-?%d+) credits/hour%)")) or 0
                row.trading = tonumber(text:match("Trader:.-%((%-?%d+) credits/hour%)")) or 0
                row.crafting = tonumber(text:match("Crafter:.-%((%-?%d+) credits/hour%)")) or 0
                row.salvager = tonumber(text:match("Salvager:.-%((%-?%d+) credits/hour%)")) or 0
                row.gas = tonumber(text:match("Gas Miner:.-%((%-?%d+) credits/hour%)")) or 0
                row.flux = tonumber(text:match("Flux Harvester:.-%((%-?%d+) credits/hour%)")) or 0
                row.starved = select(2, text:gsub("STARVED", "")) or 0
                row.idle = select(2, text:gsub("<%- idle %d+%% of the time: no inputs", "")) or 0
                row.bounds = tonumber(text:match("Pinned: (%d+)")) or 0
                row.level = tonumber(text:match("Price level: ([%d%.]+)")) or 0
                row.rebuilt = tonumber(text:match("Rebuilt: (%d+)%%")) or 0
                row.down = tonumber(text:match("; ([%d%.]+) ships out")) or 0
                row.pirates = tonumber(text:match("Pirates: (%d+)%% rebuilt")) or 0
                row.pdown = tonumber(text:match("shipped in after the wait; ([%d%.]+) out at")) or 0
                row.contracts = tonumber(text:match("Contractor:.-%((%-?%d+) credits/hour%)")) or 0
                row.hunting = tonumber(text:match("Hunter:.-%((%-?%d+) credits/hour%)")) or 0
                for _, plugin in ipairs(ScenarioRegistry.plugins) do
                    local col = plugin.multiSeedColumn
                    if col and plugin.parseMultiSeed and row[col] == nil then
                        row[col] = plugin.parseMultiSeed(text)
                    end
                end
                rows[#rows + 1] = row
            end
        end
        seed = math.floor(seed + parallel)
    end
    if #failures > 0 then
        io.stderr:write(string.format("economy-sim: %d of %d seed run(s) failed:\n", #failures, args.seeds))
        for _, f in ipairs(failures) do
            io.stderr:write(string.format("  seed %d exited with code %d:\n", f.seed, f.exitCode))
            local trimmed = f.output:gsub("^%s+", ""):gsub("%s+$", "")
            if trimmed ~= "" then
                for line in trimmed:gmatch("[^\n]+") do
                    io.stderr:write("    " .. line .. "\n")
                end
            end
        end
        os.exit(1)
    end
    ---@type string[]
    local extraCols = {}
    for _, plugin in ipairs(ScenarioRegistry.plugins) do
        local col = plugin.multiSeedColumn
        if col and col ~= "salvager" and col ~= "gas" and col ~= "flux" and args[plugin.argField] then
            extraCols[#extraCols + 1] = col
        end
    end
    ---@param field string
    ---@return number, number, number, number
    local function stat(field)
        ---@type number[]
        local values = {}
        for _, row in ipairs(rows) do values[#values + 1] = row[field] or 0 end
        table.sort(values)
        local sum = 0
        for _, v in ipairs(values) do sum = sum + v end
        return values[1], values[math.ceil(#values / 2)], values[#values], sum / #values
    end
    out("economy-sim: %d seeds, %d hours each", args.seeds, args.hours)
    out("")
    local hdr = string.format("    %6s %10s %10s %10s %10s %10s %10s %10s %10s %7s %5s %6s %6s %8s %6s %8s %6s",
        "seed", "mining", "trading", "crafting", "contracts", "hunting", "salvager", "gas", "flux",
        "starved", "idle", "pinned", "level", "rebuilt%", "down", "pirate%", "pdown")
    for _, col in ipairs(extraCols) do hdr = hdr .. string.format(" %10s", col) end
    out(hdr)
    for _, row in ipairs(rows) do
        local line = string.format("    %6d %10d %10d %10d %10d %10d %10d %10d %10d %7d %5d %6d %6.2f %8d %6.1f %8d %6.1f",
            row.seed, row.mining, row.trading, row.crafting, row.contracts, row.hunting,
            row.salvager, row.gas, row.flux,
            row.starved, row.idle, row.bounds, row.level,
            row.rebuilt, row.down, row.pirates, row.pdown)
        for _, col in ipairs(extraCols) do line = line .. string.format(" %10d", row[col] or 0) end
        out(line)
    end
    out("")
    out("    (incomes in credits an hour)")
    out("")
    local statFields = { "mining", "trading", "crafting", "contracts", "hunting", "salvager", "gas", "flux",
        "starved", "idle", "bounds", "level", "rebuilt", "down", "pirates", "pdown" }
    for _, col in ipairs(extraCols) do statFields[#statFields + 1] = col end
    for _, field in ipairs(statFields) do
        local lo, mid, hi, mean = stat(field)
        out("    %-9s min %8.2f   median %8.2f   max %8.2f   mean %8.2f", field, lo, mid, hi, mean)
    end
    out("")
    out("`starved` counts production lines that never completed a run, `idle` lines")
    out("idle more than half the time mostly for want of inputs (a line idle")
    out("because its output is full is running as fast as its goods sell, which is")
    out("fine), `pinned` station items stuck at a scarcity")
    out("bound most of the run, `level` the average price against equilibrium,")
    out("`rebuilt%` the lost ships (--combat) built from the system's own parts")
    out("rather than shipped in, `down` the ships out of service at any time,")
    out("`pirate%` and `pdown` the same for the pirates at the hideout (--hideout).")
    os.exit(0)
end

------------------------------------------------------------------------------
-- The system: stations, miners, a trader
------------------------------------------------------------------------------

--- The market moves the player's goods through one store at a time; each
--- actor here (the trader, the prospector, the crafter) has its own, so the
--- accessor is pointed at whichever of them is trading.
---@param store StockComponent|nil
local function useStore(store)
    local access = { hangar = function() return store end, cargo = function() return store end }
    MarketSystem:setPlayerAccess(access --[[@as MarketPlayerAccess]])
end

---@class (exact) SimOreEntry
---@field def ItemDefinition
---@field weight number

---@class SimOreList
---@field [integer] SimOreEntry
---@field total number

---@class (exact) SimStation : HeadlessEntity
---@field marketKey string
---@field stationArchetype string
---@field isTradeHub boolean
---@field systemHostility integer
---@field system SimSystem
---@field lineState table<unknown, { wasRunning: boolean, lastId: integer, runs: integer, idleSeconds: number, uncrewed: number, full: number, unprofitable: number, starved: number, retools: integer }>

---@class (exact) SimHauler
---@field sys SimSystem
---@field timer number
---@field phase string
---@field imports integer
---@field exports integer
---@field importWorth number
---@field exportWorth number
---@field runs integer

--- The ores of the system: the fallback list of res/data/ores.toml.
---@return SimOreList
local function systemOres()
    ---@type SimOreList
    local ores = { total = 0 }
    local total = 0
    for _, ore in ipairs(OreData.fallback()) do
        if OreData.allowedAtHostility(ore.id, args.level, ore.minHostility, ore.maxHostility) then
            local def = Items:getDefinition(ore.id)
            if def then
                ores[#ores + 1] = { def = def, weight = ore.weight }
                total = total + ore.weight
            end
        end
    end
    ores.total = total
    return ores
end

local rng = RNG.Create(args.seed)
local allOres = systemOres()

--- A system's ores: all of them when it is the only one; otherwise three
--- to six, by the belts' weights, so that the systems make different things
--- and have something to trade.
---@return SimOreList
local function pickSystemOres()
    if args.systems <= 1 then return allOres end
    ---@type SimOreEntry[]
    local pool = {}
    for _, ore in ipairs(allOres) do pool[#pool + 1] = ore end
    ---@type SimOreList
    local picked = { total = 0 }
    ---@type number
    local total = 0
    for _ = 1, math.min(#pool, rng:getInt(3, 6)) do
        local poolTotal = 0
        for _, ore in ipairs(pool) do poolTotal = poolTotal + ore.weight end
        local pick, at = rng:getUniformRange(0, poolTotal), #pool
        for i, ore in ipairs(pool) do
            pick = pick - ore.weight
            if pick <= 0 then at = i break end
        end
        local ore = assert(table.remove(pool, at)) --[[@as SimOreEntry]]
        picked[#picked + 1] = ore
        total = (total --[[@as number]]) + ore.weight
    end
    picked.total = total
    return picked
end

--- An ore by the belts' weights, as a rock's ore is picked in the game.
---@param sysOres SimOreList
---@return ItemDefinition
local function pickOre(sysOres)
    local pick = rng:getUniformRange(0, sysOres.total)
    for _, candidate in ipairs(sysOres) do
        pick = pick - candidate.weight
        if pick <= 0 then return candidate.def end
    end
    return sysOres[#sysOres].def
end

---@class (exact) SimSystem
---@field index integer
---@field ores SimOreList
---@field oreIds integer[]
---@field stations SimStation[]
---@field links SimSystem[]
---@field exported number worth landed at a neighbour's stations
---@field lost number worth shipped out to the markets beyond
---@field offscreen boolean|nil run in the background (GalaxyEconomy, --offscreen)
---@field fromNeighbours number worth of imports taken out of a neighbour's stock
---@field conjured number worth of imports from beyond the simulated systems

--- The systems, linked by gates in a ring (two are linked once).
---@type SimSystem[]
local systems = {}
for k = 1, args.systems do
    local sysOres = pickSystemOres()
    ---@type integer[]
    local ids = {}
    for _, ore in ipairs(sysOres) do ids[#ids + 1] = ore.def.id end
    systems[k] = { index = k, ores = sysOres, oreIds = ids, stations = {}, links = {},
                   exported = 0, lost = 0, fromNeighbours = 0, conjured = 0 }
end
for k, sys in ipairs(systems) do
    local n = #systems
    if n == 2 then
        sys.links = { systems[3 - k] }
    elseif n > 2 then
        sys.links = { systems[(k - 2) % n + 1], systems[k % n + 1] }
    end
end

--- Jumps between two systems of the ring.
---@param a SimSystem
---@param b SimSystem
---@return integer
local function jumpsBetween(a, b)
    local d = math.abs(a.index - b.index)
    return math.min(d, #systems - d)
end

--- The stations, each with the real stock, recipes and opening shelves.
--- `stations` holds every system's; the player's ship works from the first
--- system's (`homeStations`).
---@type SimStation[]
local stations = {}
for k, sys in ipairs(systems) do
    for index = 1, args.stations do
        local station = FakeEntity(#systems > 1 and ("S" .. k .. " Station " .. index) or ("Station " .. index)) --[[@as SimStation]]
        -- Assign archetypes matching WorldAndScene.lua
        if index == 1 then
            station.stationArchetype = "tradeHub"
        elseif k == 1 and args.hideout and args.stations >= 2 and index == args.stations then
            station.stationArchetype = "hideout"
        elseif index == 2 then
            station.stationArchetype = "refinery"
        elseif index == 3 then
            station.stationArchetype = "shipyard"
        else
            station.stationArchetype = "outpost"
        end
        -- The first is the system's trade hub, as the game makes it (Meridian)
        station.isTradeHub = index == 1
        station.systemHostility = args.level or 1
        station.system = sys
        station:add(SeedStub(index * 7919 + (k - 1) * 104729))
        station:add(StockComponent())
        -- Hands: the archetype standing crew, plus this station's share of the
        -- system's workers, as if they were docked the whole time
        local workforce = assert(station:add(WorkforceComponent(ProductionSystem.standingCrew(station.stationArchetype))))
        for worker = 1, math.floor(args.workers / args.stations + 0.5) do
            local workerRec = { worker = worker, station = index }
            workforce:arrive(workerRec --[[@as NpcRecord]])
        end
        ProductionSystem:assign(station, rng, index == 1 or station.stationArchetype == "shipyard", sys.oreIds,
            station.stationArchetype)
        station:add(OrderBookComponent())
        station.marketKey = #systems > 1 and ("sim:" .. k .. ":" .. index) or ("sim:" .. index)
        StationTradeSystem:stock(station, rng, sys.oreIds)
        -- Count a line's completed runs: a line only leaves `running` by finishing
        station.lineState = {}
        for _, line in ipairs(station:get(ProductionComponent):getLines()) do
            station.lineState[line] = { wasRunning = false, lastId = line.id, runs = 0, idleSeconds = 0,
                uncrewed = 0, full = 0, unprofitable = 0, starved = 0, retools = 0 }
        end
        sys.stations[index] = station
        stations[#stations + 1] = station
    end
end
local homeStations = systems[1].stations
local oreIds = systems[1].oreIds

--- The miners: each one brings a hold of one ore to a station, over and over.
--- Its hold, its mining rate and its time docked are the real config values;
--- it flies two legs of `--npc-trip` a run. As in the game (NpcSystem:
--- oreWanted), it mines only an ore some station still wants; when none
--- does it hauls a station's surplus out through a gate instead, and is
--- back after the game's replenish interval. `--miners` in each system.
---@class (exact) SimMiner : SimHauler
---@field ore ItemDefinition
---@field units integer
---@field station SimStation
---@field cargo integer
---@field delivered integer
---@field hauls integer
---@field mode string
---@field mining number
---@field placesHeld integer
---@field left integer
---@field carrying? boolean

---@type SimMiner[]
local miners = {}
for _, sys in ipairs(systems) do
    for _ = 1, args.miners do
        local cargo = (Config.game.npc and Config.game.npc.roles and Config.game.npc.roles.miner
            and Config.game.npc.roles.miner.cargo) or 12
        local ore = pickOre(sys.ores)
        miners[#miners + 1] = {
            sys = sys,
            ore = ore,
            units = cargo,
            station = sys.stations[rng:getInt(1, #sys.stations)],
            cargo = cargo,
            timer = rng:getUniformRange(0, 60),
            delivered = 0,
            hauls = 0,
            mode = "mine",
            mining = 0,
            placesHeld = 0,
            left = 0,
            phase = "in", imports = 0, exports = 0, importWorth = 0, exportWorth = 0, runs = 0,
        }
    end
end

--- One miner's run: mine the hold, fly two legs, sell.
---@param ore ItemDefinition
---@param cargo integer
---@return number
local function minerRunSeconds(ore, cargo)
    return cargo * Config.game.mining.timePerUnit * OreData.cutTime(ore.id)
        + args.npcTrip * 2 + Config.game.mining.sellTime
end

--- The system's ores some lawful station's lines use and that it holds
--- less than `mining.surplusAt` targets of (NpcSystem:oreWanted).
---@param sys SimSystem
---@return { def: ItemDefinition, station: SimStation, fill: number }[]
local function oresWanted(sys)
    local surplusAt = Config.game.mining.surplusAt
    ---@type table<integer, boolean>
    local inSystem = {}
    for _, id in ipairs(sys.oreIds) do inSystem[id] = true end
    ---@type table<integer, { def: ItemDefinition, station: SimStation, fill: number }>
    local best = {}
    for _, station in ipairs(sys.stations) do
        if not station.isHideout then
            local stock = assert(station:get(StockComponent))
            for _, recipe in ipairs(station:get(ProductionComponent):getRecipes()) do
                for _, entry in ipairs(recipe.inputs) do
                    local id = entry.item.id
                    if inSystem[id] then
                        local fill = stock:count(id) / math.max(1, StationTradeSystem:targetStock(station, id))
                        if fill < surplusAt and (not best[id] or fill < best[id].fill) then
                            best[id] = { def = entry.item, station = station, fill = fill }
                        end
                    end
                end
            end
        end
    end
    ---@type { def: ItemDefinition, station: SimStation, fill: number }[]
    local wants = {}
    for _, w in pairs(best) do wants[#wants + 1] = w end
    table.sort(wants, function(a, b) return a.def.id < b.def.id end)
    return wants
end

--- The gate haulers (Freight): each comes in through a gate when the game
--- would send one (npc.replenishInterval after the last left), delivers an
--- import run, takes an export run out, and goes. What they carry is the
--- `imp - exp` column. `--haulers` in each system.
---@type SimHauler[]
local haulers = {}
for _, sys in ipairs(systems) do
    for _ = 1, args.haulers do
        haulers[#haulers + 1] = { sys = sys, timer = rng:getUniformRange(0, Config.game.npc.replenishInterval),
                                  phase = "in", imports = 0, exports = 0, importWorth = 0, exportWorth = 0,
                                  runs = 0 }
    end
end

---@param id integer
---@return number
local function unitWorth(id)
    local def = Items:getDefinition(id)
    return def and def.startEquilibriumPrice or Config.game.trade.defaultPrice
end

--- An export run out through a gate: with more than one system it lands at
--- a neighbour, at the stations there that trade the good, as much as each
--- has room for below `freight.exportAbove` targets (so the neighbour does
--- not just ship it on); the rest goes on to the markets beyond (Freight.
--- shipBeyond). A neighbour run in the background (--offscreen) takes it as
--- the game's does (Freight.arriveAt); a lone system's exports all go beyond.
---@param sys SimSystem
---@param orders CargoOrder[]
local function shipOut(sys, orders)
    if #sys.links == 0 then
        for _, o in ipairs(orders) do
            Freight.shipBeyond(o.id, o.units)
            sys.lost = sys.lost + o.units * unitWorth(o.id)
        end
        return
    end
    local there = sys.links[rng:getInt(1, #sys.links)]
    if there.offscreen then
        for _, o in ipairs(orders) do
            local before = Freight.glut[o.id] or 0
            Freight.arriveAt(there.index, { o })
            local beyond = (Freight.glut[o.id] or 0) - before
            sys.lost = sys.lost + beyond * unitWorth(o.id)
            sys.exported = sys.exported + (o.units - beyond) * unitWorth(o.id)
        end
        return
    end
    local above = Config.game.freight.exportAbove
    for _, o in ipairs(orders) do
        ---@type integer
        local left = o.units
        for _, station in ipairs(there.stations) do
            if left > 0 and not station.isHideout and StationTradeSystem:trades(station, o.id) then
                local room = math.floor(StationTradeSystem:targetStock(station, o.id) * above
                    - station:get(StockComponent):count(o.id))
                if room > 0 then
                    ---@type integer
                    local units = math.min(room, left)
                    StationTradeSystem:deliver(station, o.id, units)
                    left = left - units
                    sys.exported = sys.exported + units * unitWorth(o.id)
                end
            end
        end
        if left > 0 then Freight.shipBeyond(o.id, left) end
        sys.lost = sys.lost + left * unitWorth(o.id)
    end
end

--- An import run in through a gate: with more than one system, each good
--- comes first out of a neighbour's spare (what a station there holds above
--- `freight.exportAbove` targets; Freight.departFrom for one run in the
--- background); the rest, and all of a lone system's, comes from beyond.
---@param sys SimSystem
---@param orders CargoOrder[]
local function shipIn(sys, orders)
    local above = Config.game.freight.exportAbove
    for _, o in ipairs(orders) do
        ---@type number
        local need = o.units
        for _, there in ipairs(sys.links) do
            if there.offscreen then
                if need > 0 then
                    local taken = Freight.departFrom(there.index, { { id = o.id, units = math.floor(need) } })
                    need = need - taken
                    sys.fromNeighbours = sys.fromNeighbours + taken * unitWorth(o.id)
                end
            else
                for _, station in ipairs(there.stations) do
                    if need > 0 and not station.isHideout then
                        local stock = assert(station:get(StockComponent))
                        local spare = math.floor(stock:count(o.id) - StationTradeSystem:targetStock(station, o.id) * above)
                        if spare > 0 then
                            local taken = stock:remove(o.id, math.min(spare, need))
                            need = need - taken
                            sys.fromNeighbours = sys.fromNeighbours + taken * unitWorth(o.id)
                        end
                    end
                end
            end
        end
        sys.conjured = sys.conjured + need * unitWorth(o.id)
    end
end

--- --offscreen: the systems but the first run in the background, as the
--- game runs the systems the player is not in (GalaxyEconomy): their
--- stations are written down as the player's jump would leave them, and
--- only the first system's stay live.
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local galaxy = {
    systems = {} --[[@as table<integer, { id: integer, hostility: integer }>]],
    links = {} --[[@as { id: integer, a: integer, b: integer }[] ]],
}
if args.offscreen and #systems > 1 then
    for k, sys in ipairs(systems) do
        galaxy.systems[k] = { id = k, hostility = args.level }
        for _, there in ipairs(sys.links) do
            if sys.index < there.index then
                galaxy.links[#galaxy.links + 1] = { id = #galaxy.links + 1, a = sys.index, b = there.index }
            end
        end
    end
    for k = 2, #systems do
        local sys = systems[k]
        sys.offscreen = true
        for i, station in ipairs(sys.stations) do
            GalaxyEconomy:record("S" .. k .. ":" .. i, k, station.name, station, 0)
        end
        GalaxyEconomy:recordSystem(k, sys.oreIds)
    end
    ---@param list table<integer, { sys?: SimSystem, system?: SimSystem }>
    local function keep(list)
        for i = #list, 1, -1 do
            if list[i].sys ~= systems[1] and list[i].system ~= systems[1] then table.remove(list, i) end
        end
    end
    keep(stations)
    keep(miners)
    keep(haulers)
end

--- A run between the system's stations, as the game's traders pick one
--- (Think's pickTradeRoute, without the player's orders): the good one
--- station holds plenty of (a third of its target) that another, short of
--- it (below 0.65 of its target), values at least a tenth higher; a third
--- of the pile, at most the hauler's budget and the shortfall. The best
--- margin of all.
---@param sys SimSystem
---@return boolean moved
local function inSystemRun(sys)
    if sys.offscreen then return false end
    ---@type { src: SimStation, dst: SimStation, id: integer, margin: number, value: number, units: integer, stock: StockComponent }|nil
    local best
    for _, src in ipairs(sys.stations) do
        if not src.isHideout then
            local srcStock = src:get(StockComponent)
            for _, row in ipairs(StationTradeSystem:listing(src)) do
                local id = row.item.id
                local target = StationTradeSystem:targetStock(src, id)
                if row.units >= 2 and row.units >= target * 0.30 and row.value > 0 then
                    for _, dst in ipairs(sys.stations) do
                        if dst ~= src and not dst.isHideout and StationTradeSystem:trades(dst, id) then
                            local dstTarget = StationTradeSystem:targetStock(dst, id)
                            local dstHeld = dst:get(StockComponent):count(id)
                            local margin = (StationTradeSystem:basePrice(dst, id) - row.value) / row.value
                            if dstHeld < dstTarget * 0.65 and margin >= 0.10 and (not best or margin > best.margin) then
                                best = { src = src, dst = dst, id = id, margin = margin, value = row.value,
                                         units = math.min(math.floor(row.units * 0.35), math.floor(dstTarget - dstHeld)),
                                         stock = assert(srcStock) }
                            end
                        end
                    end
                end
            end
        end
    end
    if not best then return false end
    local units = math.min(best.units, math.floor(Freight.budget(rng) / math.max(1, best.value)))
    if units < 1 then return false end
    local moved = best.stock:remove(best.id, units)
    StationTradeSystem:deliver(best.dst, best.id, moved)
    return moved > 0
end

---@param orders CargoOrder[]
---@return number
local function worthOf(orders)
    local w = 0
    for _, o in ipairs(orders) do
        local def = Items:getDefinition(o.id)
        w = w + o.units * (def and def.startEquilibriumPrice or Config.game.trade.defaultPrice)
    end
    return w
end

--- One step of a gate hauler (or a trader in a miner's place): in through
--- a gate with an import run (its ship's upkeep drawn where it docks); then
--- a run between the stations, or out with an export run. True when it has
--- left the system.
---@param h SimHauler
---@param sys SimSystem
---@return boolean left
local function haulerStep(h, sys)
    if h.phase == "in" then
        ---@type table<integer, boolean>
        local belts = {}
        for _, id in ipairs(sys.oreIds) do belts[id] = true end
        local station, orders = Freight.importRun(sys.stations, rng, belts)
        if station and orders then
            shipIn(sys, orders)
            for _, o in ipairs(orders) do StationTradeSystem:deliver(station, o.id, o.units) end
            Demand:resupply(station, args.npcTrip * 2 / 3600, rng)
            h.imports = h.imports + 1
            h.importWorth = h.importWorth + worthOf(orders)
        end
        h.phase = "out"
        h.timer = h.timer + args.npcTrip * 2 + 10
        return false
    elseif rng:getUniform() >= Config.game.freight.exportChance and inSystemRun(sys) then
        -- A run between the stations; then it chooses again
        h.runs = h.runs + 1
        Demand:resupply(sys.stations[1], args.npcTrip * 2 / 3600, rng)
        h.timer = h.timer + args.npcTrip * 2 + 20
        return false
    end
    local station, orders = Freight.exportRun(sys.stations, rng)
    if station and orders then
        for _, o in ipairs(orders) do station:get(StockComponent):remove(o.id, o.units) end
        shipOut(sys, orders)
        h.exports = h.exports + 1
        h.exportWorth = h.exportWorth + worthOf(orders)
    end
    h.phase = "in"
    h.timer = h.timer + args.npcTrip + Config.game.npc.replenishInterval + 10
    return true
end

PlayerWallet:reset()

--- Each actor keeps its own credits: the game has one wallet, so it is
--- swapped in for whoever is trading. Otherwise the trader would be buying
--- with what the prospector earned, and the profits could not be told apart.
---@param actor { credits: number }
---@param fn fun()
local function withWallet(actor, fn)
    PlayerWallet.balance = actor.credits
    fn()
    actor.credits = PlayerWallet.balance
end

local trader = {
    hold = StockComponent(Config.game.cargo.holdCapacity),
    station = stations[1],
    timer = 0,
    bought = 0,
    sold = 0,
    trips = 0,
    jumps = 0,
    credits = Config.game.economy.startingCredits,
    startCredits = Config.game.economy.startingCredits,
}

--- The trader: at each station in turn, sell whatever it is carrying into the
--- bids standing there, then buy whatever the books say can be sold dearer at
--- another station. The point is not to be clever: it is to see whether the
--- spreads the order books throw up are worth flying between.
---@param dt number
local function updateTraderInner(dt)
    trader.timer = trader.timer - dt
    if trader.timer > 0 then return end
    trader.trips = trader.trips + 1

    local here = trader.station
    if not here then return end
    useStore(trader.hold)
    for _, row in ipairs(trader.hold:list()) do
        local result = MarketSystem:sellAtMarket(here, here.marketKey, row.item.id, row.units)
        trader.sold = trader.sold + result.credits
    end

    -- The margin a second: a station a few jumps off has to pay for them
    local bestItem, bestTarget, bestRate = nil, nil, 0
    for _, there in ipairs(stations) do
        if there ~= here then
            local seconds = args.trip + args.jump * jumpsBetween(here.system, there.system)
            for _, row in ipairs(MarketSystem:listing(here)) do
                local other = MarketSystem:quote(there, row.item.id)
                if row.ask and other.bid and (other.bid - row.ask) / seconds > bestRate then
                    bestItem, bestTarget, bestRate = row.item, there, (other.bid - row.ask) / seconds
                end
            end
        end
    end
    if bestItem and bestTarget then
        -- Buy while the spread lasts: each unit taken lifts the next ask
        while true do
            local ask = MarketSystem:quote(here, bestItem.id).ask
            local bid = MarketSystem:quote(bestTarget, bestItem.id).bid
            if not ask or not bid or bid <= ask then break end
            local result = MarketSystem:buyAtMarket(here, here.marketKey, bestItem.id, 1)
            if result.filled < 1 then break end
            trader.bought = trader.bought + result.credits
        end
        trader.station = bestTarget
    else
        trader.station = stations[(function()
            for i, station in ipairs(stations) do
                if station == here then return i % #stations + 1 end
            end
            return 1
        end)()]
    end
    local nextStation = trader.station
    local jumps = nextStation and jumpsBetween(here.system, nextStation.system) or 0
    trader.jumps = trader.jumps + jumps
    trader.timer = args.trip + args.jump * jumps
    useStore(nil)
end
---@param dt number
local function updateTrader(dt) withWallet(trader, function() updateTraderInner(dt) end) end

--- Where goods come from and go to, in units, per item: the answer to "is
--- this station living off its miners or off its imports?".
local flows = { production = {}, imports = {}, mined = {}, trader = {}, rebuilt = {} }
---@param bucket table<integer, number>
---@param itemId integer
---@param units number
local function addFlow(bucket, itemId, units)
    if units == 0 then return end
    bucket[itemId] = (bucket[itemId] or 0) + units
end

---@type fun(t: table<integer, integer>)
local clearTable
do
    local okClear, mod = pcall(require, "table.clear")
    if okClear and type(mod) == "function" then
        clearTable = mod
    else
        ---@param t table<integer, integer>
        clearTable = function(t)
            for k in pairs(t) do t[k] = nil end
        end
    end
end
local beforeSnap, afterSnap = {}, {}

--- A snapshot of every station's stock, to difference against.
---@param target table<integer, integer>|nil
---@return table<integer, integer>
local function snapshot(target)
    local counts = target or beforeSnap
    clearTable(counts)
    for _, station in ipairs(stations) do
        local stock = station:get(StockComponent)
        if stock and stock.units then
            for id, units in pairs(stock.units) do
                counts[id] = (counts[id] or 0) + units
            end
        end
    end
    return counts
end

--- The change since `before`, into `bucket`.
---@param bucket table<integer, number>
---@param before table<integer, integer>
local function record(bucket, before)
    local after = snapshot(afterSnap)
    for id, units in pairs(after) do
        addFlow(bucket, id, units - (before[id] or 0))
    end
    for id, units in pairs(before) do
        if not after[id] then addFlow(bucket, id, -units) end
    end
end

--- The player's mining laser, as res/data/modules.toml has it: units a
--- cycle and the cycle's seconds (the game's Meridian:miningCycle, with no
--- module speeding it up).
-- The best price standing in the system for an item (defined with the
-- crafter, below)
---@type fun(itemId: integer, side: string): SimStation|nil, integer|nil
local bestQuote

local laser = (function()
    local data = require("Shared.Data.Toml").load("modules.toml") --[[@as { module?: { item?: string, tool?: { cycle: number, units: number } }[] }]]
    for _, module in ipairs(data.module or {}) do
        if module.item == "Mining Laser Mk I" and module.tool then
            return { cycle = module.tool.cycle, units = module.tool.units }
        end
    end
    fail("no Mining Laser Mk I with a tool in res/data/modules.toml")
    return { cycle = 5, units = 3 }
end)()

--- Seconds the player's laser takes to cut `units` of an ore: the laser's
--- rate, longer for the rarer ores (ores.toml [rarity]).
---@param oreId integer
---@param units number
---@return number
local function cutSeconds(oreId, units)
    return units / laser.units * laser.cycle * OreData.cutTime(oreId)
end

--- The other way a player makes money: fill the hold out of a belt and sell
--- it into the best bid standing anywhere in the system. Mining takes the
--- Mining Laser Mk I's real cycle (slower for rarer ore) and the hold is the real
--- capacity.
local prospector = {
    name = "Prospector",
    hold = StockComponent(Config.game.cargo.holdCapacity),
    ore = pickOre(systems[1].ores),
    state = "mining",
    timer = 0,
    trips = 0,
    earned = 0,
    mined = 0,
    harvested = 0,
    scrapped = 0,
    credits = Config.game.economy.startingCredits,
}
prospector.unitsPerTrip = math.max(1, math.floor(Config.game.cargo.holdCapacity / prospector.ore.mass))
prospector.timer = cutSeconds(prospector.ore.id, prospector.unitsPerTrip)

---@type EconomySimContext
local scenarioCtx

---@param dt number
local function updateProspectorInner(dt)
    prospector.timer = prospector.timer - dt
    if prospector.timer > 0 then return end
    if prospector.state == "mining" then
        -- Only what fits: a hold that could not be emptied last time is not
        -- mined into again
        local added = HoldAccounting.add(prospector, prospector.ore.id, prospector.unitsPerTrip)
        prospector.mined = prospector.harvested
        addFlow(flows.mined, prospector.ore.id, added)
        prospector.state = "flying"
        prospector.timer = args.trip
    elseif prospector.state == "flying" then
        HoldAccounting.sellAllAtBest(prospector, scenarioCtx)
        prospector.trips = prospector.trips + 1
        prospector.state = "mining"
        if args.smart then
            -- The ore of this system with the best bid standing now
            ---@type integer|nil
            local bestOre
            ---@type number|nil
            local bestBid
            for _, id in ipairs(oreIds) do
                local _, bid = bestQuote(id, "bid")
                local perSecond = bid and bid / OreData.cutTime(id)
                if perSecond and (not bestBid or perSecond > bestBid) then bestOre, bestBid = id, perSecond end
            end
            if bestOre and bestOre ~= prospector.ore.id then
                prospector.ore = Items:getDefinition(bestOre)
                prospector.unitsPerTrip = math.max(1, math.floor(Config.game.cargo.holdCapacity / prospector.ore.mass))
            end
        end
        prospector.timer = cutSeconds(prospector.ore.id, prospector.unitsPerTrip)
    end
end
---@param dt number
local function updateProspector(dt) withWallet(prospector, function() updateProspectorInner(dt) end) end

------------------------------------------------------------------------------
-- Modular career & progression scenario plugins (tools/economy-scenarios/)
------------------------------------------------------------------------------
scenarioCtx = {
    args = args,
    systems = systems,
    homeStations = homeStations,
    stations = stations,
    Items = Items,
    Productions = Productions,
    OreData = OreData,
    StockComponent = StockComponent,
    ProductionComponent = ProductionComponent,
    WorkforceComponent = WorkforceComponent,
    OrderBookComponent = OrderBookComponent,
    SeedStub = SeedStub,
    MarketSystem = MarketSystem,
    StationTradeSystem = StationTradeSystem,
    PlayerWallet = PlayerWallet,
    makeEntity = FakeEntity,
    useStore = useStore,
    withWallet = withWallet,
    bestQuote = function(itemId, side) return bestQuote(itemId, side) end,
    cutSeconds = cutSeconds,
}

---@type { plugin: EconomySimPlugin, actor: EconomySimActor }[]
local activeScenarios = {}
for _, plugin in ipairs(ScenarioRegistry.plugins) do
    if args[plugin.argField] then
        activeScenarios[#activeScenarios + 1] = {
            plugin = plugin,
            actor = plugin.create(scenarioCtx),
        }
    end
end

--- The player's own industry: rent a line at the first station for the best
--- recipe the player can build (the starter schematics a new career owns,
--- or every one with --own-all), buy its inputs off that station's book, let
--- it run, and sell what it makes back. Whether the station's cut and the
--- spread leave the renter anything.
local Logistics = require("Modules.Economy.Managers.Logistics")

local crafter = {
    spent = 0, earned = 0, runs = 0, recipe = nil, key = "sim:factory",
    credits = Config.game.economy.startingCredits, failure = nil, candidates = 0,
    stalledSec = 0,
}

--- The station with the cheapest ask (`side` "ask") or the best bid ("bid")
--- for an item, and that price.
---@param itemId integer
---@param side string
---@return SimStation|nil, integer|nil
function bestQuote(itemId, side)
    ---@type SimStation|nil
    local best
    ---@type integer|nil
    local price
    for _, station in ipairs(homeStations) do
        local qt = MarketSystem:quote(station, itemId)
        local p = side == "ask" and qt.ask or qt.bid
        if p and (not price or (side == "ask" and p < price) or (side == "bid" and p > price)) then
            best, price = station, p
        end
    end
    return best, price
end

---@param station SimStation
---@return ProductionDefinition|nil
local function pickBestCrafterRecipe(station)
    local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
    local tax = MarketSystem.playerRates(crafter.key).tax
    local budget = PlayerWallet:get()
    ---@param recipe ProductionDefinition
    ---@return number|nil
    local function runMargin(recipe)
        local cost, worth = 0, 0
        local brokered = Logistics:at(crafter.key).inputBrokerage
        for _, entry in ipairs(recipe.inputs) do
            local _, ask = bestQuote(entry.item.id, "ask")
            if not ask and brokered then
                local bq = Logistics:brokerageQuote(crafter.key, entry.item.id, 1, #systems)
                ask = bq and bq.price or nil
            end
            if not ask then return nil end
            cost = cost + ask * entry.count
        end
        for _, entry in ipairs(recipe.outputs) do
            local _, bid = bestQuote(entry.item.id, "bid")
            local wq = MarketSystem:wholesaleQuote(crafter.key, entry.item.id, 1, bid, #systems)
            local sellPrice = math.max(bid or 0, wq and wq.price or 0)
            worth = worth + sellPrice * entry.count * (1 - tax)
        end
        local fee = PlayerFactories:feeFor(recipe, crafter.key)
        if cost + fee > budget then return nil end
        return (worth - cost - fee) / recipe.duration
    end
    ---@type ProductionDefinition|nil
    local best
    ---@type number|nil
    local bestMargin
    for _, recipe in ipairs(PlayerFactories:offered(station, crafter.key)) do
        if args.ownAll or PlayerBlueprints:owns(recipe.id) then
            crafter.candidates = crafter.candidates + 1
            local margin = runMargin(recipe)
            if margin and margin > 0 and (not bestMargin or margin > bestMargin) then
                best, bestMargin = recipe, margin
            end
        end
    end
    return best
end

local function startCrafter()
    PlayerFactories.stations[crafter.key] = nil
    local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
    Logistics:setInputBrokerage(crafter.key, true)
    local station = homeStations[1]
    ---@type ProductionDefinition|nil
    local best
    withWallet(crafter, function()
        best = pickBestCrafterRecipe(station)
    end)
    if not best then
        crafter.failure = string.format("none of the %d schematics owned has every input on sale in the system",
            crafter.candidates)
        return
    end
    if args.ownAll and not PlayerBlueprints:owns(best.id) then
        PlayerBlueprints.owned[best.id] = { runs = 0 }
    end
    local ok, reason = PlayerFactories:lease(crafter.key, best.id)
    if not ok then
        crafter.failure = "could not rent a line: " .. tostring(reason)
        return
    end
    crafter.recipe = best
    crafter.stalledSec = 0
end

---@param dt number
local function updateCrafterInner(dt)
    if not crafter.recipe then return end
    local station = homeStations[1]
    local hangar = PlayerFactories:hangar(crafter.key)
    useStore(hangar)

    -- Settle pending regional brokerage deliveries and wholesale export payouts
    local beforeDeliver = PlayerWallet:get()
    ---@type { text: string, good?: boolean, alert?: string, kind?: string }[]
    local deliveryEvents = {}
    Logistics:deliver(crafter.key, dt, deliveryEvents)
    local settled = PlayerWallet:get() - beforeDeliver
    if settled > 0 then
        crafter.earned = crafter.earned + settled
    end

    -- Keep a couple of runs' worth of inputs in the hangar when a run is
    -- profitable at current system quotes (including regional input brokerage
    -- for scarce inputs and wholesale export absorption for surplus outputs).
    local tax = MarketSystem.playerRates(crafter.key).tax
    local brokered = Logistics:at(crafter.key).inputBrokerage
    local liveCost, liveWorth, canBuy = 0, 0, true
    for _, entry in ipairs(crafter.recipe.inputs) do
        local seller, ask = bestQuote(entry.item.id, "ask")
        local avail = seller and (MarketSystem:quote(seller, entry.item.id).askUnits or 0) or 0
        if ask and avail >= entry.count then
            liveCost = liveCost + ask * entry.count
        elseif brokered then
            local bq = Logistics:brokerageQuote(crafter.key, entry.item.id, 1, #systems)
            if not bq then canBuy = false break end
            local localTake = ask and math.min(entry.count, avail) or 0
            local brokTake = entry.count - localTake
            liveCost = liveCost + (ask or 0) * localTake + bq.price * brokTake
        elseif ask then
            liveCost = liveCost + ask * entry.count
        else
            canBuy = false
            break
        end
    end
    if canBuy then
        for _, entry in ipairs(crafter.recipe.outputs) do
            local _, bid = bestQuote(entry.item.id, "bid")
            local wq = MarketSystem:wholesaleQuote(crafter.key, entry.item.id, 1, bid, #systems)
            local sellPrice = math.max(bid or 0, wq and wq.price or 0)
            liveWorth = liveWorth + sellPrice * entry.count * (1 - tax)
        end
    end
    local fee = PlayerFactories:feeFor(crafter.recipe, crafter.key)
    if canBuy and liveWorth > liveCost + fee then
        crafter.stalledSec = 0
        local targetRuns = PlayerWallet:get() >= liveCost * 2 + fee and 2 or 1
        local before = PlayerWallet:get()
        for _, entry in ipairs(crafter.recipe.inputs) do
            local have = hangar:count(entry.item.id) + Logistics:inboundUnits(crafter.key, entry.item.id)
            local short = entry.count * targetRuns - have
            if short > 0 then
                local seller = bestQuote(entry.item.id, "ask")
                if seller then
                    MarketSystem:buyAtMarket(seller, crafter.key, entry.item.id, short)
                end
                local rem = entry.count * targetRuns - hangar:count(entry.item.id)
                    - Logistics:inboundUnits(crafter.key, entry.item.id)
                if rem > 0 and brokered then
                    Logistics:orderBrokerageInput(crafter.key, entry.item.id, rem, 1, #systems, nil)
                end
            end
        end
        crafter.spent = crafter.spent + (before - PlayerWallet:get())
    else
        crafter.stalledSec = (crafter.stalledSec or 0) + dt
        local retoolCooldown = (Config.game.production and Config.game.production.flexRetoolCooldown) or 300
        if crafter.stalledSec >= retoolCooldown then
            crafter.stalledSec = 0
            local alt = pickBestCrafterRecipe(station)
            if alt and alt.id ~= crafter.recipe.id then
                local PlayerBlueprints = require("Modules.Economy.Managers.PlayerBlueprints")
                if args.ownAll and not PlayerBlueprints:owns(alt.id) then
                    PlayerBlueprints.owned[alt.id] = { runs = 0 }
                end
                PlayerFactories:release(crafter.key, 1)
                if PlayerFactories:lease(crafter.key, alt.id) then
                    crafter.recipe = alt
                end
            end
        end
    end

    ---@type table<integer, integer>
    local made = {}
    for _, entry in ipairs(crafter.recipe.outputs) do
        made[entry.item.id] = hangar:count(entry.item.id)
    end
    PlayerFactories:update(station, crafter.key, dt)
    local lease = PlayerFactories:leases(crafter.key)[1]
    if lease and not lease.crewed then crafter.uncrewed = (crafter.uncrewed or 0) + dt end
    for _, entry in ipairs(crafter.recipe.outputs) do
        if hangar:count(entry.item.id) > (made[entry.item.id] or 0) then
            crafter.runs = crafter.runs + 1
            break
        end
    end

    -- Sell what it made: hit local bids that beat wholesale first, then route
    -- surplus finished goods into the regional wholesale export channel.
    local before = PlayerWallet:get()
    for _, entry in ipairs(crafter.recipe.outputs) do
        local held = hangar:count(entry.item.id)
        if held > 0 then
            local buyer, localBid = bestQuote(entry.item.id, "bid")
            local wq = MarketSystem:wholesaleQuote(crafter.key, entry.item.id, 1, localBid, #systems)
            if buyer and localBid and (not wq or localBid >= wq.price) then
                MarketSystem:submit(buyer, crafter.key, "sell", entry.item.id, held, localBid, "player", false)
            end
            local left = hangar:count(entry.item.id)
            if left > 0 and wq then
                MarketSystem:wholesaleExport(crafter.key, entry.item.id, left, 1,
                    { localBid = localBid, galaxySystems = #systems })
            elseif left > 0 then
                MarketSystem:sellAtMarket(buyer or station, crafter.key, entry.item.id, left)
            end
        end
    end
    crafter.earned = crafter.earned + (PlayerWallet:get() - before)
    useStore(nil)
end
---@param dt number
local function updateCrafter(dt) withWallet(crafter, function() updateCrafterInner(dt) end) end

------------------------------------------------------------------------------
-- The run
------------------------------------------------------------------------------

--- The items the per-hour table shows: what was asked for, else the first
--- ore plus whatever the stations make.
---@return ItemDefinition[]
local function watchedItems()
    ---@type ItemDefinition[]
    local watched = {}
    ---@type table<integer, boolean>
    local seen = {}
    ---@param def ItemDefinition|nil
    local function add(def)
        if def and not seen[def.id] then
            seen[def.id] = true
            watched[#watched + 1] = def
        end
    end
    if args.watch then
        for name in tostring(args.watch):gmatch("[^,]+") do
            local def = Items:getByName((name:gsub("^%s+", ""):gsub("%s+$", "")))
            if not def then fail("no such item: " .. name) end
            add(def)
        end
        return watched
    end
    add(systems[1].ores[1].def)
    for _, station in ipairs(stations) do
        for _, recipe in ipairs(station:get(ProductionComponent):getRecipes()) do
            for _, entry in ipairs(recipe.outputs) do add(entry.item) end
        end
    end
    while #watched > 6 do table.remove(watched) end
    return watched
end

local watched = watchedItems()
local csv = args.csv and assert(io.open(args.csv, "w"))
if csv then
    local header = { "hour" }
    for index in ipairs(stations) do
        for _, def in ipairs(watched) do
            header[#header + 1] = string.format("s%d_%s_stock", index, def.name)
            header[#header + 1] = string.format("s%d_%s_bid", index, def.name)
            header[#header + 1] = string.format("s%d_%s_ask", index, def.name)
        end
    end
    header[#header + 1] = "trader_credits"
    csv:write(table.concat(header, ",") .. "\n")
end

-- The whole market, sampled once a game minute: every item every station
-- deals in, as the station values it against equilibrium. A price level
-- far under 1 is a glut economy (cheap goods, wide spreads between
-- stations); time spent at a scarcity bound means the stock is running away.
local level = {
    sum = 0,
    n = 0,
    items = {} --[[@as table<string, { def: ItemDefinition, station: integer, n: integer, low: integer, high: integer, sum: number }>]],
}
local function sampleMarket()
    local cfg = Config.game.trade
    for index, station in ipairs(stations) do
        for _, row in ipairs(StationTradeSystem:listing(station)) do
            local eq = row.item.startEquilibriumPrice or cfg.defaultPrice
            local ratio = row.value / eq
            level.sum = level.sum + ratio
            level.n = level.n + 1
            local key = index .. ":" .. row.item.id
            local item = level.items[key]
            if not item then
                item = { def = row.item, station = index, n = 0, low = 0, high = 0, sum = 0 }
                level.items[key] = item
            end
            item.n = item.n + 1
            item.sum = item.sum + ratio
            if ratio <= cfg.minScarcity * 1.001 then item.low = item.low + 1 end
            if ratio >= cfg.maxScarcity * 0.999 then item.high = item.high + 1 end
        end
    end
end

-- Price extremes per station and item, for the summary: what things have
-- actually traded for on the book, else the best ask standing
---@type table<string, { min: number, max: number, sum: number, n: integer }>
local priceRange = {}
local function recordPrices()
    for index, station in ipairs(stations) do
        for _, def in ipairs(watched) do
            local key = index .. ":" .. def.id
            local quote = MarketSystem:quote(station, def.id)
            local price = quote.last or quote.ask or quote.bid
            if not price then goto continue end
            local range = priceRange[key]
            if not range then
                priceRange[key] = { min = price, max = price, sum = price, n = 1 }
            else
                range.min = math.min(range.min, price)
                range.max = math.max(range.max, price)
                range.sum = range.sum + price
                range.n = range.n + 1
            end
            ::continue::
        end
    end
end

out("economy-sim: %d station(s), %d miner(s), %d worker(s)%s, %d hours at %gs steps, seed %d",
    #stations, #miners, args.workers, args.trader and ", a trader" or "",
    args.hours, args.step, args.seed)
if #systems > 1 then
    for _, sys in ipairs(systems) do
        ---@type string[]
        local links = {}
        for _, there in ipairs(sys.links) do links[#links + 1] = "S" .. there.index end
        ---@type string[]
        local names = {}
        for _, ore in ipairs(sys.ores) do names[#names + 1] = ore.def.displayName end
        out("S%d: ores %s; gates to %s", sys.index, table.concat(names, ", "), table.concat(links, ", "))
    end
end
out("")
for _, station in ipairs(stations) do
    out("%s", station.name)
    for _, recipe in ipairs(station:get(ProductionComponent):getRecipes()) do
        out("    %s", recipe:describe())
    end
end
out("")

--- The fighting: ships lost at `--combat` an hour, by role in the mix the
--- level spawns (only roles that are rebuilt). A pirate is rebuilt at the
--- hideout (--hideout; without one it comes from outside, as in the game),
--- a lawful ship at the other stations.
local combat = {
    timer = 0, clock = 0,
    roles = {} --[[@as { role: string, weight: number }[] ]],
    total = 0, lost = 0,
    lawful = { built = 0, shippedIn = 0, down = 0, lost = 0 },
    pirate = { built = 0, shippedIn = 0, down = 0, lost = 0, notRebuilt = 0 },
    merchants = {} --[[@as { timer: number }[] ]],
    supplied = 0, plundered = 0,
    raids = {} --[[@as { timer: number, cargo: CargoOrder[] }[] ]],
}
---@param role string
---@return boolean
local function isPirateRole(role)
    local roles = Config.game.npc.roles --[[@as table<string, { faction?: string }>]]
    local stats = roles[role]
    return stats ~= nil and stats.faction == "pirate"
end
local hideout = args.hideout and #homeStations >= 2 and homeStations[#homeStations] or nil
if hideout then
    hideout.name = hideout.name .. " (hideout)"
    -- As Meridian:markHideout: no lawful imports, the merchants bring its goods
    hideout.isHideout = true
end
---@type SimStation[]
local lawfulStations = {}
for _, station in ipairs(homeStations) do
    if station ~= hideout then lawfulStations[#lawfulStations + 1] = station end
end
if args.combat > 0 then
    Attrition:reset()
    local hLevels = Config.game.hostility.levels --[[@as table<integer, { npcs?: table<string, number> }>]]
    local hLevel = hLevels[args.level or Config.game.hostility.homeLevel or 1]
    for role, n in pairs(hLevel and hLevel.npcs or {}) do
        if n > 0 and Attrition.rebuilds(role) then
            combat.roles[#combat.roles + 1] = { role = role, weight = n }
            combat.total = combat.total + n
        end
    end
    table.sort(combat.roles, function(a, b) return a.role < b.role end)
    combat.timer = 3600 / args.combat
    -- The pirate merchants' runs: a flight each way and a stop at the hideout
    for index = 1, (hideout and args.merchants or 0) do
        combat.merchants[index] = { timer = rng:getUniformRange(0, args.trip * 2) }
    end
end

---@param dt number
local function updateCombat(dt)
    if args.combat <= 0 or combat.total <= 0 then return end
    combat.clock = combat.clock + dt
    combat.timer = combat.timer - dt
    while combat.timer <= 0 do
        combat.timer = combat.timer + 3600 / args.combat
        local pick = rng:getUniformRange(0, combat.total)
        local role = combat.roles[#combat.roles].role
        for _, r in ipairs(combat.roles) do
            pick = pick - r.weight
            if pick <= 0 then role = r.role break end
        end
        combat.lost = combat.lost + 1
        local pirate = isPirateRole(role)
        local side = pirate and combat.pirate or combat.lawful
        side.lost = side.lost + 1
        local at = pirate and (hideout and { hideout } or {}) or lawfulStations
        if not Attrition:lose(role, at) and pirate then side.notRebuilt = side.notRebuilt + 1 end
        -- A hauler pirates shot down: what came through its wreck, flown home
        if hideout and (role == "trader" or role == "blockadeRunner" or role == "miner") and rng:getUniform() < args.pillage then
            local wreck = { manifest = Manifests.roll(role, rng) }
            if role == "miner" then
                wreck.cargo = { itemId = pickOre(systems[1].ores).id, count = Config.game.npc.roles.miner.cargo or 12 }
            end
            combat.raids[#combat.raids + 1] = { timer = args.trip, cargo = Manifests.survivors(wreck --[[@as NpcRecord]], rng) }
        end
    end
    for index = #combat.raids, 1, -1 do
        local raid = combat.raids[index]
        raid.timer = raid.timer - dt
        if raid.timer <= 0 then
            -- As Jobs/Pillage: the fence sells it on and buys parts with it
            local proceeds = Manifests.worth(raid.cargo) * Config.game.hideouts.fenceRate
            if hideout then Attrition:fund(hideout, proceeds) end
            combat.plundered = combat.plundered + proceeds
            table.remove(combat.raids, index)
        end
    end
    for _, order in ipairs(Attrition.orders) do
        local side = isPirateRole(order.role) and combat.pirate or combat.lawful
        side.down = side.down + dt
    end
    -- Pirate merchants unloading at the hideout (per-hideout cooldown + plunder-funded scaling)
    for _, merchant in ipairs(combat.merchants) do
        merchant.timer = merchant.timer - dt
        if merchant.timer <= 0 then
            merchant.timer = merchant.timer + args.trip * 2 + 9
            if hideout and Attrition:canResupply(hideout, combat.clock) then
                local bonus, subsidy = Manifests.plunderBonus(hideout)
                local load = Manifests.roll("pirateMerchant", rng, bonus)
                combat.supplied = combat.supplied + Manifests.unload(hideout, load)
                if subsidy > 0 then
                    Attrition:spend(hideout, subsidy)
                end
                Attrition:recordResupply(hideout, combat.clock)
            end
        end
    end
end

--- Count the orders finished this step, by side.
---@param finished { role: string, shippedIn?: boolean }[]
local function countFinished(finished)
    for _, order in ipairs(finished) do
        local side = isPirateRole(order.role) and combat.pirate or combat.lawful
        if order.shippedIn then side.shippedIn = side.shippedIn + 1 else side.built = side.built + 1 end
    end
end

--- The contract boards (the game's ContractBoard, drawn at the simulated
--- stations): a player taking, of each station's board, the offer that pays
--- best per hour of the time it takes.
package.loaded["Modules.NPC.Reputation"] = package.loaded["Modules.NPC.Reputation"] or { modify = function() end }
-- No salvage sites without a world to put them in (their tracking reaches
-- the physics): no salvage offers
package.loaded["Modules.Exploration.Managers.SalvageSites"] = {
    pickContractSite = function() return nil end,
    revealSite = function() end,
}
package.loaded["Modules.NPC.PlayerFaction"] = package.loaded["Modules.NPC.PlayerFaction"] or {
    isPirate = function() return false end,
}
local Renown = require("Modules.NPC.Renown")
Renown:reset()
local FactionRanks = require("Modules.NPC.FactionRanks")
FactionRanks:reset()
local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local LootData = require("Shared.Data.LootData")
local contractor = {
    credits = Config.game.economy.startingCredits, hold = StockComponent(Config.game.cargo.holdCapacity),
    timer = 0,
    job = nil --[[@as { offer: Contract, plan: { seconds: number, net: number, reward?: number, jumps?: integer, repair?: number }, station: Entity }|nil]],
    done = 0, failed = 0, earned = 0, spent = 0, repairs = 0,
    kinds = {} --[[@as table<string, integer>]],
    byKind = {} --[[@as table<string, { net: number, seconds: number }>]], -- kind -> { net, seconds }: what each kind paid an hour
    clock = 0,   -- the game clock the boards refresh by
}

--- The game's view of the system, as ContractBoard asks for it.
---@return Meridian, StationDock[]
local function boardGame()
    ---@type { key: string, label: string, entity: SimStation, faction: string }[]
    local docksRaw = {}
    for _, station in ipairs(homeStations) do
        docksRaw[#docksRaw + 1] = { key = station.marketKey, label = station.name, entity = station, faction = "trader" }
    end
    local gameRaw = {
        simTime = contractor.clock, currentSystemId = 1,
        npcs = { places = { docks = docksRaw, gates = {} } },
        systemOreIds = function() return oreIds end,
        currentHostility = function() return nil, args.level or 1 end,
    }
    return gameRaw --[[@as Meridian]], docksRaw --[[@as StationDock[] ]]
end

--- What an offer would take and pay: { seconds, net } or nil when the player
--- cannot do it (an ore the system has no rock of, goods nobody sells).
---@param offer Contract
---@return { seconds: number, net: number, reward?: number, jumps?: integer, repair?: number }|nil
local function planContract(offer)
    local c = Config.game.contracts
    local def = offer.itemId and Items:getDefinition(offer.itemId)
    if offer.kind == "procure" then
        if not offer.itemId or not offer.units then return nil end
        local _, ask = bestQuote(offer.itemId, "ask")
        if not ask or contractor.hold:getRoomFor(offer.itemId) < offer.units then return nil end
        return { seconds = args.trip * 2, net = offer.reward - ask * offer.units }
    elseif offer.kind == "mining" then
        if not offer.itemId or not offer.units then return nil end
        local here = false
        for _, id in ipairs(oreIds) do if id == offer.itemId then here = true end end
        if not here or contractor.hold:getRoomFor(offer.itemId) < offer.units then return nil end
        return { seconds = (cutSeconds(offer.itemId, offer.units) --[[@as number]]) + args.trip, net = offer.reward }
    elseif offer.kind == "courier" then
        -- The board only offers stations of this system here; a courier run
        -- is as often one to three jumps out, paid as the game pays it
        local jumps = rng:getInt(0, c.range)
        local tonnes = (offer.units or 1) * (def and def.mass or 5)
        local reward = math.floor((c.courier.base + c.courier.perJump * jumps + c.courier.perTonne * tonnes) / 50 + 0.5) * 50
        return { seconds = args.trip + args.jump * jumps * 2, net = reward, reward = reward, jumps = jumps }
    elseif offer.kind == "escort" then
        -- The convoy flies at a hauler's pace, and each ambush is a fight
        local repair = Repairs:quote(homeStations[1], args.damage * (offer.ambushes or 1)).cost
        return { seconds = args.trip * 4 + 120 * (offer.ambushes or 1), net = offer.reward - repair, repair = repair }
    elseif offer.kind == "suppress" then
        -- Military pirate-suppression: fly to hostile sector, clear waves, return to turn in
        local waves = offer.ambushes or 2
        local damageMult = 1.0 + math.max(0, (offer.tier or 1) - 1) * 0.25
        local repair = Repairs:quote(homeStations[1], math.floor(args.damage * waves * damageMult + 0.5)).cost
        local seconds = args.trip * 2 + 150 * waves
        return { seconds = seconds, net = offer.reward - repair, repair = repair }
    end
    return nil
end

---@param dt number
local function updateContractorInner(dt)
    contractor.clock = contractor.clock + dt
    contractor.timer = contractor.timer - dt
    if contractor.timer > 0 then return end
    local job = contractor.job
    if job then
        -- Done: deliver, get paid
        local offer = job.offer
        useStore(contractor.hold)
        if offer.kind == "procure" or offer.kind == "mining" then
            local have = contractor.hold:count(offer.itemId)
            if have >= offer.units then
                contractor.hold:remove(offer.itemId, offer.units)
                StationTradeSystem:deliver(job.station, offer.itemId, offer.units)
                PlayerWallet:add(offer.reward, "Contract")
                contractor.earned = contractor.earned + offer.reward
                contractor.done = contractor.done + 1
            else
                contractor.failed = contractor.failed + 1
            end
            -- Whatever is left over goes back to the market
            local jobStation = job.station --[[@as SimStation]]
            for _, row in ipairs(contractor.hold:list()) do
                MarketSystem:sellAtMarket(jobStation, jobStation.marketKey, row.item.id, row.units)
            end
        else
            local reward = job.plan.reward or offer.reward
            PlayerWallet:add(reward, "Contract")
            contractor.earned = contractor.earned + reward
            if job.plan.repair then
                local dmgScale = offer.kind == "suppress"
                    and (1.0 + math.max(0, (offer.tier or 1) - 1) * 0.25)
                    or 1.0
                local quote = Repairs:apply(homeStations[1], math.floor(args.damage * (offer.ambushes or 1) * dmgScale + 0.5))
                PlayerWallet.balance = PlayerWallet.balance - quote.cost
                contractor.repairs = contractor.repairs + quote.cost
            end
            contractor.done = contractor.done + 1
        end
        FactionRanks:contractDone("trader", offer.kind)
        if (offer.meritBonus or 0) > 0 then
            FactionRanks:addMerit("trader", offer.meritBonus)
        end
        contractor.kinds[offer.kind] = (contractor.kinds[offer.kind] or 0) + 1
        local k = contractor.byKind[offer.kind] or { net = 0, seconds = 0 }
        k.net, k.seconds = k.net + job.plan.net, k.seconds + job.plan.seconds
        contractor.byKind[offer.kind] = k
        useStore(nil)
        contractor.job = nil
    end

    -- The boards as the game keeps them: drawn afresh every
    -- `contracts.refresh` seconds, an offer gone once taken. The best paying
    -- offer at any station of the system
    local game, docks = boardGame()
    ---@type Contract|nil
    local best
    ---@type { seconds: number, net: number, reward?: number, jumps?: integer, repair?: number }|nil
    local bestPlan
    ---@type number|nil
    local bestRate
    ---@type StationDock|nil
    local dock
    ---@type { offers: Contract[], index: integer }|nil
    local board
    for _, d in ipairs(docks) do
        local offers = ContractBoard:board(game, d)
        for index, offer in ipairs(offers) do
            local plan = planContract(offer)
            if plan and plan.net > 0 then
                local rate = plan.net / plan.seconds
                if not bestRate or rate > bestRate then
                    best, bestPlan, bestRate, dock, board = offer, plan, rate, d, { offers = offers, index = index }
                end
            end
        end
    end
    if not best or not bestPlan or not board or not dock then
        contractor.timer = 60 -- nothing worth taking: look again in a minute
        return
    end
    table.remove(board.offers, board.index)
    -- Procure: buy the goods now, wherever they are cheapest
    local bestItemId, bestUnits = best.itemId, best.units
    if best.kind == "procure" and bestItemId and bestUnits then
        useStore(contractor.hold)
        local before = PlayerWallet:get()
        local left = bestUnits
        for _ = 1, #homeStations do
            local seller = bestQuote(bestItemId, "ask")
            if not seller or left <= 0 then break end
            left = left - MarketSystem:buyAtMarket(seller, seller.marketKey, bestItemId, left).filled
        end
        contractor.spent = contractor.spent + (before - PlayerWallet:get())
        useStore(nil)
    elseif best.kind == "mining" and bestItemId and bestUnits then
        contractor.hold:add(bestItemId, bestUnits)
    end
    contractor.job = { offer = best, plan = bestPlan, station = dock.entity }
    contractor.timer = bestPlan.seconds
end
---@param dt number
local function updateContractor(dt) withWallet(contractor, function() updateContractorInner(dt) end) end

--- Bounty hunting: the level's pirates, killed one every `--hunt` seconds
--- while any are in the system, for the bounty (scaled by Renown, system
--- hostility, and bounded combat kill streak) and what their wrecks hold.
local HUNTER_ROLES = {
    "pirate", "pirateScout", "pirateMerchant", "pirateRaider", "pirateDestroyer", "pirateCruiser",
}
local HUNTER_DAMAGE_MULT = {
    pirateScout = 0.7, pirate = 1.0, pirateMerchant = 0.8,
    pirateRaider = 1.4, pirateDestroyer = 2.0, pirateCruiser = 2.8,
}
local HUNTER_TIME_MULT = {
    pirateScout = 0.85, pirate = 1.0, pirateMerchant = 0.9,
    pirateRaider = 1.10, pirateDestroyer = 1.25, pirateCruiser = 1.45,
}
local hunter = {
    credits = Config.game.economy.startingCredits, hold = StockComponent(),
    timer = args.hunt, kills = 0, bounties = 0, loot = 0, repairs = 0,
    clock = 0, maxStreak = 0, dockEvery = 10, sinceDock = 0,
    byRole = {} --[[@as table<string, integer>]],
    alive = {} --[[@as table<string, integer>]],
    level = {} --[[@as table<string, integer>]],
    replenish = (Config.game.npc.replenishInterval or 180) --[[@as number]],
}
do
    local lvl = args.level or Config.game.hostility.homeLevel or 1
    local hLevels = Config.game.hostility.levels --[[@as table<integer, { npcs?: table<string, integer> }>]]
    local hLevel = hLevels[lvl]
    for _, role in ipairs(HUNTER_ROLES) do
        hunter.level[role] = hLevel and hLevel.npcs and hLevel.npcs[role] or 0
    end
    -- Contested (L3) and Lawless (L4+) space feature higher-class pirate wings
    -- (raiders, destroyers, cruisers) alongside base patrols.
    if lvl == 3 then
        hunter.level.pirateRaider = math.max(hunter.level.pirateRaider or 0, 2)
        hunter.level.pirateDestroyer = math.max(hunter.level.pirateDestroyer or 0, 1)
    elseif lvl >= 4 then
        hunter.level.pirateRaider = math.max(hunter.level.pirateRaider or 0, 2)
        hunter.level.pirateDestroyer = math.max(hunter.level.pirateDestroyer or 0, 1)
        hunter.level.pirateCruiser = math.max(hunter.level.pirateCruiser or 0, 1)
    end
    for _, role in ipairs(HUNTER_ROLES) do
        hunter.alive[role] = hunter.level[role]
    end
end

---@param dt number
local function updateHunterInner(dt)
    hunter.clock = hunter.clock + dt
    -- The game sends one missing pirate every replenishInterval, unless its
    -- rebuild is not done (NpcSystem:replenishOne)
    hunter.replenish = hunter.replenish - dt
    if hunter.replenish <= 0 then
        hunter.replenish = (Config.game.npc.replenishInterval or 180) --[[@as number]]
        for _, role in ipairs(HUNTER_ROLES) do
            if hunter.alive[role] + Attrition:open(role) < hunter.level[role] then
                hunter.alive[role] = hunter.alive[role] + 1
                break
            end
        end
    end
    local total = 0
    for _, n in pairs(hunter.alive) do total = total + n end
    if total <= 0 then return end
    hunter.timer = hunter.timer - dt
    if hunter.timer > 0 then return end

    -- Which one: by how many of each are about
    local pick, role = rng:getUniformRange(0, total), "pirate"
    for _, r in ipairs(HUNTER_ROLES) do
        pick = pick - hunter.alive[r]
        if hunter.alive[r] > 0 and pick <= 0 then role = r break end
    end
    hunter.timer = args.hunt * (HUNTER_TIME_MULT[role] or 1.0)
    hunter.alive[role] = hunter.alive[role] - 1
    hunter.kills = hunter.kills + 1
    hunter.sinceDock = hunter.sinceDock + 1
    hunter.byRole[role] = (hunter.byRole[role] or 0) + 1
    if hideout then Attrition:lose(role, { hideout }) end

    local economy = Config.game.economy
    local baseBounty = economy.bounties[role] or economy.defaultBounty
    local lvl = args.level or Config.game.hostility.homeLevel or 1
    local streakCount = Renown:recordStreakKill(hunter.clock)
    if streakCount > hunter.maxStreak then hunter.maxStreak = streakCount end
    local totalMult = Renown:bountyMultiplier(lvl, hunter.clock)
    local bounty = math.floor(baseBounty * totalMult + 0.5)
    PlayerWallet:add(bounty, "Bounty")
    Renown:kill()
    hunter.bounties = hunter.bounties + bounty
    -- The wreck: its loot table, and a share of what it carried
    local wreck = LootData.roll(role, rng)
    local pirateNpc = role == "pirateMerchant" and { manifest = Manifests.roll(role, rng) } or nil
    local carried = pirateNpc and Manifests.survivors(pirateNpc --[[@as NpcRecord]], rng) or {}
    useStore(hunter.hold)
    for _, entry in ipairs(wreck) do hunter.hold:add(entry.id, entry.units) end
    for _, entry in ipairs(carried) do hunter.hold:add(entry.id, entry.units) end
    local before = PlayerWallet:get()
    for _, row in ipairs(hunter.hold:list()) do
        local buyer = bestQuote(row.item.id, "bid") or homeStations[1]
        MarketSystem:sellAtMarket(buyer, buyer.marketKey, row.item.id, row.units)
    end
    hunter.loot = hunter.loot + (PlayerWallet:get() - before)
    useStore(nil)
    -- The fight's damage, repaired; periodic docking resets the kill streak
    local dmg = math.floor(args.damage * (HUNTER_DAMAGE_MULT[role] or 1.0) + 0.5)
    local quote = Repairs:apply(homeStations[1], dmg)
    PlayerWallet.balance = PlayerWallet.balance - quote.cost
    hunter.repairs = hunter.repairs + quote.cost
    if hunter.sinceDock >= hunter.dockEvery then
        hunter.sinceDock = 0
        Renown:resetStreak()
    end
end
---@param dt number
local function updateHunter(dt) withWallet(hunter, function() updateHunterInner(dt) end) end

--- Repairs: a ship coming in every few minutes with `--repairs` an hour of
--- damage between them.
local repairs = { timer = 300, points = 0, cost = 0, plated = 0, dear = 0, plates = 0 }
---@param dt number
local function updateRepairs(dt)
    if args.repairs <= 0 then return end
    repairs.timer = repairs.timer - dt
    if repairs.timer > 0 then return end
    repairs.timer = repairs.timer + 300
    local points = math.floor(args.repairs * 300 / 3600 + 0.5)
    if points <= 0 then return end
    local quote = Repairs:apply(homeStations[1], points)
    repairs.points = repairs.points + points
    repairs.cost = repairs.cost + quote.cost
    repairs.plated = repairs.plated + quote.platedPoints
    repairs.dear = repairs.dear + quote.dearPoints
    repairs.plates = repairs.plates + quote.plates
end

if not quiet then
    local header = { string.format("%5s", "hour") }
    for index in ipairs(stations) do
        for _, def in ipairs(watched) do
            header[#header + 1] = string.format("%18s", string.format("s%d %s", index, def.displayName))
        end
    end
    header[#header + 1] = string.format("%12s", "trader cr")
    print(table.concat(header, " "))
end

--- One hour's row: stock and buy price per station and watched item.
---@param hour integer
local function reportHour(hour)
    local row = { string.format("%5d", hour) }
    local csvRow = { tostring(hour) }
    for _, station in ipairs(stations) do
        local stock = assert(station:get(StockComponent))
        for _, def in ipairs(watched) do
            local units = stock:count(def.id)
            local quote = MarketSystem:quote(station, def.id)
            row[#row + 1] = string.format("%18s", string.format("%d %s/%s", units,
                quote.bid and tostring(quote.bid) or "-",
                quote.ask and tostring(quote.ask) or "-"))
            csvRow[#csvRow + 1] = tostring(units)
            csvRow[#csvRow + 1] = tostring(quote.bid or "")
            csvRow[#csvRow + 1] = tostring(quote.ask or "")
        end
    end
    row[#row + 1] = string.format("%12d", trader.credits)
    csvRow[#csvRow + 1] = tostring(trader.credits)
    if not quiet then print(table.concat(row, " ")) end
    if csv then csv:write(table.concat(csvRow, ",") .. "\n") end
end


local MAX_INTERNAL_STEP = 2
local totalSeconds = args.hours * 3600
local reportStep = args.step
local nextHour = 3600
local elapsed = 0
local deliveries = 0

if reportStep > MAX_INTERNAL_STEP then
    out("Note: --step %gs exceeds max internal tick (%gs); sub-stepping internal updates at <=%gs intervals.",
        reportStep, MAX_INTERNAL_STEP, MAX_INTERNAL_STEP)
end

---@param dt number
local function stepSimulation(dt)
    -- The game's own update, with the stock differenced around it so
    -- production can be told from the rest
    local before = snapshot()
    ProductionSystem:update(stations, dt)
    record(flows.production, before)
    Freight.update(dt)
    Demand:update(stations, dt, rng)
    if args.offscreen then GalaxyEconomy:update(dt, elapsed, 1, galaxy --[[@as Galaxy]]) end
    updateRepairs(dt)
    if args.contractor then updateContractor(dt) end
    if args.hunter then updateHunter(dt) end
    if args.combat > 0 then updateCombat(dt) end
    if args.combat > 0 or (args.hunter and hideout) then
        before = snapshot()
        countFinished(Attrition:update(dt))
        record(flows.rebuilt, before)
    end
    -- The books: lapsed orders go, and each station re-posts its own as its
    -- stock moves
    ---@type table<Entity, string>
    local keys = {}
    for _, station in ipairs(stations) do keys[station] = station.marketKey end
    MarketSystem:update(stations, keys, dt, elapsed)

    -- Lines: count the runs, and the time spent waiting for stock
    -- Why an idle line is idle, as the docked screen tells it: no hands, its
    -- outputs piled to the ceiling, negative live margin, or missing inputs
    for _, station in ipairs(stations) do
        local status = ProductionSystem:status(station)
        for index, line in ipairs(station:get(ProductionComponent):getLines()) do
            local state = station.lineState[line]
            local row = status[index]
            if line.id ~= state.lastId then
                state.retools = state.retools + 1
                state.lastId = line.id
            end
            if state.wasRunning and not line.running then state.runs = state.runs + 1 end
            if not line.running then
                state.idleSeconds = state.idleSeconds + dt
                if row and not row.crewed then state.uncrewed = state.uncrewed + dt
                elseif row and row.full then state.full = state.full + dt
                elseif row and row.unprofitable then state.unprofitable = state.unprofitable + dt
                else state.starved = state.starved + dt end
            end
            state.wasRunning = line.running
        end
    end

    -- Miners: unload the run just flown, then choose the next -- an ore a
    -- station still wants, else out through a gate (with a station's
    -- surplus if there is one). Its place is filled after the game's
    -- replenish interval: by a miner if a station wants ore by then, else
    -- by a trader (NpcSystem:replenishOne), which holds it until it leaves
    before = snapshot()
    for _, miner in ipairs(miners) do
        miner.timer = miner.timer - dt
        if miner.timer <= 0 then
            if miner.mode == "haul" then
                if haulerStep(miner, miner.sys) then miner.mode = "away" end
            else
                if miner.carrying then
                    StationTradeSystem:deliver(miner.station, miner.ore.id, miner.units)
                    Demand:resupply(miner.station, minerRunSeconds(miner.ore, miner.cargo) / 3600, rng)
                    addFlow(flows.mined, miner.ore.id, miner.units)
                    miner.delivered = miner.delivered + miner.units
                    deliveries = deliveries + 1
                    miner.carrying = false
                end
                local wanted = oresWanted(miner.sys)
                if #wanted > 0 then
                    ---@type { def: ItemDefinition, station: SimStation, fill: number }|nil
                    local pick
                    for _, w in ipairs(wanted) do
                        if w.def.id == miner.ore.id then pick = w end
                    end
                    pick = pick or wanted[rng:getInt(1, #wanted)]
                    miner.ore = pick.def
                    -- Sold where it pays best (NpcSystem:sellDock weighs the price)
                    local bestValue = -1
                    for _, station in ipairs(miner.sys.stations) do
                        if not station.isHideout then
                            local value = StationTradeSystem:basePrice(station, pick.def.id)
                            if value > bestValue then miner.station, bestValue = station, value end
                        end
                    end
                    miner.mode = "mine"
                    miner.carrying = true
                    local seconds = minerRunSeconds(miner.ore, miner.cargo)
                    miner.mining = miner.mining + seconds
                    miner.timer = miner.timer + seconds
                elseif miner.mode == "away" then
                    -- No ore wanted when its place comes up: a trader takes it
                    miner.mode, miner.phase = "haul", "in"
                    miner.placesHeld = miner.placesHeld + 1
                    if haulerStep(miner, miner.sys) then miner.mode = "away" end
                else
                    local station, orders = Freight.exportRun(miner.sys.stations, rng)
                    if station and orders then
                        for _, o in ipairs(orders) do station:get(StockComponent):remove(o.id, o.units) end
                        shipOut(miner.sys, orders)
                        miner.hauls = miner.hauls + 1
                    else
                        miner.left = miner.left + 1
                    end
                    miner.mode = "away"
                    miner.timer = miner.timer + args.npcTrip + Config.game.npc.replenishInterval
                end
            end
        end
    end

    -- Gate haulers: in with an import run, out with an export run
    for _, hauler in ipairs(haulers) do
        hauler.timer = hauler.timer - dt
        if hauler.timer <= 0 then haulerStep(hauler, hauler.sys) end
    end
    record(flows.imports, before)

    MarketSystem:tickWholesale(dt, #systems)
    Logistics:tickBrokerage(dt, #systems)

    if args.trader then
        before = snapshot()
        updateTrader(dt)
        record(flows.trader, before)
    end
    if args.prospector then updateProspector(dt) end
    for _, entry in ipairs(activeScenarios) do
        withWallet(entry.actor, function()
            entry.plugin.update(entry.actor, dt, scenarioCtx)
        end)
    end
    if args.crafter then
        -- Choose once the stations have posted their orders, and again every
        -- hour while nothing could be rented
        if not crafter.recipe and elapsed >= (crafter.retryAt or 0) then
            crafter.candidates = 0
            withWallet(crafter, startCrafter)
            crafter.retryAt = elapsed + 3600
        end
        updateCrafter(dt)
    end

    elapsed = elapsed + dt
    recordPrices()
    if elapsed % 60 < dt then sampleMarket() end
end

while elapsed < totalSeconds do
    local outerRemaining = math.min(reportStep, totalSeconds - elapsed)
    while outerRemaining > 0 do
        local dt = math.min(MAX_INTERNAL_STEP, outerRemaining)
        stepSimulation(dt)
        outerRemaining = outerRemaining - dt
    end
    if elapsed >= nextHour then
        reportHour(math.floor(elapsed / 3600))
        nextHour = nextHour + 3600
    end
end

if csv then csv:close() end

------------------------------------------------------------------------------
-- The summary: what the numbers say about the settings
------------------------------------------------------------------------------

out("")
out("After %d hours", args.hours)
out("")
local cfg = Config.game.trade
for _, station in ipairs(stations) do
    out("%s [%s]", station.name, station.stationArchetype or "outpost")
    for _, line in ipairs(station:get(ProductionComponent):getLines()) do
        local recipe = assert(Productions:getDefinition(line.id))
        local state = station.lineState[line]
        local idleShare = 100 * state.idleSeconds / totalSeconds
        local note = ""
        if idleShare > 50 or state.runs == 0 then
            -- The biggest reason first
            local reasons = {
                { "no inputs", state.starved },
                { "output full", state.full },
                { "profit-paused", state.unprofitable },
                { "no crew", state.uncrewed },
            }
            table.sort(reasons, function(a, b) return a[2] > b[2] end)
            ---@type string[]
            local parts = {}
            for _, reason in ipairs(reasons) do
                if reason[2] > 0 then
                    parts[#parts + 1] = string.format("%s %.0f%%", reason[1], 100 * reason[2] / totalSeconds)
                end
            end
            note = string.format("  <- %s %.0f%% of the time: %s",
                state.runs == 0 and "STARVED, never completed a run; idle" or "idle",
                idleShare, table.concat(parts, ", "))
        end
        local flexTag = line.flex and string.format(" [flex, %d retools]", state.retools) or ""
        out("    %-34s %5d runs (%.1f/h)%s%s", recipe.displayName, state.runs,
            state.runs / args.hours, flexTag, note)
    end
    local workforce = assert(station:get(WorkforceComponent))
    out("    crew: %d (standing %d, docked %d), %d needed per line",
        workforce:getTotal(), workforce:getCrew(), workforce:getDockedCount(),
        Config.game.production.workersPerLine)
    local stock = assert(station:get(StockComponent))
    local rows = stock:list()
    table.sort(rows, function(a, b) return a.units > b.units end)
    ---@type string[]
    local parts = {}
    for i = 1, math.min(6, #rows) do
        parts[#parts + 1] = string.format("%s %d", rows[i].item.displayName, rows[i].units)
    end
    out("    stock: %s", table.concat(parts, ", "))
end

out("")
out("Prices on the books (last traded, else the best order, over the run)")
out("    %-22s %-10s %8s %8s %8s %8s", "item", "station", "equil", "min", "mean", "max")
for index, station in ipairs(stations) do
    for _, def in ipairs(watched) do
        local range = priceRange[index .. ":" .. def.id]
        if range then
            local equilibrium = def.startEquilibriumPrice or cfg.defaultPrice
            local note = ""
            local pinnedLow = math.ceil(equilibrium * cfg.minScarcity)
            local pinnedHigh = math.ceil(equilibrium * cfg.maxScarcity)
            if range.max >= pinnedHigh then note = note .. " at the shortage bound" end
            if range.min <= pinnedLow then note = note .. " at the glut bound" end
            out("    %-22s %-10s %8d %8d %8.0f %8d%s", def.displayName, station.name,
                equilibrium, range.min, range.sum / range.n, range.max, note)
        end
    end
end

do
    ---@type { def: ItemDefinition, station: integer, n: integer, low: integer, high: integer, sum: number }[]
    local pinned = {}
    for _, item in pairs(level.items) do
        if item.n > 0 and (item.low + item.high) / item.n > 0.5 then pinned[#pinned + 1] = item end
    end
    table.sort(pinned, function(a, b) return a.sum / a.n < b.sum / b.n end)
    out("")
    out("Price level: %.2f of equilibrium on average over everything traded", level.n > 0 and level.sum / level.n or 1)
    out("Pinned: %d of %d station items spent most of the run at a scarcity bound",
        #pinned, (function() local n = 0 for _ in pairs(level.items) do n = n + 1 end return n end)())
    for i = 1, math.min(8, #pinned) do
        local item = pinned[i]
        out("    %-22s %s  %s %.0f%% of the time", item.def.displayName, stations[item.station].name,
            item.low >= item.high and "glut" or "shortage",
            100 * math.max(item.low, item.high) / item.n)
    end
end

out("")
out("Where the goods came from, in units over the run (a negative number is")
out("what was consumed or carried away)")
out("    %-22s %12s %12s %12s %12s %12s", "item", "produced", "imp - exp", "mined", "hauled", "rebuilds")
do
    ---@type table<integer, boolean>
    local seen = {}
    for _, bucket in pairs(flows) do
        ---@cast bucket table<integer, integer>
        for id in pairs(bucket) do seen[id] = true end
    end
    ---@type integer[]
    local ids = {}
    for id in pairs(seen) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local def = assert(Items:getDefinition(id))
        local produced = flows.production[id] or 0
        local imported = flows.imports[id] or 0
        local mined = flows.mined[id] or 0
        local hauled = flows.trader[id] or 0
        local rebuilt = flows.rebuilt[id] or 0
        if produced ~= 0 or imported ~= 0 or mined ~= 0 or hauled ~= 0 or rebuilt ~= 0 then
            out("    %-22s %12d %12d %12d %12d %12d", def.displayName, produced, imported, mined, hauled, rebuilt)
        end
    end
end

out("")
do
    local units, hauls, mining, held, left = 0, 0, 0, 0, 0
    for _, miner in ipairs(miners) do
        units, hauls, mining = units + miner.delivered, hauls + miner.hauls, mining + miner.mining
        held, left = held + miner.placesHeld, left + miner.left
    end
    out("Miners: %d deliveries, %d units of ore in total (%.1f units/hour), mining %.0f%% of the",
        deliveries, units, units / args.hours, #miners > 0 and 100 * mining / (#miners * totalSeconds) or 0)
    out("        time; with no ore wanted, %d left with an export and %d empty; %d times a trader",
        hauls, left, held)
    out("        took a miner's place")
    local ins, outs, inWorth, outWorth, runs = 0, 0, 0, 0, 0
    ---@type SimHauler[]
    local all = {}
    for _, h in ipairs(haulers) do all[#all + 1] = h end
    for _, m in ipairs(miners) do all[#all + 1] = m end
    for _, h in ipairs(all) do
        ins, outs, runs = ins + h.imports, outs + h.exports, runs + h.runs
        inWorth, outWorth = inWorth + h.importWorth, outWorth + h.exportWorth
    end
    out("Gate haulers (%d): %d import runs (%d credits' worth), %d export runs (%d), %d runs between",
        #haulers, ins, inWorth, outs, outWorth, runs)
    out("        the stations")
    local d = Demand.stats
    out("Demand (credits' worth an hour at base prices): people %.0f (%.0f short), ship upkeep %.0f,",
        d.population / args.hours, d.unmet / args.hours, d.upkeep / args.hours)
    out("        worn fittings %.0f, building %.0f (%d expansions finished, %d under way)",
        d.wear / args.hours, d.construction / args.hours, d.built, #Demand.projects)
    for _, station in ipairs(stations) do
        local site = Demand.sites[station]
        if site then
            out("    %-24s %5.0f people (started %d, room %d), %.0f%% of needs short last", station.name,
                site.population, site.base, site.room, 100 * site.unmet)
        end
    end
    if args.offscreen and #systems > 1 then
        local g = GalaxyEconomy.stats
        out("In the background (GalaxyEconomy), credits' worth an hour at base prices: mined %.0f,",
            g.mined / args.hours)
        out("        imported %.0f (%.0f of it from a neighbour), exported %.0f (%.0f of it to a",
            g.imported / args.hours, g.fromNeighbours / args.hours, g.exported / args.hours,
            g.toNeighbours / args.hours)
        out("        neighbour), moved between stations %.0f, people %.0f (%.0f short), upkeep %.0f;",
            g.moved / args.hours, g.people / args.hours, g.unmet / args.hours, g.upkeep / args.hours)
        out("        %d hauler runs, %d expansions finished", g.runs, g.built)
        ---@type string[]
        local keys = {}
        for key in pairs(GalaxyEconomy.stations) do keys[#keys + 1] = key end
        table.sort(keys)
        for _, key in ipairs(keys) do
            local ledger = GalaxyEconomy.stations[key]
            local short, glut, n = 0, 0, 0
            ---@type number[]
            local fills = {}
            for id, target in pairs(ledger.target) do
                local f = (ledger.stock[id] or 0) / math.max(1, target)
                n = n + 1
                fills[#fills + 1] = f
                if f < 0.35 then short = short + 1 elseif f > 2 then glut = glut + 1 end
            end
            table.sort(fills)
            local people = ledger.people
            out("    %-16s %5.0f people (room %5.0f)%s; goods: median %.2f of target, %d short, %d glutted of %d",
                ledger.label, people and people.population or 0, people and people.room or 0,
                ledger.project and (", building a " .. ledger.project.name) or "",
                fills[math.max(1, math.floor(#fills / 2))] or 0, short, glut, n)
            if ledger.project then
                ---@type string[]
                local pending = {}
                for id, qty in pairs(ledger.project.needs) do
                    if qty >= 1 then
                        pending[#pending + 1] = string.format("%s %d (has %d)", Items:getDefinition(id).displayName,
                            qty, ledger.stock[id] or 0)
                    end
                end
                table.sort(pending)
                out("        still to come: %s", table.concat(pending, ", "))
            end
        end
        for k = 2, #systems do
            local sys = GalaxyEconomy.systems[k]
            out("    S%d: miners mining %.0f%% of the time (last step)", k, 100 * (sys and sys.miningShare or 0))
        end
    end
    if #systems > 1 then
        out("Between the systems (credits' worth at the base price):")
        for _, sys in ipairs(systems) do
            out("    S%d: exports landed at a neighbour %d, went on beyond %d; imports from a neighbour %d,",
                sys.index, sys.exported, sys.lost, sys.fromNeighbours)
            out("        from beyond %d", sys.conjured)
        end
    end
end

if args.combat > 0 then
    local st = Attrition.stats or {}
    local built = st.built or 0
    local shippedIn = st.shippedIn or 0
    local buildSeconds = st.buildSeconds or 0
    local partsValue = st.partsValue or 0
    local closed = built + shippedIn
    local law, pir = combat.lawful, combat.pirate
    local lawClosed, pirClosed = law.built + law.shippedIn, pir.built + pir.shippedIn
    out("Combat: %d ships lost (%d lawful, %d pirate), %d still building; on average %.0f s out;",
        combat.lost, law.lost, pir.lost, #Attrition.orders, closed > 0 and buildSeconds / closed or 0)
    out("        parts used worth %d (%.0f credits/hour)", partsValue, partsValue / args.hours)
    out("        Rebuilt: %.0f%% of lawful ships from the system's own parts; %.1f ships out at any time",
        lawClosed > 0 and 100 * law.built / lawClosed or 0, law.down / totalSeconds)
    if pir.lost > 0 then
        if hideout then
            out("        Pirates: %.0f%% rebuilt from parts at the hideout, %d shipped in after the wait; %.1f out at",
                pirClosed > 0 and 100 * pir.built / pirClosed or 0, pir.shippedIn, pir.down / totalSeconds)
            out("        any time; %d merchant(s) unloaded %d credits' worth of parts; plunder fenced for %d,",
                #combat.merchants, combat.supplied, combat.plundered)
            out("        %d of it spent on parts", Attrition.stats.bought or 0)
        else
            out("        Pirates: %d lost, none rebuilt here (no hideout: they come from outside)", pir.lost)
        end
    end
    for _, order in ipairs(Attrition.orders) do
        local orderStation = order.station --[[@as HeadlessEntity]]
        out("        building: %s at %s, short of %s", order.role, orderStation.name, Attrition.describe(order))
    end
end

if args.contractor then
    ---@type string[]
    local kinds = {}
    for kind, n in pairs(contractor.kinds) do kinds[#kinds + 1] = string.format("%d %s", n, kind) end
    table.sort(kinds)
    local profit = contractor.credits - Config.game.economy.startingCredits
    out("Contractor: %d contracts (%s), %d failed; paid %d, spent %d on goods, %d on repairs",
        contractor.done, table.concat(kinds, ", "), contractor.failed, contractor.earned, contractor.spent,
        contractor.repairs)
    ---@type string[]
    local rates = {}
    for kind, k in pairs(contractor.byKind) do
        rates[#rates + 1] = string.format("%s %.0f", kind, k.seconds > 0 and k.net * 3600 / k.seconds or 0)
    end
    table.sort(rates)
    out("        profit %d (%.0f credits/hour); each kind an hour of its own: %s", profit, profit / args.hours,
        table.concat(rates, ", "))
end

if args.hunter then
    ---@type string[]
    local roles = {}
    for role, n in pairs(hunter.byRole) do roles[#roles + 1] = string.format("%d %s", n, role) end
    table.sort(roles)
    local profit = hunter.credits - Config.game.economy.startingCredits
    if hunter.kills == 0 then
        out("Hunter: no pirates at this level (--level 3 or 4 has them) (0 credits/hour)")
    else
        out("Hunter: %d kills (%s); bounties %d, loot sold for %d, repairs %d",
            hunter.kills, table.concat(roles, ", "), hunter.bounties, hunter.loot, hunter.repairs)
        out("        profit %d (%.0f credits/hour)", profit, profit / args.hours)
    end
end

if args.repairs > 0 then
    out("Repairs: %d hull points for %d credits (%.2f a point; the old flat rate was %.2f);",
        repairs.points, repairs.cost, repairs.points > 0 and repairs.cost / repairs.points or 0,
        Config.game.economy.hullRepairCost)
    out("        %d points from %d Gravewrought Plating, %d patched dear for want of plating",
        repairs.plated, repairs.plates, repairs.dear)
end

if args.crafter then
    if crafter.recipe then
        -- The wallet's change: inputs, the station's cut, the fees and the
        -- sales, with whatever is still in the hangar not counted
        local profit = crafter.credits - Config.game.economy.startingCredits
        out("Crafter: %s, %d runs, spent %d on inputs, sold for %d, profit %d (%.0f credits/hour)",
            crafter.recipe.displayName, crafter.runs, crafter.spent, crafter.earned,
            profit, profit / args.hours)
        local uncrewed = 100 * (crafter.uncrewed or 0) / totalSeconds
        if uncrewed > 10 then
            out("        <- the line had no crew %.0f%% of the time: the station's own lines take", uncrewed)
            out("           its hands first (production.stationCrew, --workers)")
        end
        if profit <= 0 then
            out("        <- renting a line does not pay here (factory.rentShare, trade.spread,")
            out("           and how far the station's prices move as you buy and sell)")
        end
    else
        out("Crafter: no line rented (%s) (0 credits/hour)", crafter.failure or "?")
    end
end

if args.prospector then
    out("Prospector: %d loads of %s (%d units a load), %d units mined, %d of them sold as scrap,",
        prospector.trips, prospector.ore.displayName, prospector.unitsPerTrip,
        prospector.mined, prospector.scrapped)
    out("        earned %d (%.0f credits/hour)", prospector.earned, prospector.earned / args.hours)
end

for _, entry in ipairs(activeScenarios) do
    entry.plugin.report(entry.actor, scenarioCtx, out)
end

if args.trader then
    local profit = trader.credits - trader.startCredits
    out("Trader: %d trips, spent %d, earned %d, profit %d (%.0f credits/hour)",
        trader.trips, trader.bought, trader.sold, profit, profit / args.hours)
    if #systems > 1 then out("        %d jumps between the systems", trader.jumps) end
    if profit <= 0 then
        out("        <- hauling does not pay at these settings (look at trade.spread,")
        out("           trade.targetValue and how much the miners bring in)")
    end
end
out("")
out("Settings used: targetValue=%d priceSoftness=%d scarcity=%.2f..%.2f",
    cfg.targetValue, cfg.priceSoftness, cfg.minScarcity, cfg.maxScarcity)
out("               market: brokerFee=%.2f salesTax=%.2f stationMargin=%.2f orderShare=%.2f",
    Config.game.market.brokerFee, Config.game.market.salesTax,
    Config.game.market.stationMargin, Config.game.market.orderShare)
do
    local f = Config.game.freight
    out("               freight: importBelow=%.2f importTo=%.2f exportAbove=%.2f budget=%d..%d a run",
        f.importBelow, f.importTo, f.exportAbove, f.budget[1], f.budget[2])
    out("               galaxy: depth=%.1f targets, half-life %gh; npcTrip=%ds haulers=%d",
        f.galaxyDepth, f.galaxyHours, args.npcTrip, args.haulers)
end
out("               production: timeScale=%.1f stationCrew=%d stockCeiling=%.1f",
    Config.game.production.timeScale, Config.game.production.stationCrew,
    Config.game.production.stockCeiling)
