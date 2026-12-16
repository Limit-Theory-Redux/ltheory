local Items = require("Shared.Registries.Items")
local Productions = require("Shared.Registries.Productions")
local ProductionDefinition = require("Shared.Types.ProductionDefinition")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local PlayerStations = require("Modules.Economy.Managers.PlayerStations")

--- Logistics staff at the player's own stations (docs/logistics-automation.md).
---
--- Phase 1: Foremen. Once the Logistics Office is researched
--- (SovereignResearch), Foremen are hired at an outpost for a signing fee
--- and a wage. Each runs some of the outpost's free lines on its own: the
--- lines the player runs by hand are never touched.
---
--- What they make is learned from use. Every input a line takes at a station
--- counts as use of that item there, so the station keeps a rolling rate of
--- use per game hour for each item, and a target stock of a few hours of it.
--- About once a minute the Foremen look at what is under target, and give
--- their lines to it, earliest stage first. A recipe whose inputs are short
--- pulls the shortfall back into demand for those inputs, so the chain fills
--- from the bottom. Final assembly (hulls, modules, weapons: Drydock recipes
--- and anything that makes Equipment) is never automated.
---
--- Before Pooled Storage each station plans for itself. After it, the
--- stations that share the pool plan as one: their use and what their lines
--- have in hand are counted together.
---
--- The planning runs where the lines run (PlayerFactories:update): live in
--- the player's system, and in the catch-up when they come back.
---@class Logistics
local Logistics = {
    ---@type table<string, LogisticsStation>
    stations = {},
}

---@class LogisticsStation
---@field foremen integer
---@field use table<integer, number> units an hour, by item id
---@field taken table<integer, number> units taken since the last plan
---@field clock number game seconds since the last plan
---@field owed number wages run up and not yet paid
---@field unpaid boolean the last wage went unpaid: the Foremen are idle
---@field stalls LogisticsStall[] what is under target and why (not saved)
---@field pulled table<integer, number> shortfalls pulled from inputs at the last plan (not saved)

---@class LogisticsStall
---@field itemId integer
---@field text string

---@return table Config.game.logistics
local function cfg() return Config.game.logistics end

---@return PlayerFactories
local function factories() return require("Modules.Economy.Managers.PlayerFactories") end

---@return SovereignResearch
local function research() return require("Modules.NPC.SovereignResearch") end

--- A new game: no staff.
function Logistics:reset()
    self.stations = {}
end

--- Whether the Logistics Office is researched.
---@return boolean
function Logistics.unlocked()
    return research():has("logistics")
end

--- A station's staff and what it has learned, made on demand.
---@param key string
---@return LogisticsStation
function Logistics:at(key)
    local record = self.stations[key]
    if not record then
        record = { foremen = 0, use = {}, taken = {}, clock = 0, owed = 0, unpaid = false, stalls = {}, pulled = {} }
        self.stations[key] = record
    end
    return record
end

--- How many Foremen a station has room for: enough to run all its lines.
---@param key string
---@return integer
function Logistics.maxForemen(key)
    return math.ceil(PlayerStations:lines(key) / cfg().foreman.lines)
end

--- How many lines a station's Foremen may run.
---@param key string
---@return integer
function Logistics:foremanLines(key)
    local record = self.stations[key]
    if not record then return 0 end
    return math.min(PlayerStations:lines(key), record.foremen * cfg().foreman.lines)
end

--- Whether a recipe is the Foremen's to run: anything with inputs but
--- final assembly.
---@param recipe ProductionDefinition
---@return boolean
function Logistics.automatable(recipe)
    if #recipe.inputs == 0 or #recipe.outputs == 0 then return false end
    if recipe.class == ProductionDefinition.Class.Drydock then return false end
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.group == "Equipment" then return false end
    end
    return true
end

--- Hire a Foreman here.
---@param key string
---@return boolean hired, string|nil reason
function Logistics:hire(key)
    if not PlayerStations.isOwnedKey(key) then return false, "Foremen work at your own stations" end
    if not Logistics.unlocked() then return false, "research the Logistics Office first" end
    local record = self:at(key)
    if record.foremen >= Logistics.maxForemen(key) then return false, "every line here has a Foreman" end
    local fee = cfg().foreman.hire
    if not PlayerWallet:remove(fee, "Foreman hired") then return false, "not enough credits" end
    factories():at(key)
    record.foremen = record.foremen + 1
    record.clock = cfg().planEvery -- (plans at once)
    return true
end

--- Let a Foreman go. Lines beyond what the rest can run are given back.
---@param key string
---@return boolean
function Logistics:dismiss(key)
    local record = self.stations[key]
    if not record or record.foremen <= 0 then return false end
    record.foremen = record.foremen - 1
    self:trim(key)
    return true
