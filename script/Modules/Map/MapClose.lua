local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Constructs = require("Modules.Constructs.Components")
local Factions = require("Modules.Factions.Components")
local Economy = require("Modules.Economy.Components")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local PlayerFleet = require("Modules.Player.Managers.PlayerFleet")
local CommandMarks = require("Modules.Map.Command.CommandMarks")
local Presence = require("Modules.Presence")

-- The close look of Command's tactical camera (doc/script/map.md, "The close look"): near the player's ships the
-- scene itself shows, with what a fight needs to be read over it. It opens on the ships picked, or on the player's
-- ship, and gives way to the hologram of the whole system as the view zooms out.
--
-- What is drawn in the scene's space is made here each frame and written with the map's marks (`MapBuffer`): rings
-- of distance on the active plane round the lead ship, each ship's line down to that plane, and lines from ships to
-- where they go (green) or what they attack (red). What is drawn on the screen is `MapCloseMarks`.

local function km(x) return ScaleConfig:toGameUnits(x * 1e3, "starSystem") end

-- The camera's distance up to which the scene shows in full, and from which on the hologram alone does.
local FULL, NONE = km(120), km(400)
-- How fast the look comes in or goes, a second.
local CHANGE = 3
-- What the look opens on: the ships picked with the lead and the hostile ones, those within `GATHER` of it, from between
-- `OPEN_NEAR` and `OPEN_FAR` of the lead's radii, where its hull is still a hull; tilted down by `OPEN_PITCH`. The tilt
-- can be changed between the last two.
local GATHER, OPEN_NEAR, OPEN_FAR = km(5), 10, 60
-- It opens on the lit side: turned this far from the system's light (radians), so that the hull has some shade.
local LIT_TURN = 0.35
local OPEN_PITCH, MIN_PITCH, MAX_PITCH = 0.5, -1.2, 1.4
-- Seconds between looks at what a ship in view flies to or attacks.
local GOAL_SECONDS = 0.5
-- The marks reach this many of the camera's distances from its focus, and this far at least: a fight's ships shoot
-- from tens of kilometres.
local REACH, REACH_LEAST = 6, km(60)
-- Pixels a ship must be over or under the plane for its height line to show, and how many of the camera's distances a
-- line to a goal reaches at most.
local HEIGHT_PX, LINE_REACH = 6, 3000
-- Ships in view from which on their height lines grow fainter.
local CROWD = 12
-- The ships of no side in view that are marked, at most: the player's and hostile ones always are.
local MAX_OTHERS = 160
local SPOKES = 12
local RING_STEPS = { 1, 2, 5 }
-- A job's stages that fly to its source.
local TO_SOURCE = { buy = true, mine = true, salvage = true }

local RING = { 1.0, 0.72, 0.28, 0.42 }
local SPOKE = { 1.0, 0.72, 0.28, 0.11 }
local MOVE = { 0.31, 0.84, 0.72, 0.85 }
local ATTACK = { 1.0, 0.36, 0.38, 0.85 }
---@type table<string, number[]> A ship's colour by whose side it is on
local SIDES = { own = CommandMarks.ACCENT, hostile = CommandMarks.HOSTILE, other = CommandMarks.OTHER }

-- How strong the hologram's pieces are over the close scene (the map's `VIEWS`, by the same names).
local LOOK = { backdrop = 0, grid = 0, bodies = 0, glyphs = 1, orbits = 0.12 }

