-- The single rocks of belts and rings on the map (doc/script/map.md, "Asteroids, assets and layers"):
-- they fade in as the view closes in on a field, the large ones first, and can be hovered, selected,
-- followed and flown to.
--
-- They are drawn and picked from the field's data (`AsteroidBeltDataComponent`); a rock is an entity only
-- near the player's ship (`AsteroidFieldSystem`), which the map neither needs nor changes. Each frame looks
-- at no more than `MapView.ROCKS_LOOKED` rocks, whatever a field holds: of the field's angular buckets only
-- those in view, and in each the largest first.

local Registry = require("Core.ECS.Registry")
local CoreComponents = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidSpinSystem = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local AutoPilotPlaces = require("Modules.Constructs.Managers.AutoPilotPlaces")
local PhysicsComponents = require("Modules.Physics.Components")
local MapStyle = require("Modules.Map.MapStyle")

-- The most rocks looked at in a frame (and so the most drawn).
local LOOKED = 1600
-- Rocks are looked for within this many of the camera's distances from the focus, fading out over the last
-- part of it.
local REACH, REACH_FADE = 1.5, 0.7
-- They show once the view spans this much of the field's circle (radians either side): none, then all.
local ARC_NONE, ARC_ALL = 0.7, 0.35
-- Of the rocks looked at in a bucket, the smallest part fades in as the view closes in.
local RANK_FADE = 0.3
-- Buckets put in order of size in a frame, at most: a new part of a field comes in over a few frames.
local SORTS_PER_FRAME = 4
-- Below this height scale the map is flat, seen from above.
local FLAT = 0.5
-- A rock turns from a mark into its mesh as its radius grows from the first to the second of these
-- (pixels, times the map's scale), and at most so many rocks are meshes in a frame.
local MESH_FROM, MESH_FULL, MESHES = 7, 12, 32
-- Entries' stand-in ids: whole numbers below every ore field's (-1, -2, ...).
local FIELD_IDS, ROCKS_PER_FIELD = 1000, 1000000

return function(MapView)
    local smoothstep, same = MapView.smoothstep, MapView.same
    MapView.ROCKS_LOOKED = LOOKED

    -- The rocks of each field's buckets, largest first, by the field's angular index (made again when a
    -- rock is cleared): lists of indices, filled in as the buckets come into view.
    ---@type table<AsteroidAngularIndex, table<integer, integer[]>>
    local bySize = setmetatable({}, { __mode = "k" })
    local sorting = nil
    local function largerFirst(a, b)
        local x, y = sorting[a].scale, sorting[b].scale
        if x ~= y then return x > y end
        return a < b
    end

    ---The planet, moon or star a field goes round, or nil.
    ---@param field Entity
    ---@return Entity|nil
    function MapView.bodyAbove(field)
        local entity = field
        for _ = 1, 4 do
            local parent = entity:get(CoreComponents.Parent)
            entity = parent and parent:getParent()
            if not entity then return nil end
            if entity:get(CelestialComponents.Planet) or entity:get(CelestialComponents.Moon)
                or entity:get(CelestialComponents.Star) then
                return entity
            end
        end
        return nil
    end

    ---Keeps the fields whose bands the map shows (call after a scan).
    ---@param orbits table[]
    function MapView:refreshRockFields(orbits)
        local fields = {}
        for _, o in ipairs(orbits) do
            if o.kind == "belt" then fields[#fields + 1] = o.entity end
        end
        self.rockFields = fields
        self.rockFieldIds = self.rockFieldIds or {}
        -- How much of each field's single rocks shows, by the field's id: its band gives way to them.
        self.rocksShown = self.rocksShown or {}
    end

    -- A number of a field's own for its rocks' stand-in ids, the same all the while the map lives.
    local function fieldNumber(self, field)
        local ids = self.rockFieldIds
        local n = ids[field.id]
        if not n then
            n = (ids.count or 0) + 1
            ids.count, ids[field.id] = n, n
        end
        return n
    end

    ---The entry of a rock: it stays the same thing whether the rock is an entity or not.
    ---@param field Entity
    ---@param index integer
    ---@return table|nil entry Nil when the field has no such rock
    function MapView:rockEntry(field, index)
        local rock = AsteroidFieldSystem.rockOf(field, index)
        if not rock then return nil end
        return {
            kind = "asteroid", label = AsteroidFieldSystem.rockName(index), radius = rock.scale,
            color = MapView.NATURAL.asteroid, field = field, index = index,
            entity = { id = -(FIELD_IDS + fieldNumber(self, field) * ROCKS_PER_FIELD + index) },
            where = function() return AsteroidFieldSystem.rockPosition(field, index) end,
        }
    end

    ---The entry of a point that goes along with a field, for the view to hold on to.
    ---@param field Entity
    ---@param x number World
    ---@param y number
    ---@param z number
    ---@return table entry
    function MapView:fieldPoint(field, x, y, z)
        local ox, oy, oz = AsteroidFieldSystem.originOf(field)
        x, y, z = x - ox, y - oy, z - oz
        return {
            kind = "point", label = "", radius = 0, field = field, color = MapView.NATURAL.asteroid,
            entity = { id = -(FIELD_IDS + fieldNumber(self, field) * ROCKS_PER_FIELD) },
            where = function()
                if not Registry:hasEntity(field) then return nil end
                local fx, fy, fz = AsteroidFieldSystem.originOf(field)
                return Position(fx + x, fy + y, fz + z)
            end,
        }
    end

    ---Lets go of rocks, and points of a field, that are gone (call each frame, before anything reads where
    ---they are).
    function MapView:dropLostRocks()
        local function lost(e)
            return e ~= nil and e.where ~= nil and e.where() == nil
        end
        local s, h, a = self.selected, self.hovered, self.camera.anchor
        if s and lost(s.entry) then
            self.selected, self.labelsDirty = nil, true
        end
        if h and lost(h.entry) then self.hovered = nil end
        if lost(self.follow) then self:letGo() end
        if a and lost(a.entry) then self.camera.anchor = nil end
    end

    -- The rocks found this frame: arrays kept from frame to frame, `count` of them in use. Places are
    -- relative to the eye, in the map's frame; `sx`, `sy` and `px` are on the screen.
    local function newFound()
        return { count = 0, looked = 0, field = {}, index = {}, x = {}, y = {}, z = {}, radius = {}, alpha = {},
            sx = {}, sy = {}, px = {}, lx = {}, ly = {}, lz = {} }
    end

    ---Finds the rocks in view, into `self.rocks` (call each frame, after the camera has moved).
    ---@param alpha number How much the system shows
    function MapView:findRocks(alpha)
        local found = self.rocks or newFound()
        self.rocks = found
        found.count, found.looked = 0, 0
        for id in pairs(self.rocksShown) do self.rocksShown[id] = 0 end
        if alpha <= 0.4 or not self.rockFields then return end
        local budget, sorts = LOOKED, SORTS_PER_FRAME
        for _, field in ipairs(self.rockFields) do
            if budget <= 0 then break end
            local looked, sorted, shown = self:findRocksOf(field, found, budget, sorts)
            budget, sorts = budget - looked, sorts - sorted
            self.rocksShown[field.id] = shown
        end
        found.looked = LOOKED - budget
    end

    ---Finds a field's rocks in view.
    ---@param field Entity
    ---@param found table
    ---@param budget integer The most to look at
    ---@param sorts integer The most buckets to put in order
    ---@return integer looked, integer sorted, number shown How much of its rocks shows (0..1)
    function MapView:findRocksOf(field, found, budget, sorts)
        local data = Registry:hasEntity(field) and field:get(CelestialComponents.AsteroidBeltData)
        if not data or data:getCount() == 0 then return 0, 0, 0 end
        local rocks, index = data:getAsteroidData(), data:angularIndex()
        local cam, k, o = self.camera, self.sysScale, self.originPos
        local cx, cy, cz = self:systemCenter()
        local hs = math.max(self.heightScale, self:worldAlpha())
        local ox, oy, oz = AsteroidFieldSystem.originOf(field)

        -- The focus in the field's own frame: its angle round the axis, how far from it, how high off the
        -- plane. Seen flat from above, the focus is taken to be on the field's plane.
        local f, reach = cam.focus, cam.dist * REACH / k
        local x, z = (f[1] - cx) / k + o.x - ox, (f[3] - cz) / k + o.z - oz
        local v, h
        if hs > FLAT then
            local y = (f[2] - cy) / (k * hs) + o.y - oy
            v, h = -y * index.sin + z * index.cos, y * index.cos + z * index.sin
        else
            v, h = z / math.max(math.abs(index.cos), 0.2) * (index.cos < 0 and -1 or 1), 0
        end
        local rho = math.sqrt(x * x + v * v)
        if rho <= reach or rho - reach > index.maxR or rho + reach < index.minR
            or math.abs(h) - reach > index.maxH then
            return 0, 0, 0
        end
        local arc = math.asin(reach / rho)
        local shown = 1 - smoothstep(ARC_ALL, ARC_NONE, arc)
        if shown <= 0 then return 0, 0, 0 end

        -- As many of each bucket's largest as the budget lets every bucket in view have.
        local width = 2 * math.pi / index.count
        local first = math.floor((math.atan2(v, x) - arc + math.pi) / width)
        local last = math.floor((math.atan2(v, x) + arc + math.pi) / width)
        local buckets = math.min(last - first + 1, index.count)
        -- (`arc` gives their count smoothly, never fewer than there are, so the last ones fade in.)
        local quota = budget / (2 * arc / width + 2)
        local top = math.floor(quota)
        local lists = bySize[index]
        if not lists then
            lists = {}
            bySize[index] = lists
        end

        -- Where a rock of the field is relative to the eye: base + its offset.
        local ex, ey, ez = cam.eye[1], cam.eye[2], cam.eye[3]
        local bx, by, bz = cx + (ox - o.x) * k - ex, cy + (oy - o.y) * k * hs - ey, cz + (oz - o.z) * k - ez
        local ky = k * hs
        local fx, fy, fz = f[1] - ex, f[2] - ey, f[3] - ez
        local far = cam.dist * REACH
        local far2 = far * far
        local cbx, cby, cbz, crx, cry, crz, cux, cuy, cuz = cam.bx, cam.by, cam.bz, cam.rx, cam.ry, cam.rz, cam.ux, cam.uy, cam.uz
        local halfW, halfH = cam.w * 0.5, cam.h * 0.5
        local focal, near = cam.focal * halfH, cam.dist * 1e-3
        -- The star's light, much the same for all the rocks in view.
        local lx, ly, lz = cx - f[1], cy - f[2], cz - f[3]
        local ll = math.max(math.sqrt(lx * lx + ly * ly + lz * lz), 1e-30)
        lx, ly, lz = lx / ll, ly / ll, lz / ll
        local sel = self.selected and self.selected.entry
        local skip = sel and sel.index and same(sel.field, field) and sel.index or nil

        local n, looked, sorted = found.count, 0, 0
        for b = first, first + buckets - 1 do
            local at = b % index.count + 1
            local list = lists[at]
            if not list and sorted < sorts then
                list = {}
                for i, r in ipairs(index.buckets[at]) do list[i] = r end
                sorting = rocks
                table.sort(list, largerFirst)
                sorting = nil
                lists[at], sorted = list, sorted + 1
            end
            local count = list and math.min(top, #list) or 0
            looked = looked + count
            for j = 1, count do
                local i = list[j]
                local a = rocks[i]
                local rx, ry, rz = bx + a.px * k, by + a.py * ky, bz + a.pz * k
                local dx, dy, dz = rx - fx, ry - fy, rz - fz
                local d2 = dx * dx + dy * dy + dz * dz
                local depth = -(rx * cbx + ry * cby + rz * cbz)
                if d2 < far2 and depth > near and i ~= skip then
                    local s = focal / depth
                    local px = a.scale * k * s
                    local sx = halfW + (rx * crx + ry * cry + rz * crz) * s
                    local sy = halfH - (rx * cux + ry * cuy + rz * cuz) * s
                    if sx > -px and sx < cam.w + px and sy > -px and sy < cam.h + px then
                        n = n + 1
                        found.field[n], found.index[n] = field, i
                        found.x[n], found.y[n], found.z[n], found.radius[n] = rx, ry, rz, a.scale * k
                        found.sx[n], found.sy[n], found.px[n] = sx, sy, px
                        found.lx[n], found.ly[n], found.lz[n] = lx, ly, lz
                        found.alpha[n] = shown * math.min(1, (quota - j + 1) / (quota * RANK_FADE))
                            * (1 - smoothstep(REACH_FADE, 1, math.sqrt(d2) / far))
                    end
                end
            end
        end
        found.count = n
        return looked, sorted, shown
    end

    -- The meshes and the turning of the rocks seen up close, by their field's data and their index.
    local shapes = setmetatable({}, { __mode = "k" })
    local function shapeOf(field, index)
        local data = field:get(CelestialComponents.AsteroidBeltData)
        local ofField = shapes[data]
        if not ofField then
            ofField = {}
            shapes[data] = ofField
        end
        local shape = ofField[index]
        if shape == nil then
            local lods, spin = AsteroidFieldSystem.rockShape(field, index)
            shape = lods and { lods = lods, spin = spin } or false
            ofField[index] = shape
        end
        return shape
    end

    ---Adds a rock to the frame's meshes when it is large enough on screen to show its shape: the mesh the
    ---game draws for it, turned as it is there (a rock that is an entity now, as that one is, and as large).
    ---@param field Entity
    ---@param index integer
    ---@param x number Relative to the eye, in the map's frame
    ---@param y number
    ---@param z number
    ---@param radius number In the map's frame
    ---@param px number On screen
    ---@param alpha number
    ---@param lx number The way to the star
    ---@param ly number
    ---@param lz number
    ---@param finest boolean|nil It may take the finest mesh (the selected rock)
    ---@return number share How much of it the mesh shows (0: none); the rest is its mark's
    function MapView:addRockMesh(field, index, x, y, z, radius, px, alpha, lx, ly, lz, finest)
        local k = MapStyle.scale
        local share = smoothstep(MESH_FROM * k, MESH_FULL * k, px)
        local r = self.mapRenderer
        if share <= 0 or alpha <= 0 or r.rocks.count >= MESHES then return 0 end
        local shape = shapeOf(field, index)
        if not shape then return 0 end
        local rock = AsteroidFieldSystem:rockEntity(field, index)
        local body = rock and rock:get(PhysicsComponents.RigidBody)
        body = body and body:getRigidBody()
        local rot = body and body:getRot() or shape.spin:rotationAt(AsteroidSpinSystem.clock())
        if body then radius = body:getScale() * self.sysScale end
        -- As fine as the game's own rocks of that size on screen (measured at 720 lines).
        local cells = 2 * px * 720 / self.camera.h / (Config.gen.asteroids.lodPixelsPerCell or 1.5)
        local lod = AsteroidMeshPool.lodFor(cells, #shape.lods)
        if not finest then lod = math.max(lod, 2) end
        r:addRock(shape.lods[lod], Matrix.FromPosRotScale(Vec3f(x, y, z), rot, radius), MapView.NATURAL.asteroid,
            alpha * share, px, lx, ly, lz)
        return share
    end

    ---The rock under a pixel, of those drawn, nearer to it than `bestD` (squared pixels).
    ---@param mx number
    ---@param my number
    ---@param bestD number
    ---@return table|nil entry, number bestD
    function MapView:pickRock(mx, my, bestD)
        local found, best = self.rocks, nil
        for i = 1, found and found.count or 0 do
            if found.alpha[i] > 0.3 then
                -- From its edge, once it is larger than a dot.
                local d = math.sqrt((found.sx[i] - mx) ^ 2 + (found.sy[i] - my) ^ 2) - math.min(found.px[i], 200) * 0.8
                local dd = d > 0 and d * d or d
                if dd < bestD then best, bestD = i, dd end
            end
        end
        if not best then return nil, bestD end
        local field, index = found.field[best], found.index[best]
        local last = self.lastRock
        if not (last and last.index == index and same(last.field, field)) then
            last = self:rockEntry(field, index)
            self.lastRock = last
        end
        return last, bestD
    end

    ---The point of a belt's or ring's band under a pixel, the nearest to the eye: what the wheel closes on
    ---there, going along with the field.
    ---@param px number
    ---@param py number
    ---@return table|nil entry
    function MapView:bandUnder(px, py)
        if not self.rockFields or (self.bodyAlpha or 0) < 0.5 then return nil end
        local cam, k, o = self.camera, self.sysScale, self.originPos
        local cx, cy, cz = self:systemCenter()
        local hs = math.max(self.heightScale, self:worldAlpha(), 1e-3)
        local dx, dy, dz = cam:ray(px, py)
        dy = dy / hs
        -- The eye in the world, the ray's steps in world units a unit of depth.
        local ex, ey, ez = (cam.eye[1] - cx) / k + o.x, (cam.eye[2] - cy) / (k * hs) + o.y, (cam.eye[3] - cz) / k + o.z
        local best, bestT
        for _, field in ipairs(self.rockFields) do
            local data = Registry:hasEntity(field) and field:get(CelestialComponents.AsteroidBeltData)
            if data then
                local ox, oy, oz = AsteroidFieldSystem.originOf(field)
                local h, _, nx, ny, nz = AsteroidFieldSystem.bandFrame(data, ex - ox, ey - oy, ez - oz)
                local down = dx * nx + dy * ny + dz * nz
                local t = math.abs(down) > 1e-6 and -h / down or -1
                if t > 0 and (not bestT or t < bestT) then
                    local x, y, z = ex + dx * t, ey + dy * t, ez + dz * t
                    local _, r = AsteroidFieldSystem.bandFrame(data, x - ox, y - oy, z - oz)
                    if math.abs(r - data:getOrbitRadius()) <= data:getWidth() * 0.5 then
                        best, bestT = self:fieldPoint(field, x, y, z), t
                    end
                end
            end
        end
        return best
    end

    ---What the autopilot flies to beside for the selection: a rock or a wreck, or nil.
    ---@return AutoPilotPlace|nil
    function MapView:pilotPlace()
        local e = self.selected and self.selected.entry
        if e and e.kind == "asteroid" then return AutoPilotPlaces.rock(e.field, e.index) end
        if e and e.kind == "wreck" and Registry:hasEntity(e.entity) then return AutoPilotPlaces.wreck(e.entity) end
        return nil
    end

    ---What a selected rock's panel tells: its field, its size, and what the player knows of its ore.
    ---@param e table
    ---@return { [1]: string, [2]: string }[]
    function MapView:rockLines(e)
        local Items = require("Shared.Registries.Items")
        local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
        local lines = {}
        local body = MapView.bodyAbove(e.field)
        for _, other in ipairs(self.entries) do
            if body and same(other.entity, body) then lines[1] = { "Ring of", other.label } end
        end
        lines[#lines + 1] = { "Radius", ScaleConfig:formatDistance(e.radius) }
        local RockKnowledge = require("Modules.Economy.Managers.RockKnowledge")
        local entity = AsteroidFieldSystem:rockEntity(e.field, e.index)
        local known = entity and require("Modules.Player.Managers.PlayerProspecting"):known(entity)
            or RockKnowledge:recordOf(RockKnowledge.Player, RockKnowledge.fieldRockKey(e.field, e.index))
        if known then
            local ore = Items:displayName(known.itemId)
            lines[#lines + 1] = { "Ore", known.units and string.format("%s · %d units", ore, known.units)
                or "likely " .. ore }
        end
        return lines
    end
end