end

--- Give back the Foremen's lines beyond what they may run, idle ones first.
---@param key string
---@param limit integer|nil (default: what the Foremen here may run)
function Logistics:trim(key, limit)
    limit = limit or self:foremanLines(key)
    local leases = factories():leases(key)
    local count = 0
    for _, lease in ipairs(leases) do
        if lease.auto then count = count + 1 end
    end
    for pass = 1, 2 do
        local index = #leases
        while count > limit and index >= 1 do
            local lease = leases[index]
            if lease.auto and (pass == 2 or not lease.running) then
                table.remove(leases, index)
                count = count - 1
            end
            index = index - 1
        end
    end
end

------------------------------------------------------------------------------
-- Learned use

--- A line here took a run's inputs: that is use.
---@param key string
---@param recipe ProductionDefinition
function Logistics:used(key, recipe)
    local record = self:at(key)
    for _, entry in ipairs(recipe.inputs) do
        local id = entry.item.id
        record.taken[id] = (record.taken[id] or 0) + entry.count
    end
end

--- Fold what was taken into the rolling rates.
---@param record LogisticsStation
---@param elapsed number game seconds
local function fold(record, elapsed)
    if elapsed <= 0 then return end
    local b = cfg().buffer
    local keep = math.exp(-elapsed / (b.window * 3600))
    local seen = {}
    for id in pairs(record.use) do seen[id] = true end
    for id in pairs(record.taken) do seen[id] = true end
    for id in pairs(seen) do
        local rate = record.use[id] or 0
        local burst = (record.taken[id] or 0) / b.window
        rate = rate * keep + burst
        record.use[id] = rate >= b.minRate * 0.1 and rate or nil
    end
    record.taken = {}
end

