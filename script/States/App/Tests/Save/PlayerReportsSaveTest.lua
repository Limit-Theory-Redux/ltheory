-- Saves the player's project reports (`PlayerReportsSystem`, the `player.reports` section) and loads
-- them back: an operation's, a project's and a contract's report, with lines on several days and logs
-- of every kind of entry, items, parties, factions and projects (one party gone before the save).
-- Checks:
-- - after the round trip the reports are the same, and the section saves to the same bytes;
-- - the loaded reports know their projects again, so the projects' moves go on into them;
-- - a damaged section loads what it can: an entry whose item the game no longer has (reported) keeps
--   its credits without the item; an entry of an unknown type, a report of an unknown kind and a
--   day's line that isn't a number are dropped.
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local SaveFile = require("SaveFile")
local SaveGame = require("Core.Save.SaveGame")
local CoreComponents = require("Modules.Core.Components")
local Reports = require("Modules.Player.Systems.PlayerReportsSystem")
local Marketplace = require("Modules.Economy.Systems.MarketplaceSystem")
local Items = require("Shared.Registries.Items")

---@class PlayerReportsSaveTest: Application
local PlayerReportsSaveTest = Subclass("PlayerReportsSaveTest", Application)

local SECTION = "player.reports"
-- The seeds that tell the entities apart after the load.
local PLAYER, STATION, FACTION, PROJECT, CONTRACT, GONE = 3001, 3002, 3003, 3004, 3005, 3006
-- The economy time now: day 3, mid-morning.
local NOW = 3 * 86400 + 10 * 3600

function PlayerReportsSaveTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("PlayerReportsSaveTest: FAILED: " .. what, ...)
    end
    return ok
end

---An empty world, begun (`SaveGame.begin`): only what is made after is saved. It generates nothing.
local function beginWorld()
    Registry:clear()
    SaveGame.begin()
    SaveGame.markGenerated()
end

---A saved entity told apart by its seed.
local function saved(name, seed)
    local entity = Entity.Create(name)
    entity:add(CoreComponents.Seed(seed))
    entity:add(CoreComponents.Health(100))
    return entity
end

---The entity id with the seed, or nil.
local function bySeed(seed)
    for entity, cmp in Registry:view(CoreComponents.Seed) do
        if cmp:getSeed() == seed then return entity.id end
    end
    return nil
end

---The seed of the entity with id `id`, or "-".
local function seedOf(id)
    local entity = id and Registry:alive(id)
    local cmp = entity and entity:get(CoreComponents.Seed)
    return cmp and tostring(cmp:getSeed()) or "-"
end

---A report as a save restores it.
local function report(id, kind, name, projectIds)
    local projects = {}
    for _, projectId in ipairs(projectIds) do projects[projectId] = true end
    return { id = id, kind = kind, name = name, where = name .. " · where", started = NOW - 2 * 86400, last = NOW,
        projects = projects, days = {}, entries = {} }
end

---Fills the reports: lines on three days and an entry of every type in each.
function PlayerReportsSaveTest:fill(e)
    local reports = {
        report(1, "operation", "Mining run", { e.project.id }),
        report(2, "project", "Guard the yard", {}),
        report(4, "contract", "Haul Steel", { e.contract.id }),
    }
    for i, r in ipairs(reports) do
        for day = 1, 3 do r.days[day] = { sales = 1000 * day + i, harbour = -25.5 * day, contractors = -40 * i } end
        r.entries = {
            { at = NOW - 7200, type = "note", amount = 0, text = "Started" },
            { at = NOW - 3600, type = "funds", amount = 500 },
            { at = NOW - 1800, type = "money", category = "sales", amount = 1234.5, item = 1, quantity = 12 * i,
                party = e.station.id, faction = e.faction.id },
            { at = NOW - 1700, type = "money", category = "purchases", amount = -300, item = 2, quantity = 3,
                party = e.gone.id },
            { at = NOW - 900, type = "attacked", amount = 42, party = e.gone.id, faction = e.faction.id,
                text = "Hauler 2" },
            { at = NOW - 600, type = "lost", amount = 0, faction = e.faction.id, text = "Hauler 3" },
            { at = NOW - 60, type = "money", category = "contractors", amount = -40, party = e.station.id },
        }
    end
    Reports:restore(e.player.id, reports, 5)
end

