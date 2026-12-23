--[[----------------------------------------------------------------------------
  market-events: Live MarketEvents simulation plugin.

  Drives `Modules.Economy.Managers.MarketEvents:update(game, elapsed)` against
  the simulated galaxy/stations so events dynamically shift station prices and
  production speeds, reporting triggered events, kinds, and active time.
----------------------------------------------------------------------------]]

local MarketEvents = require("Modules.Economy.Managers.MarketEvents")

local MarketEventsScenario = {
    id = "market-events",
    flag = "--events",
    argField = "events",
    help = "enable live MarketEvents (fires, booms, raids) and report event activity",
    multiSeedColumn = "events",
}

---@class (exact) MarketEventsActor : EconomySimActor
---@field name string
---@field game Meridian
---@field elapsed number
---@field seenIds table<integer, boolean>
---@field totalEvents integer
---@field byKind table<string, integer>
---@field activeSeconds number
---@field maxFactor number
---@field minFactor number
---@field credits number

---@param ctx EconomySimContext
---@return Meridian
local function buildEventGame(ctx)
    ---@type { systems: table<integer, { id: integer, name: string, hostility: integer, links: integer[] }>, links: { id: integer, a: integer, b: integer }[] }
    local galaxy = { systems = {}, links = {} }
    for _, sys in ipairs(ctx.systems) do
        local idx = sys.index --[[@as integer]]
        galaxy.systems[idx] = {
            id = idx,
            name = "System " .. idx,
            hostility = ctx.args.level or 1,
            links = {},
        }
    end
    for _, sys in ipairs(ctx.systems) do
        local idx = sys.index --[[@as integer]]
        local sysA = galaxy.systems[idx]
        for _, there in ipairs(sys.links or {}) do
            local otherIdx = there.index --[[@as integer]]
            if idx < otherIdx then
                local linkId = #galaxy.links + 1
                galaxy.links[linkId] = {
                    id = linkId,
                    a = idx,
                    b = otherIdx,
                }
                local sysB = galaxy.systems[otherIdx]
                if sysA then sysA.links[#sysA.links + 1] = linkId end
                if sysB then sysB.links[#sysB.links + 1] = linkId end
            end
        end
    end
    local raw = {
        currentSystemId = 1,
        galaxy = galaxy,
        stations = ctx.homeStations,
        currentHostility = function() return nil, ctx.args.level or 1 end,
    }
    return raw --[[@as Meridian]]
end

---@param ctx EconomySimContext
---@return MarketEventsActor
function MarketEventsScenario.create(ctx)
    MarketEvents:reset()
    return {
        name = "Market Events",
        game = buildEventGame(ctx),
        elapsed = 0,
        seenIds = {},
        totalEvents = 0,
        byKind = {},
        activeSeconds = 0,
        maxFactor = 1.0,
        minFactor = 1.0,
        credits = Config.game.economy.startingCredits,
    }
end

---@param actor MarketEventsActor
---@param dt number
---@param _ctx EconomySimContext
function MarketEventsScenario.update(actor, dt, _ctx)
    actor.elapsed = actor.elapsed + dt
    MarketEvents:update(actor.game, actor.elapsed)
    if #MarketEvents.events > 0 then
        actor.activeSeconds = actor.activeSeconds + dt
        for _, e in ipairs(MarketEvents.events) do
            if not actor.seenIds[e.id] then
                actor.seenIds[e.id] = true
                actor.totalEvents = actor.totalEvents + 1
                actor.byKind[e.kind] = (actor.byKind[e.kind] or 0) + 1
            end
            if e.factor > actor.maxFactor then actor.maxFactor = e.factor end
            if e.factor < actor.minFactor then actor.minFactor = e.factor end
        end
    end
end

---@param actor MarketEventsActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function MarketEventsScenario.report(actor, ctx, out)
    ---@type string[]
    local kinds = {}
    for k, n in pairs(actor.byKind) do
        kinds[#kinds + 1] = string.format("%d %s", n, k)
    end
    table.sort(kinds)
    local kindStr = #kinds > 0 and table.concat(kinds, ", ") or "none"
    local activePct = 100 * actor.activeSeconds / math.max(1, ctx.args.hours * 3600)
    out("Market Events: %d triggered (%s), active %.0f%% of run, factor range %.2fx..%.2fx",
        actor.totalEvents, kindStr, activePct, actor.minFactor, actor.maxFactor)
end

---@param text string
---@return number
function MarketEventsScenario.parseMultiSeed(text)
    return tonumber(text:match("Market Events: (%d+) triggered")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function MarketEventsScenario.selftest(ctx, check)
    local actor = MarketEventsScenario.create(ctx)
    local e = MarketEvents:start(actor.game, 0)
    check(e ~= nil and e.id ~= nil, "market-events: started event " .. tostring(e and e.kind))
    MarketEventsScenario.update(actor, 60, ctx)
    check(actor.totalEvents >= 1 and actor.activeSeconds > 0,
        string.format("market-events: tracked %d event(s), active %.0fs", actor.totalEvents, actor.activeSeconds))
    MarketEvents:reset()
end

return MarketEventsScenario
