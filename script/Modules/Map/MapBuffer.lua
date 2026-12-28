-- Writing the map's buffers: the galaxy's per-system and per-link styles, the territory's claims,
-- and the player's system's bodies, footprints and orbits.

local MapBattles = require("Modules.Map.MapBattles")
local MapStyle = require("Modules.Map.MapStyle")

-- Body kinds as the body shader draws them.
local KIND = { star = 0, planet = 1, moon = 2, station = 3, ship = 4, player = 5, gate = 6, field = 8, rocks = 8,
    asteroid = 9, wreck = 10, cargo = 11, battle = 12, sight = 13 }
local ZERO3 = { 0, 0, 0 }
local ORBIT_COLOR = {
    planet = { 0.42, 0.6, 0.9, 0.5 }, moon = { 0.45, 0.55, 0.75, 0.38 }, belt = { 0.85, 0.7, 0.45, 0.4 },
    field = { 0.86, 0.72, 0.5, 0.55 },
}

local function resetSystemStyle(out)
    out.r, out.g, out.b, out.a = 0.6, 0.7, 0.85, 0.8
    out.size, out.haze, out.marker, out.pulse = 1, 0, 0, 0
    out.rr, out.rg, out.rb, out.ra = 0, 0, 0, 0
end

-- The exploration ring round a system (`Atlas`), packed over its marker for the point shader (marker +
-- 16 * code): code 0 is none, else 1 + style * 1001 + the progress in thousandths. Styles: 0 an empty
-- track (unvisited), 1 visited, 2 charted (unvisited, a chart owned), 3 surveyed; 4 to 7 the same,
-- faint. A mode that asks for it (`exploration`) shows every known system's ring at full strength;
-- the others show the visited and charted ones', faint. None with discovery off.
local function explorationCode(i, known, strong)
    local Knowledge = require("Modules.Discovery.Managers.Knowledge")
    if not known or not Knowledge:enabled() then return 0 end
    local Atlas = require("Modules.Discovery.Managers.Atlas")
    local state, charted = Atlas:stateOf(i)
    local style, p
    if state == "unvisited" then
        if charted then style, p = 2, 1
        elseif strong then style, p = 0, 0
        else return 0 end
    elseif state == "surveyed" then
        style, p = 3, 1
    else
        style, p = 1, Atlas:progressOf(i) or 0
    end
    if not strong then style = style + 4 end
    return 1 + style * 1001 + math.floor(Math.Clamp(p, 0, 1) * 1000 + 0.5)
end

local function resetLinkStyle(out)
    out.r, out.g, out.b, out.a = 0.45, 0.58, 0.78, 0.35
    out.width, out.flow, out.dash, out.pulse, out.gradient = 1.2, 0, 0, 0, 0
end

