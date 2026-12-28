local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CoreComponents      = require("Modules.Core.Components")
local clearTable          = require("table.clear")

---Every `Targetable` in the registry: who the contacts are, where, how fast and how large, for whatever
---must find, target or hit them. Read again on the first question after a physics step
---(`Physics.StepsTaken`) or after a `Targetable` was added or removed (`Registry:changesOf`), so every
---reader between two steps sees the same rows, and a uniform grid answers range questions without
---scanning every contact. A `Targetable` turned on or off, or given another team, is seen after the next
---step.
---
---A row's position comes from the first source it has: its `RigidBody`'s body (`source` "body"), its
---virtual body (`source` "virtual", a ship out of the scene: `Modules/Presence`), or an item in a field it
---stands for (`source` "field", `FieldBodyComponent`, while its handle is current). A `Targetable` with
---none of them is no contact.
---
---Design: doc/script/contacts.md
---@class ContactIndex
---@overload fun(self: ContactIndex): ContactIndex class internal
---@overload fun(): ContactIndex class external
local ContactIndex = Class("ContactIndex", function(self)
    ---@type ContactRow[]
    self.rows = {}
    self.count = 0
    ---@type table<integer, ContactRow>
    self.byId = {}
    ---@type table<integer, ContactRow[]>
    self.cells = {}
    -- The physics step the rows were read after (-1 for none), and the `Targetable` store and its count of
    -- changes then.
    self.builtAt, self.builtStore, self.builtChanges = -1, nil, -1
    -- Every `Targetable` with the components its row is read from (`refreshMembers`), and the stores of those
    -- components with their counts of changes then.
    ---@type ContactMember[]
    self.members, self.memberCount = {}, 0
    self.memberStores, self.memberChanges = {}, {}
    -- Their bodies, read in one call (made with the first read).
    ---@type BodyList|nil
    self.bodies = nil
    -- The tables of the last two steps' reads (`takeRead`): this step's, and the step's before.
    ---@type ContactRead[]
    self.reads, self.used, self.readsStep = {}, 0, -1
    ---@type ContactRead[]
    self.earlier = {}
end)