--- The stations that plan together with this one: those sharing its store.
---@param key string
---@return string[]
function Logistics:network(key)
    local pool = factories().pool
    if not pool or factories():hangar(key) ~= pool then return { key } end
    local keys = {}
    for other, record in pairs(factories().stations) do
        if record.hangar == pool and PlayerStations.isOwnedKey(other) then keys[#keys + 1] = other end
    end
    table.sort(keys)
    return keys
end

--- Units an hour of an item used across a station's network.
---@param key string
---@param itemId integer
---@return number
function Logistics:useOf(key, itemId)
    local rate = 0
    for _, other in ipairs(self:network(key)) do
        local record = self.stations[other]
        rate = rate + (record and record.use[itemId] or 0)
    end
    return rate
end

--- The stock the Foremen keep of an item (0: none, it has not been used).
---@param key string
---@param itemId integer
---@return integer
function Logistics:target(key, itemId)
    local b = cfg().buffer
    local rate = self:useOf(key, itemId)
    if rate < b.minRate then return 0 end
    return math.max(b.floor, math.ceil(rate * b.hours))
end

--- Every item with a target across the network: `{ item, target, have, rate }`,
--- the furthest under target first.
---@param key string
---@return table[]
function Logistics:buffers(key)
    local ids = {}
    for _, other in ipairs(self:network(key)) do
        local record = self.stations[other]
        for id in pairs(record and record.use or {}) do ids[id] = true end
    end
    local hangar = factories():hangar(key)
    local rows = {}
    for id in pairs(ids) do
        local target = self:target(key, id)
        local item = Items:getDefinition(id)
        if target > 0 and item then
            rows[#rows + 1] = { item = item, target = target, have = hangar:count(id), rate = self:useOf(key, id) }
        end
    end
    table.sort(rows, function(a, b)
        local fa, fb = a.have / a.target, b.have / b.target
        if fa ~= fb then return fa < fb end
        return a.item.id < b.item.id
    end)
    return rows
end

------------------------------------------------------------------------------
-- Planning

--- How many units of `itemId` one run of a recipe makes.
---@param recipe ProductionDefinition
---@param itemId integer
---@return integer
local function makes(recipe, itemId)
    local n = 0
    for _, entry in ipairs(recipe.outputs) do
        if entry.item.id == itemId then n = n + entry.count end
    end
    return n
end

--- Whether any recipe at all makes an item.
---@param itemId integer
---@return boolean
local function madeAnywhere(itemId)
    for _, recipe in ipairs(Productions:getAll()) do
        if #recipe.inputs > 0 and makes(recipe, itemId) > 0 then return true end
    end
    return false
end

local STAGE = {
    [ProductionDefinition.Class.Refinery] = 1,
    [ProductionDefinition.Class.Powerplant] = 1,
    [ProductionDefinition.Class.Factory] = 2,
    [ProductionDefinition.Class.Misc] = 2,
}

--- What the lines of a network have in hand of an item: the runs under way
--- or queued on every line, the player's own included.
---@param keys string[]
---@return table<integer, number>
local function inFlight(keys)
    local out = {}
    for _, key in ipairs(keys) do
        for _, lease in ipairs(factories():leases(key)) do
            local recipe = Productions:getDefinition(lease.id)
            if recipe then
                local runs = lease.runs or 1
                for _, entry in ipairs(recipe.outputs) do
                    out[entry.item.id] = (out[entry.item.id] or 0) + entry.count * runs
                end
            end
        end
    end
    return out
end

--- Why an item is not being made, followed back through its inputs:
--- "waits on Polymer Composite ← Hydrogen ← none in storage".
---@param why table<integer, table>
---@param itemId integer
---@return string
local function reason(why, itemId)
    local parts = {}
    ---@type table|nil
    local w = why[itemId]
    local guard = 0
    while w and guard < 8 do
        guard = guard + 1
        if w.kind == "input" then
            local item = Items:getDefinition(w.on)
            parts[#parts + 1] = (#parts == 0 and "waits on " or "") .. (item and item.displayName or "?")
            w = why[w.on]
        else
            parts[#parts + 1] = w.kind == "line" and "no free line"
                or w.kind == "noline" and "no line here makes it"
                or "none in storage"
            w = nil
        end
    end
    if #parts == 0 then return "under target" end
    return table.concat(parts, " ← ")
end

--- The Foremen's plan at one station: give back the lines that are idle,
--- then give the free ones to what is furthest under target.
---@param key string
function Logistics:plan(key)
    local record = self:at(key)
    record.stalls = {}
    record.pulled = {}
    if record.foremen <= 0 or record.unpaid or not Logistics.unlocked() then
        self:trim(key, 0)
        if record.unpaid and record.foremen > 0 then
            record.stalls[1] = { itemId = 0, text = "Your Foremen are unpaid: they stopped work until wages are met." }
        end
        return
    end
    local F = factories()
    local c = cfg()
    local leases = F:leases(key)
    -- Lines not running are given back and planned afresh
    local busy = 0
    local index = #leases
    while index >= 1 do
        local lease = leases[index]
        if lease.auto then
            if lease.running then busy = busy + 1 else table.remove(leases, index) end
        end
        index = index - 1
    end
    local slots = math.max(0, math.min(self:foremanLines(key) - busy, F:freeLines(key)))

    local keys = self:network(key)
    local hangar = F:hangar(key)
    local flight = inFlight(keys)
    -- What each item can be made with here
    local recipesFor = {}
    for _, recipe in ipairs(PlayerStations:recipes(key)) do
        if Logistics.automatable(recipe) then
            for _, entry in ipairs(recipe.outputs) do
                local id = entry.item.id
                recipesFor[id] = recipesFor[id] or {}
                table.insert(recipesFor[id], recipe)
            end
        end
    end
    -- What is in storage, as the plan spends it
    local avail = setmetatable({}, { __index = function(t, id)
        local n = hangar:count(id)
        rawset(t, id, n)
        return n
    end })

    -- Demand: everything under target, and what other stations of the
    -- network pulled from their inputs
    local demand = {}
    local pulledHere = {}
    for _, other in ipairs(keys) do
        local o = self.stations[other]
        if other ~= key and o then
            for id, n in pairs(o.pulled) do pulledHere[id] = (pulledHere[id] or 0) + n end
        end
    end
    local seen = {}
    for _, other in ipairs(keys) do
        local o = self.stations[other]
        for id in pairs(o and o.use or {}) do seen[id] = true end
    end
    for id in pairs(pulledHere) do seen[id] = true end
    for id in pairs(seen) do
        local target = self:target(key, id) + (pulledHere[id] or 0)
        local short = target - avail[id] - (flight[id] or 0)
        if short > 0 then
            demand[#demand + 1] = { id = id, short = short, depth = 0, urgency = short / math.max(1, target) }
        end
    end
    table.sort(demand, function(a, b)
        if a.urgency ~= b.urgency then return a.urgency > b.urgency end
        return a.id < b.id
    end)

    local why = {}
    local candidates = {}
    local queued = {}
    local head = 1
    while head <= #demand do
        local d = demand[head]
        head = head + 1
        local options = recipesFor[d.id]
        if not options then
            why[d.id] = why[d.id] or { kind = madeAnywhere(d.id) and "noline" or "raw" }
        elseif not queued[d.id] then
            queued[d.id] = true
            -- The recipe with the most runs in storage
            local best, bestRuns = options[1], -1
            for _, recipe in ipairs(options) do
                local runs = math.huge
                for _, entry in ipairs(recipe.inputs) do
                    runs = math.min(runs, math.floor(avail[entry.item.id] / entry.count))
                end
                if runs > bestRuns then best, bestRuns = recipe, runs end
            end
            local wanted = math.min(c.maxRuns, math.ceil(d.short / math.max(1, makes(best, d.id))))
            if bestRuns >= 1 then
                candidates[#candidates + 1] = {
                    recipe = best, id = d.id, wanted = wanted, depth = d.depth, urgency = d.urgency,
                    stage = STAGE[best.class] or 2,
                }
                why[d.id] = { kind = "line" }
            else
                for _, entry in ipairs(best.inputs) do
                    local short = entry.count * wanted - avail[entry.item.id] - (flight[entry.item.id] or 0)
                    if short > 0 then
                        why[d.id] = why[d.id] or { kind = "input", on = entry.item.id }
                        record.pulled[entry.item.id] = (record.pulled[entry.item.id] or 0) + short
                        if d.depth < c.depth then
                            demand[#demand + 1] = { id = entry.item.id, short = short, depth = d.depth + 1,
                                urgency = d.urgency }
                        end
                    end
                end
                why[d.id] = why[d.id] or { kind = "line" }
            end
        end
    end

    -- Earliest stage first, then the deepest in a chain, then the most short
    table.sort(candidates, function(a, b)
        if a.stage ~= b.stage then return a.stage < b.stage end
        if a.depth ~= b.depth then return a.depth > b.depth end
        if a.urgency ~= b.urgency then return a.urgency > b.urgency end
        return a.recipe.id < b.recipe.id
    end)
    for _, cand in ipairs(candidates) do
        if slots <= 0 then break end
        local runs = cand.wanted
        for _, entry in ipairs(cand.recipe.inputs) do
            runs = math.min(runs, math.floor(avail[entry.item.id] / entry.count))
        end
        if runs >= 1 and F:lease(key, cand.recipe.id, runs) then
            leases[#leases].auto = true
            for _, entry in ipairs(cand.recipe.inputs) do
                avail[entry.item.id] = avail[entry.item.id] - entry.count * runs
            end
            slots = slots - 1
            why[cand.id] = nil
        end
    end

    -- What is still short at the top, and why
    for _, d in ipairs(demand) do
        if d.depth == 0 and why[d.id] then
            record.stalls[#record.stalls + 1] = { itemId = d.id, text = reason(why, d.id) }
        end
    end
end

--- Time passing at one of the player's stations: wages, the rates of use,
--- and a plan every `planEvery` seconds. Called where its lines run.
---@param key string
---@param dt number game seconds
---@param events table[] what the player is told, as PlayerFactories:update's
function Logistics:tick(key, dt, events)
    local record = self.stations[key]
    if not record or dt <= 0 then return end
    if not PlayerStations:byKey(key) then
        self.stations[key] = nil
        return
    end
    -- Wages
    if record.foremen > 0 then
        record.owed = record.owed + record.foremen * cfg().foreman.wagePerHour * dt / 3600
        local due = math.floor(record.owed)
        if due > 0 then
            if PlayerWallet:remove(due, "Foremen's wages") then
                record.owed = record.owed - due
                if record.unpaid then
                    record.unpaid = false
                    record.clock = cfg().planEvery
                    events[#events + 1] = { text = "Your Foremen are paid and back at work.", good = true }
                end
            elseif not record.unpaid then
                record.unpaid = true
                events[#events + 1] = { text = "Your Foremen went unpaid: they stopped work until wages are met." }
            end
        end
    end
    record.clock = record.clock + dt
    if record.clock >= cfg().planEvery then
        fold(record, record.clock)
        record.clock = 0
        self:plan(key)
    end
end

------------------------------------------------------------------------------
-- Saving

---@return table
function Logistics:snapshot()
    local out = {}
    for key, record in pairs(self.stations) do
        local use = {}
        for id, rate in pairs(record.use) do use[tostring(id)] = rate end
        local taken = {}
        for id, n in pairs(record.taken) do taken[tostring(id)] = n end
        out[key] = { foremen = record.foremen, use = use, taken = taken, clock = record.clock,
            owed = record.owed, unpaid = record.unpaid }
    end
    return out
end

---@param saved table|nil
function Logistics:restore(saved)
    self.stations = {}
    for key, s in pairs(saved or {}) do
        if PlayerStations:byKey(key) then
            local record = self:at(key)
            record.foremen = s.foremen or 0
            for id, rate in pairs(s.use or {}) do record.use[tonumber(id)] = rate end
            for id, n in pairs(s.taken or {}) do record.taken[tonumber(id)] = n end
            record.clock = s.clock or 0
            record.owed = s.owed or 0
            record.unpaid = s.unpaid == true
        end
    end
end

return Logistics
