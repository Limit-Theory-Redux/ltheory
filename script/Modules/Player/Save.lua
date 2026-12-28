local SaveSchema = require("Core.Save.SaveSchema")
local SaveGame = require("Core.Save.SaveGame")
local SaveMigrations = require("Core.Save.SaveMigrations")
local SaveTypes = require("Core.Save.SaveTypes")
local Player = require("Modules.Player.Components")

-- What the Player module saves: the player's contracts, the fleet groups and weapon groups of the
-- player's ships, the names of their wings, how they keep the Command screen's list,
-- the player's warehouses, who the player and the player's ship are, who the player was before, and the course plotted while docked, the key hints they have learned, the player's finances and project reports, and what the player owns in the
-- systems they are not in (`FarAssets`). Rules: doc/script/savegame.md

SaveSchema.component(Player.Contract, {
    version = 1,
    create = function() return Player.Contract({}) end,
    fields = {
        kind = "string", key = "string", projectId = "entityId", ownerId = "entityId", stationId = "entityId",
        spotId = "number", wardId = "entityId", payout = "number", duration = "number", onPost = "number",
        expiresAt = "number",
    },
    -- The job board slot the contract holds, claimed again: its key names the entities by id, which
    -- a load changes (`PlayerContracts:accept`).
    afterLoad = function(cmp)
        local target = cmp.kind == "patrol" and cmp.stationId or cmp.spotId or cmp.wardId
        if not target then return end
        cmp.key = (cmp.kind == "patrol" and "patrol:" or "sweep:") .. target
        require("Modules.Economy.Systems.EconomyAgentSystem"):setExternalClaim("player", cmp.key, 1)
    end,
})

-- The fleet groups a ship of the player's is in (`PlayerFleet:assignGroup`), with the ship.
SaveSchema.component(Player.FleetGroup, { version = 1, fields = { mask = "number" } })

-- A warehouse of the player's (`PlayerWarehouse`): its goods are its inventory's, saved with it.
SaveSchema.component(Player.Warehouse, {
    version = 1,
    fields = {
        station = "entityId", system = "number", key = "string", stationName = "string", faction = "string",
        rate = "number", owed = "number", accruedTo = "number", billAt = "number",
    },
})