---One read of the contacts: its rows in order, the same by entity id and by cell, and the tables they are
---made of (`pool`, the rows; `lists`, the cells' lists), refilled when the read is used again.
---@class ContactRead
---@field rows ContactRow[]
---@field byId table<integer, ContactRow>
---@field cells table<integer, ContactRow[]>
---@field pool ContactRow[]
---@field lists ContactRow[][]

---A `Targetable` and what its row is read from.
---@class ContactMember
---@field entity Entity
---@field targetable TargetableComponent
---@field rigidBody RigidBodyComponent|nil
---@field virtual VirtualBodyComponent|nil
---@field fieldBody FieldBodyComponent|nil
---@field health HealthComponent|nil

---@class ContactRow
---@field entity Entity
---@field id integer
---@field team string The `Targetable`'s weapons team
---@field sizeClass string
---@field enabled boolean Its `Targetable` is on (a virtual ship's is off)
---@field source string "body", "virtual" or "field"
---@field body RigidBody|nil Its body, for source "body": as it was at the read; a reader that keeps it, or reads
---it after the entity may have lost it, takes it from the entity again
---@field position Position
---@field x number
---@field y number
---@field z number
---@field vx number
---@field vy number
---@field vz number
---@field radius number Its `RigidBody` component's radius, or its field item's (0 without either)
---@field health HealthComponent|nil
---@field destroyed boolean Its health is gone

-- The grid's cell, in game units. Range questions much larger than this scan the rows instead.
local CELL = 20000

-- Cells a grid axis wraps after. A question spans fewer cells than there are rows, far fewer than
-- this, so no two cells it visits share a key; cells far apart that do share one only cost a
-- distance test each.
local WRAP = 131072

---The grid key of a cell's integer coordinates (exact in a double: 52 bits). It is never a small number: a
---table that holds some of those keeps them in its array part, and the compiler gives up on the others in it.
local function key(cx, cy, cz)
    return ((cx % WRAP + 1) * WRAP + (cy % WRAP)) * WRAP + (cz % WRAP)
end

---Reads every `Targetable` again if a physics step has run since the last read.
function ContactIndex:ensure()
    local step = Physics.StepsTaken()
    local store, changes = Registry:changesOf(ConstructComponents.Targetable)
    if step ~= self.builtAt or store ~= self.builtStore or changes ~= self.builtChanges then
        self.builtStore, self.builtChanges = store, changes
        self:build(step)
    end
end

---Forgets the rows: the next question reads them again (a contact moved or turned on or off outside a
---physics step, that must be seen at once).
function ContactIndex:invalidate()
    self.builtAt = -1
end

-- How many reads a step keeps the tables of. The contacts are read once a step, and again for each time a
-- `Targetable` came or went between two questions; the reads past these are left to the collector.
local KEPT_READS = 4
-- A velocity on its way into a row.
local scratchVel = Vec3f()

---@return ContactRead
local function newRead()
    return { rows = {}, byId = {}, cells = {}, pool = {}, lists = {} }
end

---The tables for a read after `step`, empty. They come from a read two steps back, so what was handed out
---since stays as it was: a step's reads are used again only once a later step's have been read too.
---@param step integer
---@return ContactRead
function ContactIndex:takeRead(step)
    if step ~= self.readsStep then
        self.reads, self.earlier = self.earlier, self.reads
        self.used, self.readsStep = 0, step
    end
    self.used = self.used + 1
    if self.used > KEPT_READS then return newRead() end
    local read = self.reads[self.used]
    if not read then
        read = newRead()
        self.reads[self.used] = read
    end
    clearTable(read.rows)
    clearTable(read.byId)
    clearTable(read.cells)
    return read
end

---Lists the `Targetable`s with the components their rows are read from, when one of those components came or
---went since the last time: with a thousand contacts, most of a read was finding the same components again.
function ContactIndex:refreshMembers()
    local VirtualBody = require("Modules.Presence.Components").VirtualBody
    local stores, counts, same = self.memberStores, self.memberChanges, true
    for i = 1, 5 do
        local kind = i == 1 and ConstructComponents.Targetable or i == 2 and PhysicsComponents.RigidBody
            or i == 3 and VirtualBody or i == 4 and PhysicsComponents.FieldBody or CoreComponents.Health
        local store, changes = Registry:changesOf(kind)
        store = store or false
        if stores[i] ~= store or counts[i] ~= changes then
            stores[i], counts[i], same = store, changes, false
        end
    end
    if same then return end
    local members, n = self.members, 0
    local _, _, rigidBodies = Registry:arraysOf(PhysicsComponents.RigidBody)
    local _, _, virtuals = Registry:arraysOf(VirtualBody)
    local _, _, fieldBodies = Registry:arraysOf(PhysicsComponents.FieldBody)
    local _, _, healths = Registry:arraysOf(CoreComponents.Health)
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        n = n + 1
        local member = members[n]
        if not member then
            member = {}
            members[n] = member
        end
        member.entity, member.targetable = entity, targetable
        local id = entity.id
        member.rigidBody, member.virtual = rigidBodies[id], virtuals[id]
        member.fieldBody, member.health = fieldBodies[id], healths[id]
    end
    for i = n + 1, self.memberCount do members[i] = nil end
    self.memberCount = n
end

---Reads the rows and fills the grid.
---@param step integer the physics step they are read after
function ContactIndex:build(step)
    self.builtAt = step
    local read = self:takeRead(step)
    local rows, byId, cells, pool, lists = read.rows, read.byId, read.cells, read.pool, read.lists
    self.rows, self.byId, self.cells = rows, byId, cells
    local n, listCount = 0, 0
    self:refreshMembers()
    local members, count = self.members, self.memberCount
    self.bodies = self.bodies or RigidBody.List()
    self.bodies:reserve(count)
    local bodies = self.bodies.bodies
    for i = 1, count do
        local rbComponent = members[i].rigidBody
        bodies[i - 1] = rbComponent and rbComponent:getRigidBody() or nil
    end
    local motions = self.bodies:readMotions(count)
    for i = 1, count do
        local member = members[i]
        local entity, targetable, rbComponent = member.entity, member.targetable, member.rigidBody
        local body = rbComponent and rbComponent:getRigidBody()
        local source, vx, vy, vz, fieldBody, radius
        local row = pool[n + 1]
        if not row then
            row = { position = Position() }
            pool[n + 1] = row
        end
        -- The row's own, written to: a virtual ship's is its component's, and moves with it.
        local position = row.position
        if body then
            source = "body"
            local motion = motions[i - 1]
            position.x, position.y, position.z = motion.x, motion.y, motion.z
            vx, vy, vz, radius = motion.vx, motion.vy, motion.vz, motion.radius
        else
            local virtual = member.virtual
            if virtual then
                source = "virtual"
                local p, v = virtual:getPosition(), virtual:getVelocity()
                position.x, position.y, position.z = p.x, p.y, p.z
                vx, vy, vz = v.x, v.y, v.z
            else
                fieldBody = member.fieldBody
                if fieldBody and fieldBody:isCurrent() then
                    source = "field"
                    fieldBody:getPosition(position)
                    local v = fieldBody:getVelocity(scratchVel)
                    vx, vy, vz = v.x, v.y, v.z
                end
            end
        end
        if source then
            n = n + 1
            rows[n] = row
            local health = member.health
            row.entity, row.id = entity, entity.id
            row.team, row.sizeClass = targetable:getTeam(), targetable:getSizeClass()
            row.enabled = targetable:isEnabled()
            row.source, row.body = source, body
            row.x, row.y, row.z, row.vx, row.vy, row.vz = position.x, position.y, position.z, vx, vy, vz
            row.radius = radius or rbComponent and rbComponent:getRadius()
                or (fieldBody and fieldBody:getRadius()) or 0
            row.health, row.destroyed = health, health ~= nil and health:isDestroyed()
            byId[entity.id] = row
            local k = key(math.floor(position.x / CELL), math.floor(position.y / CELL), math.floor(position.z / CELL))
            local cell = cells[k]
            if not cell then
                listCount = listCount + 1
                cell = lists[listCount]
                if cell then clearTable(cell) else cell = {} lists[listCount] = cell end
                cells[k] = cell
            end
            cell[#cell + 1] = row
        end
    end
    -- The rows and lists this read left over hold nothing: a contact that is gone is not kept by them.
    for i = n + 1, #pool do
        local row = pool[i]
        if row.entity then row.entity, row.body, row.health = nil, nil, nil end
    end
    for i = listCount + 1, #lists do
        if #lists[i] > 0 then clearTable(lists[i]) end
    end
    self.count = n
end

---The contacts in order of their place in the registry, read after the last physics step. The list
---and its rows are the index's own: don't change them, and don't keep them. They stay as they were when the
---index reads the contacts again in this step or the next, and are refilled after that.
---@return ContactRow[] rows
---@return integer count
function ContactIndex:all()
    self:ensure()
    return self.rows, self.count
end

---The row of entity `id`, or nil if it is no contact.
---@param id integer
---@return ContactRow|nil
function ContactIndex:get(id)
    self:ensure()
    return self.byId[id]
end

---Calls `visit(row, d2)` for every row whose position lies nearer than `range` to `x`, `y`, `z` (`d2`:
---the squared distance), cell by cell, or row by row when the range covers more cells than there
---are rows.
---@param x number
---@param y number
---@param z number
---@param range number
---@param visit fun(row: ContactRow, d2: number)
function ContactIndex:visit(x, y, z, range, visit)
    self:ensure()
    local r2 = range * range
    local x0, x1 = math.floor((x - range) / CELL), math.floor((x + range) / CELL)
    local y0, y1 = math.floor((y - range) / CELL), math.floor((y + range) / CELL)
    local z0, z1 = math.floor((z - range) / CELL), math.floor((z + range) / CELL)
    local spanned = (x1 - x0 + 1) * (y1 - y0 + 1) * (z1 - z0 + 1)
    if spanned >= self.count then
        local rows = self.rows
        for i = 1, self.count do
            local row = rows[i]
            local dx, dy, dz = row.x - x, row.y - y, row.z - z
            local d2 = dx * dx + dy * dy + dz * dz
            if d2 < r2 then visit(row, d2) end
        end
        return
    end
    local cells = self.cells
    -- JIT note: one loop over the cells, z first, then y and x: three nested ones of two or three rounds each
    -- make many more traces.
    local cx, cy, cz = x0, y0, z0
    for _ = 1, spanned do
        local cell = cells[key(cx, cy, cz)]
        if cell then
            for i = 1, #cell do
                local row = cell[i]
                local dx, dy, dz = row.x - x, row.y - y, row.z - z
                local d2 = dx * dx + dy * dy + dz * dz
                if d2 < r2 then visit(row, d2) end
            end
        end
        cz = cz + 1
        if cz > z1 then
            cz, cy = z0, cy + 1
            if cy > y1 then cy, cx = y0, cx + 1 end
        end
    end
end

-- What `near` found last.
local nearRows, nearD2s, nearCount = {}, {}, 0

local function gather(row, d2)
    nearCount = nearCount + 1
    nearRows[nearCount], nearD2s[nearCount] = row, d2
end

---The rows whose position lies nearer than `range` to `from`, in the order `visit` meets them, for a caller that
---picks among them in a loop of its own. The lists are the index's: read them before anything else is asked of it,
---and don't keep them.
---@param from Position
---@param range number
---@return ContactRow[] rows
---@return number[] d2s Their squared distances
---@return integer count
function ContactIndex:near(from, range)
    nearCount = 0
    self:visit(from.x, from.y, from.z, range, gather)
    return nearRows, nearD2s, nearCount
end

---The rows nearer than `range` to `from` that `accept` takes (all, without one), nearest first, ties by
---id; at most `max`.
---@param from Position
---@param range number
---@param accept (fun(row: ContactRow): boolean)|nil
---@param max integer|nil
---@return ContactRow[] rows A new list
function ContactIndex:within(from, range, accept, max)
    local found, d2s = {}, {}
    self:visit(from.x, from.y, from.z, range, function(row, d2)
        if not accept or accept(row) then
            found[#found + 1] = row
            d2s[row] = d2
        end
    end)
    table.sort(found, function(a, b)
        local da, db = d2s[a], d2s[b]
        if da ~= db then return da < db end
        return a.id < b.id
    end)
    if max then for i = #found, max + 1, -1 do found[i] = nil end end
    return found
end

---The nearest row nearer than `range` to `from` that `accept` takes (any,
---without one), ties by id, and its distance.
---@param from Position
---@param range number
---@param accept (fun(row: ContactRow): boolean)|nil
---@return ContactRow|nil
---@return number|nil
function ContactIndex:nearest(from, range, accept)
    local best, bestD2 = nil, range * range
    self:visit(from.x, from.y, from.z, range, function(row, d2)
        if (d2 < bestD2 or (d2 == bestD2 and best and row.id < best.id)) and (not accept or accept(row)) then
            best, bestD2 = row, d2
        end
    end)
    return best, best and math.sqrt(bestD2) or nil
end

return ContactIndex()
