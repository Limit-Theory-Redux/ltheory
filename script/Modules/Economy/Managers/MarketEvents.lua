local Items = require("Shared.Registries.Items")
local FeedbackCue = require("Shared.Audio.FeedbackCue")
local Loaded = require("Shared.Helpers.Loaded")

--- Market events (Config.game.marketEvents): something happens in a system
--- -- a refinery fire, a mining boom, pirate raids -- and for a while every
--- station there values a few goods at a multiple of what it otherwise
--- would. The live markets (StationTradeSystem:basePrice) and the
--- background ones (GalaxyEconomy:quote) both ask `factor`, so a spike shows
--- in the books, the market notes and the price history alike.
---
--- An event eases in and out (`ramp` of its time each way), and is posted as
--- news to a player within `newsRange` jumps.
---@class (exact) MarketEventKindConfig
---@field id string
---@field groups string[]
---@field factor number[]
---@field duration number[]
---@field title string
---@field text string
---@field weight number
---@field count integer[]
---@field offscreenOnly boolean|nil

---@class (exact) MarketEventsConfig
---@field interval number[]
---@field maxActive integer
---@field range integer
---@field newsRange integer
---@field ramp number
---@field systemCooldown number|nil
---@field kindCooldown number|nil
---@field kindPenalty number|nil
---@field famineStockRatio number|nil
---@field worldBoosts table<string, number>|nil
---@field worldBoostStep table<string, number>|nil
---@field kinds MarketEventKindConfig[]

---@class (exact) MarketEvents
---@field events MarketEvent[]
---@field nextId integer
---@field timer number|nil
---@field lastAt number|nil
---@field now number|nil
---@field liveSystem integer|nil
---@field liveChanged boolean|nil
---@field warCooldown table<integer, number>
---@field lastSystemAt table<integer, number>
---@field lastKindAt table<string, number>
---@field weight fun(event: MarketEvent, now: number): number
local MarketEvents = {
    events = {},
    nextId = 1,
    timer = nil,
    liveSystem = nil, -- the system whose stations are live (set by the game)
    warCooldown = {},
    lastSystemAt = {}, -- systemId -> simTime when last event ended there
    lastKindAt = {}, -- kindId -> simTime when last event of this kind started or ended
}

---@return MarketEventsConfig
local function cfg() return Config.game.marketEvents end

local rng = nil
local function random()
    rng = rng or RNG.FromTime()
    return rng
end
---@param r RNG
---@param range number[]
---@return number
local function between(r, range) return range[1] + (range[2] - range[1]) * r:getUniform() end

function MarketEvents:reset()
    self.events = {}
    self.nextId = 1
    self.timer = nil
    self.lastAt = nil
    self.now = nil
    self.liveSystem = nil
    self.liveChanged = nil
    self.warCooldown = {}
    self.lastSystemAt = {}
    self.lastKindAt = {}
end

---@class (exact) MarketEvent
---@field id integer
---@field kind string
---@field systemId integer
---@field items table<integer, boolean>
---@field factor number
---@field startsAt number
---@field endsAt number
---@field title string
---@field text string

--- How strongly an event is felt at `now`: 0 before and after, 1 in its
--- middle, easing between.
---@return number 0..1
---@param event MarketEvent
---@param now number the game clock
function MarketEvents.weight(event, now)
    local span = event.endsAt - event.startsAt
    if span <= 0 or now < event.startsAt or now >= event.endsAt then return 0 end
    local ramp = math.max(1, span * cfg().ramp)
    local w = math.min(1, (now - event.startsAt) / ramp, (event.endsAt - now) / ramp)
    return w * w * (3 - 2 * w)
end

