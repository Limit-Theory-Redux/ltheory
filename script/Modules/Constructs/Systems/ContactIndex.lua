local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CoreComponents      = require("Modules.Core.Components")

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
end)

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

---The grid key of a cell's integer coordinates (exact in a double: 51 bits).
local function key(cx, cy, cz)
    return ((cx % WRAP) * WRAP + (cy % WRAP)) * WRAP + (cz % WRAP)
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

---Reads the rows and fills the grid.
---@param step integer the physics step they are read after
function ContactIndex:build(step)
    self.builtAt = step
    -- New lists each read too: a list taken from an earlier read (`all`) stays as it was.
    local rows, byId, cells = {}, {}, {}
    self.rows, self.byId, self.cells = rows, byId, cells
    local n = 0
    local VirtualBody = require("Modules.Presence.Components").VirtualBody
    for entity, targetable in Registry:iterEntities(ConstructComponents.Targetable) do
        local rbComponent = entity:get(PhysicsComponents.RigidBody)
        local body = rbComponent and rbComponent:getRigidBody()
        local source, position, vx, vy, vz, fieldBody
        if body then
            source, position = "body", body:getPos()
            local v = body:getVelocity()
            vx, vy, vz = v.x, v.y, v.z
        else
            local virtual = entity:get(VirtualBody)
            if virtual then
                source, position = "virtual", virtual:getPosition()
                local v = virtual:getVelocity()
                vx, vy, vz = v.x, v.y, v.z
            else
                fieldBody = entity:get(PhysicsComponents.FieldBody)
                if fieldBody and fieldBody:isCurrent() then
                    source, position = "field", fieldBody:getPosition()
                    local v = fieldBody:getVelocity()
                    vx, vy, vz = v.x, v.y, v.z
                end
            end
        end
        if source then
            n = n + 1
            -- A new row each read: one kept from an earlier read stays as it was.
            local row = {}
            rows[n] = row
            local health = entity:get(CoreComponents.Health)
            row.entity, row.id = entity, entity.id
            row.team, row.sizeClass = targetable:getTeam(), targetable:getSizeClass()
            row.enabled = targetable:isEnabled()
            row.source, row.body, row.position = source, body, position
            row.x, row.y, row.z, row.vx, row.vy, row.vz = position.x, position.y, position.z, vx, vy, vz
            row.radius = rbComponent and rbComponent:getRadius() or (fieldBody and fieldBody:getRadius()) or 0
            row.health, row.destroyed = health, health ~= nil and health:isDestroyed()
            byId[entity.id] = row
            local k = key(math.floor(position.x / CELL), math.floor(position.y / CELL), math.floor(position.z / CELL))
            local cell = cells[k]
            if not cell then
                cell = {}
                cells[k] = cell
            end
            cell[#cell + 1] = row
        end
    end
    self.count = n
end

---The contacts in order of their place in the registry, read after the last physics step. The list
---and its rows are the index's own: don't change them. They stay as they were when the index reads
---the contacts again.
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
    for cx = x0, x1 do
        for cy = y0, y1 do
            for cz = z0, z1 do
                local cell = cells[key(cx, cy, cz)]
                if cell then
                    for i = 1, #cell do
                        local row = cell[i]
                        local dx, dy, dz = row.x - x, row.y - y, row.z - z
                        local d2 = dx * dx + dy * dy + dz * dz
                        if d2 < r2 then visit(row, d2) end
                    end
                end
            end
        end
    end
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
