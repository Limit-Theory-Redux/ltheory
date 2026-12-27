-- Checks when a station counts as short of an input and what it is put down to (`Shared/Economy/Shortages`), and what
-- the game tells of it (`ShortageSystem`), on a station of its own without a system round it. Logs each failed check
-- and ends with a failure exit code.
--
-- Run: LTHEORY_BACKGROUND=1 ./bin/ltr.exe Economy/ShortagesTest
local Application = require("States.Application")
local Entity = require("Core.ECS.Entity")
local Config = require("Config.Economy.ShortageConfig")
local Economy = require("Modules.Economy.Components")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ShortageSystem = require("Modules.Economy.Systems.ShortageSystem")
local MarketRules = require("Shared.Economy.MarketRules")
local Shortages = require("Shared.Economy.Shortages")
local Recipes = require("Shared.Definitions.RecipeDefs")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local SaveSchema = require("Core.Save.SaveSchema")
require("Modules.Economy.Save")

---@class ShortagesTest: Application
local ShortagesTest = Subclass("ShortagesTest", Application)

function ShortagesTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("ShortagesTest: FAILED: " .. what, ...)
    end
    return ok
end

function ShortagesTest:rules()
    local cfg, watch, ITEM = Config, {}, 7
    local known
    local function look(fill, now) return Shortages.look(watch, ITEM, fill, now, cfg, function() return known end) end
    -- Looks at a store every minute, from one time to another; what it told, with when.
    local function hold(fill, from, to)
        local told, detail, at
        for now = from, to, cfg.everyS do
            local change, d = look(fill, now)
            if change then told, detail, at = change, d, now end
        end
        return told, detail, at
    end
    local low, span = cfg.shortAt / 2, cfg.usualS
    self:check(hold(1, 0, span) == nil, "a full store is no shortage")
    self:check(hold(low, span + 60, span + cfg.afterS) == nil, "nor one just run low")
    look(1, span + cfg.afterS + 60)
    self:check(watch[ITEM].since == nil and watch[ITEM].usual > 0.99, "and never was, once it is filled")
    local start = 2 * span
    local told, cause, at = hold(low, start, start + 2 * cfg.afterS)
    self:check(told == "began" and cause == nil and at == start + cfg.afterS, "one that stays low is, once (%s)", tostring(at))
    self:check(look((cfg.shortAt + cfg.enoughAt) / 2, start + 3 * cfg.afterS) == nil, "a little more doesn't end it")
    local change, lasted = look(cfg.enoughAt, start + 4 * cfg.afterS)
    self:check(change == "ended" and lasted == 4 * cfg.afterS, "enough does, with how long it was")

    watch = {}
    hold(cfg.usual - 0.1, 0, span)
    self:check(hold(low, span + 60, span + 2 * cfg.afterS) == nil, "a store that is low as a rule is no news")
    known = { kind = "raid" }
    look(cfg.usual - 0.1, 2 * span)
    told, cause = hold(low, 2 * span + 60, 2 * span + 2 * cfg.afterS)
    self:check(told == "began" and cause == known, "unless a loss emptied it")
    watch, known = {}, nil
    self:check(hold(low, 0, 2 * cfg.afterS) == nil, "nor is one low from the first look")

    local causes = {}
    local cargo = { { item = ITEM, count = 5 } }
    Shortages.remember(causes, { kind = "ship", at = 100, station = 1, cargo = cargo }, cfg)
    Shortages.remember(causes, { kind = "convoy", at = 200, cargo = cargo }, cfg)
    Shortages.remember(causes, { kind = "raid", at = 300, station = 2, cargo = { { item = 8, count = 1 } } }, cfg)
    local function why(station, item, since)
        local cause = Shortages.causeOf(causes, station, item, since, cfg)
        return cause and cause.kind
    end
    self:check(why(1, ITEM, 400) == "convoy", "the last loss of the good is the cause")
    self:check(why(1, ITEM, 120) == "ship", "one after it ran low is not")
    self:check(why(2, 8, 400) == "raid" and why(1, 8, 400) == nil, "a raid is one for the station it robbed alone")
    self:check(why(1, 9, 400) == nil, "nor is a loss of other goods")
    self:check(why(1, ITEM, 200 + cfg.causeS + 1) == nil, "nor one long ago")
    Shortages.remember(causes, { kind = "ship", at = 1e5, station = 1, cargo = cargo }, cfg)
    self:check(#causes == 1, "old ones are forgotten (%d kept)", #causes)
end

function ShortagesTest:station()
    local now, told = MarketplaceSystem.now, {}
    local clock = 1000
    MarketplaceSystem.now = function() return clock end
    WorldEvents.checking = true
    local unsubscribe = {
        WorldEvents:subscribe("ShortageBegan", function(e) told[#told + 1] = e end),
        WorldEvents:subscribe("ShortageEnded", function(e) told[#told + 1] = e end),
    }
    local recipe = Recipes.IronRefinery
    local lines = { { recipe = recipe, size = 1 } }
    local production = Economy.Production({})
    production.lines = lines
    local inventory, maker = Economy.Inventory(), Economy.MarketMaker()
    local station = Entity.Create("Test works", inventory, production, maker)
    local flows = MarketRules.flows(lines)
    local input = recipe.inputs[1].item.id
    for itemId in pairs(flows.chain) do
        InventoryManager:add(inventory, itemId,
            math.ceil(MarketRules.targetOf(flows, itemId, maker:getStockCycles(), maker:getResupplyS())))
    end
    ShortageSystem:clear()
    local function round(s)
        clock = clock + s
        -- A round: who there is, then one station a step.
        for _ = 1, 4 do ShortageSystem:onPreSim() end
    end
    round(0)
    self:check(#told == 0 and station:get(Economy.Shortage) ~= nil, "a stocked station is short of nothing")

    WorldEvents:report("StationRaidEnded", { station = station, outcome = "robbed", units = 9, worth = 9,
        cargo = { { item = input, count = 9 } } })
    InventoryManager:remove(inventory, input, InventoryManager:count(inventory, input))
    round(Config.everyS)
    self:check(#told == 0, "a store just emptied is no news")
    for _ = 1, Config.afterS / Config.everyS do round(Config.everyS) end
    local e = told[1]
    self:check(#told == 1 and e.kind == "ShortageBegan" and e.station.id == station.id and e.item == input and e.fill == 0,
        "one that stays empty is told (%d told)", #told)
    self:check(e and e.cause and e.cause.kind == "raid", "with the raid that emptied it")

    -- A save keeps what is known to be short, by item name.
    local shortage = station:get(Economy.Shortage)
    local watch = SaveSchema.byClass[Economy.Shortage].fields.watch.type
    local saved = watch.save(shortage.watch)
    local loaded = watch.load(saved)
    self:check(loaded[input] and loaded[input].short and loaded[input].since == shortage.watch[input].since,
        "a save keeps it")

    InventoryManager:add(inventory, input, math.ceil(MarketRules.targetOf(flows, input, maker:getStockCycles(),
        maker:getResupplyS())))
    round(Config.everyS)
    self:check(#told == 2 and told[2].kind == "ShortageEnded" and told[2].lasted >= Config.afterS,
        "and its end, once it is stocked again")
    for _, stop in ipairs(unsubscribe) do stop() end
    WorldEvents.checking = false
    MarketplaceSystem.now = now
    ShortageSystem:clear()
end

function ShortagesTest:onInit()
    self.passed, self.failed = 0, 0
    for _, part in ipairs({ "rules", "station" }) do
        local ok, err = xpcall(function() self[part](self) end, debug.traceback)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    Log.Info("ShortagesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ShortagesTest