--- What a system's stations multiply an item's value by now (1: nothing
--- going on).
---@param systemId integer|nil
---@param itemId integer
---@param now number|nil the game clock (default: the last update's)
---@return number
function MarketEvents:factor(systemId, itemId, now)
    if not systemId then return 1 end
    now = now or self.now or 0
    local f = 1
    for _, e in ipairs(self.events) do
        if e.systemId == systemId and e.items[itemId] then
            f = f * (1 + (e.factor - 1) * MarketEvents.weight(e, now))
        end
    end
    return f
end

--- Production speed multiplier for a recipe in the live system based on active
--- market events (a refinery fire slows output lines for affected goods; a
--- boom accelerates downstream recipes that consume the surplus raw inputs
--- without accelerating already-overstocked outputs).
---@param recipe ProductionDefinition
---@return number
function MarketEvents:liveSpeedMult(recipe)
    if not self.liveSystem or not recipe or not recipe.outputs then return 1.0 end
    local now = self.now or 0
    local mult = 1.0
    for _, e in ipairs(self.events) do
        if e.systemId == self.liveSystem then
            local w = MarketEvents.weight(e, now)
            if w > 0 then
                local outputHits = false
                for _, out in ipairs(recipe.outputs) do
                    if e.items[out.item.id] then outputHits = true break end
                end
                if outputHits and e.kind == "fire" then
                    mult = mult * (1.0 - 0.65 * w)
                elseif not outputHits and e.kind == "boom" and recipe.inputs then
                    for _, inp in ipairs(recipe.inputs) do
                        if e.items[inp.item.id] then
                            mult = mult * (1.0 + 0.25 * w)
                            break
                        end
                    end
                end
            end
        end
    end
    return math.max(0.25, mult)
end

--- Extra NPC role slots driven by active events in the live system.
---@param role string
---@return integer
function MarketEvents:liveRoleBonus(role)
    if not self.liveSystem then return 0 end
    local now = self.now or 0
    local bonus = 0
    for _, e in ipairs(self.events) do
        if e.systemId == self.liveSystem and MarketEvents.weight(e, now) > 0.15 then
            if (e.kind == "raids" or e.kind == "war_raid") and (role == "pirate" or role == "security" or role == "blockadeRunner") then
                bonus = bonus + 1
            elseif e.kind == "war_capture" and (role == "security" or role == "trader" or role == "blockadeRunner") then
                bonus = bonus + 1
            elseif e.kind == "boom" and role == "trader" then
                bonus = bonus + 1
            elseif (e.kind == "fire" or e.kind == "famine") and (role == "trader" or role == "blockadeRunner") then
                bonus = bonus + 1
            end
        end
    end
    return math.min(2, bonus)
end

--- The live markets' factor: the system being played.
---@param itemId integer
---@return number
function MarketEvents:liveFactor(itemId)
    return self:factor(self.liveSystem, itemId)
end

--- The events touching an item in a system (the market tab).
---@return MarketEvent[]
---@param systemId integer
---@param itemId integer|nil nil: any item
function MarketEvents:affecting(systemId, itemId)
    ---@type MarketEvent[]
    local out = {}
    for _, e in ipairs(self.events) do
        if e.systemId == systemId and (not itemId or e.items[itemId]) then out[#out + 1] = e end
    end
    return out
end

--- The goods of some groups with a price, by id.
---@param groups string[]
---@return ItemDefinition[]
local function goodsOf(groups)
    ---@type table<string, boolean>
    local want = {}
    ---@type ItemDefinition[]
    local out = {}
    for _, g in ipairs(groups) do want[g] = true end
    for _, def in pairs(Items.byName or {}) do
        if want[def.group] and def.startEquilibriumPrice and not def.prize then out[#out + 1] = def end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

---@param names string[]
---@return string
local function formatNames(names)
    if #names > 1 then
        return table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
    end
    return names[1] or "goods"
end

---@class (exact) MarketEventWorldSignals
---@field raidsEligible boolean
---@field mults table<string, number>
---@field itemsByKind table<string, table<integer, boolean>>
---@field namesByKind table<string, string[]>

--- Trigger a bounded wartime market event in `systemId` in response to a
--- polity border-war campaign strike ("raid") or territory flip ("capture").
--- Respects per-system deduplication, per-system cooldowns, and a global cap
--- so simultaneous border strikes never stack unbounded price multipliers.
---@param systemId integer
---@param eventType "raid"|"capture"
---@param opts { systemName?: string, attackerName?: string, ownerName?: string, prevOwnerName?: string, now?: number }|nil
---@return MarketEvent|nil
function MarketEvents:triggerPolityWar(systemId, eventType, opts)
    if not systemId then return nil end
    local c = cfg()
    if not c then return nil end
    local now = (opts and opts.now) or self.now or 0
    -- Per-system deduplication: never stack two active events in the same system
    for _, e in ipairs(self.events) do
        if e.systemId == systemId and now < e.endsAt then return nil end
    end
    -- Per-system wartime cooldown
    local coolUntil = self.warCooldown and self.warCooldown[systemId]
    if coolUntil and now < coolUntil then return nil end
    -- Bounded global cap
    local maxTotal = (c.maxActive or 4) + 2
    if #self.events >= maxTotal then return nil end

    local isCapture = eventType == "capture"
    local groups = isCapture
        and { "Refined Materials", "Module", "Consumable" }
        or { "Module", "Weapon", "Refined Materials" }
    local goods = goodsOf(groups)
    if #goods == 0 then return nil end

    local r = random()
    local pickCount = math.min(#goods, r:getInt(2, 3))
    ---@type table<integer, boolean>
    local items = {}
    ---@type string[]
    local names = {}
    for _ = 1, pickCount do
        ---@type ItemDefinition
        local def
        repeat def = goods[r:getInt(1, #goods)] until not items[def.id]
        items[def.id] = true
        names[#names + 1] = def.displayName
    end

    local factorRange = isCapture and { 1.45, 1.90 } or { 1.35, 1.75 }
    local durRange = isCapture and { 1200, 1800 } or { 900, 1500 }
    local dur = between(r, durRange)
    local ramp = math.max(1, dur * (c.ramp or 0.15))
    -- Start halfway through ease-in so the wartime shock is felt immediately
    local startsAt = now - ramp * 0.5
    local endsAt = now + dur
    local sysName = (opts and opts.systemName) or ("System " .. tostring(systemId))
    local title = isCapture
        and string.format("Wartime transition in %s", sysName)
        or string.format("Border raid in %s", sysName)
    local text = isCapture
        and string.format("Post-capture reconstruction: %s in urgent demand", formatNames(names))
        or string.format("Garrison re-arming: %s prices spiking", formatNames(names))
    ---@type MarketEvent
    local event = {
        id = self.nextId,
        kind = isCapture and "war_capture" or "war_raid",
        systemId = systemId,
        items = items,
        factor = between(r, factorRange),
        startsAt = startsAt,
        endsAt = endsAt,
        title = title,
        text = text,
    }
    self.nextId = self.nextId + 1
    self.events[#self.events + 1] = event
    self.warCooldown = self.warCooldown or {}
    self.warCooldown[systemId] = now + 600
    if systemId == self.liveSystem then
        self.liveChanged = true
    end
    return event
end

--- Evaluate real live-system simulation state into bounded weight multipliers
--- and economy-grounded item lists. Only called when the event timer expires
--- and the live system is eligible to host a new event.
---@param game Meridian
---@param c MarketEventsConfig
---@return MarketEventWorldSignals
local function evaluateLiveWorldSignals(game, c)
    ---@type MarketEventWorldSignals
    local signals = {
        raidsEligible = false,
        mults = {},
        itemsByKind = {},
        namesByKind = {},
    }
    local sysId = game and game.currentSystemId
    if not sysId or not game.galaxy then return signals end

    local system = game.galaxy.systems[sysId]
    local hostility = (system and system.hostility)
        or (game.currentHostility and select(2, game:currentHostility())) or 1
    local boosts = c.worldBoosts or {}
    local steps = c.worldBoostStep or {}

    -- 1. Active Attrition ship losses -> enable & boost live Pirate Raids
    local Attrition = Loaded.get("Modules.Economy.Managers.Attrition")
    local orders = Attrition and Attrition.orders or nil
    local orderCount = orders and #orders or 0
    local minRaidOrders = (hostility >= 4) and 1 or 2
    if orders and orderCount >= minRaidOrders then
        signals.raidsEligible = true
        local cap = boosts.raids or 2.5
        local step = steps.raids or 0.5
        signals.mults.raids = math.min(cap, 1.0 + (orderCount - minRaidOrders + 1) * step)
        ---@type table<integer, boolean>
        local raidItems = {}
        ---@type string[]
        local raidNames = {}
        for _, order in ipairs(orders) do
            for _, def in ipairs(order.items or {}) do
                if not raidItems[def.id] and #raidNames < 3 then
                    raidItems[def.id] = true
                    raidNames[#raidNames + 1] = def.displayName
                end
            end
        end
        if #raidNames > 0 then
            signals.itemsByKind.raids = raidItems
            signals.namesByKind.raids = raidNames
        end
    end

    -- 2. Live station stock scan (single pass):
    --    - Raw materials / ore strictly above production stockCeiling -> boost boom
    --    - Consumables below famineStockRatio * target -> boost famine
    local StationTradeSystem = Loaded.get("Modules.Economy.Systems.StationTradeSystem")
    if StationTradeSystem and game.stations then
        local stockCeiling = (Config.game.production and Config.game.production.stockCeiling) or 1.5
        local famineRatio = c.famineStockRatio or 0.40
        local allowBoomBoost = orderCount == 0 and hostility < 4

        ---@type table<integer, boolean>
        local surplusItems = {}
        ---@type string[]
        local surplusNames = {}
        ---@type table<integer, boolean>
        local scarceItems = {}
        ---@type string[]
        local scarceNames = {}

        for _, st in ipairs(game.stations) do
            if st and st:isValid() then
                for _, row in ipairs(StationTradeSystem:listing(st)) do
                    local g = row.item.group
                    local id = row.item.id
                    if allowBoomBoost and (g == "Ore" or g == "Raw Materials")
                        and not surplusItems[id] and #surplusNames < 3 then
                        local target = StationTradeSystem:targetStock(st, id)
                        if target > 0 and row.units > target * stockCeiling then
                            surplusItems[id] = true
                            surplusNames[#surplusNames + 1] = row.item.displayName
                        end
                    elseif g == "Consumable" and not scarceItems[id] and #scarceNames < 3 then
                        local target = StationTradeSystem:targetStock(st, id)
                        if target > 0 and row.units < target * famineRatio then
                            scarceItems[id] = true
                            scarceNames[#scarceNames + 1] = row.item.displayName
                        end
                    end
                end
            end
        end

        if #surplusNames >= 1 then
            local cap = boosts.boom or 2.0
            local step = steps.boom or 0.35
            signals.mults.boom = math.min(cap, 1.0 + #surplusNames * step)
            signals.itemsByKind.boom = surplusItems
            signals.namesByKind.boom = surplusNames
        end

        if #scarceNames >= 1 then
            local cap = boosts.famine or 2.5
            local step = steps.famine or 0.5
            signals.mults.famine = math.min(cap, 1.0 + #scarceNames * step)
            signals.itemsByKind.famine = scarceItems
            signals.namesByKind.famine = scarceNames
        end
    end

    return signals
end

--- Recency weight multiplier for an event kind: drops to `kindPenalty` right
--- after that kind starts or ends, and recovers linearly to 1.0 over
--- `kindCooldown` seconds.
---@param kindId string
---@param now number
---@param c MarketEventsConfig
---@return number
function MarketEvents:kindRecencyMult(kindId, now, c)
    local lastAt = self.lastKindAt and self.lastKindAt[kindId]
    local cooldown = c.kindCooldown or 0
    if not lastAt or cooldown <= 0 or now < lastAt then return 1.0 end
    local elapsed = now - lastAt
    if elapsed >= cooldown then return 1.0 end
    local penalty = c.kindPenalty or 0.2
    return penalty + (1.0 - penalty) * (elapsed / cooldown)
end

--- Unified weighted event director: scores all eligible `(systemId, kind)`
--- candidates in a single pass combining base kind weights, bounded live-system
--- world-state multipliers, per-system cooldowns, and per-kind recency
--- penalties.
---@param game Meridian
---@param now number the game clock
---@return MarketEvent|nil event
function MarketEvents:start(game, now)
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    local c = cfg()
    local r = random()
    local systems = BountyBoard.within(game.galaxy, game.currentSystemId, c.range)
    if #systems == 0 then return nil end

    -- Exclude systems that already have an active event or are on cooldown
    ---@type table<integer, boolean>
    local busy = {}
    for _, e in ipairs(self.events) do busy[e.systemId] = true end
    local systemCooldown = c.systemCooldown or 0
    ---@type integer[]
    local free = {}
    local liveFree = false
    for _, id in ipairs(systems) do
        local lastEnd = self.lastSystemAt and self.lastSystemAt[id]
        local onCooldown = lastEnd ~= nil and systemCooldown > 0 and now >= lastEnd and (now - lastEnd) < systemCooldown
        if not busy[id] and not onCooldown then
            free[#free + 1] = id
            if id == game.currentSystemId then liveFree = true end
        end
    end
    if #free == 0 then return nil end

    local liveSignals = liveFree and evaluateLiveWorldSignals(game, c) or nil
    ---@type MarketEventKindConfig[]
    local allKinds = c.kinds or {}

    ---@type { systemId: integer, kind: MarketEventKindConfig, score: number, items: table<integer, boolean>|nil, names: string[]|nil }[]
    local candidates = {}
    local totalScore = 0
    for _, systemId in ipairs(free) do
        local isLive = systemId == game.currentSystemId
        for _, k in ipairs(allKinds) do
            local allowed = true
            if k.offscreenOnly and isLive then
                allowed = (k.id == "raids") and (liveSignals ~= nil and liveSignals.raidsEligible)
            end
            if allowed and (k.weight or 0) > 0 then
                local worldMult = (isLive and liveSignals and liveSignals.mults[k.id]) or 1.0
                local recencyMult = self:kindRecencyMult(k.id, now, c)
                local score = k.weight * worldMult * recencyMult
                if score > 0 then
                    totalScore = totalScore + score
                    candidates[#candidates + 1] = {
                        systemId = systemId,
                        kind = k,
                        score = score,
                        items = isLive and liveSignals and liveSignals.itemsByKind[k.id] or nil,
                        names = isLive and liveSignals and liveSignals.namesByKind[k.id] or nil,
                    }
                end
            end
        end
    end
    if #candidates == 0 or totalScore <= 0 then return nil end

    local roll, acc, picked = r:getUniform() * totalScore, 0, candidates[1]
    for _, cand in ipairs(candidates) do
        acc = acc + cand.score
        if roll <= acc then picked = cand break end
    end

    local systemId = picked.systemId
    local kind = picked.kind
    ---@type table<integer, boolean>
    local items = {}
    ---@type string[]
    local names = {}
    if picked.items and picked.names and #picked.names > 0 then
        for id in pairs(picked.items) do items[id] = true end
        for _, name in ipairs(picked.names) do names[#names + 1] = name end
    else
        local goods = goodsOf(kind.groups)
        if #goods == 0 then return nil end
        for _ = 1, math.min(#goods, r:getInt(kind.count[1], kind.count[2])) do
            ---@type ItemDefinition
            local def
            repeat def = goods[r:getInt(1, #goods)] until not items[def.id]
            items[def.id] = true
            names[#names + 1] = def.displayName
        end
    end

    local system = game.galaxy.systems[systemId]
    local event = {
        id = self.nextId, kind = kind.id, systemId = systemId, items = items,
        factor = between(r, kind.factor),
        startsAt = now, endsAt = now + between(r, kind.duration),
        title = string.format(kind.title, system and system.name or "?"),
        text = string.format(kind.text, formatNames(names)),
    }
    self.nextId = self.nextId + 1
    self.events[#self.events + 1] = event
    self.lastKindAt[kind.id] = now
    return event
end

--- Each step: events end, new ones happen. Returns the news for the
--- player: { text, color, systemId } each (MarketNews posts it).
---@param game Meridian
---@param now number the game clock
---@return { text: string, color: number[], systemId: integer }[]
function MarketEvents:update(game, now)
    self.now = now
    self.liveSystem = game.currentSystemId
    ---@type { text: string, color: number[], systemId: integer }[]
    local out = {}
    local c = cfg()
    if not c or not game.galaxy then return out end
    local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
    ---@param systemId integer
    ---@return boolean|nil, integer|nil
    local function near(systemId)
        local j = BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId, systemId)
        return j and j <= c.newsRange, j
    end
    for i = #self.events, 1, -1 do
        local e = self.events[i]
        if now >= e.endsAt then
            table.remove(self.events, i)
            self.lastSystemAt[e.systemId] = now
            self.lastKindAt[e.kind] = now
            if e.systemId == game.currentSystemId then self.liveChanged = true end
            if near(e.systemId) then
                local ending = e.kind == "raids" and " are over: prices are settling." or " is over: prices are settling."
                out[#out + 1] = { text = e.title .. ending, color = { 0.7, 0.8, 0.9 },
                    systemId = e.systemId }
            end
        end
    end
    self.timer = self.timer or between(random(), c.interval)
    self.timer = self.timer - (now - (self.lastAt or now))
    self.lastAt = now
    if self.timer <= 0 then
        self.timer = between(random(), c.interval)
        if #self.events < c.maxActive then
            local e = self:start(game, now)
            if e and e.systemId == game.currentSystemId then self.liveChanged = true end
            if e then
                local ok, j = near(e.systemId)
                if ok then
                    local up = e.factor > 1
                    out[#out + 1] = {
                        text = string.format("%s%s. %s.", e.title,
                            j == 0 and ", here" or string.format(", %d jump%s away", j, j == 1 and "" or "s"), e.text),
                        color = up and { 1.0, 0.75, 0.35 } or { 0.55, 0.85, 1.0 },
                        systemId = e.systemId,
                    }
                    FeedbackCue.emit("market_alert")
                end
            end
        end
    end
    return out
end

------------------------------------------------------------------------------
-- Saving

function MarketEvents:snapshot()
    ---@type { id: integer, kind: string, systemId: integer, items: integer[], factor: number, startsAt: number, endsAt: number, title: string, text: string }[]
    local out = {}
    for _, e in ipairs(self.events) do
        ---@type integer[]
        local items = {}
        for id in pairs(e.items) do items[#items + 1] = id end
        out[#out + 1] = { id = e.id, kind = e.kind, systemId = e.systemId, items = items, factor = e.factor,
            startsAt = e.startsAt, endsAt = e.endsAt, title = e.title, text = e.text }
    end
    ---@type table<integer, number>
    local lastSystemAt = {}
    for sysId, at in pairs(self.lastSystemAt or {}) do
        local nSys = tonumber(sysId)
        local nAt = tonumber(at)
        if nSys and nAt then lastSystemAt[math.floor(nSys)] = nAt end
    end
    ---@type table<string, number>
    local lastKindAt = {}
    for kindId, at in pairs(self.lastKindAt or {}) do
        local nAt = tonumber(at)
        if type(kindId) == "string" and nAt then lastKindAt[kindId] = nAt end
    end
    return {
        events = out,
        nextId = self.nextId,
        timer = self.timer,
        now = self.now,
        liveSystem = self.liveSystem,
        lastSystemAt = lastSystemAt,
        lastKindAt = lastKindAt,
    }
end

---@class (exact) MarketEventsSnapshot
---@field events { id: integer, kind: string, systemId: integer, items: integer[], factor: number, startsAt: number, endsAt: number, title: string, text: string }[]|nil
---@field nextId integer|nil
---@field timer number|nil
---@field now number|nil
---@field liveSystem integer|nil
---@field lastSystemAt table<integer, number>|nil
---@field lastKindAt table<string, number>|nil

---@param state MarketEventsSnapshot|nil
function MarketEvents:restore(state)
    self:reset()
    if type(state) ~= "table" then return end
    local nextId = tonumber(state.nextId)
    self.nextId = nextId and math.floor(nextId) or 1
    self.timer = tonumber(state.timer)
    self.now = tonumber(state.now)
    local liveSys = tonumber(state.liveSystem)
    self.liveSystem = liveSys and math.floor(liveSys) or nil
    for _, e in ipairs(state.events or {}) do
        ---@type table<integer, boolean>
        local items = {}
        for _, id in ipairs(e.items or {}) do
            local num = tonumber(id)
            if num then items[math.floor(num)] = true end
        end
        self.events[#self.events + 1] = { id = e.id, kind = e.kind, systemId = e.systemId,
            items = items, factor = e.factor, startsAt = e.startsAt,
            endsAt = e.endsAt, title = e.title, text = e.text }
    end
    if type(state.lastSystemAt) == "table" then
        for sysId, at in pairs(state.lastSystemAt) do
            local nSys = tonumber(sysId)
            local nAt = tonumber(at)
            if nSys and nAt then self.lastSystemAt[math.floor(nSys)] = nAt end
        end
    end
    if type(state.lastKindAt) == "table" then
        for kindId, at in pairs(state.lastKindAt) do
            local nAt = tonumber(at)
            if type(kindId) == "string" and nAt then self.lastKindAt[kindId] = nAt end
        end
    end
end

return MarketEvents
