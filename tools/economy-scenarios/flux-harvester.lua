--[[----------------------------------------------------------------------------
  flux-harvester: Radiation/pulsar anomaly harvesting career plugin.

  Harvests the highest-value radiation anomaly eligible at `args.level`
  (zones.toml) with a Sunwell Collector, routing both primary and secondary
  drops through shared HoldAccounting so `scrapped <= harvested`.
----------------------------------------------------------------------------]]

local ExplorationData = require("Shared.Data.ExplorationData")
local HoldAccounting = require("economy-scenarios.hold-accounting")

local FluxHarvester = {
    id = "flux-harvester",
    flag = "--flux-harvester",
    argField = "fluxHarvester",
    help = "run a flux harvester collecting radiation anomalies eligible for --level (zones.toml)",
    multiSeedColumn = "flux",
}

---@param ctx EconomySimContext
---@return EconomySimActor
function FluxHarvester.create(ctx)
    return {
        name = "Flux Harvester",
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
function FluxHarvester.update(actor, dt, ctx)
    actor.timer = actor.timer - dt
    if actor.timer > 0 then return end

    local zCfg = ExplorationData.zones()
    local types = ExplorationData.filterByHostility(zCfg.radiation.types, ctx.args.level)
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

    local intensity = 1.6 -- realistic sustainable proximity without losing shields
    local unitsPerCycle = math.max(1, math.floor(2 * intensity + 0.5))
    local cycleSec = 5.0 / (0.75 + 0.25 * intensity)
    local cap = math.max(1, math.floor(Config.game.cargo.holdCapacity / math.max(1, def.mass)))
    local cycles = math.ceil(cap / unitsPerCycle)

    HoldAccounting.add(actor, def.id, cap)
    if sec then
        local secUnits = math.floor(cycles * 0.40)
        if secUnits > 0 then
            HoldAccounting.add(actor, sec.id, secUnits)
        end
    end

    HoldAccounting.sellAllAtBest(actor, ctx)
    actor.trips = actor.trips + 1
    -- Includes periodic shield-cooldown pull-back time (+35% overhead) + travel
    actor.timer = cycles * cycleSec * 1.35 + ctx.args.trip * 1.5
end

---@param actor EconomySimActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function FluxHarvester.report(actor, ctx, out)
    if actor.trips == 0 then
        out("Flux Harvester: no radiation anomalies at --level %d (0 credits/hour)",
            ctx.args.level or Config.game.hostility.homeLevel or 1)
    else
        out("Flux Harvester: %d loads of %s (%d units collected), %d units sold as scrap,",
            actor.trips, actor.itemLabel, actor.harvested, actor.scrapped)
        out("        earned %d (%.0f credits/hour)", actor.earned, actor.earned / ctx.args.hours)
    end
end

---@param text string
---@return number
function FluxHarvester.parseMultiSeed(text)
    return tonumber(text:match("Flux Harvester:.-%((%-?%d+) credits/hour%)")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function FluxHarvester.selftest(ctx, check)
    local savedLevel = ctx.args.level
    ctx.args.level = 3
    local actor = FluxHarvester.create(ctx)
    actor.timer = 0
    ctx.withWallet(actor, function()
        FluxHarvester.update(actor, 1, ctx)
    end)
    ctx.args.level = savedLevel
    check(actor.trips == 1 and actor.harvested > 0,
        string.format("flux-harvester: collected %d units of %s at level 3", actor.harvested, actor.itemLabel))
    check(actor.scrapped <= actor.harvested,
        string.format("flux-harvester: scrapped (%d) <= harvested (%d)", actor.scrapped, actor.harvested))
end

return FluxHarvester