---The point of an orbit nearest to `w` (from the orbit's centre): its angle, and the point from the
---centre. `u` and `v` are the orbit's axes, `radius` their scale.
local function nearestOnOrbit(wx, wy, wz, radius, ux, uy, uz, vx, vy, vz)
    local uu = math.max(ux * ux + uy * uy + uz * uz, 1e-30)
    local vv = math.max(vx * vx + vy * vy + vz * vz, 1e-30)
    local th = math.atan2((wx * vx + wy * vy + wz * vz) / vv, (wx * ux + wy * uy + wz * uz) / uu)
    for _ = 1, 4 do
        local c, s = math.cos(th), math.sin(th)
        local px, py, pz = radius * (c * ux + s * vx), radius * (c * uy + s * vy), radius * (c * uz + s * vz)
        local tx, ty, tz = radius * (c * vx - s * ux), radius * (c * vy - s * uy), radius * (c * vz - s * uz)
        local qx, qy, qz = px - wx, py - wy, pz - wz
        local slope = tx * tx + ty * ty + tz * tz - (qx * px + qy * py + qz * pz)
        if slope <= 0 then break end
        th = th - (qx * tx + qy * ty + qz * tz) / slope
    end
    local c, s = math.cos(th), math.sin(th)
    return th, radius * (c * ux + s * vx), radius * (c * uy + s * vy), radius * (c * uz + s * vz)
end

---A link's style by what the player knows of its gates (`GalaxyRoute.knownGates`), over the mode's:
---one that can be flown stands clear, one without a gate is faint and dashed, a damaged, closed,
---derelict or unfinished gate shows in its state's colour.
local function styleGates(out, state)
    if state == "none" then
        out.a = math.max(out.a * 0.5, 0.1)
        out.width, out.dash, out.flow, out.pulse = math.min(out.width, 1.2), 10, 0, 0
    elseif state == "active" then
        out.a, out.width = math.max(out.a, 0.6), math.max(out.width, 1.4)
    else
        local c = MapStyle.GateStates[state].color
        out.r, out.g, out.b, out.a, out.gradient = c[1], c[2], c[3], 0.75, 0
        out.width, out.flow = math.max(out.width, 1.4), 0
        out.dash = state == "damaged" and 0 or 5
    end
end

---Installs the buffer-writing methods on the map class (after its helpers are exported).
---@param MapView table
return function(MapView)
    local MIN_PX, same, posOf, smoothstep = MapView.MIN_PX, MapView.same, MapView.posOf, MapView.smoothstep

    ---Writes the current mode's styles of the galaxy's systems and links (and the route to the selected
    ---system over them) and uploads them; with `fade`, from the old style over a moment.
    function MapView:writeStyles(fade)
        local d = self.data
        if d.count == 0 then return end
        local mode = self.modes[self.mode]
        local buf, out = self.galaxyBuffer, self.out
        local base = 1.8 + 3.2 * math.sqrt(math.min(1, 150 / d.count))
        self.priority = self.priority or {}
        -- What the filter (a legend entry) and the search keep in front; the rest steps back.
        local match = self:matchSystems()
        self.match = match
        local claims = mode.territory and self:territoryBuffer()
        for i = 1, d.count do
            resetSystemStyle(out)
            if mode.system then mode.system(d, i, out) end
            -- A system the player does not know is a dim star: seen from afar, nothing more.
            local known = d:known(i)
            if not known then
                out.r, out.g, out.b, out.a = 0.55, 0.6, 0.7, 0.4
                out.size, out.haze, out.marker, out.pulse, out.ra = 0.75, 0, 0, 0, 0
            end
            local keep = not match or match[i]
            if not keep then
                out.a, out.haze, out.ra, out.size = out.a * 0.22, out.haze * 0.1, out.ra * 0.25, out.size * 0.85
                out.marker = out.marker == 1 and 0 or out.marker
            end
            if claims then
                out.claims, out.tr, out.tg, out.tb = false, 0, 0, 0
                mode.territory(d, i, out)
                if not known then out.claims = false end
                local f = (i - 1) * 8
                local dim = keep and 1 or 0.3
                claims[f], claims[f + 1], claims[f + 2], claims[f + 3] = d.px[i], d.pz[i], self.claimRadius, out.claims and 1 or 0
                claims[f + 4], claims[f + 5], claims[f + 6], claims[f + 7] = out.tr * dim, out.tg * dim, out.tb * dim, 1
            end
            local f = (i - 1) * 16
            buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = d.px[i], d.py[i], d.pz[i], base
            buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = out.r, out.g, out.b, out.a
            buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = out.rr, out.rg, out.rb, out.ra
            local explored = explorationCode(i, known, mode.exploration == true)
            buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = out.size, out.haze, out.marker + 16 * explored, out.pulse
            self.priority[i] = out.size * out.a + (out.marker == 1 and 1 or 0) + (out.ra > 0 and 0.4 or 0)
        end
        -- The route to the selected system, over the mode's links.
        local onRoute = {}
        local sel = self.selected and self.selected.system
        -- The route the autopilot flies, else the shortest; none where only closed links lead there.
        local path, blocked
        if sel and self.here and sel ~= self.here then
            local GalaxyRoute = require("Modules.Travel.Managers.GalaxyRoute")
            path = GalaxyRoute.journey(d.graph, self.here, sel)
            if not path then
                blocked = GalaxyRoute.plan(d.graph, self.here, sel) ~= nil
                path = not blocked and d:path(self.here, sel) or nil
            end
        end
        self.routeBlocked = blocked
        if path then
            for k = 1, #path - 1 do onRoute[path[k] * 100003 + path[k + 1]] = 1 end
            for k = 1, #path - 1 do onRoute[path[k + 1] * 100003 + path[k]] = -1 end
        end
        self.route = path
        -- What the lines shown say of their gates, for the key.
        local linkStates = {}
        self.linkStates = linkStates
        local knownGates = require("Modules.Travel.Managers.GalaxyRoute").knownGates
        for j, l in ipairs(d.graph.links) do
            resetLinkStyle(out)
            if mode.link then mode.link(d, j, out) end
            -- A link shows once one of its ends is known.
            if not d:linkKnown(j) then
                out.a = 0
            elseif l.kind ~= "stable" then
                local state = knownGates(l.a, l.b)
                if state then styleGates(out, state) end
                linkStates[state or "unknown"] = true
            end
            if match and not match[l.a] and not match[l.b] then out.a = out.a * 0.2 end
            local dir = onRoute[l.a * 100003 + l.b]
            if dir then
                out.r, out.g, out.b, out.a = 0.75, 0.97, 1.0, 1.0
                out.width, out.dash, out.flow, out.pulse, out.gradient = 2.6, 18, 40 * dir, 0, 0
            end
            local f = (self.linkBase + (j - 1) * 4) * 4
            buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = l.a - 1, l.b - 1, dir and 1 or 0, out.gradient
            buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = out.r, out.g, out.b, out.a
            buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = out.width, out.flow, out.dash, out.pulse
            buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = 0, 0, 0, 0
        end
        -- Labels by priority, the most important first.
        local order = self.labelOrder or {}
        for i = 1, d.count do order[i] = i end
        local pri = self.priority
        table.sort(order, function(a, b)
            if pri[a] ~= pri[b] then return pri[a] > pri[b] end
            return a < b
        end)
        self.labelOrder = order
        self.mapRenderer:writeGalaxy(fade)
        self.mapRenderer:drawTerritory(claims ~= nil)
        self.labelsDirty = true
        self.overlay.legendCache = nil
        self.regions = mode.regions and mode.regions(d) or nil
        -- Each region's middle, once: its height above the plane scales with the 2D/3D blend when drawn.
        for _, r in ipairs(self.regions or {}) do
            local n, mx, my, mz = #r.ids, 0, 0, 0
            for _, i in ipairs(r.ids) do mx, my, mz = mx + d.px[i], my + d.py[i], mz + d.pz[i] end
            r.x, r.y, r.z = mx / math.max(n, 1), my / math.max(n, 1), mz / math.max(n, 1)
            r.text = r.label:upper():gsub(".", "%0 "):sub(1, -2)
        end
        self.stylesDirty = false
    end

    ---The claim radius and the territory's buffer, made once (the territory's textures with it).
    function MapView:territoryBuffer()
        if not self.claimBuffer then
            local d = self.data
            self.claimRadius = d.medianLink * 1.4
            self.territoryExtent = d.radius * 1.35
            self.claimBuffer = self.mapRenderer:setTerritory(d.count, self.territoryExtent)
        end
        return self.claimBuffer
    end

    ---The territory volumes' half thickness: as far as the galaxy's systems reach from its plane, or a
    ---slab a little thicker than a link for a flat galaxy.
    function MapView:slabThickness()
        if self.slab then return self.slab end
        local d = self.data
        local reach = 0
        for i = 1, d.count do reach = math.max(reach, math.abs(d.py[i] - (d.planeY or 0))) end
        self.slab = math.max(reach * 1.15, (d.medianLink or 1) * 1.2)
        return self.slab
    end

    ---The current mode's marks in the system this frame (`MapMode` zones and lanes), in a list reused
    ---from frame to frame.
    ---@return table[]
    ---The mode's marks (`MapMode` zones and lanes), made once a body scan or a mode change: a mark at
    ---an entry follows it every frame; one at a Position stays there until the next scan.
    function MapView:modeMarks()
        local marks = self.markList or {}
        self.markList = marks
        local mode = self:systemMode()
        if self.markStamp == self.scanStamp and self.markMode == mode then return marks end
        self.markStamp, self.markMode = self.scanStamp, mode
        for i = #marks, 1, -1 do marks[i] = nil end
        if mode.zones or mode.lanes then
            local add = self.addMark or function(m) marks[#marks + 1] = m end
            self.addMark = add
            if mode.zones then mode.zones(self, add) end
            if mode.lanes then mode.lanes(self, add) end
        end
        return marks
    end

    -- The body's place `writeSystem` is at.
    local bodyPos = Position()

    ---Writes the system's bodies, their footprints on the system's plane, its orbits and the mode's
    ---marks (relative to the eye) into the renderer's system texture: the bodies first (with drop
    ---lines), then the footprints, then the orbits and the marks (both drawn as orbits). Returns the
    ---counts.
    function MapView:writeSystem(alpha)
        local entries, orbits = self.entries, self.orbits
        local marks = self:modeMarks()
        local closeMarks, closeCount = self:closeMarks()
        local closeA = self:closeAlpha()
        local r = self.mapRenderer
        local nBodies, nOrbits = #entries, #orbits + #marks + closeCount
        local feet = 0
        -- Footprints for bodies, stations and the player's ship; other ships have drop lines only.
        for _, e in ipairs(entries) do
            if e.kind ~= "star" and e.kind ~= "ship" then feet = feet + 1 end
        end
        -- The rocks in view (`MapRocks`) after the footprints, and the selected one wherever it is.
        local rocks = self.rocks
        local selectedRock = self.selected and self.selected.entry
        selectedRock = selectedRock and selectedRock.kind == "asteroid" and selectedRock or nil
        local nRocks = (rocks and rocks.count or 0) + (selectedRock and 1 or 0)
        local orbitBase = (nBodies + feet + nRocks) * 4
        local buf = r:systemBuffer(orbitBase + nOrbits * 5)
        local cam = self.camera
        local ex, ey, ez = cam.eye[1], cam.eye[2], cam.eye[3]
        local k = self.sysScale
        -- Over the rendered scene the bodies keep their real heights: the scene cannot flatten.
        local hs = math.max(self.heightScale, self:worldAlpha())
        local mode = self:systemMode()
        local data, out = self.data, self.out
        local worldA = self:worldAlpha()
        local orbitStrength, glyphStrength = self:strengthOf("orbits"), self:strengthOf("glyphs")
        local bodyStrength = self:strengthOf("bodies")
        local key = self.filter.key
        local sel = self.selected and self.selected.entry
        local hov = self.hovered and self.hovered.entry
        local origin = self.originPos
        local cx, cy, cz = self:systemCenter()
        -- How flat the plane looks from the eye: footprints are squashed by it.
        local squash = math.abs(cam.by)
        -- The orbits first: a moon's point fades with its orbit.
        local cpx = cam.h * 0.5 * cam.focal
        for j, o in ipairs(orbits) do
            local pp = o.parent and self:entryPos(o.parent) or origin
            -- An ellipse's centre is off its parent (at the focus) by its `centre`.
            local c0 = o.centre or ZERO3
            local ox = cx + (pp.x - origin.x + c0[1]) * k
            local oy = cy + (pp.y - origin.y + c0[2]) * k * hs
            local oz = cz + (pp.z - origin.z + c0[3]) * k
            local radius = o.radius * k
            local dx, dy, dz = ox - ex, oy - ey, oz - ez
            local depth = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-12)
            local radiusPx = radius * cpx / depth
            local c = ORBIT_COLOR[o.kind] or ORBIT_COLOR.planet
            -- An orbit shows once it is a ring on screen, not a smudge round its parent.
            local a = c[4] * smoothstep(5, 18, radiusPx)
            local width, dash = o.kind == "planet" and 1.3 or 0.9, 0
            if o.kind == "belt" then
                -- A belt or a planet's ring: a soft band, as wide as it is (within reason).
                width = Math.Clamp((o.width or 0) * k * cpx / depth, 2.5, 28)
                -- Up close its single rocks (`MapRocks`) show where it is.
                dash, a = 0, a * 0.45 * (1 - 0.85 * (self.rocksShown and self.rocksShown[o.entity.id] or 0))
                -- A mode's zones (`MapAreas`) fill it: it would dull their colours.
                if mode.areas then a = a * 0.15 end
            elseif o.kind == "field" then
                -- An ore field's extent: a thin dashed ring, shown from a few pixels across.
                width, dash, a = 1.1, 8, c[4] * smoothstep(3, 10, radiusPx) * (mode.areas and 0.15 or 1)
            end
            if o.body and sel and same(sel.entity, o.body.entity) then a, width = math.min(0.75, a * 1.5), width + 0.5 end
            if o.kind == "moon" and o.body then o.body.fade = smoothstep(5, 18, radiusPx) end
            local f = (orbitBase + (j - 1) * 5) * 4
            local ux, uy, uz = o.u[1], o.u[2] * hs, o.u[3]
            local vx, vy, vz = o.v[1], o.v[2] * hs, o.v[3]
            -- Closer to the line than its radius, the strip is built from the orbit's point nearest the
            -- view's focus, worked out here in doubles, with its segments bunched round that point.
            local close, angle = 0, 0
            if depth < 2 * radius then
                local focus = cam.focus
                local th, px, py, pz = nearestOnOrbit(focus[1] - ox, focus[2] - oy, focus[3] - oz, radius,
                    ux, uy, uz, vx, vy, vz)
                local nx, ny, nz = dx + px, dy + py, dz + pz
                local near = math.max(math.sqrt(nx * nx + ny * ny + nz * nz), 1e-30)
                close = Math.Clamp(math.log10(radius / near) / 2, 0, 1)
                if close > 0 then dx, dy, dz, angle = nx, ny, nz, th end
            end
            buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = dx, dy, dz, radius
            buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = ux, uy, uz, width
            buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = vx, vy, vz, dash
            buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = c[1], c[2], c[3], a * orbitStrength
            buf[f + 16], buf[f + 17], buf[f + 18], buf[f + 19] = 0, 0, -2 * close, angle
        end
        local foot = nBodies
        for i, e in ipairs(entries) do
            local p = posOf(e, bodyPos)
            -- Heights above the system's plane scale with the map's 2D/3D blend.
            e.mx, e.my, e.mz = cx + (p.x - origin.x) * k, cy + (p.y - origin.y) * k * hs, cz + (p.z - origin.z) * k
            e.wx, e.wy, e.wz = p.x, p.y, p.z
            local c = e.color
            out.r, out.g, out.b, out.a = c[1], c[2], c[3], 1
            if mode.body then mode.body(data, e, out) end
            if key ~= nil and mode.bodyMatches and not mode.bodyMatches(data, e, key, self) and e.kind ~= "star" then
                out.a = out.a * 0.25
            end
            if e.kind == "moon" and e.fade then out.a = out.a * e.fade end
            if e.kind == "battle" then
                -- In every mode its own colour, fainter as the report of it gets old.
                out.r, out.g, out.b, out.a = c[1], c[2], c[3], MapBattles.strengthOf(e)
            end
            e.shown = out.a
            -- Over the rendered scene the bodies are the scene's; stations, ships and gates keep a glyph,
            -- until the scene shows them larger than a glyph grows (24 pixels, in the body shader); a ship in the close
            -- look until its hull can be made out.
            local glyph = e.kind == "station" or e.kind == "ship" or e.kind == "player" or e.kind == "gate" or e.kind == "field"
                or e.kind == "rocks" or e.kind == "wreck" or e.kind == "cargo" or e.kind == "battle"
                or e.kind == "sight"
            local a = out.a * (glyph and glyphStrength or bodyStrength)
            if closeA > 0 and (e.kind == "ship" or e.kind == "player") then
                -- The close look tells the sides apart; a hostile ship has a mark of its own there (`MapCloseMarks`).
                local side = self.SIDES[(e.own or e.kind == "player") and "own" or e.stance == "hostile" and "hostile" or "other"]
                out.r, out.g, out.b = out.r + (side[1] - out.r) * closeA, out.g + (side[2] - out.g) * closeA,
                    out.b + (side[3] - out.b) * closeA
                if e.stance == "hostile" then a = a * (1 - closeA) end
            end
            if glyph and worldA > 0 then
                local depth = math.max(math.sqrt((e.mx - ex) ^ 2 + (e.my - ey) ^ 2 + (e.mz - ez) ^ 2), 1e-30)
                local px, shipA = e.radius * k * cpx / depth, (e.kind == "ship" or e.kind == "player") and closeA or 0
                e.hullSeen = shipA * smoothstep(8, 16, px)
                a = a * (1 - worldA * smoothstep(24, 60, px)) * (1 - e.hullSeen)
            end
            local f = (i - 1) * 16
            -- A field's, a battle's and a big sight's mark keep their glyph's size.
            local isMark = e.kind == "field" or e.kind == "rocks" or e.kind == "battle" or e.kind == "sight"
            buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = e.mx - ex, e.my - ey, e.mz - ez, isMark and 0 or e.radius * k
            buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = out.r, out.g, out.b, a
            local highlight = (sel and same(sel.entity, e.entity)) and 1 or ((hov and same(hov.entity, e.entity)) and 0.6 or 0)
            buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = KIND[e.look or e.kind], MIN_PX[e.kind], math.abs(e.entity.id or i) % 97 / 97, highlight
            -- Light from the system's star.
            local lx, ly, lz = origin.x - p.x, origin.y - p.y, origin.z - p.z
            local ll = math.sqrt(lx * lx + ly * ly + lz * lz)
            if ll > 0 then lx, ly, lz = lx / ll, ly / ll, lz / ll else lx, ly, lz = 0, 1, 0 end
            buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = lx, ly, lz, 0
            -- Its footprint on the plane, where its drop line lands.
            if e.kind ~= "star" and e.kind ~= "ship" then
                local g = foot * 16
                buf[g], buf[g + 1], buf[g + 2], buf[g + 3] = e.mx - ex, cy - ey, e.mz - ez, 0
                buf[g + 4], buf[g + 5], buf[g + 6], buf[g + 7] = out.r, out.g, out.b, out.a * 0.7 * hs * (1 - closeA)
                buf[g + 8], buf[g + 9], buf[g + 10], buf[g + 11] = 7, (MIN_PX[e.kind] or 3) * 1.1, 0, 0
                buf[g + 12], buf[g + 13], buf[g + 14], buf[g + 15] = 0, 1, 0, squash
                foot = foot + 1
            end
        end
        if nRocks > 0 then
            self:writeRocks(buf, (nBodies + feet) * 16, selectedRock, (key ~= nil and 0.35 or 1) * glyphStrength, worldA)
        end
        -- The mode's marks: rings on the system's plane round a body or a point, and straight lanes
        -- between two (`MapMode` zones and lanes), after the orbits.
        local function mapPoint(at)
            -- An entry (a table) where it was drawn this frame, else where its body is; else a Position.
            local p = at
            if type(at) == "table" then
                if at.mx then return at.mx, at.my, at.mz end
                p = posOf(at)
            end
            return cx + (p.x - origin.x) * k, cy + (p.y - origin.y) * k * hs, cz + (p.z - origin.z) * k
        end
        local markStrength = math.max(orbitStrength, glyphStrength)
        for m = 1, #marks + closeCount do
            local mark = marks[m] or closeMarks[m - #marks]
            local f = (orbitBase + (#orbits + m - 1) * 5) * 4
            local c = mark.color
            local a = (c[4] or 1) * (mark.fade or markStrength)
            if mark.farOnly then a = a * (1 - closeA) end
            if mark.reach and closeA > 0 and not self:closeReach(mark.at) then a = a * (1 - closeA) end
            if mark.roundGlyph then a = a * (1 - closeA * (mark.at.hullSeen or 0)) end
            if key ~= nil and mark.key ~= nil and mark.key ~= key then a = a * 0.2 end
            if mark.from then
                local ax, ay, az = mapPoint(mark.from)
                local bx, by, bz = mapPoint(mark.to)
                local lx, ly, lz = bx - ax, by - ay, bz - az
                local len = math.max(math.sqrt(lx * lx + ly * ly + lz * lz), 1e-30)
                buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = (ax + bx) * 0.5 - ex, (ay + by) * 0.5 - ey, (az + bz) * 0.5 - ez, len * 0.5
                buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = lx / len, ly / len, lz / len, mark.width or 1.4
                buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = 0, 0, 0, mark.dash or 0
            else
                local x, y, z = mapPoint(mark.at)
                -- A ring of `px` pixels keeps its size on screen; else it is `radius` game units.
                -- `minPx`: a ring in game units, never smaller on screen than that (a range seen from afar).
                local radius = mark.radius and mark.radius * k or 0
                if mark.px or mark.minPx then
                    local perPx = math.sqrt((x - ex) ^ 2 + (y - ey) ^ 2 + (z - ez) ^ 2) / cpx
                    radius = mark.px and mark.px * perPx or math.max(radius, mark.minPx * perPx)
                end
                buf[f], buf[f + 1], buf[f + 2], buf[f + 3] = x - ex, y - ey, z - ez, radius
                buf[f + 4], buf[f + 5], buf[f + 6], buf[f + 7] = 1, 0, 0, mark.width or 1.2
                buf[f + 8], buf[f + 9], buf[f + 10], buf[f + 11] = 0, 0, 1, mark.dash or 0
            end
            buf[f + 12], buf[f + 13], buf[f + 14], buf[f + 15] = c[1], c[2], c[3], a
            buf[f + 16], buf[f + 17], buf[f + 18], buf[f + 19] = mark.flow or 0, mark.pulse or 0, mark.from and 1 or 0, 0
        end
        r:writeSystem(orbitBase + nOrbits * 5)
        return nBodies + feet + nRocks, nOrbits, orbitBase, nBodies
    end

    ---The smallest mark of a rock, pixels in radius: far off, a larger rock still has the larger one (from
    ---500 m in radius to 16 km, twice as large).
    ---@param radius number Game units
    ---@return number
    function MapView.rockMinPx(radius)
        return MIN_PX.asteroid * MapStyle.scale * (1 + math.max(0, math.min(1, math.log(radius * 20) / 3.47)))
    end

    ---Writes the rocks in view (`findRocks`) and the selected one into the system's buffer from `at` on,
    ---and those large enough on screen into the renderer's meshes.
    ---@param buf ffi.cdata*
    ---@param at integer
    ---@param selected table|nil The selected rock's entry
    ---@param strength number
    ---@param worldA number How much of the rendered scene shows
    function MapView:writeRocks(buf, at, selected, strength, worldA)
        local rocks, c, k = self.rocks, MapView.NATURAL.asteroid, self.sysScale
        local function write(field, index, x, y, z, radius, px, alpha, highlight, lx, ly, lz)
            -- Over the rendered scene a rock's mark gives way to the rock, as a ship's does.
            if worldA > 0 then alpha = alpha * (1 - worldA * smoothstep(24, 60, px)) end
            -- Large, it is its mesh (`addRockMesh`), and its mark goes.
            alpha = alpha * (1 - self:addRockMesh(field, index, x, y, z, radius, px, alpha, lx, ly, lz, highlight == 1))
            buf[at], buf[at + 1], buf[at + 2], buf[at + 3] = x, y, z, radius
            buf[at + 4], buf[at + 5], buf[at + 6], buf[at + 7] = c[1], c[2], c[3], alpha
            buf[at + 8], buf[at + 9], buf[at + 10], buf[at + 11] = KIND.asteroid, MapView.rockMinPx(radius / k), index % 97 / 97, highlight
            buf[at + 12], buf[at + 13], buf[at + 14], buf[at + 15] = lx, ly, lz, 0
            at = at + 16
        end
        local hov = self.hovered and self.hovered.entry
        hov = hov and hov.kind == "asteroid" and hov or nil
        for i = 1, 2 do
            -- Where the labels, the reticles and the panel read them.
            local e = i == 1 and selected or hov
            if e then
                local p = posOf(e)
                e.mx, e.my, e.mz = self:toMap(p)
                e.wx, e.wy, e.wz = p.x, p.y, p.z
            end
        end
        -- The selected one first: of the rocks drawn as meshes there are only so many.
        if selected then
            local cam, o = self.camera, self.originPos
            local eye = cam.eye
            local x, y, z = selected.mx - eye[1], selected.my - eye[2], selected.mz - eye[3]
            local depth = math.max(math.sqrt(x * x + y * y + z * z), 1e-30)
            local radius = selected.radius * k
            local lx, ly, lz = o.x - selected.wx, o.y - selected.wy, o.z - selected.wz
            local ll = math.max(math.sqrt(lx * lx + ly * ly + lz * lz), 1e-30)
            write(selected.field, selected.index, x, y, z, radius, cam:pixels(radius, depth), 1.2 * strength, 1, lx / ll, ly / ll, lz / ll)
        end
        for i = 1, rocks and rocks.count or 0 do
            local over = hov and rocks.index[i] == hov.index and same(rocks.field[i], hov.field)
            write(rocks.field[i], rocks.index[i], rocks.x[i], rocks.y[i], rocks.z[i], rocks.radius[i], rocks.px[i],
                rocks.alpha[i] * strength, over and 0.6 or 0, rocks.lx[i], rocks.ly[i], rocks.lz[i])
        end
    end
end
