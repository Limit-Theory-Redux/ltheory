local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local EntityName = require("Shared.Helpers.EntityName")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local Construction = require("Modules.Construction.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")

-- Design: doc/script/player.md

---A line of a report's log.
---@class PlayerReportEntry
---@field at number Economy seconds
---@field type string "money" (counts in the result), "funds" (money put into the project or taken back),
---"attacked" (its ships were hit), "lost" (one of its ships was destroyed) or "note" (what happened)
---@field category string|nil "money": the statement's line it counts on
---@field amount number Signed: what the project gained ("attacked": the damage taken; else 0)
---@field item integer|nil
---@field quantity integer|nil
---@field party integer|nil The other side: a market's station, a payee, the attacker
---@field faction integer|nil The party's faction
---@field text string|nil "lost": the ship's name; "note": what happened

---A report: what a project of the player's, or a contract, earned and cost, day by day, and its log.
---@class PlayerReport
---@field id integer
---@field kind string "operation" (all its runs and steps), "project" (one outside an operation) or
---"contract" (another's project the player works for)
---@field name string
---@field where string What it is about, or who posted it
---@field started number Economy seconds
---@field last number When something was last booked to it
---@field operation PlayerOperation|nil The operation, while it is in the library (not saved)
---@field runId integer|nil The latest run of it seen
---@field projects table<integer, boolean> The projects booked to it, by id
---@field days table<integer, table<string, number>> Day (`dayOf`) -> line -> credits, signed
---@field entries PlayerReportEntry[] The oldest first

local DAY = 24 * 3600

---The player's project reports: one for each operation (all its runs and steps), each of the player's
---projects outside an operation, and each contract the player took or was paid by. A move of the
---player's account is booked to a report when it names a project (escrow in and out, a contract's
---pay) or was made by a ship of the player's working for one (its trades, fees, wages); what a
---project of the player's pays out of its escrow to others is booked as its cost. Escrow moved in and
---out is a transfer: it is in the log, not in the result. Hits on and losses of the ships working for
---a project are in its log too. A report keeps its lines a day for `keepDays` and its latest
---`keepEntries` log entries. Runs at PreSim.
---@class PlayerReportsSystem
local PlayerReportsSystem = Class("PlayerReportsSystem", function(self)
    self.profiler = QuickProfiler("PlayerReportsSystem", false, false)
    self.keepDays = 8
    self.keepEntries = 200
    self.keepReports = 40
    -- Hits on a project's ships by one attacker make one log entry this often at most.
    self.attackS = 300
    -- How often the running operations are looked at for new runs.
    self.lookS = 1
    self:reset(nil)
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    ProjectManager:onPaid(function(project, payee, amount, category) self:onPaid(project, payee, amount, category) end)
    WorldEvents:subscribe("ShipLost", function(e) self:onShipLost(e) end)
    WorldEvents:subscribe("DepotRobbed", function(e)
        local name = EntityName.kept(e.station, "a depot")
        self:onDepot(e, string.format("Raiders took %d units of goods from %s", e.units, name))
    end)
    WorldEvents:subscribe("DepotLost", function(e)
        local name = EntityName.kept(e.station, "A depot")
        self:onDepot(e, string.format("%s was destroyed, another has to be brought", name))
    end)
    WorldEvents:subscribe("StationRaidBegun", function(e)
        self:onStationRaid(e, string.format("%d raiders hold up %s. Drive them off, or it gives them goods.", e.ships,
            EntityName.kept(e.station, "a station")))
    end)
    WorldEvents:subscribe("StationRaidEnded", function(e)
        local name = EntityName.kept(e.station, "a station")
        self:onStationRaid(e, e.outcome == "robbed" and string.format("Raiders took %d units of goods from %s, worth %d cr",
                e.units, name, math.floor(e.worth))
            or e.outcome == "beatenOff" and string.format("The raiders at %s were beaten off", name)
            or string.format("The raiders at %s gave up", name))
    end)
    WorldEvents:subscribe("ProjectEnded", function(e) self:onProjectEnded(e) end)
    WorldEvents:subscribe("ContractTaken", function(e) self:onContract(e, "taken") end)
    WorldEvents:subscribe("ContractEnded", function(e) self:onContract(e, e.why) end)
    DamageEvents:subscribe(function(victim, attacker, amount) self:onHit(victim, attacker, amount) end)
end)

---The day an economy time falls in: 0 for the first.
---@param at number
---@return integer
function PlayerReportsSystem.dayOf(at)
    return math.floor(at / DAY)
end

