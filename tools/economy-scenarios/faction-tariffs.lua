--[[----------------------------------------------------------------------------
  faction-tariffs: Reputation & polity tariff impact scenario plugin.

  Evaluates `MarketSystem.playerRates` across neutral, resented (taken share),
  and embargoed standings using live `Modules.NPC.Polities` and
  `Modules.NPC.Reputation`, measuring effective tax/fee overhead on a trading
  turnover benchmark.
----------------------------------------------------------------------------]]

local Polities = require("Modules.NPC.Polities")
local Factions = require("Modules.NPC.Factions")

local FactionTariffs = {
    id = "faction-tariffs",
    flag = "--tariffs",
    argField = "tariffs",
    help = "model faction tariff escalation and embargo thresholds (MarketSystem.playerRates)",
    multiSeedColumn = "tariffs",
}

---@class (exact) FactionTariffsRepStub
---@field standings table<string, number>
---@field modify fun(self: FactionTariffsRepStub, faction: string, delta?: number)
---@field get fun(self: FactionTariffsRepStub, faction: string): number
---@field set? fun(self: FactionTariffsRepStub, faction: string, val: number)
---@field isHostile fun(self: FactionTariffsRepStub, faction: string): boolean

---@class (exact) FactionTariffsActor : EconomySimActor
---@field name string
---@field rep FactionTariffsRepStub
---@field polityId string
---@field stationKey string
---@field timer number
---@field samples integer
---@field grossVolume number
---@field baseTaxPaid number
---@field tariffTaxPaid number
---@field maxTariff number
---@field embargoTriggered boolean
---@field credits number

---@return FactionTariffsRepStub
local function ensureReputationStub()
    ---@type FactionTariffsRepStub|nil
    local rep = package.loaded["Modules.NPC.Reputation"]
    if not rep or not rep.get or not rep.isHostile then
        ---@type table<string, number>
        local standings = {}
        rep = {
            standings = standings,
            ---@param _self FactionTariffsRepStub
            ---@param faction string
            ---@param delta? number
            modify = function(_self, faction, delta)
                standings[faction] = (standings[faction] or 0) + (delta or 0)
            end,
            ---@param _self FactionTariffsRepStub
            ---@param faction string
            ---@return number
            get = function(_self, faction)
                return standings[faction] or 0
            end,
            ---@param _self FactionTariffsRepStub
            ---@param faction string
            ---@param val number
            set = function(_self, faction, val)
                standings[faction] = val
            end,
            ---@param _self FactionTariffsRepStub
            ---@param faction string
            ---@return boolean
            isHostile = function(_self, faction)
                return (standings[faction] or 0) < (Config.game.influence.embargoBelow or -0.15)
            end,
        }
        package.loaded["Modules.NPC.Reputation"] = rep
    end
    return rep
end

