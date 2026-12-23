--[[----------------------------------------------------------------------------
  lunar-mining: Moon mineral extraction & LunarOps career plugin.

  Uses live `Modules.Economy.Managers.LunarOps` to register moon minerals for
  system 1, select the highest-value moon mineral, harvest via a lunar
  extraction crew into a cargo hold using `HoldAccounting`, and sell into the
  best bid. Also models standing capital lunar ops supply cadence.
----------------------------------------------------------------------------]]

local LunarOps = require("Modules.Economy.Managers.LunarOps")
local HoldAccounting = require("economy-scenarios.hold-accounting")

local LunarMining = {
    id = "lunar-mining",
    flag = "--lunar",
    argField = "lunar",
    help = "run a lunar mining operation (LunarOps) harvesting moon minerals",
    multiSeedColumn = "lunar",
}

---@class (exact) LunarMiningActor : EconomySimActor
---@field name string
---@field hold StockComponent
---@field mineralId integer|nil
---@field mineralName string
---@field timer number
---@field opsSupplyTimer number
---@field opsSupplied integer
---@field trips integer
---@field harvested integer
---@field earned integer
---@field scrapped integer
---@field credits number

---@param ctx EconomySimContext
---@return integer[]
local function registerSystemMoons(ctx)
    local names = Config.game.moons and Config.game.moons.minerals or {}
    ---@type integer[]
    local ids = {}
    for _, name in ipairs(names) do
        local def = ctx.Items:getByName(name)
        if def then ids[#ids + 1] = def.id end
    end
    if #ids > 0 then
        LunarOps.record(1, ids)
    end
    return ids
end

---@param ctx EconomySimContext
---@return LunarMiningActor
function LunarMining.create(ctx)
    local moonIds = registerSystemMoons(ctx)
    local bestId = LunarOps.richest(1) or moonIds[1]
    local def = bestId and ctx.Items:getDefinition(bestId) or nil
    return {
        name = "Lunar Mining",
        hold = ctx.StockComponent(Config.game.cargo.holdCapacity),
        mineralId = bestId,
        mineralName = def and def.displayName or "none",
        timer = ctx.args.trip,
        opsSupplyTimer = 0,
        opsSupplied = 0,
        trips = 0,
        harvested = 0,
        earned = 0,
        scrapped = 0,
        credits = Config.game.economy.startingCredits,
    }
end

---@param actor LunarMiningActor
---@param dt number
---@param ctx EconomySimContext
function LunarMining.update(actor, dt, ctx)
    if not actor.mineralId then return end
    local def = ctx.Items:getDefinition(actor.mineralId)
    if not def then return end

    -- Model standing LunarOps supply cadence onto the trade hub
    actor.opsSupplyTimer = actor.opsSupplyTimer + dt
    if actor.opsSupplyTimer >= 600 then
        local hub = ctx.homeStations[1]
        if hub then
            local stock = hub:get(ctx.StockComponent)
            if stock then
                local held = stock:count(actor.mineralId)
                local keep = ctx.StationTradeSystem:targetStock(hub, actor.mineralId)
                local units = math.floor(LunarOps.supply(held, keep, actor.opsSupplyTimer))
                if units > 0 then
                    ctx.StationTradeSystem:deliver(hub, actor.mineralId, units)
                    actor.opsSupplied = actor.opsSupplied + units
                end
            end
        end
        actor.opsSupplyTimer = 0
    end

    -- Player lunar extraction crew trip
    actor.timer = actor.timer - dt
    if actor.timer > 0 then return end

    local ops = Config.game.moons and Config.game.moons.ops or { unitsPerHour = 150 }
    local ratePerSec = (ops.unitsPerHour or 150) / 3600
    local cap = math.max(1, math.floor(Config.game.cargo.holdCapacity / math.max(1, def.mass)))
    local harvestUnits = math.min(cap, math.max(1, math.floor(ops.unitsPerHour * 0.5)))

    HoldAccounting.add(actor, def.id, harvestUnits)
    HoldAccounting.sellAllAtBest(actor, ctx)
    actor.trips = actor.trips + 1
    actor.timer = (harvestUnits / math.max(1e-6, ratePerSec)) + ctx.args.trip * 1.5
end

---@param actor LunarMiningActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function LunarMining.report(actor, ctx, out)
    out("Lunar Mining: %d loads of %s (%d units extracted, %d capital ops supplied), %d units sold as scrap,",
        actor.trips, actor.mineralName, actor.harvested, actor.opsSupplied, actor.scrapped)
    out("        earned %d (%.0f credits/hour)", actor.earned, actor.earned / ctx.args.hours)
end

---@param text string
---@return number
function LunarMining.parseMultiSeed(text)
    return tonumber(text:match("Lunar Mining:.-%((%-?%d+) credits/hour%)")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function LunarMining.selftest(ctx, check)
    local actor = LunarMining.create(ctx)
    check(actor.mineralId ~= nil, "lunar-mining: resolved richest moon mineral " .. tostring(actor.mineralName))
    actor.timer = 0
    ctx.withWallet(actor, function()
        LunarMining.update(actor, 600, ctx)
    end)
    check(actor.trips == 1 and actor.harvested > 0,
        string.format("lunar-mining: extracted %d units of %s", actor.harvested, actor.mineralName))
    check(actor.scrapped <= actor.harvested,
        string.format("lunar-mining: scrapped (%d) <= harvested (%d)", actor.scrapped, actor.harvested))
end

return LunarMining
