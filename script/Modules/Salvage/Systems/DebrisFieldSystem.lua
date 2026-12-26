local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Salvage = require("Modules.Salvage.Components")
local Presence = require("Modules.Presence")
local HullJobs = require("Shared.Generation.Hulls.HullJobs")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

---Debris fields: the pieces a hull broke into (its own mesh cut up, `HullCutter`), flung out from
---where it broke and slowing as they spread (each piece's way out decays at `SPREAD_DRAG`), tumbling
---on, and cooling from glowing to dark (burnt from the break: the hull material's embers and cut
---faces cool with it). A piece's place is a function of the time since the break, so nothing is
---simulated while a field is out of view: its wreck's presence (`WreckSystem`) builds the pieces when
---it comes within range and takes them down when it leaves.
---
---Bounded for a crowded system: at most `maxChunks` pieces are built at once (a field coming into
---view past that takes pieces back from the built fields farther from the camera, down to their
---largest piece; failing that it gets its largest pieces only), piece entities taken down wait in a pool for the next field of the
---same hull (`maxPooled`), and salvage takes a field's smallest pieces away first, as its scrap goes.
---Pieces are drawn bodies outside physics, moved at PreRender, except the few `DebrisContactSystem`
---puts into it round the player's ship (`loosen`): those physics moves, until they are let go
---(`settle`) and drift on from where they were pushed to.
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
-- Fields farther than this from the camera (metres) move every `FAR_EVERY`th frame only, unless one drifts
-- so fast that such a move would show: by more than `FAR_STEP` of its distance (radians across the view).
local FAR_M, FAR_EVERY, FAR_STEP = 6000, 4, 0.0004
local farSq = (require("Config.Gen.UniverseScaleConfig"):toGameUnits(FAR_M, "starSystem")) ^ 2

function DebrisFieldSystem:registerVars()
    self.profiler = QuickProfiler("DebrisFieldSystem", false, false)
    self.rng = RNG.Create(7741)
    self.maxChunks = 400
    self.maxPooled = 128
    -- Seconds between top-ups of trimmed fields (`topUp`), and until the next.
    self.topUpS = 1.0
    self.untilTopUp = 0
    -- Frames counted, for moving far fields in turn.
    self.frame = 0
    -- A field no wreck takes over (a scene without wrecks: a testbed's target) goes after this long.
    self.unclaimedS = 600
    self.chunkCount = 0
    ---@type Entity[] The fields (built or not)
    self.fields = {}
    ---@type table<Mesh, Entity[]> Piece entities taken down, by piece mesh
    self.pool = {}
    self.pooled = 0
    ---@type table<Entity, table> The pieces in physics (`loosen`): each one's motion, by its entity
    self.looseOf = {}
end

function DebrisFieldSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---The pieces of a hull of `body`'s size that breaks up by `seed` (in a task cut on a worker, `HullJobs`).
---@param body RigidBody
---@param mesh Mesh
---@param seed integer
---@return HullPiece[]
local function piecesOf(body, mesh, seed)
    local metres = body:getBoundingRadius() / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1, "starSystem")
    return HullJobs.cut(mesh, math.min(PIECES_MAX, PIECES_MIN + math.floor(metres / PIECES_PER_M)), seed % 4)
end

---Cuts a hull that is about to break up (`breakUp` with the same `seed`) while the frames go on: a hull holds too
---many triangles to cut in the frame it breaks in.
---@param body RigidBody
---@param mesh Mesh
---@param seed integer
---@return FrameTask # Done once they are cut
function DebrisFieldSystem:prepare(body, mesh, seed)
    return FrameScheduler:spawn("hull pieces", piecesOf, body, mesh, seed)
end

---Breaks a hull up where its body is: a field of its pieces, built at once (it is in view: it just
---exploded there, or broke `brokeAt`, long ago, and its pieces are cold).
---@param body RigidBody The hull's
---@param mesh Mesh The hull's
---@param material Material The hull's
---@param seed integer
---@param brokeAt number|nil When it broke (`SimClock`); now by default
---@return Entity field
function DebrisFieldSystem:breakUp(body, mesh, material, seed, brokeAt)
    local rng = RNG.Create(seed)
    local scale = body:getScale()
    local pieces = piecesOf(body, mesh, seed)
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
        origin = Position(p.x, p.y, p.z), velocity = Vec3d(v.x, v.y, v.z), brokeAt = brokeAt,
        seed = seed,
    }))
    self.fields[#self.fields + 1] = field
    self:build(field)
    Log.Debug("[DebrisField] a hull broke into %d pieces (%d built in all)", #pieces, self.chunkCount)
    return field
end

---A stand-in for a body that is not built: what `breakUp` asks of one.
---@param position Position
---@param rotation Quat
---@param scale number Game units per mesh unit
---@param radius number Game units
---@return table
function DebrisFieldSystem.pose(position, rotation, scale, radius)
    local still = Vec3f(0, 0, 0)
    return {
        getPos = function() return position end,
        getRot = function() return rotation end,
        getScale = function() return scale end,
        getBoundingRadius = function() return radius end,
        getVelocity = function() return still end,
    }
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

---How fast a field's middle moves (game units a second).
---@param data DebrisFieldComponent
---@return number x, number y, number z
local function middleVelocity(data)
    local wreck = data.wreckId and Registry:getEntityById(data.wreckId)
    local virtual = wreck and Registry:hasEntity(wreck) and wreck:get(Presence.Components.VirtualBody)
    local v = virtual and virtual:getVelocity() or data.velocity
    return v.x, v.y, v.z
end

---The seconds since a piece's own path began (the break, or where it was let go, `settle`), and how
---far out it has spread along that path and kicked round its tumble by now.
---@return number tau, number out, number kicked
local function pathTime(motion, t)
    local tau = t - (motion.t0 or 0)
    return tau, (1 - math.exp(-SPREAD_DRAG * tau)) / SPREAD_DRAG, KICK_S * (1 - math.exp(-tau / KICK_S))
end

---Where piece `i` of a built field is (world) and how fast it moves (game units a second), as its
---own path has it: a piece in physics (`loosen`) is where its body is.
---@param data DebrisFieldComponent
---@param i integer
---@return number x, number y, number z, number vx, number vy, number vz
function DebrisFieldSystem:pieceMotion(data, i)
    local motion = data.motions[i]
    if not motion.ox then
        local piece = data.pieces[i]
        local o = data.rotation:mulV(Vec3f(piece.x * data.scale, piece.y * data.scale, piece.z * data.scale))
        motion.ox, motion.oy, motion.oz = o.x, o.y, o.z
    end
    local mx, my, mz = middle(data)
    local wx, wy, wz = middleVelocity(data)
    local tau, out = pathTime(motion, data:getAge())
    local slow = math.exp(-SPREAD_DRAG * tau)
    return mx + motion.ox + motion.vx * out, my + motion.oy + motion.vy * out, mz + motion.oz + motion.vz * out,
        wx + motion.vx * slow, wy + motion.vy * slow, wz + motion.vz * slow
end

---How far from its middle a field's pieces reach at most, along their paths (game units): cached
---until a piece is let go on a new path.
---@param data DebrisFieldComponent
---@return number
function DebrisFieldSystem:extentOf(data)
    if data.extent then return data.extent end
    local extent = 0
    for i, motion in ipairs(data.motions) do
        local piece = data.pieces[i]
        local ox, oy, oz = motion.ox, motion.oy, motion.oz
        if not ox then ox, oy, oz = piece.x * data.scale, piece.y * data.scale, piece.z * data.scale end
        local o = math.sqrt(ox * ox + oy * oy + oz * oz)
        local v = math.sqrt(motion.vx * motion.vx + motion.vy * motion.vy + motion.vz * motion.vz)
        extent = math.max(extent, o + v / SPREAD_DRAG + data.scale)
    end
    data.extent = extent
    return extent
end

---Puts piece `i` (not the largest: that is its wreck's body) of a built field into `world`, moving as
---its path had it, `mass` heavy: from now physics moves it, and things push it.
---@param data DebrisFieldComponent
---@param i integer
---@param world PhysicsWorld
---@param mass number
---@param cfg table `Config.game.wreckDebris`
function DebrisFieldSystem:loosen(data, i, world, mass, cfg)
    local chunk, motion = data.chunks[i], data.motions[i]
    local rbc = i > 1 and chunk and not motion.loose and chunk:get(Physics.RigidBody)
    local rb = rbc and rbc:getRigidBody()
    if not rb then return end
    local x, y, z, vx, vy, vz = self:pieceMotion(data, i)
    local tau = pathTime(motion, data:getAge())
    local turn = motion.spin + motion.kick * math.exp(-tau / KICK_S)
    rb:setPos(Position(x, y, z))
    rb:setMass(mass)
    rb:setDrag(cfg.drag[1], cfg.drag[2])
    rb:setRestitution(cfg.restitution)
    world:addRigidBody(rb)
    rb:setVelocity(Vec3f(vx, vy, vz), Vec3f(motion.ax * turn, motion.ay * turn, motion.az * turn))
    motion.loose = world
    self.looseOf[chunk] = motion
end

---Takes piece `i` of a field out of physics. With `keep`, it drifts on from where it is, as fast and
---turning as it is, slowing as the pieces do (a path of its own from now); else it goes back to its path.
---@param data DebrisFieldComponent
---@param i integer
---@param keep boolean
function DebrisFieldSystem:settle(data, i, keep)
    local chunk, motion = data.chunks[i], data.motions[i]
    if not (chunk and motion and motion.loose) then return end
    local rb = chunk:get(Physics.RigidBody):getRigidBody()
    if keep then
        local p, v, w = rb:getPos(), Vec3f(), Vec3f()
        rb:getVelocity(v)
        rb:getVelocityA(w)
        local mx, my, mz = middle(data)
        local wx, wy, wz = middleVelocity(data)
        motion.ox, motion.oy, motion.oz = p.x - mx, p.y - my, p.z - mz
        motion.vx, motion.vy, motion.vz = v.x - wx, v.y - wy, v.z - wz
        motion.t0, motion.r0 = data:getAge(), rb:getRot()
        local wl = math.sqrt(w.x * w.x + w.y * w.y + w.z * w.z)
        if wl > 1e-9 then motion.ax, motion.ay, motion.az = w.x / wl, w.y / wl, w.z / wl end
        motion.spin, motion.kick = wl, 0
        data.extent = nil
    end
    self:unloose(chunk)
end

---Takes a piece's body out of physics (it is let go, or taken down).
---@param chunk Entity
function DebrisFieldSystem:unloose(chunk)
    local motion = self.looseOf[chunk]
    if not motion then return end
    local rbc = Registry:hasEntity(chunk) and chunk:get(Physics.RigidBody)
    if rbc then motion.loose:removeRigidBody(rbc:getRigidBody()) end
    motion.loose, self.looseOf[chunk] = nil, nil
end

---Lets every piece in physics go, each drifting on from where it is (the player's ship is gone, or the
---scene ends).
function DebrisFieldSystem:settleAll()
    for _, field in ipairs(self.fields) do
        local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
        if data then
            for i = 2, #data.chunks do self:settle(data, i, true) end
        end
    end
    for chunk in pairs(self.looseOf) do self:unloose(chunk) end
end

---Where a field's middle is now (world).
---@param data DebrisFieldComponent
---@return number x, number y, number z
function DebrisFieldSystem.middleOf(data)
    return middle(data)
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
    if not data:isBuilt() then
        self:fill(field, data)
        self:place(data)
    end
    local rbc = data.chunks[1] and data.chunks[1]:get(Physics.RigidBody)
    return rbc and rbc:getRigidBody()
end

---Builds the pieces a field is short of (the largest first), as many as the budget lets: taking
---them back from fields farther from the camera when it is full; at least its largest piece.
---@param field Entity
---@param data DebrisFieldComponent
function DebrisFieldSystem:fill(field, data)
    local want = shownCount(data) - #data.chunks
    if want <= 0 then return end
    if self.chunkCount + want > self.maxChunks then self:makeRoom(field, self.chunkCount + want - self.maxChunks) end
    local room = self.maxChunks - self.chunkCount
    if #data.chunks == 0 then room = math.max(1, room) end
    want = math.min(want, room)
    local burntSince = data.brokeAt
    for i = #data.chunks + 1, #data.chunks + want do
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
        -- It takes the place of the hull it is a part of.
        chunk:get(Rendering.Render):appearAtOnce()
        chunk:get(Physics.RigidBody):getRigidBody():setScale(data.scale)
        data.chunks[i] = chunk
        self.chunkCount = self.chunkCount + 1
    end
end

---Frees up to `count` built pieces for a field coming into view: the farthest built fields from the
---camera (farther than it) give up their smaller pieces, down to their largest, the farthest first.
---@param field Entity The field that needs them
---@param count integer
function DebrisFieldSystem:makeRoom(field, count)
    local eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
    if not eye then return end
    local function distance(data)
        local x, y, z = middle(data)
        local dx, dy, dz = x - eye.x, y - eye.y, z - eye.z
        return dx * dx + dy * dy + dz * dz
    end
    local own = distance(field:get(Salvage.DebrisField))
    local farther = {}
    for _, other in ipairs(self.fields) do
        local data = other ~= field and Registry:hasEntity(other) and other:get(Salvage.DebrisField)
        if data and #data.chunks > 1 then
            local d = distance(data)
            if d > own then farther[#farther + 1] = { data = data, d = d } end
        end
    end
    table.sort(farther, function(a, b) return a.d > b.d end)
    for _, entry in ipairs(farther) do
        local chunks = entry.data.chunks
        while #chunks > 1 and count > 0 do
            self:release(table.remove(chunks))
            self.chunkCount, count = self.chunkCount - 1, count - 1
        end
        if count <= 0 then return end
    end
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
    self:unloose(chunk)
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

---Takes a field's pieces down (they wait in the pool); the field stays, its pieces in physics drifting
---on from where they were pushed to.
---@param field Entity
function DebrisFieldSystem:takeDown(field)
    local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
    if not data then return end
    for i = 2, #data.chunks do self:settle(data, i, true) end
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

-- Scratch values `place` fills in for each piece (no allocation per piece and frame).
local scratchPos, scratchRot = Position(0, 0, 0), Quat.Identity()

---Places a field's built pieces where they have drifted to by now.
---@param data DebrisFieldComponent
---@param limit integer|nil Only its first `limit` pieces (nil: all)
function DebrisFieldSystem:place(data, limit)
    local t = data:getAge()
    local mx, my, mz = middle(data)
    -- The pieces' shared path from the break (a piece let go has its own, `settle`).
    local out0 = (1 - math.exp(-SPREAD_DRAG * t)) / SPREAD_DRAG
    local kicked0 = KICK_S * (1 - math.exp(-t / KICK_S))
    local rotation, scale = data.rotation, data.scale
    for i = 1, math.min(limit or #data.chunks, #data.chunks) do
        local chunk = data.chunks[i]
        local motion = data.motions[i]
        -- A piece in physics is where its body is.
        if not motion.loose then
            local tau, out, kicked = t, out0, kicked0
            if motion.t0 then tau, out, kicked = pathTime(motion, t) end
            -- Where the piece was on the hull, turned as the hull was, and its body: worked out once.
            if not motion.ox then
                local piece = data.pieces[i]
                local o = rotation:mulV(Vec3f(piece.x * scale, piece.y * scale, piece.z * scale))
                motion.ox, motion.oy, motion.oz = o.x, o.y, o.z
            end
            local rb = motion.body
            if not rb or motion.bodyOf ~= chunk then
                local rbc = chunk:get(Physics.RigidBody)
                rb = rbc and rbc:getRigidBody()
                motion.body, motion.bodyOf = rb, chunk
            end
            if rb then
                scratchPos.x = mx + motion.ox + motion.vx * out
                scratchPos.y = my + motion.oy + motion.vy * out
                scratchPos.z = mz + motion.oz + motion.vz * out
                rb:setPos(scratchPos)
                -- Its tumble about its axis, then the hull's turn (or its turn when it was let go).
                local half = (motion.spin * tau + motion.kick * kicked) * 0.5
                local sh = math.sin(half)
                scratchRot.x, scratchRot.y, scratchRot.z, scratchRot.w =
                    motion.ax * sh, motion.ay * sh, motion.az * sh, math.cos(half)
                scratchRot:iMul(motion.r0 or rotation)
                rb:setRot(scratchRot)
            end
        end
    end
end

---@param data DebrisFieldComponent
---@param eye Position|nil
---@param dt number The frame's length, seconds
---@return boolean Whether the field is beyond `FAR_M` of the camera, and drifts too slowly to be seen moving in steps
local function far(data, eye, dt)
    if not eye then return false end
    local x, y, z = middle(data)
    local dx, dy, dz = x - eye.x, y - eye.y, z - eye.z
    local distanceSq = dx * dx + dy * dy + dz * dz
    if distanceSq <= farSq then return false end
    local vx, vy, vz = middleVelocity(data)
    local step = FAR_EVERY * dt
    return (vx * vx + vy * vy + vz * vz) * step * step < FAR_STEP * FAR_STEP * distanceSq
end

function DebrisFieldSystem:onPreRender(e)
    if #self.fields == 0 then return end
    self.profiler:start()
    self.frame = self.frame + 1
    local frame = self.frame
    local eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
    -- Now and then, the built fields short of pieces (trimmed for nearer ones) get them back,
    -- nearest first, as the camera moves.
    local dt = e and e:deltaTime() or 0
    self.untilTopUp = self.untilTopUp - dt
    if self.untilTopUp <= 0 then
        self.untilTopUp = self.topUpS
        self:topUp()
    end
    local kept = {}
    for _, field in ipairs(self.fields) do
        local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
        if data and not data.wreckId and data:getAge() > self.unclaimedS then
            self:remove(field)
        elseif data then
            -- Far from the camera, a field moves every `FAR_EVERY`th frame (in turn): its pieces
            -- are small on screen, and drift too slowly for its steps to show. Its largest piece moves every
            -- frame: it is its wreck's body, which presence puts back at the field's middle each step.
            if data:isBuilt() then
                local all = not far(data, eye, dt) or (frame + #kept) % FAR_EVERY == 0
                self:place(data, not all and 1 or nil)
            end
            kept[#kept + 1] = field
        end
    end
    self.fields = kept
    self.profiler:stop()
end

---Gives the built fields short of pieces their pieces back, the nearest to the camera first, while
---the budget lets (each may take them from fields farther out).
function DebrisFieldSystem:topUp()
    local eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
    if not eye then return end
    local short = {}
    for _, field in ipairs(self.fields) do
        local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
        if data and data:isBuilt() and #data.chunks < shownCount(data) then
            local x, y, z = middle(data)
            local dx, dy, dz = x - eye.x, y - eye.y, z - eye.z
            short[#short + 1] = { field = field, data = data, d = dx * dx + dy * dy + dz * dz }
        end
    end
    table.sort(short, function(a, b) return a.d < b.d end)
    for _, entry in ipairs(short) do
        local before = #entry.data.chunks
        self:fill(entry.field, entry.data)
        if #entry.data.chunks > before then self:place(entry.data) end
    end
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
