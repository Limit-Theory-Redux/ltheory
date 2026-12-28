local Ways = require("Shared.History.Ways")

-- Design: doc/script/history.md ("Order and piracy"), doc/script/law.md

---Order and piracy in each system of the civilization model (`CivModel`), two numbers 0..1 a system:
---- **order**, how well its holder keeps the peace: it moves toward what the holder pays for (its
---  `security`, set by `CivInvestmentProcess`, against what the system's piracy calls for), pulled down
---  where the system is contested or on a war front; a system no one holds sinks toward none. A
---  collapse, a secession or a lost holder knocks it down at once (`CivModel:release`, `secede`).
---- **piracy**, how much raiding its traffic draws: it grows where order is low and there is trade
---  worth taking (the trade through it, `CivMarketProcess`'s `flow`), falls where order is high and
---  drains away where there is nothing to take (wild space stays quiet), and roams to the linked
---  systems a little.
---
---Its **lawlessness**, `piracy × (1 − order)` (`CivOrderProcess.lawlessness`), costs the holders output
---and growth (`CivEconomyProcess`), makes its links dearer to trade along (`CivMarketProcess`) and its
---settling harder (`CivInvestmentProcess`).
---
---**Havens.** Piracy that stays high in a system no one holds for `havenYears` makes it a pirate haven
---(a `haven` event). A haven left alone for `realmYears` may grow into a **pirate realm**: a faction of
---the `Freehold` polity that holds the system, keeps order in its own space (its raiders spare the
---traffic that pays it, `freeholdOrder`), takes a toll on the trade through its systems in place of
---tax, and sends its raiders out to its neighbours (`freeholdSpill`). A haven whose system is taken or
---made orderly falls, and leaves a `haven` remnant to find.
---
---A region falling into lawlessness and being cleared again are `lawless` and `cleared` events.
---Cost: one pass over systems and their links a step; two numbers a system.
---@class CivOrderProcess
local CivOrderProcess = Class("CivOrderProcess", function(self)
    self.name = "order"
    -- The share of the gap to its target order a system closes a year.
    self.orderRate = 0.3
    -- The order a holder keeps with no security paid; the rest comes with what it pays.
    self.heldBase = 0.35
    -- How far a contested system's order, and a war front's, is pulled down.
    self.contestedPull = 0.3
    self.warPull = 0.15
    -- Piracy's growth a year at full lure and no order; its fall a year at full order, and, as a share
    -- of that, where there is no trade to take.
    self.piracyGrowth = 0.25
    self.piracyFall = 0.3
    self.idleFall = 0.3
    -- The share of the linked systems' piracy that roams in a year; from a pirate realm's systems,
    -- `freeholdSpill` times as much.
    self.spill = 0.04
    self.freeholdSpill = 3
    -- A pirate realm keeps its own space this much more orderly.
    self.freeholdOrder = 0.2
    -- A pirate realm's toll a year at full trade through a system, in station taxes.
    self.tollStations = 3
    -- Havens: piracy at least `havenPiracy` for `havenYears` in a system no one holds; one left alone
    -- `realmYears` becomes a pirate realm at `realmChance` a year.
    self.havenPiracy = 0.6
    self.havenYears = 25
    self.realmYears = 60
    self.realmChance = 0.02
    -- A region is lawless past `lawlessAt`, and cleared again under `clearedAt`.
    self.lawlessAt = 0.5
    self.clearedAt = 0.15
end)

-- The polity of a pirate realm (`NameCulture.KindOfPolity`: marauders in the live game).
CivOrderProcess.FREEHOLD = "Freehold"

---A system's lawlessness: its piracy times what its order leaves (0 for a system with neither).
---@param s CivSystem
---@return number 0..1
function CivOrderProcess.lawlessness(s)
    return (s.piracy or 0) * (1 - (s.order or 1))
end

---Whether a faction is a pirate realm.
---@param faction CivFaction|nil
---@return boolean
function CivOrderProcess.isFreehold(faction)
    return faction ~= nil and faction.culture ~= nil and faction.culture.polity == CivOrderProcess.FREEHOLD
end

---What a system's order and piracy start at: a held system orderly, one no one holds not, and a
---little piracy everywhere.
---@param s CivSystem
function CivOrderProcess.ensure(s)
    if s.order == nil then s.order = s.owner and 0.6 or 0.2 end
    if s.piracy == nil then s.piracy = 0.1 end
end

-- What is next to nothing is nothing: a number that shrinks by a share a year never gets to 0 by itself, and
-- after centuries is too small to be written right.
local LEAST = 1e-15
local function clamp(x) return x < LEAST and 0 or (x > 1 and 1 or x) end

---The security a system's piracy calls for, a year (credits): what `security` must reach for full order.
---@param model CivModel
---@param s CivSystem
---@return number
function CivOrderProcess.securityNeed(model, s)
    return model.rates.securityCost * math.max(1, s.stations or 0) * (0.5 + (s.piracy or 0))
end

---@param model CivModel
---@param years number
function CivOrderProcess:step(model, years)
    local systems = model.systems
    local flow = model.market and model.market.flow
    local most = 0
    for _, s in ipairs(systems) do
        CivOrderProcess.ensure(s)
        local f = flow and flow[s.id] or 0
        if f > most then most = f end
    end
    local close = 1 - (1 - self.orderRate) ^ years
    local anyWar = next(model.activeWars) ~= nil
    local wild = not Ways.isOpen(model) and Ways.rules(model).wildLure or nil
    -- What roams along the links, from the piracy as it stood before this step: it leaves a system for
    -- its links (moved, not copied). A pirate realm raids outward from its own systems, which keep it.
    local roams, leaves = {}, {}
    for _, s in ipairs(systems) do
        local owner = s.owner and model.factions[s.owner]
        local freehold = CivOrderProcess.isFreehold(owner)
        local out = #s.links > 0 and s.piracy * self.spill * (freehold and self.freeholdSpill or 1) or 0
        if not freehold then leaves[s.id] = out end
        for _, id in ipairs(s.links) do roams[id] = (roams[id] or 0) + out / #s.links end
    end
    for _, s in ipairs(systems) do
        local owner = s.owner and model.factions[s.owner]
        if owner and not owner.alive then owner = nil end
        -- Order toward what the holder pays for.
        local target = 0
        if owner then
            local paid = math.min(1, (s.security or 0) / math.max(CivOrderProcess.securityNeed(model, s), 1e-9))
            target = self.heldBase + (1 - self.heldBase) * paid
            if CivOrderProcess.isFreehold(owner) then target = target + self.freeholdOrder end
            if s.contested then target = target - self.contestedPull end
            if anyWar and owner.wars > 0 then
                for _, id in ipairs(Ways.from(s)) do
                    local other = model.systems[id].owner
                    if other and model:atWar(owner.id, other) then target = target - self.warPull break end
                end
            end
        end
        s.order = clamp(s.order + (clamp(target) - s.order) * close)
        -- Piracy: lured by the trade through the system, held down by order, and roaming in.
        local rich = flow and flow[s.id] or 0
        if wild and not owner then
            -- No trade passes a system without a way to it: its pirates live off the ones next door.
            for _, id in ipairs(s.links) do rich = math.max(rich, wild * (flow and flow[id] or 0)) end
        end
        local lure = most > 0 and math.sqrt(rich / most) or 0
        local grow = self.piracyGrowth * lure * (1 - s.order) * (1 - s.piracy)
        local fall = self.piracyFall * s.piracy * (s.order + self.idleFall * (1 - lure))
        s.piracy = clamp(s.piracy + (grow - fall + (roams[s.id] or 0) - (leaves[s.id] or 0)) * years)
        -- A pirate realm's toll on the trade through its systems.
        if owner and CivOrderProcess.isFreehold(owner) then
            owner.treasury = owner.treasury + lure * model.rates.stationTax * self.tollStations * years
        end
        self:events(model, s, owner, years)
    end
end

---The system's events: lawless and cleared, and its haven rising, becoming a pirate realm or falling.
---@param model CivModel
---@param s CivSystem
---@param owner CivFaction|nil
---@param years number
function CivOrderProcess:events(model, s, owner, years)
    local Kind = model.Kind
    local lawless = CivOrderProcess.lawlessness(s)
    local actors = owner and { owner.id } or {}
    if not s.lawless and lawless > self.lawlessAt and ((s.stations or 0) >= 1 or s.freeStations >= 1) then
        s.lawless = model.year
        model:record(Kind.Lawless, { actors = actors, place = s.id, magnitude = 1 + (s.stations or 0) / 9 })
    elseif s.lawless and lawless < self.clearedAt then
        model:record(Kind.Cleared, { actors = actors, place = s.id, outcome = tostring(math.floor(model.year - s.lawless)) })
        s.lawless = nil
    end
    -- Havens.
    if not owner and s.piracy >= self.havenPiracy then
        s.lawlessYears = (s.lawlessYears or 0) + years
    elseif not s.haven then
        s.lawlessYears = nil
    end
    if not s.haven and not owner and (s.lawlessYears or 0) >= self.havenYears and self:preyNear(model, s) then
        s.haven = model.year
        model:record(Kind.Haven, { actors = {}, place = s.id, outcome = "rose" })
        return
    end
    if not s.haven then return end
    if owner and CivOrderProcess.isFreehold(owner) then return end
    if owner or s.piracy < self.clearedAt then
        -- Taken, or made orderly: the haven falls, and its den is left to find.
        local realm = s.havenRealm and model.factions[s.havenRealm]
        local by = owner and owner.id or (realm and realm.alive and realm.id) or nil
        model:record(Kind.Haven, { actors = by and { by } or {}, place = s.id, outcome = "fell" })
        if by then model:remnant(model.Remnant.Haven, s, by, 1 + (s.freeStations or 0), nil) end
        s.haven, s.lawlessYears = nil, nil
        return
    end
    s.havenHz = s.havenHz or { id = 1000000 + s.id }
    if model.year - s.haven >= self.realmYears and model:happens(s.havenHz, "realm", self.realmChance, years) then
        self:freehold(model, s)
    end
end

---Whether a system linked to this one is held: traffic for a haven's pirates to live on.
---@param model CivModel
---@param s CivSystem
---@return boolean
function CivOrderProcess:preyNear(model, s)
    for _, id in ipairs(s.links) do
        if model.systems[id].owner then return true end
    end
    return false
end

---The easiest way out of a pirate realm's first system gets gates, where ways have to be opened: to a held system.
---@param model CivModel
---@param s CivSystem
local function wayOut(model, s)
    if Ways.isOpen(model) or not s.ways or #s.open > 0 then return end
    local best, least = nil, math.huge
    for i, index in ipairs(s.ways) do
        local hard = model.ways[index].hard or 1
        if model.systems[s.links[i]].owner and hard < least then best, least = index, hard end
    end
    if best then Ways.open(model, best, model.year, s.owner) end
end

---A haven grows into a pirate realm: a faction of the `Freehold` polity holding the system.
---@param model CivModel
---@param s CivSystem
function CivOrderProcess:freehold(model, s)
    local faction = model:found(nil)
    faction.culture.polity = CivOrderProcess.FREEHOLD
    faction.name = faction.culture:factionName(model:streamOf(faction), model:realmNames())
    faction.treasury = model.rates.stationCost
    model:setCradle(faction, s)
    model:settle(s, faction, 1)
    s.owner = faction.id
    s.havenRealm = faction.id
    model:changed()
    wayOut(model, s)
    model:tally(s)
    model:record(model.Kind.Haven, { actors = { faction.id }, place = s.id, outcome = "realm", magnitude = 3 })
end

return CivOrderProcess
