--[[----------------------------------------------------------------------------
  gas-miner: Gas cloud harvesting career plugin.

  Harvests the highest-value gas cloud eligible at `args.level` (zones.toml)
  with a Nebula Siphon, routing both primary gas and secondary drops through
  shared HoldAccounting so `scrapped <= harvested`.
----------------------------------------------------------------------------]]

local ExplorationData = require("Shared.Data.ExplorationData")
local HoldAccounting = require("economy-scenarios.hold-accounting")

local GasMiner = {
    id = "gas-miner",
    flag = "--gas-miner",
    argField = "gasMiner",
    help = "run a gas miner siphoning nebula clouds eligible for --level (zones.toml)",
    multiSeedColumn = "gas",
}

---@param ctx EconomySimContext
---@return EconomySimActor
function GasMiner.create(ctx)
    return {
        name = "Gas Miner",
        hold = ctx.StockComponent(Config.game.cargo.holdCapacity),
        timer = ctx.args.trip,
        trips = 0,
        harvested = 0,
        earned = 0,
        scrapped = 0,
        itemLabel = "none",
        credits = Config.game.economy.startingCredits,
    }
end

---@param actor EconomySimActor
---@param dt number
---@param ctx EconomySimContext
function GasMiner.update(actor, dt, ctx)
    actor.timer = actor.timer - dt
    if actor.timer > 0 then return end

    local zCfg = ExplorationData.zones()
    local types = ExplorationData.filterByHostility(zCfg.gas.types, ctx.args.level)
    if #types == 0 then
        actor.timer = 600
        return
    end

    local pick, bestP = types[1], -1
    for _, t in ipairs(types) do
        local def = ctx.Items:getByName(t.item)
        local p = def and (def.startEquilibriumPrice or 0) or 0
        if p > bestP then pick, bestP = t, p end
    end

    local def = ctx.Items:getByName(pick.item)
    if not def then
        actor.timer = 600
        return
    end
    local sec = pick.secondary and ctx.Items:getByName(pick.secondary) or nil
    actor.itemLabel = def.displayName or pick.item

    local unitsPerCycle = 3
    local cycleSec = 4.5 / (1 + (zCfg.gas.moveSpeedBonus or 0.45) * 0.75)
    local room = math.floor(actor.hold:getRoomFor(def.id))
    local cap = math.min(room, math.max(1, math.floor(Config.game.cargo.holdCapacity / math.max(1, def.mass))))
    local cycles = 0
    local added = 0
    if cap >= 1 then
        cycles = math.ceil(cap / unitsPerCycle)
        added = HoldAccounting.add(actor, def.id, cap)
        if sec then
            local secUnits = math.floor(cycles * 0.35)
            if secUnits > 0 then
                HoldAccounting.add(actor, sec.id, secUnits)
            end
        end
    end

    local earnedDelta = HoldAccounting.sellAllAtBest(actor, ctx)
    if added > 0 or earnedDelta > 0 then
        actor.trips = actor.trips + 1
    end
    actor.timer = cycles * cycleSec + ctx.args.trip * 1.3
end

---@param actor EconomySimActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function GasMiner.report(actor, ctx, out)
    out("Gas Miner: %d loads of %s (%d units scooped), %d units sold as scrap,",
        actor.trips, actor.itemLabel, actor.harvested, actor.scrapped)
    out("        earned %d (%.0f credits/hour)", actor.earned, actor.earned / ctx.args.hours)
end

---@param text string
---@return number
function GasMiner.parseMultiSeed(text)
    return tonumber(text:match("Gas Miner:.-%((%-?%d+) credits/hour%)")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function GasMiner.selftest(ctx, check)
    local actor = GasMiner.create(ctx)
    actor.timer = 0
    ctx.withWallet(actor, function()
        GasMiner.update(actor, 1, ctx)
    end)
    check(actor.trips == 1 and actor.harvested > 0,
        string.format("gas-miner: scooped %d units of %s", actor.harvested, actor.itemLabel))
    check(actor.scrapped <= actor.harvested,
        string.format("gas-miner: scrapped (%d) <= harvested (%d)", actor.scrapped, actor.harvested))
end

return GasMiner
