-- Economy century testbed: builds the game's star system and its planned economy (as
-- Testbeds/EconomyGame), then copies it into a coarse data-only model (`EconomyModel`: the same
-- stations, recipes, stocks, credits, fleets and ore fields) and runs that for simulated years in
-- whole days, logging a line a year: trips and mining runs, money in and out, the fleets, prices and
-- how the stations fare (their uptime, the ones broke or starved). Then it quits.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MODEL_YEARS=1000 ./bin/ltr.exe Testbeds/EconomyCentury
--
-- Environment (all optional; and those of Testbeds/EconomyGame: SEED):
--   LTHEORY_MODEL_YEARS   simulated years to run (default 1000)
--   LTHEORY_MODEL_STEP    simulated seconds a step (default a day, 86400)
--   LTHEORY_MODEL_REPORT  simulated seconds between report lines (default a year)
--   LTHEORY_MODEL_HOURS   instead of years: hours to run, for comparing with Testbeds/EconomySim
--   LTHEORY_MODEL_SET     the model's numbers to set, "name=value,name=value" (e.g. costFloor=0)
--   LTHEORY_MODEL_SEED    the model's own chance (default 1): runs of a system differ by it
--   LTHEORY_MODEL_LOG     a CSV file for every report (`set,time,trips,runs,traded,income,...`)
--   LTHEORY_MODEL_SWEEP   a file of numbers to set, a line a run ("tripS=120,mineRunS=300"): each runs
--                         from the same start, logged to the CSV by its line's number (for fitting)
-- Design: doc/script/economy-model.md

local Registry          = require('Core.ECS.Registry')
local Economy           = require('Modules.Economy.Components')
local Factions          = require('Modules.Factions.Components')
local FactionManager    = require('Modules.Factions.Managers.FactionManager')
local AccountManager    = require('Modules.Economy.Managers.AccountManager')
local InventoryManager  = require('Modules.Economy.Managers.InventoryManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')
local SpawnerSystem     = require('Modules.Spawning.Systems.SpawnerSystem')
local EconomyModel      = require('Shared.Economy.EconomyModel')
local EconomyGame       = require('States.App.Tests.Testbeds.EconomyGame')

---@class EconomyCenturyTestbed: EconomyGameTestbed
local EconomyCentury = Subclass("EconomyCenturyTestbed", EconomyGame)

local YEAR_S = 365 * 86400
local HOURS = tonumber(os.getenv('LTHEORY_MODEL_HOURS'))
local RUN_S = HOURS and HOURS * 3600 or (tonumber(os.getenv('LTHEORY_MODEL_YEARS')) or 1000) * YEAR_S
local STEP_S = tonumber(os.getenv('LTHEORY_MODEL_STEP')) or (HOURS and 10 or 86400)
local REPORT_S = tonumber(os.getenv('LTHEORY_MODEL_REPORT')) or (HOURS and 3600 or YEAR_S)

-- The ship kinds' fleets in the model.
local FLEET = { Hauler = "haulers", Miner = "miners" }

---The owner key of an entity: its faction's id, or "independent".
---@param entity Entity
---@return string
local function ownerKey(entity)
    local faction = FactionManager:factionOf(entity)
    return faction and tostring(faction.id) or "independent"
end

---Sets the model's numbers from "name=value,name=value".
---@param model EconomyModel
---@param spec string|nil
local function setNumbers(model, spec)
    for name, value in (spec or ""):gmatch("([%w_]+)=([%d.eE+-]+)") do
        assert(type(model[name]) == "number", "EconomyCentury: no model number " .. name)
        model[name] = tonumber(value)
    end
end

---Where an entity is, as plain numbers; nil without a body.
---@param entity Entity
---@return { x: number, y: number, z: number }|nil
local function positionOf(entity)
    local rbCmp = entity:get(require('Modules.Physics.Components').RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    local at = body and body:getPos()
    return at and { x = at.x, y = at.y, z = at.z } or nil
end

---The game's economy as a model.
---@return EconomyModel
function EconomyCentury:buildModel()
    local model = EconomyModel(tonumber(os.getenv('LTHEORY_MODEL_SEED')) or 1)
    -- A miner's load a run and a hauler's hold, as the game's.
    model.mineLoad = require('Modules.Economy.Systems.MiningSystem'):expectedRate()
        * require('Modules.Economy.Systems.EconomyAgentSystem').miningRunS
    model.haulerMass = require('Shared.Definitions.ShipKindDefs').Hauler.capacity
    setNumbers(model, os.getenv('LTHEORY_MODEL_SET'))
    for _, entry in ipairs(SpawnerSystem:getFactions()) do
        if Registry:hasEntity(entry.entity) then
            local marauders = FactionManager:isMarauders(entry.entity)
            model:addOwner(tostring(entry.entity.id), { name = entry.entity:get(Factions.Faction):getName(),
                credits = AccountManager:balanceOf(entry.leader), marauders = marauders,
                buys = not marauders and #entry.stations > 0 })
        end
    end
    model:addOwner("independent", { name = "Independents", credits = 0 })
    for _, ship in ipairs(SpawnerSystem:getAgents()) do
        if Registry:hasEntity(ship.entity) then
            local key = ownerKey(ship.entity)
            local owner = model.owners[key] or model.owners.independent
            local field = FLEET[ship.kind] or "fighters"
            owner[field] = owner[field] + 1
            if key == "independent" then owner.credits = owner.credits + AccountManager:balanceOf(ship.entity) end
        end
    end
    for _, station in ipairs(SpawnerSystem:getStations()) do
        local entity = station.entity
        if Registry:hasEntity(entity) then
            local inventory = entity:get(Economy.Inventory)
            local stock = {}
            for itemId in pairs(inventory and inventory:getInventory() or {}) do
                stock[itemId] = InventoryManager:count(inventory, itemId) + MarketplaceSystem:goodsHeldBy(entity, entity, itemId)
            end
            local recipes = {}
            local production = entity:get(Economy.Production)
            for _, line in ipairs(production and production:getLines() or {}) do recipes[#recipes + 1] = line.recipe end
            model:addStation({ name = station.name, kind = station.kind, owner = ownerKey(entity), recipes = recipes, stock = stock,
                credits = AccountManager:balanceOf(entity) + MarketplaceSystem:creditsHeldBy(entity, entity),
                capCycles = production and production:getStockCapCycles() or nil, position = positionOf(entity) })
        end
    end
    for rock, item, quantity, yield in Registry:iterEntities(Economy.Item, Economy.Quantity, Economy.Yield) do
        model:addOre(item:getItem(), quantity:getQuantity(), yield:getRegrowRate(), positionOf(rock))
    end
    return model
end

-- The numbers each report line logs, in the CSV's order.
local KEYS = { "time", "trips", "runs", "traded", "income", "loot", "stationCredits", "owners", "ships", "prices", "uptime",
    "broke", "starved" }

-- The most simulated time a frame runs of one long model run: the app stays responsive (a run that
-- took a whole frame for hours was killed).
local SLICE_S = 30 * 86400

---Runs a model until `untilS` (all of `RUN_S` by default), logging a report every `REPORT_S` (and a
---CSV row, tagged with `set`).
---@param model EconomyModel
---@param file file*|nil
---@param set integer The parameter set's number (0 without a sweep)
---@param quiet boolean No log lines
---@param untilS number|nil
function EconomyCentury:runModel(model, file, set, quiet, untilS)
    model.nextReport = model.nextReport or REPORT_S
    local nextReport = model.nextReport
    while model.time < math.min(RUN_S, untilS or RUN_S) do
        model:step(math.min(STEP_S, RUN_S - model.time))
        if model.time >= nextReport then
            local line, numbers = model:report()
            if not quiet then Log.Info("EconomyCentury: %s", line) end
            if file then
                local row = { tostring(set) }
                for i, key in ipairs(KEYS) do row[i + 1] = string.format("%.6g", numbers[key]) end
                file:write(table.concat(row, ","), "\n")
            end
            nextReport = nextReport + REPORT_S
        end
    end
    model.nextReport = nextReport
end

---@param data EventData
function EconomyCentury:onPreSim(data)
    EconomyGame.onPreSim(self, data)
    -- A single long run goes on a slice a frame.
    if self.running then return self:runSlice() end
    if self.modelDone or #SpawnerSystem:getAgents() == 0 or MarketplaceSystem:now() < 1 then return end
    self.modelDone = true
    local logPath = os.getenv('LTHEORY_MODEL_LOG')
    local file = logPath and io.open(logPath, "w")
    if file then file:write("set,", table.concat(KEYS, ","), "\n") end
    local started = os.clock()
    local sweep = os.getenv('LTHEORY_MODEL_SWEEP')
    if sweep then
        -- A run for each line of the sweep file: its numbers over the base ones (LTHEORY_MODEL_SET),
        -- each from the game's same start.
        local set = 0
        for line in io.lines(sweep) do
            if line:match("%S") then
                set = set + 1
                local model = self:buildModel()
                setNumbers(model, line)
                self:runModel(model, file, set, true)
            end
        end
        Log.Info("EconomyCentury: swept %d sets in %.1f s", set, os.clock() - started)
    else
        local model = self:buildModel()
        Log.Info("EconomyCentury: %d stations, a step of %d s, %.0f s to run", #model.stations, STEP_S, RUN_S)
        self.running = { model = model, file = file, started = started }
        return self:runSlice()
    end
    if file then file:close() end
    self:quit(Core.ExitCode.Success)
end

---Runs the next slice of the single run (`SLICE_S`); at its end, logs every market and quits.
function EconomyCentury:runSlice()
    local run = self.running
    local model = run.model
    self:runModel(model, run.file, 0, false, model.time + SLICE_S)
    if run.file then run.file:flush() end
    if model.time < RUN_S then return end
    self.running = nil
    Log.Info("EconomyCentury: done in %.1f s", os.clock() - run.started)
    for _, line in ipairs(model:markets()) do Log.Info("EconomyCentury: %s", line) end
    if run.file then run.file:close() end
    self:quit(Core.ExitCode.Success)
end

return EconomyCentury
