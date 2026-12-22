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
    local room = math.floor(actor.hold:getRoomFor(def.id))
    local cap = math.min(room, math.max(1, math.floor(Config.game.cargo.holdCapacity / math.max(1, def.mass))))
    local cycles = 0
    local added = 0
    if cap >= 1 then
        cycles = math.ceil(cap / unitsPerCycle)
        added = HoldAccounting.add(actor, def.id, cap)
        if sec then
            local secUnits = math.floor(cycles * 0.40)
            if secUnits > 0 then
                HoldAccounting.add(actor, sec.id, secUnits)
            end
        end
    end

    local earnedDelta = HoldAccounting.sellAllAtBest(actor, ctx)
    if added > 0 or earnedDelta > 0 then
        actor.trips = actor.trips + 1
    end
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

    -- Verify overflow intake cap leaves excess exotic units in hold while Waste stays uncapped
    local station = ctx.homeStations[1]
    local stock = station and station:get(require("Modules.Economy.Components").Stock) or nil
    local fluxDef = ctx.Items:getByName("Neutron Flux")
    local wasteDef = ctx.Items:getByName("Industrial Waste")
    if station and stock and fluxDef and wasteDef then
        local target = ctx.StationTradeSystem:targetStock(station, fluxDef.id)
        local ceiling = math.max(1, math.floor(target * ctx.StationTradeSystem.buyCeiling(fluxDef.id)))
        local overflowCap = math.max(ceiling + 1, math.floor(ceiling * (Config.game.market.overflowCeilingMult or 2.5)))
        local savedFlux = stock:count(fluxDef.id)
        local savedWaste = stock:count(wasteDef.id)
        stock:set(fluxDef.id, overflowCap)
        stock:set(wasteDef.id, 100000)
        ctx.MarketSystem:refreshStation(station, 0)
        local testHold = ctx.StockComponent(Config.game.cargo.holdCapacity)
        testHold:add(fluxDef.id, 50)
        testHold:add(wasteDef.id, 50)
        ctx.useStore(testHold)
        local fluxRes = ctx.MarketSystem:sellAtMarket(station, station.marketKey, fluxDef.id, 50)
        local wasteRes = ctx.MarketSystem:sellAtMarket(station, station.marketKey, wasteDef.id, 50)
        ctx.useStore(nil)
        stock:set(fluxDef.id, savedFlux)
        stock:set(wasteDef.id, savedWaste)
        ctx.MarketSystem:refreshStation(station, 0)
        check((fluxRes.unsold or 0) == 50 and testHold:count(fluxDef.id) == 50,
            "flux-harvester: full overflow leaves unsold exotic units in hold")
        check((wasteRes.scrapped or 0) == 50 and testHold:count(wasteDef.id) == 0,
            "flux-harvester: Waste recycling remains uncapped")
    end
end

return FluxHarvester
