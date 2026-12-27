local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- The map's cameras and Command's height planes (doc/script/map.md, "Cameras and planes").
--
-- Three cameras: 2D (top-down, heights flattened), 3D (the free orbit) and Tactical, the classic
-- strategy camera: its pitch held (about 55 degrees in a system, steepening as it zooms out until it
-- looks almost straight down at the galaxy), turned only round the vertical, panned over the active
-- plane at that plane's height, and by the screen's edges. X steps through them; switching eases.
--
-- The active plane (Command, in the player's system): a height above or below the system's plane
-- (the ecliptic) that orders and the cursor work on. Shift + wheel steps it up and down, stopping at
-- the ecliptic and at the bodies' and ships' heights on the way (Shift + Ctrl: finer steps); selecting
-- a body's menu puts it at that body's height. A grid patch under the cursor shows it, with a drop
-- line to the ecliptic and its height.

-- The cameras, in the order X steps through them.
local CAMERAS = { "2d", "3d", "tactical" }
local CAMERA_NAMES = { ["2d"] = "2D", ["3d"] = "3D", tactical = "TAC" }
-- The tactical camera's pitch in a system and at the galaxy (radians).
local TACTICAL_PITCH, TOP_PITCH = 0.96, 1.4
-- How close the cursor must be to the screen's edge to pan the tactical camera, px.
local EDGE_PX = 4

local function smoothstep(a, b, x)
    local t = math.max(0, math.min(1, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
end

---A round step near `x`: 1, 2 or 5 times a power of ten.
local function niceStep(x)
    local p = 10 ^ math.floor(math.log10(math.max(x, 1e-12)))
    local m = x / p
    if m < 1.5 then return p end
    if m < 3.5 then return 2 * p end
    if m < 7.5 then return 5 * p end
    return 10 * p
end

return function(MapView)
    MapView.CAMERAS, MapView.CAMERA_NAMES = CAMERAS, CAMERA_NAMES

    ---Sets the camera ("2d", "3d" or "tactical"); the 3D pitch is kept for coming back to it.
    ---@param mode string
    function MapView:setCameraMode(mode)
        if mode == self.cameraMode then return end
        local cam = self.camera
        if self.cameraMode == "3d" then self.pitch3d = cam.pitchTarget end
        if self.cameraMode == "tactical" then self:leaveClose() end
        self.cameraMode = mode
        self.flat = mode == "2d"
        if mode == "2d" then
            cam.pitchTarget = 1.45
        elseif mode == "3d" then
            cam.pitchTarget = self.pitch3d or 0.75
        else
            self.toPlane, self.planeRides = true, true
            self:askClose()
        end
    end

    ---The next camera, round (X).
    function MapView:cycleCamera()
        for i, m in ipairs(CAMERAS) do
            if m == self.cameraMode then return self:setCameraMode(CAMERAS[i % #CAMERAS + 1]) end
        end
        self:setCameraMode("3d")
    end

    ---2D (true) or 3D (false).
    function MapView:setFlat(flat)
        self:setCameraMode(flat and "2d" or "3d")
    end

    ---Whether the active plane is in use: Command, in the player's system.
    ---@return boolean
    function MapView:planeShown()
        return self.modeSet == "command" and (self.sysAlpha or 0) > 0.5 and self.entries ~= nil
    end

    ---The active plane's height above the ecliptic (game units; 0: the ecliptic). In the close look (`MapClose`) it goes
    ---along with the lead ship until it is stepped.
    ---@return number
    function MapView:planeHeight()
        if self.planeRides and self:closeAlpha() > 0 and self.originPos then
            local lead = self:closeLead()
            if lead then return self.posOf(lead).y - self.originPos.y end
        end
        return self.plane or 0
    end

    ---The active plane's height in the map's frame.
    ---@return number
    function MapView:planeMapY()
        local _, cy = self:systemCenter()
        local hs = math.max(self.heightScale, self:worldAlpha())
        return cy + self:planeHeight() * self.sysScale * hs
    end

    ---Puts the active plane at a height above the ecliptic (game units).
    function MapView:setPlane(height)
        self.plane, self.planeRides = height, false
        self.toPlane = true
    end

    ---Puts the active plane at an entry's height.
    function MapView:planeAt(entry)
        local p = entry and self.posOf(entry)
        if p and self.originPos then self:setPlane(p.y - self.originPos.y) end
    end

    ---Where the cursor's ray meets the active plane: in the map's frame (x, y, z) and as a position of
    ---the system's world; nil when it does not (looking away from it).
    ---@return number|nil x, number y, number z, Position world
    function MapView:cursorOnPlane(px, py)
        local cam = self.camera
        local dx, dy, dz = cam:ray(px, py)
        local planeY = self:planeMapY()
        if math.abs(dy) < 1e-9 then return nil end
        local t = (planeY - cam.eye[2]) / dy
        if t <= 0 then return nil end
        local x, z = cam.eye[1] + dx * t, cam.eye[3] + dz * t
        local cx, _, cz = self:systemCenter()
        local o, k = self.originPos, self.sysScale
        local world = Position(o.x + (x - cx) / k, o.y + self:planeHeight(), o.z + (z - cz) / k)
        return x, planeY, z, world
    end

    ---Steps the active plane up (`dir` 1) or down (-1): a round step of what the view spans (a tenth
    ---of that with `fine`), stopping at the ecliptic or a body's height when one lies on the way. A step
    ---moves by more than a thousandth of itself, so a height that near the ecliptic counts as on it.
    function MapView:stepPlane(dir, fine)
        local span = self.camera.dist / math.max(self.sysScale or 1, 1e-30)
        local step = niceStep(span * (fine and 0.01 or 0.1))
        local from = self:planeHeight()
        local to = from + dir * step
        local near = step * 1e-3
        local function level(hgt)
            return math.abs(hgt) <= near and 0 or hgt
        end
        -- What lies between: the ecliptic and every entry's height.
        local best = nil
        local function consider(hgt)
            hgt = level(hgt)
            if (dir > 0 and hgt > from + near and hgt < to) or (dir < 0 and hgt < from - near and hgt > to) then
                if not best or math.abs(hgt - from) < math.abs(best - from) then best = hgt end
            end
        end
        consider(0)
        local o = self.originPos
        for _, e in ipairs(self.entries or {}) do
            local p = o and (e.where or e.pos or e.rb or e.transform) and self.posOf(e)
            if p then consider(p.y - o.y) end
        end
        self:setPlane(level(best or to))
    end

    ---The active plane's height to read: "Ecliptic" or "+12.4 km".
    ---@return string
    function MapView:planeText()
        local hgt = self:planeHeight()
        -- In the close look the lead's height is what it is told from, in the measure of the rings.
        local lead = self:closeAlpha() > 0.5 and self.originPos and self:closeLead()
        if lead then
            hgt = hgt - (self.posOf(lead).y - self.originPos.y)
            if math.abs(hgt) < 1e-6 then return "LEVEL WITH " .. (lead.label or "YOU"):upper() end
        end
        if math.abs(hgt) < 1e-12 then return "ECLIPTIC" end
        return (hgt > 0 and "+" or "-") .. UniverseScaleConfig:formatDistance(math.abs(hgt))
    end

    ---The tactical camera's pitch at its distance: held in a system, steepening out to the galaxy, the close look's
    ---own near the player's ships.
    ---@return number
    function MapView:tacticalPitch()
        local r = self.sysRadius or 1
        local t = smoothstep(math.log(r * 0.05), math.log(r * 40), math.log(math.max(self.camera.dist, 1e-30)))
        return self:closePitch(TACTICAL_PITCH + (TOP_PITCH - TACTICAL_PITCH) * t)
    end

    ---Holds the tactical camera to its pitch and to the active plane, and pans it at the screen's
    ---edges (call each frame before the camera updates).
    ---@param dt number
    function MapView:updateTactical(dt)
        if self.cameraMode ~= "tactical" then return end
        local cam = self.camera
        cam.pitchTarget = self:tacticalPitch()
        -- In the player's system the camera goes to the active plane when that moves, the view is panned or
        -- this camera is picked, unless it follows something or closes on it: that keeps its own height.
        if self.follow or cam.anchor then
            self.toPlane = false
        elseif self.toPlane and (self.sysAlpha or 0) > 0.5 and not cam:flying() and self.entries then
            local f = cam.focus
            local off = self:planeMapY() - f[2]
            f[2] = f[2] + off * math.min(1, dt * 8)
            if math.abs(off) < cam.dist * 1e-4 then self.toPlane = false end
        end
        -- The screen's edges pan it, while the window has the focus and the cursor, and nothing is
        -- dragged.
        local mouse = Input:mouse()
        local mp = mouse:position()
        local w, h = cam.w, cam.h
        if not self.dragging and not self.filter.searching and w > 1 and Window:isFocused() and mouse:inWindow() then
            local ex = (mp.x <= EDGE_PX and -1) or (mp.x >= w - EDGE_PX and 1) or 0
            local ey = (mp.y <= EDGE_PX and 1) or (mp.y >= h - EDGE_PX and -1) or 0
            if ex ~= 0 or ey ~= 0 then
                self:panView(ex * 0.9 * dt, ey * 0.9 * dt)
            end
        end
    end
end