---Starts over for a player (nil: none): no reports.
---@param id integer|nil
function PlayerReportsSystem:reset(id)
    if self.of then AccountManager:watch(self.of, nil) end
    ---@type integer|nil The player the reports are of
    self.of = id
    ---@type PlayerReport[] The oldest first
    self.reports = {}
    self.nextId = 1
    ---@type table<integer, PlayerReport> Project id -> its report
    self.byProject = {}
    ---@type table<PlayerOperation, PlayerReport>
    self.byOperation = setmetatable({}, { __mode = "k" })
    ---@type table[] Moves waiting for their report (`flush`)
    self.pending = {}
    ---@type table<string, number> Report id and attacker -> when the last hit was logged
    self.lastHit, self.lastHits = {}, 0
    self.untilLook = 0
    if id then AccountManager:watch(id, function(category, amount, note) self:onMove(category, amount, note) end) end
end

---@param e EventData
function PlayerReportsSystem:onPreSim(e)
    local player = PlayerManager:getPlayer()
    local id = player and player.id or nil
    if id ~= self.of then self:reset(id) end
    if not id then return end
    self.profiler:start()
    self:flush()
    self.untilLook = self.untilLook - e:deltaTime()
    if self.untilLook <= 0 then
        self.untilLook = self.lookS
        self:lookAtRuns()
    end
    self.profiler:stop()
end

------------------------------------------------------------------------------
-- Which report

---@param entityId integer|nil
---@return integer|nil
local function factionId(entityId)
    local faction = entityId and FactionManager:factionOf(entityId)
    return faction and faction.id or nil
end

