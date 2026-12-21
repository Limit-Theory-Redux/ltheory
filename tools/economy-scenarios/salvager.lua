--[[----------------------------------------------------------------------------
  salvager: Salvage site clearing career plugin.

  Consumes `sCfg.hulkDrops` and `sCfg.cacheDrops` from `res/data/salvage.toml`
  via ExplorationData, mirroring `SalvageSites:rollLoot`
  (script/Modules/Exploration/Managers/SalvageSites.lua:L850-L873) with
  deterministic RNG and shared hold accounting.
----------------------------------------------------------------------------]]

local ExplorationData = require("Shared.Data.ExplorationData")
local HoldAccounting = require("economy-scenarios.hold-accounting")

local Salvager = {
    id = "salvager",
    flag = "--salvager",
    argField = "salvager",
    help = "run a salvager clearing salvage sites eligible for --level (salvage.toml)",
    multiSeedColumn = "salvager",
}

--- Roll a flat drop table (`sCfg.hulkDrops` or `sCfg.cacheDrops`), aligned with
--- `SalvageSites:rollLoot`.
---@param tableDrops { item: string, minTier?: integer, chance?: number, tierChance?: number, min?: integer, max?: integer, scaleByTier?: boolean }[]|nil
---@param tier integer
---@param tierMult integer
---@param rng HeadlessRNG
---@param onDrop fun(itemName: string, count: integer)
function Salvager.rollDropTable(tableDrops, tier, tierMult, rng, onDrop)
    for _, entry in ipairs(tableDrops or {}) do
        if tier >= (entry.minTier or 1) then
            local rollChance = (entry.chance or 1.0) + (entry.tierChance or 0) * tier
            if rollChance >= 1.0 or rng:getUniform() < rollChance then
                local lo = entry.min or 1
                local hi = math.max(lo, entry.max or lo)
                local count = (lo == hi) and lo or rng:getInt(lo, hi)
                if entry.scaleByTier then count = count * tierMult end
                if count > 0 then
                    onDrop(entry.item, count)
                end
            end
        end
    end
end

---@class SalvagerActor : EconomySimActor
---@field name string
---@field hold StockComponent
---@field rng HeadlessRNG
---@field timer number
---@field sites integer
---@field cycles integer
---@field harvested integer
---@field modules integer
---@field bpcs integer
---@field earned integer
---@field scrapped integer
---@field credits number

---@param ctx EconomySimContext
---@return SalvagerActor
function Salvager.create(ctx)
    return {
        name = "Salvager",
        hold = ctx.StockComponent(Config.game.cargo.holdCapacity),
        rng = RNG.Create((ctx.args.seed or 1) + 101) --[[@as HeadlessRNG]],
        timer = ctx.args.trip * 1.5,
        sites = 0,
        cycles = 0,
        harvested = 0,
        modules = 0,
        bpcs = 0,
        earned = 0,
        scrapped = 0,
        credits = Config.game.economy.startingCredits,
    }
end

---@param actor SalvagerActor
---@param dt number
---@param ctx EconomySimContext
function Salvager.update(actor, dt, ctx)
    actor.timer = actor.timer - dt
    if actor.timer > 0 then return end

    local level = ctx.args.level or 1
    local sCfg = ExplorationData.salvage()
    ---@type { key: string, cfg: SalvageArchetype, w: number }[]
    local eligible = {}
    local totalW = 0
    for _, key in ipairs(sCfg.archetypeOrder) do
        local a = sCfg.archetypes[key]
        if a and level >= (a.minHostility or 0) and level <= (a.maxHostility or 99) then
            local w = a.weight
            if key == "abandoned_station" then w = w * (1 + level * 0.4) end
            if key == "derelict" then w = w * (1 + level * 0.2) end
            eligible[#eligible + 1] = { key = key, cfg = a, w = w }
            totalW = totalW + w
        end
    end
    if #eligible == 0 then
        actor.timer = 600
        return
    end

    local rng = actor.rng
    local roll, acc, arch = rng:getUniform() * totalW, 0, eligible[1].cfg
    for _, e in ipairs(eligible) do
        acc = acc + e.w
        if roll <= acc then
            arch = e.cfg
            break
        end
    end

    local hulks = rng:getInt(arch.hulks[1], arch.hulks[2])
    local caches = rng:getInt(arch.caches[1], arch.caches[2])
    local totalCycles = 0

    ---@param name string
    ---@param count integer
    local function addDrop(name, count)
        HoldAccounting.addByName(actor, ctx.Items, name, count)
    end

    ---@param isCache boolean
    local function rollModuleAndBpc(isCache)
        local modChance = arch.moduleChance * (isCache and 1.8 or 1.0)
        if rng:getUniform() < modChance then
            local rareC = arch.tier >= 3 and 0.40 or (arch.tier == 2 and 0.18 or 0.05)
            local pool = (rng:getUniform() < rareC) and sCfg.rareModulePool or sCfg.modulePool
            if pool and #pool > 0 then
                local added = HoldAccounting.addByName(actor, ctx.Items, pool[rng:getInt(1, #pool)], 1)
                if added > 0 then actor.modules = actor.modules + added end
            end
        end
        local bpcChance = arch.bpcChance * (isCache and 1.7 or 0.75)
        if rng:getUniform() < bpcChance then
            actor.bpcs = actor.bpcs + 1
        end
    end

    for _ = 1, hulks do
        local charges = rng:getInt(arch.charges[1], arch.charges[2])
        totalCycles = totalCycles + charges
        for _ = 1, charges do
            Salvager.rollDropTable(sCfg.hulkDrops, arch.tier, 1, rng, addDrop)
            rollModuleAndBpc(false)
        end
    end

    for _ = 1, caches do
        Salvager.rollDropTable(sCfg.cacheDrops, arch.tier, arch.tier, rng, addDrop)
        rollModuleAndBpc(true)
    end

    HoldAccounting.sellAllAtBest(actor, ctx)
    actor.sites = actor.sites + 1
    actor.cycles = actor.cycles + totalCycles

    local guardTime = rng:getUniform() < arch.guardChance and 90 or 0
    actor.timer = ctx.args.trip * 1.8 + totalCycles * 5.0 + caches * sCfg.cacheScanTime + guardTime
end

---@param actor SalvagerActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function Salvager.report(actor, ctx, out)
    out("Salvager: %d sites cleared (%d cycles, %d units salvaged, %d modules, %d BPCs), %d units sold as scrap,",
        actor.sites, actor.cycles, actor.harvested, actor.modules, actor.bpcs, actor.scrapped)
    out("        earned %d (%.0f credits/hour)", actor.earned, actor.earned / ctx.args.hours)
end

---@param text string
---@return number
function Salvager.parseMultiSeed(text)
    return tonumber(text:match("Salvager:.-%((%-?%d+) credits/hour%)")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function Salvager.selftest(ctx, check)
    local sCfg = ExplorationData.salvage()
    check(sCfg.hulkDrops and #sCfg.hulkDrops > 0, "salvager: salvage.toml hulkDrops loaded")
    check(sCfg.cacheDrops and #sCfg.cacheDrops > 0, "salvager: salvage.toml cacheDrops loaded")
    local actor = Salvager.create(ctx)
    actor.timer = 0
    ctx.withWallet(actor, function()
        Salvager.update(actor, 1, ctx)
    end)
    check(actor.sites == 1 and actor.harvested > 0,
        string.format("salvager: cleared site and salvaged %d units", actor.harvested))
    check(actor.scrapped <= actor.harvested,
        string.format("salvager: scrapped (%d) <= harvested (%d)", actor.scrapped, actor.harvested))
end

return Salvager