-- A ship's weapon groups (`PlayerWeaponGroups`), with the ship: each group's kind and its mounts by
-- name, and the picked group. A group of a kind the game doesn't know, or a mount name that isn't a
-- string, is dropped and reported; the mounts are checked against the ship's when it next flies.
SaveSchema.component(Player.WeaponGroups, {
    version = 1,
    save = function(cmp)
        local groups = {}
        for i, group in ipairs(cmp.groups) do groups[i] = { kind = group.kind, mounts = group.mounts } end
        return { groups = groups, picked = cmp.picked }
    end,
    load = function(cmp, rec, ctx)
        local known = {}
        local kinds = require("Modules.Player.Managers.PlayerWeaponGroups").KINDS
        for _, kind in ipairs(kinds) do known[kind] = true end
        cmp.groups = {}
        for _, group in ipairs(type(rec.groups) == "table" and rec.groups or {}) do
            if type(group) == "table" and known[group.kind] and type(group.mounts) == "table" then
                local mounts = {}
                for _, id in ipairs(group.mounts) do
                    if type(id) == "string" then
                        mounts[#mounts + 1] = id
                    else
                        ctx:warn("weapon group mount %s dropped", tostring(id))
                    end
                end
                cmp.groups[#cmp.groups + 1] = { kind = group.kind, mounts = mounts }
            else
                ctx:warn("weapon group of kind %s dropped", tostring(type(group) == "table" and group.kind))
            end
        end
        cmp.picked = type(rec.picked) == "number" and rec.picked or 1
    end,
})

SaveGame.section {
    id = "player",
    version = 1,
    save = function(ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        if not PlayerManager.player then return nil end
        local course = require("Modules.Player.Systems.PlayerDockingSystem"):getCourse()
        return {
            player = ctx:refOf(PlayerManager.player.id),
            ship = PlayerManager.ship and ctx:refOf(PlayerManager.ship.id),
            course = course and ctx:refOf(course.id),
            -- How often each action was done: the key hints learned (`PlayerActions`).
            actions = require("Modules.Player.Managers.PlayerActions").used,
        }
    end,
    load = function(data, ctx)
        local PlayerManager = require("Modules.Player.Managers.PlayerManager")
        PlayerManager.player = ctx:entityOf(data.player)
        -- A save from before the player was a person: they are who their name says.
        if PlayerManager.player and not PlayerManager:person() then
            local name = PlayerManager.player:get(require("Modules.Core.Components.NameComponent"))
            PlayerManager:become(PlayerManager.named(name and name:getOwnName() or Config.game.player.name))
        end
        -- As at any other change of ships, so that it is labelled as the one flown.
        PlayerManager.ship = nil
        PlayerManager:setShip(ctx:entityOf(data.ship))
        -- The player's ships load before anyone knows whose they are: their teams, as targets and as
        -- shooters, follow from the player and the ship they fly.
        if PlayerManager.player then
            require("Modules.Factions.Managers.FactionManager"):enlistAll(PlayerManager.player)
        end
        require("Modules.Player.Systems.PlayerDockingSystem"):setCourse(ctx:entityOf(data.course))
        local used = {}
        for id, count in pairs(type(data.actions) == "table" and data.actions or {}) do
            if type(id) == "string" and type(count) == "number" then used[id] = count end
        end
        require("Modules.Player.Managers.PlayerActions").used = used
    end,
}

-- Who the player was before (`Succession`): each life that ended, the oldest first, and whether the guided
-- start's help was given. How the next ones are named is drawn from their own random numbers.
SaveGame.section {
    id = "player.lives",
    version = 1,
    optional = true,
    save = function() return require("Modules.Player.Managers.Succession"):saved() end,
    load = function(data) require("Modules.Player.Managers.Succession"):restore(data) end,
}
SaveGame.rng("player.lives", function() return require("Shared.Helpers.SimRandom").get("PlayerLives") end)

-- What the player did and how the galaxy's map changed meanwhile (`PlayerStory`), as facts.
SaveGame.section {
    id = "player.story",
    version = 1,
    optional = true,
    save = function() return require("Modules.Player.Managers.PlayerStory"):data() end,
    load = function(data) require("Modules.Player.Managers.PlayerStory"):load(data) end,
}

-- The player's faction (`PlayerFaction`): the faction itself is an entity saved with the world.
SaveGame.section {
    id = "player.faction",
    version = 1,
    optional = true,
    save = function(ctx)
        local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
        if not PlayerFaction:get() then return nil end
        return { faction = ctx:refOf(PlayerFaction.faction), lastBalance = PlayerFaction.lastBalance,
            nextLevyAt = PlayerFaction.nextLevyAt, levyPaid = PlayerFaction.levyPaid }
    end,
    load = function(data, ctx)
        local PlayerFaction = require("Modules.Player.Managers.PlayerFaction")
        PlayerFaction:clear()
        PlayerFaction.faction = ctx:idOf(data.faction)
        PlayerFaction.lastBalance, PlayerFaction.nextLevyAt = data.lastBalance, data.nextLevyAt
        PlayerFaction.levyPaid = data.levyPaid or 0
    end,
}

-- What an order of the player's is about ("defend 1234"), with the entity it names by its reference in the save.
local function saveAbout(ctx, about)
    local plan, id = (about or ""):match("^(%a+) (%d+)$")
    return plan and { plan = plan, target = ctx:refOf(tonumber(id)) } or nil
end

local function loadAbout(ctx, saved)
    local id = type(saved) == "table" and type(saved.plan) == "string" and ctx:idOf(saved.target)
    return id and saved.plan .. " " .. id or nil
end

-- The realm the player serves (`PlayerCommission`), by its number in the history, what it owes them, the order they
-- have, and what each realm thinks of them. The commission itself is a project, saved with the system.
SaveGame.section {
    id = "player.commission",
    version = 1,
    optional = true,
    save = function(ctx)
        local commission = require("Modules.Player.Managers.PlayerCommission")
        local trusts, order = {}, commission.order
        for realm, trust in pairs(commission.trusts) do trusts[#trusts + 1] = { realm = realm, trust = trust } end
        if not commission.realm and #trusts == 0 then return nil end
        table.sort(trusts, function(a, b) return a.realm < b.realm end)
        return {
            realm = commission.realm, name = commission.name, rank = commission.rank, due = commission.due,
            trusts = trusts, restTill = commission.restTill, last = saveAbout(ctx, commission.last),
            refused = saveAbout(ctx, commission.refused),
            order = order and { about = saveAbout(ctx, order.about), battle = order.battle, till = order.till,
                mission = ctx:refOf(order.mission) } or nil,
        }
    end,
    load = function(data, ctx)
        local commission = require("Modules.Player.Managers.PlayerCommission")
        local function number(value) return type(value) == "number" and value or nil end
        commission:clear()
        for _, entry in ipairs(type(data.trusts) == "table" and data.trusts or {}) do
            if type(entry) == "table" and number(entry.realm) then
                commission.trusts[entry.realm] = number(entry.trust)
            end
        end
        commission.realm = number(data.realm)
        if not commission.realm then return end
        local ranks = require("Modules.Factions.Managers.Commissions").RANKS
        commission.name = type(data.name) == "string" and data.name or nil
        commission.rank = ranks[data.rank] and data.rank or "Pilot"
        commission.due = number(data.due) or 0
        commission.restTill = number(data.restTill)
        commission.last, commission.refused = loadAbout(ctx, data.last), loadAbout(ctx, data.refused)
        local order = type(data.order) == "table" and data.order or {}
        local mission, about = ctx:idOf(order.mission), loadAbout(ctx, order.about)
        if mission and about then
            commission.order = { about = about, battle = order.battle == true, mission = mission,
                till = number(order.till) or 0 }
        end
    end,
}

-- The player's finances (`PlayerFinancesSystem`): the book by category and its latest moves (their
-- items by name, their parties by reference, dropped when not saved), the samples and the hourly net
-- worth. A load keeps what has the shape a save writes and drops the rest.

---The entries of a saved list that `valid` accepts, the latest `keep` of them.
---@param list any
---@param valid fun(entry: table): boolean
---@param keep integer
---@return table[]
local function validList(list, valid, keep)
    local out = {}
    if type(list) ~= "table" then return out end
    for _, entry in ipairs(list) do
        if type(entry) == "table" and valid(entry) then out[#out + 1] = entry end
    end
    while #out > keep do table.remove(out, 1) end
    return out
end

---@param entry table
---@param fields string[] the fields that must be numbers
---@return boolean
local function numbers(entry, fields)
    for _, field in ipairs(fields) do
        if type(entry[field]) ~= "number" then return false end
    end
    return true
end

local SAMPLE_NUMBERS = { "at", "balance", "worth", "earned", "spent" }

---A saved sample: its numbers, and what each category moved (category -> signed credits).
---@param s table
---@return boolean
local function validSample(s)
    if not numbers(s, SAMPLE_NUMBERS) or type(s.moved) ~= "table" then return false end
    for category, amount in pairs(s.moved) do
        if type(category) ~= "string" or type(amount) ~= "number" then return false end
    end
    return true
end

SaveGame.section {
    id = "player.finances",
    version = 1,
    optional = true,
    save = function(ctx)
        local Finances = require("Modules.Player.Systems.PlayerFinancesSystem")
        if not Finances.of then return nil end
        local Registry = require("Core.ECS.Registry")
        local moves = {}
        for _, move in ipairs(Finances:moves()) do
            moves[#moves + 1] = { at = move.at, category = move.category, amount = move.amount,
                item = SaveTypes.itemKey(move.item), quantity = move.quantity,
                party = Registry:alive(move.party) and ctx:refOf(move.party) or nil }
        end
        return { player = ctx:refOf(Finances.of), book = Finances.book, moves = moves, samples = Finances.samples,
            hourly = Finances.hourly }
    end,
    load = function(data, ctx)
        local id = type(data) == "table" and ctx:idOf(data.player)
        if not id then return end
        local Finances = require("Modules.Player.Systems.PlayerFinancesSystem")
        local AccountManager = require("Modules.Economy.Managers.AccountManager")
        local book = {}
        for category, amount in pairs(type(data.book) == "table" and data.book or {}) do
            if type(category) == "string" and type(amount) == "number" then book[category] = amount end
        end
        local moves = validList(data.moves, function(m)
            return numbers(m, { "at", "amount" }) and type(m.category) == "string"
        end, AccountManager.movesKept)
        for _, move in ipairs(moves) do
            move.item = move.item ~= nil and SaveTypes.itemId(move.item, ctx) or nil
            move.quantity = type(move.quantity) == "number" and move.quantity or nil
            move.party = ctx:idOf(move.party)
        end
        local samples = validList(data.samples, validSample, Finances.keep)
        local hourly = validList(data.hourly, function(h) return numbers(h, { "at", "worth" }) end, Finances.hourlyKeep)
        Finances:restore(id, book, moves, samples, hourly)
    end,
}

-- The player's project reports (`PlayerReportsSystem`): each report's lines by day and its log (items
-- by name, parties, factions and projects by reference, dropped when not saved). An operation isn't
-- saved, so after a load its report stands on its own. A load keeps what has the shape a save writes.

local REPORT_KINDS = { operation = true, project = true, contract = true }
local ENTRY_TYPES = { money = true, funds = true, attacked = true, lost = true, note = true }

---A saved report's lines by day: a list of `{ day, lines }`, back to a map, the numbers only.
---@param list any
---@return table<integer, table<string, number>>
local function loadDays(list)
    local days = {}
    for _, d in ipairs(type(list) == "table" and list or {}) do
        if type(d) == "table" and type(d.day) == "number" and type(d.lines) == "table" then
            local lines = {}
            for category, amount in pairs(d.lines) do
                if type(category) == "string" and type(amount) == "number" then lines[category] = amount end
            end
            days[d.day] = lines
        end
    end
    return days
end

---A saved report's log, back to entries: those of a known type with their numbers.
---@param list any
---@param ctx SaveContext
---@param keep integer
---@return PlayerReportEntry[]
local function loadEntries(list, ctx, keep)
    local entries = validList(list, function(e)
        return numbers(e, { "at", "amount" }) and ENTRY_TYPES[e.type] == true
    end, keep)
    for _, e in ipairs(entries) do
        e.category = type(e.category) == "string" and e.category or nil
        e.text = type(e.text) == "string" and e.text or nil
        e.item = e.item ~= nil and SaveTypes.itemId(e.item, ctx) or nil
        e.quantity = type(e.quantity) == "number" and e.quantity or nil
        e.party, e.faction = ctx:idOf(e.party), ctx:idOf(e.faction)
    end
    return entries
end

SaveGame.section {
    id = "player.reports",
    version = 1,
    optional = true,
    save = function(ctx)
        local Reports = require("Modules.Player.Systems.PlayerReportsSystem")
        if not Reports.of or #Reports.reports == 0 then return nil end
        Reports:flush()
        local Registry = require("Core.ECS.Registry")
        local function ref(id) return id and Registry:alive(id) and ctx:refOf(id) or nil end
        local reports = {}
        for _, r in ipairs(Reports.reports) do
            local projects, days, entries = {}, {}, {}
            for projectId in pairs(r.projects) do projects[#projects + 1] = ref(projectId) end
            table.sort(projects, function(a, b) return tostring(a) < tostring(b) end)
            for day, lines in pairs(r.days) do days[#days + 1] = { day = day, lines = lines } end
            table.sort(days, function(a, b) return a.day < b.day end)
            for _, e in ipairs(r.entries) do
                entries[#entries + 1] = { at = e.at, type = e.type, category = e.category, amount = e.amount,
                    item = SaveTypes.itemKey(e.item), quantity = e.quantity, party = ref(e.party),
                    faction = ref(e.faction), text = e.text }
            end
            reports[#reports + 1] = { id = r.id, kind = r.kind, name = r.name, where = r.where, started = r.started,
                last = r.last, projects = projects, days = days, entries = entries }
        end
        return { player = ctx:refOf(Reports.of), nextId = Reports.nextId, reports = reports }
    end,
    load = function(data, ctx)
        local id = type(data) == "table" and ctx:idOf(data.player)
        if not id then return end
        local Reports = require("Modules.Player.Systems.PlayerReportsSystem")
        local reports, nextId = {}, type(data.nextId) == "number" and data.nextId or 1
        local saved = validList(data.reports, function(r)
            return numbers(r, { "id", "started", "last" }) and REPORT_KINDS[r.kind] == true and type(r.name) == "string"
        end, Reports.keepReports)
        for _, r in ipairs(saved) do
            local projects = {}
            for _, projectRef in ipairs(type(r.projects) == "table" and r.projects or {}) do
                local projectId = ctx:idOf(projectRef)
                if projectId then projects[projectId] = true end
            end
            reports[#reports + 1] = { id = r.id, kind = r.kind, name = r.name,
                where = type(r.where) == "string" and r.where or "", started = r.started, last = r.last,
                projects = projects, days = loadDays(r.days),
                entries = loadEntries(r.entries, ctx, Reports.keepEntries) }
            nextId = math.max(nextId, r.id + 1)
        end
        Reports:restore(id, reports, nextId)
    end,
}

-- The player's wings (`PlayerWings`): the name of each that has one, by its fleet group's number. Which ships are in
-- it is on the ships (`FleetGroupComponent`).
SaveGame.section {
    id = "player.fleets",
    version = 1,
    optional = true,
    save = function()
        local PlayerWings = require("Modules.Player.Managers.PlayerWings")
        local wings = {}
        for _, n in ipairs(PlayerWings.ORDER) do
            local wing = PlayerWings.made[n]
            if wing then wings[#wings + 1] = { n = n, name = wing.name } end
        end
        return #wings > 0 and { wings = wings } or nil
    end,
    load = function(data)
        local PlayerWings = require("Modules.Player.Managers.PlayerWings")
        PlayerWings:clear()
        for _, wing in ipairs(type(data.wings) == "table" and data.wings or {}) do
            local n = type(wing) == "table" and wing.n
            if type(n) == "number" and n >= 0 and n <= 9 and n % 1 == 0 then
                PlayerWings.made[n] = { name = type(wing.name) == "string" and wing.name or nil }
            end
        end
    end,
}

-- How the player keeps the Command screen's list (`CommandList`): wide or not, what is folded and pinned, and
-- what its rows are sorted by. A pin of a ship or station that is gone is dropped.
SaveGame.section {
    id = "player.commandList",
    version = 1,
    optional = true,
    save = function(ctx)
        return require("Modules.Player.Managers.CommandList"):saved(function(id) return ctx:refOf(id) end)
    end,
    load = function(data, ctx)
        require("Modules.Player.Managers.CommandList"):restore(data, function(ref) return ctx:idOf(ref) end)
    end,
}

-- The records of the player's ships and stations in other systems, and of those flying between
-- systems on an order: each as `EntitySerializer` wrote it, so its sections migrate as a save's do
-- when it comes back; and what others were building in them. Version 2: a record a ship or station.
SaveGame.section {
    id = "player.farAssets",
    version = 2,
    optional = true,
    save = function()
        local FarAssets = require("Modules.Player.Managers.FarAssets")
        if not next(FarAssets.bySystem) and not next(FarAssets.sites) and #FarAssets.travelling == 0 then return nil end
        local function listed(bySystem)
            local systems = {}
            for system, records in pairs(bySystem) do systems[#systems + 1] = { system = system, records = records } end
            table.sort(systems, function(a, b) return a.system < b.system end)
            return systems
        end
        return { systems = listed(FarAssets.bySystem), sites = listed(FarAssets.sites), travelling = FarAssets.travelling }
    end,
    load = function(data)
        local FarAssets = require("Modules.Player.Managers.FarAssets")
        FarAssets:clear()
        for _, entry in ipairs(data.systems or {}) do FarAssets.bySystem[entry.system] = entry.records end
        -- (A save from before sites were kept has none.)
        for _, entry in ipairs(data.sites or {}) do FarAssets.sites[entry.system] = entry.records end
        FarAssets.travelling = data.travelling or {}
    end,
}

-- Version 1 kept a system's ships and stations in one record: it stays one, its ships unable to take
-- orders on their own (a record of several).
SaveMigrations.register("player.farAssets", 1, function(data)
    for _, entry in ipairs(data.systems or {}) do
        entry.records, entry.record = { entry.record }, nil
    end
    return data
end)

return true