---A new report, at the end of the list; the oldest that nothing runs for go past `keepReports`.
---@param kind string
---@param name string
---@param where string
---@return PlayerReport
function PlayerReportsSystem:newReport(kind, name, where)
    local now = MarketplaceSystem:now()
    local report = { id = self.nextId, kind = kind, name = name, where = where, started = now, last = now,
        projects = {}, days = {}, entries = {} }
    self.nextId = self.nextId + 1
    self.reports[#self.reports + 1] = report
    while #self.reports > self.keepReports do
        local oldest = nil
        for i, r in ipairs(self.reports) do
            if not self:isLive(r) and (not oldest or r.last < self.reports[oldest].last) then oldest = i end
        end
        if not oldest then break end
        self:drop(self.reports[oldest])
    end
    return report
end

---Forgets a report.
---@param report PlayerReport
function PlayerReportsSystem:drop(report)
    for i, r in ipairs(self.reports) do
        if r == report then
            table.remove(self.reports, i)
            break
        end
    end
    for projectId in pairs(report.projects) do
        if self.byProject[projectId] == report then self.byProject[projectId] = nil end
    end
    if report.operation then self.byOperation[report.operation] = nil end
end

---An operation's report, made when first asked for; a new run of it is noted.
---@param op PlayerOperation
---@param run PlayerRun
---@return PlayerReport
function PlayerReportsSystem:reportOfOperation(op, run)
    local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
    local report = self.byOperation[op]
    if not report then
        report = self:newReport("operation", PlayerOperations:operationName(op), op.code or "")
        report.operation = op
        self.byOperation[op] = report
    end
    if report.runId ~= run.id then
        report.runId = run.id
        self:book(report, { at = run.startedAt, type = "note", amount = 0, text = "Started" })
    end
    return report
end

---The report a project's moves go to: its own, its top project's (a sub-project's parent), its
---operation's (a step of a run), and whether that top project is the player's. Nil for a project
---gone or never the player's business.
---@param projectId integer
---@return PlayerReport|nil report, boolean own
function PlayerReportsSystem:reportOfProject(projectId)
    local chain, report = {}, nil
    local data
    for _ = 1, 8 do
        report = self.byProject[projectId]
        if report then break end
        chain[#chain + 1] = projectId
        local project = Registry:alive(projectId)
        data = project and ProjectManager:dataOf(project)
        if not data then return nil, false end
        if not (data.parentId and Registry:alive(data.parentId)) then
            local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
            if data.ownerId == self.of then
                local run = PlayerOperations:runOf(project)
                report = run and self:reportOfOperation(run.operation, run)
                    or self:newReport("project", PlayerOperations:projectName(data), data.kind)
            else
                local name = PlayerOperations:projectName(data)
                report = self:newReport("contract", name, PlayerOperations:ownerName(data))
            end
            break
        end
        projectId = data.parentId
    end
    if not report then return nil, false end
    for _, id in ipairs(chain) do
        self.byProject[id], report.projects[id] = report, true
    end
    return report, report.kind ~= "contract"
end

---Gives each running operation its report, with the run's step booked to it.
function PlayerReportsSystem:lookAtRuns()
    local PlayerOperations = require("Modules.Player.Managers.PlayerOperations")
    for _, run in ipairs(PlayerOperations:runs()) do
        if run.status == "running" then
            local report = self:reportOfOperation(run.operation, run)
            report.name = PlayerOperations:operationName(run.operation)
            if run.project then
                self.byProject[run.project.id], report.projects[run.project.id] = report, true
            end
        end
    end
end

------------------------------------------------------------------------------
-- Booking

---Whether two log entries are the same move at the same moment, so the later adds to the earlier.
---@param a PlayerReportEntry
---@param b PlayerReportEntry
---@return boolean
local function sameMove(a, b)
    return a.at == b.at and a.type == b.type and a.category == b.category and a.item == b.item
        and a.party == b.party and a.text == b.text and (a.amount >= 0) == (b.amount >= 0)
end

---Drops a report's days before the kept ones, and its log entries from them or past `keepEntries`.
---@param report PlayerReport
function PlayerReportsSystem:prune(report)
    local entries = report.entries
    local first = PlayerReportsSystem.dayOf(MarketplaceSystem:now()) - self.keepDays + 1
    for day in pairs(report.days) do
        if day < first then report.days[day] = nil end
    end
    while #entries > 0 and (#entries > self.keepEntries or PlayerReportsSystem.dayOf(entries[1].at) < first) do
        table.remove(entries, 1)
    end
end

---Adds an entry to a report: to its log (into the last entry when it is the same move at the same
---moment) and, for money, to its day's line. Old days and entries go.
---@param report PlayerReport
---@param entry PlayerReportEntry
function PlayerReportsSystem:book(report, entry)
    local entries = report.entries
    local last = entries[#entries]
    if last and sameMove(last, entry) then
        last.amount = last.amount + entry.amount
        if entry.quantity then last.quantity = (last.quantity or 0) + entry.quantity end
    else
        entries[#entries + 1] = entry
    end
    report.last = math.max(report.last, entry.at)
    if entry.type == "money" and entry.category then
        local day = PlayerReportsSystem.dayOf(entry.at)
        local lines = report.days[day] or {}
        report.days[day] = lines
        lines[entry.category] = (lines[entry.category] or 0) + entry.amount
    end
    self:prune(report)
end

---A move of the player's account: one naming a project, or made by a ship of the player's working
---for one, waits for its report (`flush`; a step's escrow is drawn before its run knows the step).
---@param category string
---@param amount number
---@param note AccountNote
function PlayerReportsSystem:onMove(category, amount, note)
    local projectId, via = note.project, "project"
    if not projectId then
        local ship = note.actor and PlayerFleet:owns(Registry:alive(note.actor)) and Registry:alive(note.actor)
        projectId, via = ship and PlayerFleet:assignedTo(ship), "ship"
    end
    if not projectId then return end
    self.pending[#self.pending + 1] = { projectId = projectId, via = via, at = MarketplaceSystem:now(),
        category = category, amount = amount, item = note.item, quantity = note.quantity, party = note.party,
        faction = factionId(note.party) }
end

---What a project of the player's pays out of its escrow to others (not to the player's own account):
---its cost.
---@param project Entity
---@param payee Entity|nil
---@param amount number
---@param category string
function PlayerReportsSystem:onPaid(project, payee, amount, category)
    local data = ProjectManager:dataOf(project)
    if not self.of or not data or data.ownerId ~= self.of then return end
    local payer = payee and AccountManager:payerOf(payee)
    if payer and payer.id == self.of then return end
    self.pending[#self.pending + 1] = { projectId = project.id, via = "paid", at = MarketplaceSystem:now(),
        category = category == "ships" and "ships" or "contractors", amount = -amount, party = payee and payee.id,
        faction = factionId(payee and payee.id) }
end

---Books the moves waiting for their reports. A move naming a project of the player's is money put in
---or taken back (escrow, a fee its escrow paid the player's own ship), or a cost the account paid for
---it; one naming another's project is that contract's pay; a ship's move or what a project paid out
---counts on its line.
function PlayerReportsSystem:flush()
    if #self.pending == 0 then return end
    local pending = self.pending
    self.pending = {}
    for _, p in ipairs(pending) do
        local report, own = self:reportOfProject(p.projectId)
        if report and (p.via ~= "paid" or own) then
            local entry = { at = p.at, type = "money", category = p.category, amount = p.amount, item = p.item,
                quantity = p.quantity, party = p.party, faction = p.faction }
            if p.via == "project" and own then
                if p.category == "projects" or p.amount > 0 then
                    -- What the project's money gained: the account's move the other way round.
                    entry.type, entry.category, entry.amount = "funds", nil, -p.amount
                else
                    entry.category = "contractors"
                end
            end
            self:book(report, entry)
        end
    end
end

---The report the ship works for now, if any.
---@param ship Entity
---@return PlayerReport|nil
function PlayerReportsSystem:reportOfShip(ship)
    if not PlayerFleet:owns(ship) then return nil end
    local projectId = PlayerFleet:assignedTo(ship)
    return projectId and (self:reportOfProject(projectId)) or nil
end

---A hit on a ship working for a project: logged once an attacker every `attackS`, with the damage.
---@param victim Entity
---@param attacker Entity|nil
---@param amount number
function PlayerReportsSystem:onHit(victim, attacker, amount)
    if not self.of then return end
    local ownership = victim:get(Economy.Ownership)
    if not ownership or ownership:getOwner() ~= self.of then return end
    local report = self:reportOfShip(victim)
    if not report then return end
    local now = MarketplaceSystem:now()
    local key = report.id .. ":" .. tostring(attacker and attacker.id)
    local last = report.entries[#report.entries]
    if self.lastHit[key] and now - self.lastHit[key] < self.attackS then
        -- Into the latest hit by that attacker, while it is the log's last entry.
        if last and last.type == "attacked" and last.party == (attacker and attacker.id) then
            last.amount = last.amount + amount
        end
        return
    end
    self.lastHits = self.lastHits + 1
    if self.lastHits > 256 then self.lastHit, self.lastHits = {}, 1 end
    self.lastHit[key] = now
    self:book(report, { at = now, type = "attacked", amount = amount, party = attacker and attacker.id,
        faction = factionId(attacker and attacker.id), text = EntityName.kept(victim, "A ship") })
end

---A ship working for a project was destroyed.
---@param e table `ShipLost`
function PlayerReportsSystem:onShipLost(e)
    if not self.of or not e.ship then return end
    local report = self:reportOfShip(e.ship)
    if not report then return end
    local record = e.record or {}
    self:book(report, { at = MarketplaceSystem:now(), type = "lost", amount = 0,
        party = record.killer and record.killer.id, faction = record.killerFaction and record.killerFaction.id,
        text = record.name or EntityName.kept(e.ship, "A ship") })
end

---Something befell the depot of a station the player builds: they are told, and its project's log says so.
---@param e table `DepotRobbed` or `DepotLost`
---@param text string
function PlayerReportsSystem:onDepot(e, text)
    local ownership = e.site:get(Economy.Ownership)
    if not self.of or not ownership or ownership:getOwner() ~= self.of then return end
    require("UI.HmGui.Views.Gameplay.InGame"):noticef("%s", text)
    local report = self:reportOfProject(e.site:get(Construction.ConstructionSite).projectId)
    if report then self:book(report, { at = MarketplaceSystem:now(), type = "note", amount = 0, text = text }) end
end

---Raiders came to a station: its owner is told, when that is the player.
---@param e table `StationRaidBegun` or `StationRaidEnded`
---@param text string
function PlayerReportsSystem:onStationRaid(e, text)
    local ownership = e.station:get(Economy.Ownership)
    if not self.of or not ownership or ownership:getOwner() ~= self.of then return end
    require("UI.HmGui.Views.Gameplay.InGame"):noticef("%s", text)
end

local ENDED = { done = "Done", failed = "Failed", cancelled = "Called off" }

---A project the player has a report for ended: its log says so.
---@param e table `ProjectEnded`
function PlayerReportsSystem:onProjectEnded(e)
    local report = self.of and e.project and self.byProject[e.project.id]
    if not report then return end
    local data = ProjectManager:dataOf(e.project)
    local name = data and require("Modules.Player.Managers.PlayerOperations"):projectName(data) or "?"
    self:book(report, { at = MarketplaceSystem:now(), type = "note", amount = 0,
        text = string.format("%s: %s", ENDED[e.status] or e.status, name) })
end

local CONTRACT = { taken = "Taken by %s", served = "Served by %s", lapsed = "Lapsed: %s didn't serve it in time",
    ["given up"] = "Given up by %s" }

---A ship of the player's took a contract or ended one.
---@param e table `ContractTaken` or `ContractEnded`
---@param what string "taken", or why it ended
function PlayerReportsSystem:onContract(e, what)
    if not self.of or not e.project or not e.ship then return end
    local ownership = e.ship:get(Economy.Ownership)
    if not ownership or ownership:getOwner() ~= self.of then return end
    local report = self:reportOfProject(e.project.id)
    if not report then return end
    self:book(report, { at = MarketplaceSystem:now(), type = "note", amount = 0,
        text = string.format(CONTRACT[what] or (what .. ": %s"), EntityName.kept(e.ship, "your ship")) })
end

------------------------------------------------------------------------------
-- Reading

---The reports of a kind: "projects" (operations and projects) or "contracts".
---@param kind string
---@return PlayerReport[]
function PlayerReportsSystem:list(kind)
    self:flush()
    local list = {}
    for _, report in ipairs(self.reports) do
        if (report.kind == "contract") == (kind == "contracts") then list[#list + 1] = report end
    end
    return list
end

---@param id integer|nil
---@return PlayerReport|nil
function PlayerReportsSystem:report(id)
    for _, report in ipairs(self.reports) do
        if report.id == id then return report end
    end
    return nil
end

---What a report's money came to on a day: income, expenses (positive) and the result.
---@param report PlayerReport
---@param day integer
---@return number income, number expenses, number result
function PlayerReportsSystem:totals(report, day)
    local income, expenses = 0, 0
    for _, amount in pairs(report.days[day] or {}) do
        if amount > 0 then income = income + amount else expenses = expenses - amount end
    end
    return income, expenses, income - expenses
end

---The project a report's work goes on in now: an operation's running step, the project or the
---contract while open. Nil when none is.
---@param report PlayerReport
---@return Entity|nil
function PlayerReportsSystem:openProject(report)
    if report.kind == "operation" then
        local run = report.operation and report.operation.run
        return run and run.status == "running" and run.project or nil
    end
    for projectId in pairs(report.projects) do
        local project = Registry:alive(projectId)
        local data = project and ProjectManager:dataOf(project)
        if data and data:isOpen() and not data.parentId then return project end
    end
    return nil
end

---Whether something still runs for a report (an operation's run, an open project or contract).
---@param report PlayerReport
---@return boolean
function PlayerReportsSystem:isLive(report)
    return self:openProject(report) ~= nil
end

---Whether a report's ships were hit or lost in the last day.
---@param report PlayerReport
---@return boolean
function PlayerReportsSystem:underThreat(report)
    local since = MarketplaceSystem:now() - DAY
    for i = #report.entries, 1, -1 do
        local entry = report.entries[i]
        if entry.at < since then return false end
        if entry.type == "attacked" or entry.type == "lost" then return true end
    end
    return false
end

---The player's ships working for a report now (`PlayerAssets` rows).
---@param report PlayerReport
---@return PlayerAssetRow[]
function PlayerReportsSystem:fleetOf(report)
    local ships = {}
    for _, row in ipairs(require("Modules.Player.Managers.PlayerAssets"):list()) do
        if row.projectId and self.byProject[row.projectId] == report then ships[#ships + 1] = row end
    end
    return ships
end

---What a report's project holds to spend: a project's escrow; an operation's pool and its running
---step's escrow (its reserve while it doesn't run). Nil for a contract, or an operation no longer in
---the library.
---@param report PlayerReport
---@return number|nil
function PlayerReportsSystem:fundsOf(report)
    if report.kind == "contract" then return nil end
    local project = self:openProject(report)
    local data = project and ProjectManager:dataOf(project)
    local escrow = data and data.escrow or 0
    if report.kind == "project" then return escrow end
    local op = report.operation
    if not op then return nil end
    local run = op.run
    if run and run.status == "running" and run.pool then return run.pool.balance + escrow end
    return op.econ and op.econ.reserve or 0
end

---Puts money from the player's free credits into a report's project: an operation's pool (or its
---reserve), a project's escrow. Returns what moved.
---@param report PlayerReport
---@param amount number
---@return number moved
function PlayerReportsSystem:addFunds(report, amount)
    if report.kind == "operation" and report.operation then
        local moved = require("Modules.Player.Managers.PlayerOperations"):transfer("me", report.operation, amount)
        -- The pool is an earmark on the account: no move of the account says so.
        if moved > 0 then
            self:book(report, { at = MarketplaceSystem:now(), type = "funds", amount = moved, text = "Added funds" })
        end
        return moved
    end
    local project = report.kind == "project" and self:openProject(report)
    if not project then return 0 end
    local moved = ProjectManager:fund(project, amount)
    self:flush()
    return moved
end

---Takes up a loaded game's reports for player `id`.
---@param id integer
---@param reports PlayerReport[]
---@param nextId integer
function PlayerReportsSystem:restore(id, reports, nextId)
    self:reset(id)
    self.reports, self.nextId = reports, nextId
    for _, report in ipairs(reports) do
        for projectId in pairs(report.projects) do self.byProject[projectId] = report end
    end
end

return PlayerReportsSystem()