return function(MapView)
    local VIEWS, posOf, smoothstep = MapView.VIEWS, MapView.posOf, MapView.smoothstep
    MapView.SIDES = SIDES

    ---What the close look keeps from frame to frame.
    ---@return table
    local function stateOf(self)
        local c = self.close_
        if not c then
            c = { alpha = 0, pitch = OPEN_PITCH, marks = {}, count = 0, ships = {}, shipCount = 0, rings = {}, ringCount = 0,
                ids = {}, spokes = {}, centre = Position(0, 0, 0) }
            for i = 1, SPOKES do c.spokes[i] = { from = Position(0, 0, 0), to = Position(0, 0, 0) } end
            self.close_ = c
        end
        return c
    end

    -- How much of it shows --------------------------------------------------------------------

    ---How much of the close look shows (0..1).
    ---@return number
    function MapView:closeAlpha()
        local c = self.close_
        return c and self.isOpen and not self.away and c.alpha or 0
    end

    ---Whether the close look can show: Command's tactical camera, in the player's system.
    ---@return boolean
    function MapView:closeAllowed()
        return self.cameraMode == "tactical" and self.modeSet == "command" and not self.away
            and (self.sysAlpha or 0) > 0.5 and self.sysScale ~= nil
    end

    ---How strong a piece of the hologram (a key of `VIEWS`: "grid", "bodies", "glyphs", "orbits", "backdrop") is in the
    ---view shown, over as much of the scene as shows.
    ---@param piece string
    ---@return number
    function MapView:strengthOf(piece)
        local s = 1 + (VIEWS[self.view][piece] - 1) * self:viewAlpha()
        return s + (LOOK[piece] - s) * self:closeAlpha()
    end

    ---Eases the look in and out with the camera's distance (call each frame once the camera has moved).
    ---@param dt number
    function MapView:updateClose(dt)
        local c = stateOf(self)
        local target = 0
        if self:closeAllowed() then
            local d = self.camera.dist / self.sysScale
            target = 1 - smoothstep(math.log(FULL), math.log(NONE), math.log(math.max(d, 1e-30)))
        end
        c.alpha = c.alpha + Math.Clamp(target - c.alpha, -dt * CHANGE, dt * CHANGE)
        -- Come to where it opens, the ships there are brought into the scene at once.
        if c.arriving and not self.camera:flying() then
            c.arriving = nil
            if target > 0 then Presence.DormantShips:lookAgain() end
        end
    end

    -- Its camera --------------------------------------------------------------------------------

    ---The entries by their entity's id, made once a scan.
    ---@return table<integer, table>
    local function entriesById(self)
        local c = stateOf(self)
        if c.stamp ~= self.scanStamp then
            c.stamp = self.scanStamp
            for id in pairs(c.ids) do c.ids[id] = nil end
            for _, e in ipairs(self.entries) do
                if e.entity and e.entity.id then c.ids[e.entity.id] = e end
            end
        end
        return c.ids
    end

    ---The ship the look is round: the player's ship or asset the view went along with last, else the player's ship.
    ---@return table|nil entry
    function MapView:closeLead()
        local c, f = stateOf(self), self.follow
        if f and f.entity and (f.own or f.kind == "player") then c.leadId = f.entity.id end
        return c.leadId and entriesById(self)[c.leadId] or self:playerEntry()
    end

    ---The ship the look opens on: of the ships picked the selected one, else the largest; else the player's ship.
    ---@return table|nil entry
    local function openingLead(self)
        local best = nil
        local sel = self.selected and self.selected.entry
        for _, ship in ipairs(PlayerFleet:selected()) do
            local e = entriesById(self)[ship.id]
            if e then
                if sel and sel.entity and sel.entity.id == ship.id then return e end
                if not best or e.radius > best.radius then best = e end
            end
        end
        return best or (sel and sel.own and sel) or self:playerEntry()
    end

    ---The shorter way round from one yaw to another (radians, signed).
    ---@param from number
    ---@param to number
    ---@return number
    local function nearTurn(from, to)
        return (to - from + math.pi) % (2 * math.pi) - math.pi
    end

    ---Flies the tactical camera in on the ships picked, or on the player's ship.
    function MapView:openClose()
        local e = openingLead(self)
        if not e then return end
        local c, cam = stateOf(self), self.camera
        local p, spread = posOf(e), 0
        for _, other in ipairs(self.entries) do
            if other.kind == "ship" and (other.stance == "hostile" or PlayerFleet:isPicked(other.entity)) then
                local q = posOf(other)
                local d = math.sqrt((p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 + (p.z - q.z) ^ 2)
                if d < GATHER then spread = math.max(spread, d) end
            end
        end
        c.leadId, c.pitch = e.entity.id, OPEN_PITCH
        c.cameFrom = cam.distTarget
        local radius = e.radius > 0 and e.radius or MapView.NEAREST_UNITS
        local dist = Math.Clamp(spread * 1.7, radius * OPEN_NEAR, radius * OPEN_FAR)
        local x, y, z = self:toMap(p)
        cam:flyTo(x, y, z, dist * self.sysScale, 1.4)
        c.yawFrom, c.arriving = cam.yawTarget, true
        local lx, lz = self.originPos.x - p.x, self.originPos.z - p.z
        if lx * lx + lz * lz > 0 then
            local light = math.atan2(lx, lz)
            local left, right = nearTurn(cam.yawTarget, light - LIT_TURN), nearTurn(cam.yawTarget, light + LIT_TURN)
            cam.yawTarget = cam.yawTarget + (math.abs(left) < math.abs(right) and left or right)
        end
        self:followEntry(e)
        self.zoomedAway = nil
    end

    ---Leaves the look for another camera: back out to where the view was, if it is still close.
    function MapView:leaveClose()
        local c, cam = stateOf(self), self.camera
        if c.cameFrom and self:closeAlpha() > 0.5 and c.cameFrom > cam.distTarget then
            local f = cam.focus
            cam:flyTo(f[1], f[2], f[3], c.cameFrom, 1.0)
            cam.yawTarget = cam.yawTarget + nearTurn(cam.yawTarget, c.yawFrom)
        end
        c.cameFrom, c.pending = nil, nil
    end

    ---The tactical camera was picked: it opens close as soon as Command shows.
    function MapView:askClose()
        stateOf(self).pending = true
    end

    ---Opens the look when it was asked for (each frame, before the camera updates).
    function MapView:openCloseAsked()
        local c = stateOf(self)
        -- (In its first frame open the map doesn't know yet whether it shows the system.)
        if not c.pending or self.modeSet ~= "command" or not self.sysAlpha then return end
        c.pending = nil
        if self:closeAllowed() then self:openClose() end
    end

    ---The tilt the tactical camera has now: `far` out in the system, the look's own close up.
    ---@param far number
    ---@return number
    function MapView:closePitch(far)
        return far + (stateOf(self).pitch - far) * self:closeAlpha()
    end

    ---Tilts the close view (dragged by the mouse).
    ---@param by number
    function MapView:tiltClose(by)
        local c = stateOf(self)
        if self:closeAlpha() > 0.5 then c.pitch = Math.Clamp(c.pitch + by, MIN_PITCH, MAX_PITCH) end
    end

    -- What it shows ------------------------------------------------------------------------------

    ---Whether the map shows an entity's ship in the scene: not one the player's sensors never found (`knownOnly`).
    ---@return fun(entity: Entity): boolean
    function MapView:sceneSight()
        self.sight = self.sight or function(entity) return not (self.unseen and self.unseen[entity.id]) end
        return self.sight
    end

    ---The ships the player's own ships fight, by id: they report them wherever they are.
    ---@param entries table[]
    ---@return table<integer, boolean> fought, table<integer, boolean> own The player's ships and stations
    function MapView:foughtByOwn(entries)
        local fought, own = {}, {}
        for _, e in ipairs(entries) do
            if (e.own or e.kind == "player") and Registry:hasEntity(e.entity) then
                own[e.entity.id] = true
                local combat = e.entity:get(Factions.CombatAgent)
                if combat and combat.target then fought[combat.target] = true end
            end
        end
        return fought, own
    end

    ---Which side a ship is on, for its colour.
    ---@param e table
    ---@return string
    local function sideOf(e)
        if e.own or e.kind == "player" then return "own" end
        return e.stance == "hostile" and "hostile" or "other"
    end

    ---What an entry flies to or attacks: an entry or a Position, and whether it attacks it.
    ---@param e table
    ---@return table|Position|nil goal, boolean|nil attacks
    local function goalOf(self, e)
        local entity, byId = e.entity, entriesById(self)
        if not Registry:hasEntity(entity) then return nil end
        local combat, weapons = entity:get(Factions.CombatAgent), entity:get(Constructs.WeaponControl)
        local target = byId[combat and combat.target or weapons and weapons:getFocusTarget() or -1]
        local own = e.side == "own"
        -- Of the others' fights only what goes against the player shows.
        if target and target ~= e and (own and target.stance == "hostile" or not own and sideOf(target) == "own") then
            return target, true
        end
        if e.kind ~= "ship" or not own then return nil end
        local agent = PeopleManager:commandOf(entity, Economy.EconomyAgent)
        if not agent then return nil end
        local command = agent.command
        if command == "jump" then return self.gateByToward and self.gateByToward[agent.commandSystem] end
        if command == "hold" then
            local at = agent.commandAt
            if not at then return nil end
            local by = agent.commandTargetId and byId[agent.commandTargetId]
            if agent.commandTargetId and not by then return nil end
            local from = by and posOf(by)
            return Position(at.x + (from and from.x or 0), at.y + (from and from.y or 0), at.z + (from and from.z or 0))
        end
        if command then return byId[agent.commandTargetId or -1], command == "attack" or command == "assault" end
        local job = agent.job
        if not job or self.modes[self.mode].legs then return nil end
        return byId[(TO_SOURCE[job.stage] and job.source or job.destination) or -1]
    end

    ---A mark of this frame's list, its fields cleared.
    local function nextMark(c, color, fade, width)
        c.count = c.count + 1
        local m = c.marks[c.count]
        if not m then
            m = { point = Position(0, 0, 0) }
            c.marks[c.count] = m
        end
        m.at, m.from, m.to, m.radius, m.px, m.minPx, m.key = nil, nil, nil, nil, nil, nil, nil
        m.color, m.fade, m.width, m.dash, m.flow, m.pulse = color, fade, width, 0, 0, 0
        return m
    end

    ---The rings of distance on the active plane round the lead: 1, 2 and 5 of each power of ten, those of a fair
    ---size on the screen.
    local function addRings(self, c, alpha)
        local cam, k = self.camera, self.sysScale
        local dist = cam.dist / k
        local p = c.centre
        local power = 10 ^ (math.floor(math.log10(dist / km(1))) - 1)
        c.ringCount = 0
        for _ = 1, 3 do
            for _, step in ipairs(RING_STEPS) do
                local radius = km(step * power)
                local share = radius / dist
                local fade = alpha * smoothstep(0.1, 0.2, share) * (1 - smoothstep(1.6, 2.6, share))
                if fade > 0.01 then
                    local m = nextMark(c, RING, fade, 1.1)
                    m.at, m.radius = p, radius
                    c.ringCount = c.ringCount + 1
                    local r = c.rings[c.ringCount] or {}
                    c.rings[c.ringCount] = r
                    if r.km ~= step * power then r.km, r.text = step * power, string.format("%g km", step * power) end
                    r.radius, r.fade = radius, fade
                end
            end
            power = power * 10
        end
        for i, s in ipairs(c.spokes) do
            local a = (i - 1) * 2 * math.pi / SPOKES
            local ca, sa = math.cos(a) * dist, math.sin(a) * dist
            s.from.x, s.from.y, s.from.z = p.x + ca * 0.12, p.y, p.z + sa * 0.12
            s.to.x, s.to.y, s.to.z = p.x + ca * 1.8, p.y, p.z + sa * 1.8
            local m = nextMark(c, SPOKE, alpha, 1)
            m.from, m.to = s.from, s.to
        end
    end

    ---The marks in the scene's space this frame (`MapMode`'s zones and lanes, with a `fade` each), and the ships in
    ---view for `MapCloseMarks`. The lists are kept from frame to frame.
    ---@return table[] marks, integer count
    function MapView:closeMarks()
        local c, alpha = stateOf(self), self:closeAlpha()
        c.count, c.shipCount, c.ringCount = 0, 0, 0
        local lead = alpha > 0.01 and self:closeLead()
        if not lead then return c.marks, 0 end
        local cam, k = self.camera, self.sysScale
        local crowd = math.sqrt(math.min(1, CROWD / math.max(c.inView or 0, 1)))
        local p, planeY = posOf(lead), self.originPos.y + self:planeHeight()
        c.centre.x, c.centre.y, c.centre.z = p.x, planeY, p.z
        addRings(self, c, alpha)

        local f, reach, others = cam.focus, math.max(cam.dist * REACH, REACH_LEAST * k), 0
        local mx, my = cam.w * 0.1, cam.h * 0.15
        for _, e in ipairs(self.entries) do
            local ship = e.kind == "ship" or e.kind == "player"
            if ship or e.kind == "station" then
                local q = posOf(e)
                local x, y, z = self:toMap(q)
                local off = math.sqrt((x - f[1]) ^ 2 + (y - f[2]) ^ 2 + (z - f[3]) ^ 2)
                local sx, sy, depth = nil, nil, nil
                if off < reach then sx, sy, depth = cam:project(x, y, z) end
                if sx and sx > -mx and sx < cam.w + mx and sy > -my and sy < cam.h + my then
                    e.side = sideOf(e)
                    if e.side == "other" then others = others + 1 end
                    if e.side ~= "other" or others <= MAX_OTHERS then
                        local fade = alpha * (1 - smoothstep(0.6, 1, off / reach))
                        c.shipCount = c.shipCount + 1
                        c.ships[c.shipCount], e.closeFade = e, fade
                        local color = SIDES[e.side]
                        if cam:pixels(math.abs(q.y - planeY) * k, depth) > HEIGHT_PX then
                            local line = nextMark(c, color, fade * crowd * (e.side == "other" and 0.3 or 0.6), 1)
                            line.point.x, line.point.y, line.point.z = q.x, planeY, q.z
                            line.from, line.to = e, line.point
                            local foot = nextMark(c, color, fade * crowd * 0.7, 1.2)
                            foot.at, foot.px = line.point, 5
                        end
                        if ship then
                            if not e.goalAt or self.time - e.goalAt > GOAL_SECONDS then
                                e.goalAt = self.time
                                e.goal, e.attacks = goalOf(self, e)
                                local wing = e.own and PlayerFleet:groupsOf(e.entity)[1]
                                e.wingText = wing and tostring(wing) or nil
                                e.picked = PlayerFleet:isPicked(e.entity)
                            end
                            if e.goal then
                                local way = nextMark(c, e.attacks and ATTACK or MOVE, fade * (e.picked and 1 or 0.45), 1.4)
                                way.from, way.to = e, e.goal
                                -- A goal very far off: only its direction shows, so the line stops short of it, which
                                -- keeps its near end exact in the shader's numbers.
                                local g = type(e.goal) == "table" and posOf(e.goal) or e.goal
                                local gx, gy, gz = g.x - q.x, g.y - q.y, g.z - q.z
                                local cut = cam.dist / k * LINE_REACH / math.sqrt(gx * gx + gy * gy + gz * gz + 1e-12)
                                if cut < 1 then
                                    way.point.x, way.point.y, way.point.z = q.x + gx * cut, q.y + gy * cut, q.z + gz * cut
                                    way.to = way.point
                                end
                                if type(e.goal) ~= "table" then
                                    local there = nextMark(c, MOVE, fade, 1.4)
                                    there.at, there.px = e.goal, 9
                                end
                            end
                        end
                    end
                end
            end
        end
        c.inView, c.crowd = c.shipCount, crowd
        for i = c.shipCount + 1, #c.ships do c.ships[i] = nil end
        return c.marks, c.count
    end

    ---Whether the reach of a ship's weapons shows in the close look: that of the ships picked and the lead.
    ---@param e table
    ---@return boolean
    function MapView:closeReach(e)
        return e == self:closeLead() or PlayerFleet:isPicked(e.entity)
    end

    ---The ships in view and the rings of the last `closeMarks`.
    ---@return table
    function MapView:closeShown()
        return stateOf(self)
    end
end