---What the reports hold, with entities named by their seeds.
local function snapshot()
    local parts = { "player " .. seedOf(Reports.of), "next " .. Reports.nextId }
    for _, r in ipairs(Reports.reports) do
        local projects = {}
        for projectId in pairs(r.projects) do projects[#projects + 1] = seedOf(projectId) end
        table.sort(projects)
        parts[#parts + 1] = string.format("report %d %s %s / %s %g %g [%s]", r.id, r.kind, r.name, r.where, r.started,
            r.last, table.concat(projects, ","))
        local days = {}
        for day in pairs(r.days) do days[#days + 1] = day end
        table.sort(days)
        for _, day in ipairs(days) do
            local lines = {}
            for category, amount in pairs(r.days[day]) do
                lines[#lines + 1] = string.format("%s=%g", category, amount)
            end
            table.sort(lines)
            parts[#parts + 1] = string.format("  day %d %s", day, table.concat(lines, " "))
        end
        for _, e in ipairs(r.entries) do
            parts[#parts + 1] = string.format("  %g %s %s %g %s %s %s %s %s", e.at, e.type, tostring(e.category),
                e.amount, tostring(e.item), tostring(e.quantity), seedOf(e.party), seedOf(e.faction), tostring(e.text))
        end
    end
    return table.concat(parts, "\n")
end

local function sectionBytes()
    for _, s in ipairs(SaveGame.collect()) do
        if s.id == SECTION then return SaveFile.encode(s.data) end
    end
    return nil
end

function PlayerReportsSaveTest:onInit()
    self.passed, self.failed = 0, 0
    SaveGame.loadSchemas()
    local path = Config.paths.files .. "saves/test/reports" .. SaveGame.EXTENSION
    self:check(Items:getDefinition(1) ~= nil and Items:getDefinition(2) ~= nil, "the game has items 1 and 2")
    beginWorld()
    Marketplace.time = NOW
    local e = { player = saved("Player", PLAYER), station = saved("Station", STATION),
        faction = saved("Faction", FACTION), project = saved("Project", PROJECT),
        contract = saved("Contract", CONTRACT), gone = saved("Gone", GONE) }
    self:fill(e)
    Registry:destroyEntity(e.gone)
    local before, bytes = snapshot(), sectionBytes()
    if not self:check(bytes ~= nil, "the reports are saved") then return self:finish() end
    SaveGame.save(path, { info = { name = "reports" } })

    local save, err = SaveGame.read(path)
    if not self:check(save ~= nil, "the save reads: %s", tostring(err)) then return self:finish() end
    beginWorld()
    Reports:reset(nil)
    local ctx = SaveGame.restore(save)
    self:check(#ctx:reportLines() == 0, "the load has nothing to report (%s)", table.concat(ctx:reportLines(), "; "))
    local after = snapshot()
    if not self:check(after == before, "the reports are the same after the load") then
        Log.Warn("PlayerReportsSaveTest: before\n%s\nafter\n%s", before, after)
    end
    self:check(sectionBytes() == bytes, "the section saves to the same bytes after the load")
    local mining, haul = Reports.byProject[bySeed(PROJECT)], Reports.byProject[bySeed(CONTRACT)]
    self:check(mining ~= nil and mining.name == "Mining run" and haul ~= nil and haul.name == "Haul Steel",
        "the loaded reports know their projects again")

    self:checkDamage(path)
    self:finish()
end

---A damaged section: an item the game doesn't have, an entry of an unknown type, a report of an
---unknown kind and a day's line that isn't a number.
function PlayerReportsSaveTest:checkDamage(path)
    local save = SaveGame.read(path)
    local data = save and save.sections[SECTION] and save.sections[SECTION].data
    if not self:check(data ~= nil, "the save reads again") then return end
    local first = data.reports[1]
    first.entries[3].item = "Nowhere.Unobtainium"
    first.entries[4].type = "rumour"
    first.days[1].lines.sales = "plenty"
    data.reports[2].kind = "dream"
    beginWorld()
    Reports:reset(nil)
    local ctx = SaveGame.restore(save)
    local lines = table.concat(ctx:reportLines(), "; ")
    self:check(lines:find("Unobtainium", 1, true) ~= nil and not lines:find("did not load", 1, true),
        "the item the game doesn't have is reported, and the section loads (%s)", lines)
    self:check(#Reports.reports == #data.reports - 1, "the report of an unknown kind is dropped (%d of %d kept)",
        #Reports.reports, #data.reports)
    local mining = Reports.reports[1]
    local sale = mining and mining.entries[3]
    self:check(sale ~= nil and sale.item == nil and sale.amount == first.entries[3].amount and sale.quantity ~= nil,
        "the entry keeps its credits and quantity without the item")
    self:check(mining ~= nil and #mining.entries == #first.entries - 1, "the entry of an unknown type is dropped")
    local day = mining and mining.days[first.days[1].day]
    self:check(day ~= nil and day.sales == nil and type(day.harbour) == "number",
        "the day's line that isn't a number is dropped, the rest of the day kept")
end

function PlayerReportsSaveTest:finish()
    Log.Info("PlayerReportsSaveTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlayerReportsSaveTest
