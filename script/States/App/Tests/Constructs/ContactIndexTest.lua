-- The contact index (`ContactIndex`) against a plain scan of the registry, in a running game (the
-- Galaxy scenario), at several moments as its ships fly and fight:
-- - Rows: one for each `Targetable` with a body or a virtual body, at its place, with its team, size
--   and source, as the registry has them when the index answers.
-- - Questions: `within` and `nearest` round contacts and round points far between them, over ranges
--   from inside a cell to beyond the system, give the contacts a scan finds, nearest first.
-- - Reads: at most one read for each physics step, and one more for each `Targetable` added or
--   removed.
-- - Field items: an entity standing for a shot in a `ShotField` (`FieldBody`) is a contact at the shot's
--   place while its handle is current, and none once the shot is removed and its slot reused.
--
--   LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr Constructs/ContactIndexTest
--
-- Logs each failed check and ends with a failure exit code. Design: doc/script/contacts.md

local Scenarios = require('Config.Scenarios')
local Registry = require('Core.ECS.Registry')
local PhysicsComponents = require('Modules.Physics.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local ContactIndex = require('Modules.Constructs.Systems.ContactIndex')
local Game = require('States.App.LTheoryRedux')

---@class ContactIndexTest: LimitTheoryRedux
local ContactIndexTest = Subclass("ContactIndexTest", Game)

-- Its own files (settings, saves, learned pipelines), apart from the player's.
Config.paths.files = Directory.GetPrefPath(Config.org, 'ContactIndexTest')

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
ContactIndexTest.autostartScenario = scenario
ContactIndexTest.autostartSeed = 7

-- Frames before the first look, between looks, and the looks.
local SETTLE_FRAMES, EVERY_FRAMES, LOOKS = 120, 90, 8
-- Ranges asked, in game units: inside a cell to past the system.
local RANGES = { 50, 2000, 20000, 90000, 1e6, 1e9, math.huge }

function ContactIndexTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("ContactIndexTest: FAILED: " .. what, ...)
    end
    return ok
end

function ContactIndexTest:onInit()
    Game.onInit(self)
    self.reads, self.steps0, self.changes0 = 0, nil, nil
    local build = ContactIndex.build
    ContactIndex.build = function(index, step)
        self.reads = self.reads + 1
        return build(index, step)
    end
end

---The contacts as a scan of the registry finds them now.
---@return table[]
local function scan()
    local VirtualBody = require('Modules.Presence.Components').VirtualBody
    local found = {}
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        local rb = entity:get(PhysicsComponents.RigidBody)
        local body = rb and rb:getRigidBody()
        local virtual = not body and entity:get(VirtualBody)
        local position = body and body:getPos() or virtual and virtual:getPosition()
        if position then
            found[#found + 1] = {
                id = entity.id, x = position.x, y = position.y, z = position.z, team = targetable:getTeam(),
                sizeClass = targetable:getSizeClass(), source = body and "body" or "virtual",
            }
        end
    end
    return found
end

---The ids of the scanned contacts nearer than `range` to `p`, nearest first, ties by id.
local function scanWithin(contacts, p, range)
    local found, d2s = {}, {}
    for _, c in ipairs(contacts) do
        local dx, dy, dz = c.x - p.x, c.y - p.y, c.z - p.z
        local d2 = dx * dx + dy * dy + dz * dz
        if d2 < range * range then
            found[#found + 1] = c
            d2s[c] = d2
        end
    end
    table.sort(found, function(a, b)
        if d2s[a] ~= d2s[b] then return d2s[a] < d2s[b] end
        return a.id < b.id
    end)
    local ids = {}
    for i, c in ipairs(found) do ids[i] = c.id end
    return ids
end

function ContactIndexTest:look()
    -- The rows as the index holds them, against the registry now.
    local contacts = scan()
    local rows, count = ContactIndex:all()
    self:check(count == #contacts, "%d rows for %d contacts", count, #contacts)
    local moved = 0
    for _, c in ipairs(contacts) do
        local row = ContactIndex:get(c.id)
        if not self:check(row ~= nil, "contact %d has a row", c.id) then break end
        if row.x ~= c.x or row.y ~= c.y or row.z ~= c.z then moved = moved + 1 end
        self:check(row.team == c.team and row.sizeClass == c.sizeClass and row.source == c.source,
            "contact %d: row %s %s %s, registry %s %s %s", c.id, tostring(row.team), tostring(row.sizeClass),
            row.source, tostring(c.team), tostring(c.sizeClass), c.source)
    end
    self:check(moved == 0, "%d of %d rows at their contact's place", #contacts - moved, #contacts)

    -- Questions round each of some contacts, and round points half way between two.
    local points = {}
    for i = 1, #contacts, math.max(1, math.floor(#contacts / 12)) do
        local a, b = contacts[i], contacts[(i * 7) % #contacts + 1]
        points[#points + 1] = { x = a.x, y = a.y, z = a.z }
        points[#points + 1] = { x = (a.x + b.x) / 2, y = (a.y + b.y) / 2 + 777, z = (a.z + b.z) / 2 }
    end
    local asked, wrong = 0, 0
    for _, p in ipairs(points) do
        for _, range in ipairs(RANGES) do
            asked = asked + 1
            local want = scanWithin(contacts, p, range)
            local got = ContactIndex:within(p, range)
            local same = #got == #want
            for i = 1, same and #want or 0 do
                if got[i].id ~= want[i] then same = false break end
            end
            local nearest, d = ContactIndex:nearest(p, range)
            same = same and (nearest and nearest.id) == want[1] and (d == nil) == (want[1] == nil)
            local limited = ContactIndex:within(p, range, nil, 3)
            same = same and #limited == math.min(3, #want)
            local _, _, count = ContactIndex:near(p, range)
            same = same and count == #want
            if not same then
                wrong = wrong + 1
                if wrong <= 3 then
                    Log.Warn("ContactIndexTest: at %.1f %.1f %.1f within %g: %d rows, scan %d; nearest %s, scan %s",
                        p.x, p.y, p.z, range, #got, #want, tostring(nearest and nearest.id), tostring(want[1]))
                end
            end
        end
    end
    self:check(wrong == 0, "%d of %d questions as a scan answers them", asked - wrong, asked)
    Log.Info("ContactIndexTest: look %d: %d contacts (%d virtual), %d questions", self.looks, #contacts,
        (function()
            local n = 0
            for _, c in ipairs(contacts) do if c.source == "virtual" then n = n + 1 end end
            return n
        end)(), asked)
end

---An entity standing for a shot in a field: a contact where the shot is, until its handle goes stale.
function ContactIndexTest:fieldLook()
    local field = ShotField.Create()
    local slot = field:add(1234.5, -50, 7000, 10, 0, -20, 60, 0, 0, 0, 0)
    local entity = Registry:createEntity()
    Registry:add(entity, ConstructComponents.Targetable("FieldTest", "small"))
    Registry:add(entity, PhysicsComponents.FieldBody(field, slot, field:getGeneration(slot), 3))

    local row = ContactIndex:get(entity.id)
    if self:check(row ~= nil, "a field item is a contact") then
        self:check(row.source == "field" and row.radius == 3 and row.x == 1234.5 and row.y == -50 and row.z == 7000
            and row.vx == 10 and row.vz == -20, "the field item's row is the shot's (source %s, at %.1f %.1f %.1f)",
            row.source, row.x, row.y, row.z)
        local found = ContactIndex:within({ x = 1230, y = -50, z = 7000 }, 10, function(r) return r.id == entity.id end)
        self:check(#found == 1, "a range question finds the field item")
    end

    -- The shot is removed and another takes its slot: the handle is stale.
    field:remove(slot)
    self:check(field:add(0, 0, 0, 1, 0, 0, 60, 0, 0, 0, 0) == slot, "the slot is reused")
    ContactIndex:invalidate()
    self:check(ContactIndex:get(entity.id) == nil, "a stale field handle is no contact")
    Registry:destroyEntity(entity)
end

function ContactIndexTest:onInput(data)
    Game.onInput(self, data)
    if self.finished or not self.playerShip or self.historyTimelapse or self.loadJob then return end
    self.frames = (self.frames or 0) + 1
    if self.frames == SETTLE_FRAMES then
        self.reads, self.steps0 = 0, Physics.StepsTaken()
        self.changes0 = select(2, Registry:changesOf(ConstructComponents.Targetable))
    end
    if self.frames < SETTLE_FRAMES or (self.frames - SETTLE_FRAMES) % EVERY_FRAMES ~= 0 then return end
    self.looks = (self.looks or 0) + 1
    self:look()
    if self.looks < LOOKS then return end

    local steps = Physics.StepsTaken() - self.steps0
    local changes = select(2, Registry:changesOf(ConstructComponents.Targetable)) - self.changes0
    self:check(steps > 0, "the physics stepped (%d steps)", steps)
    self:check(self.reads <= steps + changes + 1, "%d reads for %d steps and %d Targetable changes", self.reads,
        steps, changes)
    Log.Info("ContactIndexTest: %d reads over %d steps, %d Targetable changes", self.reads, steps, changes)
    self:fieldLook()
    self.finished = true
    Log.Info("ContactIndexTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ContactIndexTest