---@return string, string
local function ensureTariffPolity()
    local id = "tariff_polity"
    Polities.byId = Polities.byId or {}
    Polities.hold = Polities.hold or {}
    Polities.taken = Polities.taken or {}
    Polities.list = Polities.list or {}
    if not Polities.byId[id] then
        local raw = { id = id, name = "Tariff Polity", short = "Tariff", color = { 0.5, 0.5, 0.5 }, kind = Factions.Security, capital = 900, isPlayer = false }
        local p = raw --[[@as Polity]]
        Polities.byId[id] = p
        Polities.list[#Polities.list + 1] = p
    end
    -- Use synthetic system 99 so we never collide with system 1's owner.
    Polities.hold[99] = { owner = id, shares = { [id] = 1.0 } }
    return id, "99:1"
end

---@param _ctx EconomySimContext
---@return FactionTariffsActor
function FactionTariffs.create(_ctx)
    local rep = ensureReputationStub()
    local polityId, stationKey = ensureTariffPolity()
    return {
        name = "Faction Tariffs",
        rep = rep,
        polityId = polityId,
        stationKey = stationKey,
        timer = 0,
        samples = 0,
        grossVolume = 0,
        baseTaxPaid = 0,
        tariffTaxPaid = 0,
        maxTariff = 1.0,
        embargoTriggered = false,
        credits = Config.game.economy.startingCredits,
    }
end

---@param actor FactionTariffsActor
---@param dt number
---@param ctx EconomySimContext
function FactionTariffs.update(actor, dt, ctx)
    actor.timer = actor.timer + dt
    if actor.timer < 3600 then return end
    actor.timer = actor.timer - 3600
    actor.samples = actor.samples + 1

    ---@type table<string, number>
    local takenMap = Polities.taken
    local savedTaken = takenMap[actor.polityId]
    local savedRep = actor.rep:get(actor.polityId)

    -- Baseline neutral rates (taken = 0, standing = 0)
    takenMap[actor.polityId] = 0
    if actor.rep.set then actor.rep:set(actor.polityId, 0) end
    local neutral = ctx.MarketSystem.playerRates(actor.stationKey)

    -- Escalating resentment: taken grows by 0.10 per hour up to 1.0
    local taken = math.min(1.0, actor.samples * 0.10)
    takenMap[actor.polityId] = taken
    local escalated = ctx.MarketSystem.playerRates(actor.stationKey)
    actor.maxTariff = math.max(actor.maxTariff, escalated.tariff or 1.0)

    -- Simulate 50,000 cr hourly trade turnover through the station
    local turnover = 50000
    actor.grossVolume = actor.grossVolume + turnover
    actor.baseTaxPaid = actor.baseTaxPaid + turnover * ((neutral.tax or 0) + (neutral.fee or 0))
    actor.tariffTaxPaid = actor.tariffTaxPaid + turnover * ((escalated.tax or 0) + (escalated.fee or 0))

    -- Check embargo threshold
    if actor.rep.set then
        actor.rep:set(actor.polityId, (Config.game.influence.embargoBelow or -0.15) - 0.05)
        local emb = ctx.MarketSystem.playerRates(actor.stationKey)
        if emb.embargo then actor.embargoTriggered = true end
        actor.rep:set(actor.polityId, savedRep)
    end
    takenMap[actor.polityId] = savedTaken
end

---@param actor FactionTariffsActor
---@param ctx EconomySimContext
---@param out fun(fmt: string, ...)
function FactionTariffs.report(actor, ctx, out)
    local overhead = actor.tariffTaxPaid - actor.baseTaxPaid
    out("Faction Tariffs: %d hourly samples, max tariff %.2fx, base fees %.0f cr, tariffed fees %.0f cr (+%.0f cr/h overhead), embargo=%s",
        actor.samples, actor.maxTariff, actor.baseTaxPaid, actor.tariffTaxPaid,
        overhead / math.max(1, ctx.args.hours), tostring(actor.embargoTriggered))
end

---@param text string
---@return number
function FactionTariffs.parseMultiSeed(text)
    return tonumber(text:match("Faction Tariffs:.-%+(%-?%d+) cr/h overhead")) or 0
end

---@param ctx EconomySimContext
---@param check fun(cond: boolean, msg: string)
function FactionTariffs.selftest(ctx, check)
    local actor = FactionTariffs.create(ctx)
    FactionTariffs.update(actor, 3600, ctx)
    FactionTariffs.update(actor, 3600, ctx)
    check(actor.maxTariff > 1.0,
        string.format("faction-tariffs: tariff escalates above 1.0x (%.2fx)", actor.maxTariff))
    check(actor.tariffTaxPaid > actor.baseTaxPaid,
        string.format("faction-tariffs: tariffed fees (%.0f) > base fees (%.0f)", actor.tariffTaxPaid, actor.baseTaxPaid))
    check(actor.embargoTriggered, "faction-tariffs: embargo triggers below embargoBelow standing")
end

return FactionTariffs
