--[[----------------------------------------------------------------------------
  hull-upgrades: Hull upgrade progression curve plugin.

  Loads flyable hulls from `res/data/hulls.toml` via `Shared.Definitions.HullDefs`
  and `Shared.Registries.Hulls`, simulating an industrial/hauling career that
  upgrades along the cargo-hull ladder (Imp -> Harpy -> Scarab -> Behemoth) as
  profits accumulate, reporting upgrade timestamps, hold scaling, and cr/h.
----------------------------------------------------------------------------]]

local HoldAccounting = require("economy-scenarios.hold-accounting")

local HullUpgrades = {
    id = "hull-upgrades",
    flag = "--hull-curve",
    argField = "hullCurve",
    help = "simulate hull upgrade progression curve (Imp -> Harpy -> Scarab -> Behemoth)",
    multiSeedColumn = "hull",
}

local LADDER_NAMES = { "Imp", "Harpy", "Scarab", "Behemoth" }

local function loadHullLadder()
    require("Shared.Definitions.HullDefs")
    local Hulls = require("Shared.Registries.Hulls")
    local byName = {}
    for _, h in ipairs(Hulls:getAll()) do
        byName[h.name] = h
    end
    local ladder = {}
    for _, name in ipairs(LADDER_NAMES) do
        local h = byName[name]
        if h then
            local price = (h.item and h.item.startEquilibriumPrice) or 0
            local cap = (h.cargoCapacity and h.cargoCapacity > 0) and h.cargoCapacity or Config.game.cargo.holdCapacity
            local miningBonus = (h.bonuses and h.bonuses.miningRate) or 1.0
            local warpBonus = (h.bonuses and h.bonuses.warpSpool) or 1.0
            ladder[#ladder + 1] = {
                id = h.id,
                name = h.name,
                class = h.class,
                cargoCapacity = cap,
                price = price,
                miningRate = miningBonus,
                warpSpool = warpBonus,
            }
        end
    end
    return ladder
end

---@param ctx EconomySimContext
---@return EconomySimActor
function HullUpgrades.create(ctx)
    local ladder = loadHullLadder()
    local first = ladder[1] or {
        name = "Starter",
        cargoCapacity = Config.game.cargo.holdCapacity,
        price = 0,
        miningRate = 1.0,
        warpSpool = 1.0,
    }
    return {
        name = "Hull Curve",
        ladder = ladder,
        tier = 1,
        hull = first,
        hold = ctx.StockComponent(first.cargoCapacity),
        elapsed = 0,
        timer = ctx.args.trip,
        trips = 0,
        harvested = 0,
        earned = 0,
        scrapped = 0,
        upgrades = {},
        credits = Config.game.economy.startingCredits,
        startCredits = Config.game.economy.startingCredits,
    }
end

---@param actor EconomySimActor
---@param dt number
---@param ctx EconomySimContext
function HullUpgrades.update(actor, dt, ctx)
    actor.elapsed = actor.elapsed + dt
    actor.timer = actor.timer - dt
    if actor.timer > 0 then return end

    -- Mine the best-bid ore available in system 1 using current hull's hold & bonuses
    local bestOre, bestPerSec
    for _, ore in ipairs(ctx.systems[1].ores) do
        local _, bid = ctx.bestQuote(ore.def.id, "bid")
        local perSec = (bid or ore.def.startEquilibriumPrice or 10) / ctx.OreData.cutTime(ore.def.id)
        if not bestPerSec or perSec > bestPerSec then
            bestOre, bestPerSec = ore.def, perSec
        end
    end
    bestOre = bestOre or ctx.systems[1].ores[1].def

    local cap = math.max(1, math.floor(actor.hull.cargoCapacity / math.max(1, bestOre.mass)))
    HoldAccounting.add(actor, bestOre.id, cap)
    HoldAccounting.sellAllAtBest(actor, ctx)
    actor.trips = actor.trips + 1

    -- Attempt hull upgrade if we can afford the next hull on the ladder
    local nextHull = actor.ladder[actor.tier + 1]
    if nextHull and nextHull.price > 0 and ctx.PlayerWallet:get() >= nextHull.price then
        if ctx.PlayerWallet:remove(nextHull.price, "Upgrade hull: " .. nextHull.name) then
            actor.tier = actor.tier + 1
            actor.hull = nextHull
            actor.hold = ctx.StockComponent(nextHull.cargoCapacity)
            actor.upgrades[#actor.upgrades + 1] = {
                name = nextHull.name,
                hour = actor.elapsed / 3600,
                cost = nextHull.price,
            }
        end
    end

    local cutTime = ctx.cutSeconds(bestOre.id, cap) / math.max(0.1, actor.hull.miningRate)
    local tripTime = ctx.args.trip / math.max(0.1, actor.hull.warpSpool)
    actor.timer = cutTime + tripTime
end

---@param actor EconomySimActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function HullUpgrades.report(actor, ctx, out)
    local milestones = {}
    for _, u in ipairs(actor.upgrades) do
        milestones[#milestones + 1] = string.format("%s@%.1fh", u.name, u.hour)
    end
    local hist = #milestones > 0 and table.concat(milestones, " -> ") or "none"
    out("Hull Curve: final %s (hold %d t), %d trips, %d units mined, %d scrapped, upgrades [%s],",
        actor.hull.name, actor.hull.cargoCapacity, actor.trips, actor.harvested, actor.scrapped, hist)
    out("        earned %d (%.0f credits/hour)", actor.earned, actor.earned / ctx.args.hours)
end

---@param text string
---@return number
function HullUpgrades.parseMultiSeed(text)
    return tonumber(text:match("Hull Curve:.-%((%-?%d+) credits/hour%)")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function HullUpgrades.selftest(ctx, check)
    local actor = HullUpgrades.create(ctx)
    check(#actor.ladder >= 4, string.format("hull-upgrades: loaded %d hulls in progression ladder", #actor.ladder))
    check(actor.ladder[#actor.ladder].cargoCapacity > actor.ladder[1].cargoCapacity,
        "hull-upgrades: cargo capacity scales up across hull ladder")
    actor.timer = 0
    ctx.withWallet(actor, function()
        HullUpgrades.update(actor, 1, ctx)
    end)
    check(actor.trips == 1 and actor.harvested > 0,
        string.format("hull-upgrades: completed trip in %s (%d units)", actor.hull.name, actor.harvested))
    check(actor.scrapped <= actor.harvested,
        string.format("hull-upgrades: scrapped (%d) <= harvested (%d)", actor.scrapped, actor.harvested))
end

return HullUpgrades
