local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Salvage = require("Modules.Salvage.Components")
local Presence = require("Modules.Presence")
local HullCutter = require("Shared.Generation.Hulls.HullCutter")

---Debris fields: the pieces a hull broke into (its own mesh cut up, `HullCutter`), flung out from
---where it broke and slowing as they spread (each piece's way out decays at `SPREAD_DRAG`), tumbling
---on, and cooling from glowing to dark (burnt from the break: the hull material's embers and cut
---faces cool with it). A piece's place is a function of the time since the break, so nothing is
---simulated while a field is out of view: its wreck's presence (`WreckSystem`) builds the pieces when
---it comes within range and takes them down when it leaves.
---
---Bounded for a crowded system: at most `maxChunks` pieces are built at once (a field built past that
---gets its largest pieces only), piece entities taken down wait in a pool for the next field of the
---same hull (`maxPooled`), and salvage takes a field's smallest pieces away first, as its scrap goes.
---Pieces are drawn bodies outside physics: they hit nothing. Moves them at PreRender.
---@class DebrisFieldSystem
---@overload fun(self: DebrisFieldSystem): DebrisFieldSystem class internal
---@overload fun(): DebrisFieldSystem class external
local DebrisFieldSystem = Class("DebrisFieldSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Pieces a hull breaks into: `PIECES_MIN`, one more per `PIECES_PER_M` of its radius, at most
-- `PIECES_MAX` (a hull of few triangles gives fewer, `HullCutter`).
local PIECES_MIN, PIECES_PER_M, PIECES_MAX = 6, 12, 22
-- How fast pieces fly out (hull radii a second) and the share of that they lose a second.
local SPREAD_MIN, SPREAD_MAX, SPREAD_DRAG = 0.5, 1.4, 0.3
-- Tumble: a slow spin for good (rad/s), plus a kick that dies away over `KICK_S`.
local SPIN_MIN, SPIN_MAX, KICK_MAX, KICK_S = 0.03, 0.35, 1.6, 4

function DebrisFieldSystem:registerVars()
    self.profiler = QuickProfiler("DebrisFieldSystem", false, false)
    self.rng = RNG.Create(7741)
    self.maxChunks = 400
    self.maxPooled = 128
    -- A field no wreck takes over (a scene without wrecks: a testbed's target) goes after this long.
    self.unclaimedS = 600
    self.chunkCount = 0
    ---@type Entity[] The fields (built or not)
    self.fields = {}
    ---@type table<Mesh, Entity[]> Piece entities taken down, by piece mesh
    self.pool = {}
    self.pooled = 0
end

function DebrisFieldSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---Breaks a hull up where its body is: a field of its pieces, built at once (it is in view: it just
---exploded there).
---@param body RigidBody The hull's
---@param mesh Mesh The hull's
---@param material Material The hull's
---@param seed integer
---@return Entity field
function DebrisFieldSystem:breakUp(body, mesh, material, seed)
    local rng = RNG.Create(seed)
    local scale = body:getScale()
    local metres = body:getBoundingRadius() / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1, "starSystem")
    local count = math.min(PIECES_MAX, PIECES_MIN + math.floor(metres / PIECES_PER_M))
    local pieces = HullCutter.cut(mesh, count, seed % 4)
    local rotation = body:getRot()
    local motions = {}
    for i, piece in ipairs(pieces) do
        -- Outward from the hull's middle, scattered; the largest piece (the keel) barely moves.
        local out = rotation:mulV(Vec3f(piece.x, piece.y, piece.z))
        local ol = math.sqrt(out.x * out.x + out.y * out.y + out.z * out.z)
        local scatter = rng:getDir3()
        local dx, dy, dz = scatter.x * 0.5, scatter.y * 0.5, scatter.z * 0.5
        if ol > 1e-6 then dx, dy, dz = dx + out.x / ol, dy + out.y / ol, dz + out.z / ol end
        local dl = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-6)
        local speed = scale * rng:getUniformRange(SPREAD_MIN, SPREAD_MAX) * (i == 1 and 0.15 or 1)
        local axis = rng:getDir3()
        motions[i] = {
            vx = dx / dl * speed, vy = dy / dl * speed, vz = dz / dl * speed,
            ax = axis.x, ay = axis.y, az = axis.z,
            spin = rng:getUniformRange(SPIN_MIN, SPIN_MAX) * (i == 1 and 0.3 or 1),
            kick = rng:getUniformRange(0, KICK_MAX) * (i == 1 and 0.2 or 1),
        }
    end
    local p, v = body:getPos(), body:getVelocity()
    local field = Entity.Create("DebrisField", Salvage.DebrisField({
        pieces = pieces, motions = motions, material = material, scale = scale, rotation = rotation,
        origin = Position(p.x, p.y, p.z), velocity = Vec3d(v.x, v.y, v.z),
    }))
    self.fields[#self.fields + 1] = field
    self:build(field)
    Log.Debug("[DebrisField] a hull broke into %d pieces (%d built in all)", #pieces, self.chunkCount)
    return field
end

---Gives a field to its wreck: from now its middle is the wreck's virtual body.
---@param field Entity
---@param wreck Entity
function DebrisFieldSystem:adopt(field, wreck)
    local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
    if data then data.wreckId = wreck.id end
end

---Where a field's middle is now.
---@param data DebrisFieldComponent
---@return number x, number y, number z
local function middle(data)
    local wreck = data.wreckId and Registry:getEntityById(data.wreckId)
    local virtual = wreck and Registry:hasEntity(wreck) and wreck:get(Presence.Components.VirtualBody)
    if virtual then
        local p = virtual:getPosition()
        return p.x, p.y, p.z
    end
    local o, v, t = data.origin, data.velocity, data:getAge()
    return o.x + v.x * t, o.y + v.y * t, o.z + v.z * t
end

---How many of a field's pieces are shown: its share left, at least its keel.
---@param data DebrisFieldComponent
---@return integer
local function shownCount(data)
    if data.shown <= 0 then return 0 end
    return math.max(1, math.ceil(#data.pieces * data.shown))
end

---Builds a field's pieces (as many as the budget lets, the largest first).
---@param field Entity
---@return RigidBody|nil keel The largest piece's body
function DebrisFieldSystem:build(field)
    local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
    if not data then return nil end
    if data:isBuilt() then
        local rbc = data.chunks[1]:get(Physics.RigidBody)
        return rbc and rbc:getRigidBody()
    end
    local want = math.min(shownCount(data), math.max(1, self.maxChunks - self.chunkCount))
    local burntSince = data.brokeAt
    for i = 1, want do
        local piece = data.pieces[i]
        local chunk = self:takeFromPool(piece.mesh)
        if chunk then
            chunk:get(Salvage.Burnt).since = burntSince
            chunk:get(Rendering.Render):setMeshes({ { mesh = piece.mesh, material = data.material } })
            chunk:get(Rendering.Render):setVisible(true)
        else
            local rb = RigidBody.CreateBoxFromMesh(piece.mesh)
            chunk = Entity.Create("WreckChunk",
                Physics.RigidBody(rb),
                Rendering.Render({ { mesh = piece.mesh, material = data.material } }),
                Salvage.Burnt(burntSince))
        end
        chunk:get(Physics.RigidBody):getRigidBody():setScale(data.scale)
        data.chunks[i] = chunk
    end
    self.chunkCount = self.chunkCount + #data.chunks
    self:place(data)
    local rbc = data.chunks[1] and data.chunks[1]:get(Physics.RigidBody)
    return rbc and rbc:getRigidBody()
end

---@param mesh Mesh
---@return Entity|nil
function DebrisFieldSystem:takeFromPool(mesh)
    local free = self.pool[mesh]
    local chunk = free and table.remove(free)
    if chunk then self.pooled = self.pooled - 1 end
    return chunk
end

---@param chunk Entity
function DebrisFieldSystem:release(chunk)
    if not Registry:hasEntity(chunk) then return end
    local render = chunk:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    local mesh = meshes and meshes[1] and meshes[1].mesh
    if mesh and self.pooled < self.maxPooled then
        render:setVisible(false)
        self.pool[mesh] = self.pool[mesh] or {}
        table.insert(self.pool[mesh], chunk)
        self.pooled = self.pooled + 1
    else
        Registry:destroyEntity(chunk)
    end
end

---Takes a field's pieces down (they wait in the pool); the field stays.
---@param field Entity
function DebrisFieldSystem:takeDown(field)
    local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
    if not data then return end
    for _, chunk in ipairs(data.chunks) do self:release(chunk) end
    self.chunkCount = self.chunkCount - #data.chunks
    data.chunks = {}
end

---Removes a field and its pieces.
---@param field Entity
function DebrisFieldSystem:remove(field)
    self:takeDown(field)
    if Registry:hasEntity(field) then Registry:destroyEntity(field) end
end

---Sets the share of a field's pieces still there (salvage cuts the smallest away first).
---@param field Entity
---@param share number 0..1
function DebrisFieldSystem:setShown(field, share)
    local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
    if not data then return end
    data.shown = math.max(0, math.min(1, share))
    local keep = shownCount(data)
    while #data.chunks > keep do
        self:release(table.remove(data.chunks))
        self.chunkCount = self.chunkCount - 1
    end
end

---The largest built piece of a field (where salvage cuts), nil while it is out of view.
---@param field Entity
---@return Entity|nil
function DebrisFieldSystem:keelOf(field)
    local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
    return data and data.chunks[1]
end

---Places a field's built pieces where they have drifted to by now.
---@param data DebrisFieldComponent
function DebrisFieldSystem:place(data)
    local t = data:getAge()
    local mx, my, mz = middle(data)
    local out = (1 - math.exp(-SPREAD_DRAG * t)) / SPREAD_DRAG
    local kicked = KICK_S * (1 - math.exp(-t / KICK_S))
    local rotation, scale = data.rotation, data.scale
    for i, chunk in ipairs(data.chunks) do
        local rbc = chunk:get(Physics.RigidBody)
        local rb = rbc and rbc:getRigidBody()
        if rb then
            local piece, motion = data.pieces[i], data.motions[i]
            local o = rotation:mulV(Vec3f(piece.x * scale, piece.y * scale, piece.z * scale))
            rb:setPos(Position(mx + o.x + motion.vx * out, my + o.y + motion.vy * out, mz + o.z + motion.vz * out))
            local angle = motion.spin * t + motion.kick * kicked
            rb:setRot(Quat.FromAxisAngle(Vec3f(motion.ax, motion.ay, motion.az), angle):mul(rotation))
        end
    end
end

function DebrisFieldSystem:onPreRender()
    if #self.fields == 0 then return end
    self.profiler:start()
    local kept = {}
    for _, field in ipairs(self.fields) do
        local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
        if data and not data.wreckId and data:getAge() > self.unclaimedS then
            self:remove(field)
        elseif data then
            if data:isBuilt() then self:place(data) end
            kept[#kept + 1] = field
        end
    end
    self.fields = kept
    self.profiler:stop()
end

---@return integer built, integer pooled, integer fields
function DebrisFieldSystem:stats()
    return self.chunkCount, self.pooled, #self.fields
end

---Removes every field and empties the pool (a new scene).
function DebrisFieldSystem:clear()
    for _, field in ipairs(self.fields) do self:remove(field) end
    for _, free in pairs(self.pool) do
        for _, chunk in ipairs(free) do
            if Registry:hasEntity(chunk) then Registry:destroyEntity(chunk) end
        end
    end
    self.fields, self.pool, self.pooled, self.chunkCount = {}, {}, 0, 0
end

return DebrisFieldSystem()
